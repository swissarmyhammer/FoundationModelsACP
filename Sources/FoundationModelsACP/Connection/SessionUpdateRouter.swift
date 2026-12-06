import Foundation
import Synchronization

/// Fans `session/update` notifications out to per-session update streams.
///
/// A `ClientSideConnection` reads one multiplexed wire but exposes each
/// session's updates as its own `AsyncStream<SessionStreamEvent>`. This router
/// owns that demultiplexing: it correlates every notification to its
/// `sessionId` and delivers the update to every stream currently subscribed
/// to that session.
///
/// The router also delivers a request-finished marker for each request of
/// the client whose params name a session. `OutgoingRequestTracker` gives the
/// marker to the router at the wire position of the response, so the marker
/// is in order with the updates of the session.
///
/// Straggler policy (spec §5). A stream's lifetime runs from subscription
/// until the connection closes — deliberately *independent* of any prompt
/// turn. A `tool_call_update` that arrives after the prompt acknowledgement,
/// or after a `session/cancel`, is therefore still delivered: the turn's
/// progress and completion are reported by `state_update` notifications, not
/// by the prompt call returning, and the session's stream stays open and
/// keeps accepting trailing updates.
///
/// Buffer policy. The router keeps an event only while no subscriber got it:
/// neither a subscriber of its session nor a subscriber of all sessions. An
/// agent can send updates for a new session before the `session/new` response
/// gives the client the session ID, so the client cannot subscribe in time.
/// The first subscriber gets the kept updates first, then the live updates.
/// A client reads one of the two kinds of stream, and the other kind must not
/// hold each event until the connection closes. Thus, when a subscriber of one
/// kind gets an event, the other kind gets only a mark for the session, and
/// its first subscriber reads the mark (`hasMissedUpdates` or
/// `sessionsWithMissedEvents`).
///
/// The `SessionUpdateBufferLimits` give no limit by default. When a limit of
/// the host makes the router discard kept updates, it marks the session and
/// logs a warning.
///
/// The subscribers of each session and the kept updates are in one
/// `EventBroadcaster`, keyed by session, so one lock guards both.
final class SessionUpdateRouter: Sendable {
    /// The subscribers of each session, and the kept updates as the context,
    /// guarded so delivery, subscription, and shutdown are safe across the
    /// read loop and subscribing tasks.
    private let broadcaster: EventBroadcaster<SessionId, SessionStreamEvent, PendingSessionUpdates>

    /// The subscribers of the stream of all sessions, and the kept events as
    /// the context. The delivery step of an event publishes to both
    /// broadcasters, in the same call.
    private let allSessions: EventBroadcaster<Int, SequencedSessionEvent, PendingSequencedEvents>

    /// Held around each step that touches both broadcasters, so that a
    /// subscription never comes between the two parts of a delivery. An
    /// `onTermination` callback never takes this lock.
    private let bothStreams = Mutex(())

    /// The sink for the warning that the router logs when it discards kept
    /// updates.
    private let logger: ACPLogger

    /// Creates a router with no subscribers and no kept updates.
    ///
    /// - Parameters:
    ///   - limits: The limits on the updates kept for sessions with no
    ///     subscriber.
    ///   - logger: The sink for the warning that the router logs when it
    ///     discards kept updates.
    init(limits: SessionUpdateBufferLimits = .default, logger: ACPLogger = .disabled) {
        self.logger = logger
        broadcaster = EventBroadcaster(context: PendingSessionUpdates(limits: limits))
        allSessions = EventBroadcaster(context: PendingSequencedEvents(limits: limits))
    }

    /// The topic of the one stream of all sessions.
    private static let allSessionsTopic = 0

    /// Attaches a new subscriber to the events of all sessions.
    ///
    /// The first subscriber also gets the kept events and the missed marks,
    /// and then the router clears both. The streams of single sessions no
    /// longer keep the events that this subscriber got. A subscription made after the
    /// connection has closed yields an immediately-finished stream.
    ///
    /// - Returns: The subscription.
    func subscribeToAllSessions() -> SessionEventSubscription {
        let subscription = bothStreams.withLock { _ in
            let subscription = allSessions.subscribe(to: Self.allSessionsTopic) { pending in
                let kept = pending.take()
                return (kept.events, kept.missedSessions)
            }
            // A session with a missed mark can have kept events that this
            // subscriber did not get, so its own stream keeps them.
            if let missed = subscription.attachment {
                broadcaster.withState { $0.context.markMissed(except: missed) }
            }
            return subscription
        }
        return SessionEventSubscription(
            events: subscription.events,
            sessionsWithMissedEvents: subscription.attachment ?? []
        )
    }

    /// Attaches a new subscriber to one session.
    ///
    /// Each call registers a fresh subscriber, so several consumers of the
    /// same session each receive every live update. The first subscriber also
    /// gets the kept updates and the missed mark of the session, and then the
    /// router clears both. The stream of all sessions no longer keeps the
    /// events that this subscriber got. A subscription made after the connection has
    /// closed yields an immediately-finished stream.
    ///
    /// - Parameter sessionId: The session whose updates to observe.
    /// - Returns: The subscription. Its stream finishes when the connection
    ///   closes.
    func subscribe(to sessionId: SessionId) -> SessionUpdateSubscription {
        let subscription = bothStreams.withLock { _ in
            let subscription = broadcaster.subscribe(to: sessionId) { pending in
                let kept = pending.take(for: sessionId)
                return (kept.events, kept.hasMissedUpdates)
            }
            // With a missed mark, the stream of all sessions can have events
            // that this subscriber did not get, so it keeps them.
            if subscription.attachment == false {
                allSessions.withState { $0.context.markKeptEventsMissed(of: sessionId) }
            }
            return subscription
        }
        return SessionUpdateSubscription(
            updates: subscription.events,
            hasMissedUpdates: subscription.attachment ?? false
        )
    }

    /// The highest sequence number that the stream of all sessions gave so
    /// far, or `nil` when it gave none.
    var latestEventSequence: UInt64? {
        allSessions.withState { $0.context.lastSequence }
    }

    /// Delivers one notification to every subscriber of its session.
    ///
    /// A notification that no subscriber gets is kept for the first
    /// subscriber. When a limit of the host makes the router discard kept
    /// updates, the router logs a warning.
    ///
    /// - Parameter notification: The session update to route.
    func deliver(_ notification: UpdateSessionNotification) {
        deliver(.update(notification.update), for: notification.sessionId)
    }

    /// Delivers the marker of one finished session request to every
    /// subscriber of its session.
    ///
    /// A marker that no subscriber gets is kept for the first subscriber, in
    /// order with the kept updates, and counts as one update toward the buffer
    /// limits.
    ///
    /// - Parameter finished: The finished request.
    func deliver(_ finished: FinishedSessionRequest) {
        deliver(
            .requestFinished(id: finished.id, method: finished.method, outcome: finished.outcome),
            for: finished.sessionId
        )
    }

    /// Delivers one event to the subscribers of all sessions and to the
    /// subscribers of its session, or keeps it when there are none.
    ///
    /// The stream of all sessions gives the event the wire sequence number of
    /// the frame that the read loop dispatches, or, when no frame caused it,
    /// the next number above every number given so far.
    ///
    /// - Parameters:
    ///   - event: The event to deliver.
    ///   - sessionId: The session of the event.
    private func deliver(_ event: SessionStreamEvent, for sessionId: SessionId) {
        let wireSequence = Connection.currentWireSequence
        let overflow = bothStreams.withLock { _ -> PendingSessionUpdates.Overflow? in
            // `nil` when the connection closed.
            let offered = allSessions.withState { state -> (event: SequencedSessionEvent, isDelivered: Bool)? in
                guard !state.isFinished else { return nil }
                let sequenced = SequencedSessionEvent(
                    sessionId: sessionId, event: event, sequence: state.context.sequence(for: wireSequence))
                return (sequenced, state.publish(sequenced, to: Self.allSessionsTopic))
            }
            guard let offered else { return nil }
            let (isDeliveredToSession, overflow) = broadcaster.withState { state -> (Bool, PendingSessionUpdates.Overflow?) in
                guard !state.publish(event, to: sessionId) else { return (true, nil) }
                guard !offered.isDelivered else {
                    state.context.markMissed(sessionId)
                    return (false, nil)
                }
                return (false, state.context.keep(event, for: sessionId))
            }
            guard !offered.isDelivered else { return overflow }
            allSessions.withState { state in
                if isDeliveredToSession {
                    state.context.markMissed(sessionId)
                } else {
                    state.context.keep(offered.event)
                }
            }
            return overflow
        }
        if let overflow {
            logger.log(overflow.warning)
        }
    }

    /// Discards the kept updates and the missed mark of one session.
    ///
    /// The connection calls this when the client closes the session, because
    /// no subscriber will need them.
    ///
    /// - Parameter sessionId: The session whose kept updates to discard.
    func discardPendingUpdates(for sessionId: SessionId) {
        bothStreams.withLock { _ in
            broadcaster.withState { state in
                state.context.discard(for: sessionId)
            }
            allSessions.withState { state in
                state.context.discard(for: sessionId)
            }
        }
    }

    /// Finishes every subscribed stream, discards every kept update and
    /// missed mark, and refuses future subscriptions.
    ///
    /// Called once when the connection closes (EOF, stream failure, or an
    /// explicit close), which is the signal that no further updates can arrive.
    func finishAll() {
        bothStreams.withLock { _ in
            broadcaster.finishAll { state in
                state.context.removeAll()
            }
            allSessions.finishAll { state in
                state.context.removeAll()
            }
        }
    }
}

/// The updates that no subscriber got, and the missed marks of the sessions
/// with updates that the next first subscriber does not get.
///
/// A missed mark is only a session ID, and it stays until a subscriber
/// takes it, the client closes the session, or the connection closes.
struct PendingSessionUpdates {
    /// The reason that kept updates were discarded.
    enum Overflow {
        /// The session had more updates than this per-session limit.
        case sessionFull(SessionId, limit: Int)

        /// More sessions than this limit had kept updates, and this session
        /// was the oldest.
        case oldestSessionEvicted(SessionId, limit: Int)

        /// The warning to log for this overflow.
        var warning: String {
            switch self {
            case .sessionFull(let sessionId, let limit):
                return "Discarded the kept session/update notifications of session \(sessionId.rawValue): "
                    + "it has more than \(limit) updates and no subscriber."
            case .oldestSessionEvicted(let sessionId, let limit):
                return "Discarded the kept session/update notifications of session \(sessionId.rawValue): "
                    + "more than \(limit) sessions have kept updates, "
                    + "and this session is the oldest."
            }
        }
    }

    /// The limits on the kept updates.
    private let limits: SessionUpdateBufferLimits

    /// The kept events of each session, in arrival order. Each event counts
    /// as one update toward the per-session limit: an update, and also a
    /// request-finished marker.
    private var buffers: [SessionId: [SessionStreamEvent]] = [:]

    /// The sessions in `buffers`, from the oldest buffer to the newest.
    private var bufferOrder: [SessionId] = []

    /// The sessions whose kept updates were discarded.
    private var missedSessions: Set<SessionId> = []

    /// Creates an empty store.
    ///
    /// - Parameter limits: The limits on the kept updates.
    init(limits: SessionUpdateBufferLimits) {
        self.limits = limits
    }

    /// Keeps one event for a session, and applies the limits.
    ///
    /// When the buffer of the session is full, the store discards the buffer
    /// and the new event, and marks the session. When the event needs a new
    /// buffer and the session limit is reached, the store first discards the
    /// oldest buffer and marks its session.
    ///
    /// - Parameters:
    ///   - event: The event to keep: an update or a request-finished marker.
    ///   - sessionId: The session of the event.
    /// - Returns: The overflow that discarded kept events, or `nil` when
    ///   nothing was discarded.
    mutating func keep(_ event: SessionStreamEvent, for sessionId: SessionId) -> Overflow? {
        if let count = buffers[sessionId]?.count {
            if let limit = limits.maximumUpdatesPerSession, count >= limit {
                markMissed(sessionId)
                return .sessionFull(sessionId, limit: limit)
            }
            buffers[sessionId, default: []].append(event)
            return nil
        }
        let eviction = evictOldestBufferWhenFull()
        buffers[sessionId] = [event]
        bufferOrder.append(sessionId)
        return eviction
    }

    /// Removes and returns the kept events and the missed mark of a
    /// session.
    ///
    /// - Parameter sessionId: The session to take.
    /// - Returns: The kept events, in order, and whether the session was
    ///   marked.
    mutating func take(for sessionId: SessionId) -> (events: [SessionStreamEvent], hasMissedUpdates: Bool) {
        let events = removeBuffer(of: sessionId)
        let hasMissedUpdates = missedSessions.remove(sessionId) != nil
        return (events, hasMissedUpdates)
    }

    /// Discards the kept updates and the missed mark of a session.
    ///
    /// - Parameter sessionId: The session to discard.
    mutating func discard(for sessionId: SessionId) {
        _ = take(for: sessionId)
    }

    /// Discards every kept update and every missed mark.
    mutating func removeAll() {
        buffers.removeAll()
        bufferOrder.removeAll()
        missedSessions.removeAll()
    }

    /// Discards the oldest buffer when the session limit is reached.
    ///
    /// - Returns: The eviction, or `nil` when the limit is not reached.
    private mutating func evictOldestBufferWhenFull() -> Overflow? {
        guard let limit = limits.maximumSessions, bufferOrder.count >= limit, let oldest = bufferOrder.first else {
            return nil
        }
        markMissed(oldest)
        return .oldestSessionEvicted(oldest, limit: limit)
    }

    /// Discards the buffer of a session and marks the session.
    ///
    /// - Parameter sessionId: The session to mark.
    mutating func markMissed(_ sessionId: SessionId) {
        _ = removeBuffer(of: sessionId)
        missedSessions.insert(sessionId)
    }

    /// Discards the buffer of each session and marks the session, because a
    /// subscriber of all sessions got its events.
    ///
    /// - Parameter sessions: The sessions whose buffers stay.
    mutating func markMissed(except sessions: Set<SessionId>) {
        for sessionId in bufferOrder where !sessions.contains(sessionId) {
            markMissed(sessionId)
        }
    }

    /// Removes the buffer of a session.
    ///
    /// - Parameter sessionId: The session whose buffer to remove.
    /// - Returns: The removed events, or an empty array when the session had
    ///   no buffer.
    private mutating func removeBuffer(of sessionId: SessionId) -> [SessionStreamEvent] {
        guard let events = buffers.removeValue(forKey: sessionId) else { return [] }
        bufferOrder.removeAll { $0 == sessionId }
        return events
    }
}

/// The events that the stream of all sessions kept while it had no
/// subscriber, the sessions whose kept events were discarded, and the last
/// sequence number.
struct PendingSequencedEvents {
    /// The limits on the kept events.
    private let limits: SessionUpdateBufferLimits

    /// The kept events, in wire order.
    private var kept: [SequencedSessionEvent] = []

    /// The sessions whose kept events were discarded.
    private var missedSessions: Set<SessionId> = []

    /// The highest sequence number given so far, or `nil` when none.
    private(set) var lastSequence: UInt64?

    /// Creates an empty store.
    ///
    /// - Parameter limits: The limits on the kept events.
    init(limits: SessionUpdateBufferLimits) {
        self.limits = limits
    }

    /// Gives the sequence number of an event.
    ///
    /// - Parameter wireSequence: The wire sequence number of the frame that
    ///   caused the event, or `nil` when no frame caused it.
    /// - Returns: The wire sequence number, or the next number above every
    ///   number given so far.
    mutating func sequence(for wireSequence: UInt64?) -> UInt64 {
        let sequence = wireSequence ?? (lastSequence.map { $0 + 1 } ?? 0)
        lastSequence = max(lastSequence ?? sequence, sequence)
        return sequence
    }

    /// Marks a session, because a subscriber of the session got its event.
    ///
    /// - Parameter sessionId: The session to mark.
    mutating func markMissed(_ sessionId: SessionId) {
        missedSessions.insert(sessionId)
    }

    /// Discards the kept events of a session and marks the session, because a
    /// subscriber of the session got them. A session with no kept event gets
    /// no mark.
    ///
    /// - Parameter sessionId: The session of the events.
    mutating func markKeptEventsMissed(of sessionId: SessionId) {
        let count = kept.count
        kept.removeAll { $0.sessionId == sessionId }
        if kept.count < count {
            missedSessions.insert(sessionId)
        }
    }

    /// Keeps one event, and applies the limit.
    ///
    /// When the host gave a ``SessionUpdateBufferLimits/maximumUpdatesPerSession``,
    /// it is the limit of all events in this store. When the store is full, it discards
    /// every kept event and the new event, and marks the sessions of all of
    /// them. It does not log: the mark is the signal.
    ///
    /// - Parameter event: The event to keep.
    mutating func keep(_ event: SequencedSessionEvent) {
        if let limit = limits.maximumUpdatesPerSession, kept.count >= limit {
            missedSessions.formUnion(kept.map(\.sessionId))
            missedSessions.insert(event.sessionId)
            kept.removeAll()
            return
        }
        kept.append(event)
    }

    /// Removes and returns the kept events and the missed marks.
    ///
    /// - Returns: The kept events, in order, and the marked sessions.
    mutating func take() -> (events: [SequencedSessionEvent], missedSessions: Set<SessionId>) {
        defer {
            kept.removeAll()
            missedSessions.removeAll()
        }
        return (kept, missedSessions)
    }

    /// Discards the kept events and the missed mark of a session.
    ///
    /// - Parameter sessionId: The session to discard.
    mutating func discard(for sessionId: SessionId) {
        kept.removeAll { $0.sessionId == sessionId }
        missedSessions.remove(sessionId)
    }

    /// Discards every kept event and every missed mark.
    mutating func removeAll() {
        kept.removeAll()
        missedSessions.removeAll()
    }
}
