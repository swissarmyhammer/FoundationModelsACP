/// A subscription to the `session/update` notifications of one session.
///
/// `ClientSideConnection.subscribe(to:)` makes a subscription. The stream of
/// the subscription holds ``SessionStreamEvent`` values: the updates of the
/// session, and a ``SessionStreamEvent/requestFinished(id:method:outcome:)``
/// marker for each request that the client sent for the session.
///
/// The first subscription to a session gets the events that the connection
/// kept for that session before a subscriber was attached, in order, and then
/// the live events. A subsequent subscription gets only the live events.
///
/// The connection keeps an event only while no subscriber got it. When a
/// subscriber of all sessions got events of the session first, or when a
/// limit in ``SessionUpdateBufferLimits`` made the connection discard kept
/// events, the connection marks the session. The first subscription reads
/// that mark in ``hasMissedUpdates``, and then the connection clears the mark.
public struct SessionUpdateSubscription: Sendable {
    /// The events of the session: first the kept events, then the live
    /// events, in wire order. The stream finishes when the connection closes.
    /// When the connection closes, the stream first gets a
    /// ``SessionStreamEvent/requestFinished(id:method:outcome:)`` marker with
    /// ``OutgoingRequestOutcome/failed`` for each request of the session that
    /// did not finish, and then it finishes.
    public let updates: AsyncStream<SessionStreamEvent>

    /// Whether the session had updates that this subscription does not get,
    /// because a subscriber of all sessions got them first, or because a
    /// limit discarded them.
    ///
    /// When this value is `true`, ``updates`` does not hold all of the updates
    /// of the session. The client must not trust a state that it builds only
    /// from these updates.
    public let hasMissedUpdates: Bool
}

/// The limits on the `session/update` notifications that a
/// `ClientSideConnection` keeps while no subscriber gets them. The default is
/// no limit.
///
/// An agent can send updates for a session before the client can subscribe
/// to that session. For example, it sends `available_commands_update` before
/// the `session/new` response that gives the session ID. The connection keeps
/// an event only while no subscriber got it: neither a subscriber of its
/// session nor a subscriber of all sessions. The first subscriber takes the
/// kept events.
///
/// What grows in memory:
///
/// - With no subscriber, the kept events grow until a subscriber takes them,
///   the client closes the session, or the connection closes.
/// - With a subscriber that does not read its stream, the events wait in that
///   stream until the subscriber reads them or drops the stream. These limits
///   do not apply to them.
///
/// A host that must bound the first case gives limits. The connection also
/// keeps the ``SessionStreamEvent/requestFinished(id:method:outcome:)``
/// markers, in order with the updates, and each marker counts as one update.
///
/// When a session has more updates than ``maximumUpdatesPerSession``, the
/// connection discards all of the kept updates of that session. When more
/// sessions than ``maximumSessions`` have kept updates, the connection
/// discards the kept updates of the session that started to keep updates
/// first. In each case, the connection marks the session (see
/// ``SessionUpdateSubscription/hasMissedUpdates``) and logs a warning.
public struct SessionUpdateBufferLimits: Sendable {
    /// The maximum number of updates that the connection keeps for one
    /// session, or `nil` for no limit.
    public let maximumUpdatesPerSession: Int?

    /// The maximum number of sessions for which the connection keeps updates
    /// at the same time, or `nil` for no limit.
    public let maximumSessions: Int?

    /// Creates buffer limits.
    ///
    /// - Parameters:
    ///   - maximumUpdatesPerSession: The maximum number of updates to keep for
    ///     one session, 1 or more, or `nil` for no limit.
    ///   - maximumSessions: The maximum number of sessions that keep updates
    ///     at the same time, 1 or more, or `nil` for no limit.
    public init(maximumUpdatesPerSession: Int? = nil, maximumSessions: Int? = nil) {
        precondition(maximumUpdatesPerSession.map { $0 >= 1 } ?? true, "maximumUpdatesPerSession must be 1 or more")
        precondition(maximumSessions.map { $0 >= 1 } ?? true, "maximumSessions must be 1 or more")
        self.maximumUpdatesPerSession = maximumUpdatesPerSession
        self.maximumSessions = maximumSessions
    }

    /// The default: no limit, so the connection discards no event that no
    /// subscriber got.
    public static let `default` = SessionUpdateBufferLimits()
}
