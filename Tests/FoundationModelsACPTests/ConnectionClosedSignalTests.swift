import Foundation
import Synchronization
import Testing

import FoundationModelsACP

// MARK: - Fixtures

/// The error that the scripted input stream fails with.
private struct WireFailure: Error {}

/// The case of a `ConnectionCloseReason`, with no associated value, so a test
/// can compare it with `==`. Not `private`, because `CloseTrigger` gives it.
enum CloseReasonKind {
    /// The case `ConnectionCloseReason.endOfInput`.
    case endOfInput

    /// The case `ConnectionCloseReason.transportFailed(_:)`.
    case transportFailed

    /// The case `ConnectionCloseReason.closedLocally`.
    case closedLocally
}

extension ConnectionCloseReason {
    /// The case of this reason, with no associated value.
    fileprivate var kind: CloseReasonKind {
        switch self {
        case .endOfInput:
            return .endOfInput
        case .transportFailed:
            return .transportFailed
        case .closedLocally:
            return .closedLocally
        }
    }

    /// The error of a `transportFailed(_:)` reason, or `nil` for each other
    /// reason.
    fileprivate var transportError: (any Error)? {
        switch self {
        case .transportFailed(let error):
            return error
        case .endOfInput, .closedLocally:
            return nil
        }
    }
}

/// The three ways that a connection can close. Not `private`, because a
/// parameterized test takes it as an argument.
enum CloseTrigger: CaseIterable, Sendable {
    /// The peer closes its side: the input stream finishes.
    case endOfInput

    /// The input stream fails with an error.
    case transportFailure

    /// The owner calls `close()`.
    case localClose

    /// The reason that the connection must give for this trigger.
    var expectedKind: CloseReasonKind {
        switch self {
        case .endOfInput:
            return .endOfInput
        case .transportFailure:
            return .transportFailed
        case .localClose:
            return .closedLocally
        }
    }
}

/// A peer that the test controls: it feeds the input of the connection, and
/// it can finish or fail that input.
private struct ScriptedPeer: Sendable {
    /// The transport that the connection under test runs over.
    let transport: ScriptedTransport

    /// Feeds the input stream of `transport`.
    private let input: AsyncThrowingStream<Data, any Error>.Continuation

    /// Creates a peer with an open input stream. The peer ignores the
    /// frames that the connection writes.
    init() {
        let incoming = AsyncThrowingStream<Data, any Error>.makeStream()
        let writes = AsyncStream<Data>.makeStream()
        transport = ScriptedTransport(bytes: incoming.stream, written: writes.continuation)
        input = incoming.continuation
    }

    /// Sends one framed message to the connection.
    ///
    /// - Parameter message: The JSON value to frame and send.
    /// - Throws: Rethrows the encoding failure.
    func send(_ message: JSONValue) throws {
        input.yield(try NDJSONCodec.encode(message))
    }

    /// Ends the input stream of the connection. A second call has no effect.
    func finishInput() {
        input.finish()
    }

    /// Closes the connection in the way that `trigger` names.
    ///
    /// - Parameters:
    ///   - trigger: The way to close the connection.
    ///   - connection: The connection under test.
    func close(by trigger: CloseTrigger, _ connection: Connection) async {
        switch trigger {
        case .endOfInput:
            input.finish()
        case .transportFailure:
            input.finish(throwing: WireFailure())
        case .localClose:
            await connection.close()
        }
    }
}

/// Holds a connection for a handler that the connection itself calls, safe
/// to share between tasks. The test sets the connection after `init`.
private final class ConnectionBox: Sendable {
    /// The guarded connection.
    private let storage = Mutex<Connection?>(nil)

    /// The connection, or `nil` before the test sets it.
    var connection: Connection? {
        get { storage.withLock { $0 } }
        set { storage.withLock { $0 = newValue } }
    }
}

/// The prompt that the deferred-work test sends.
private let signalTestPrompt = PromptRequest(
    prompt: [.text(TextContent(text: "hello"))],
    sessionId: SessionId(rawValue: "session-1")
)

/// An agent whose prompt handler can defer work until after its response.
private struct SignalTestAgent: Agent {
    /// The connection that the factory gave this agent.
    let connection: AgentSideConnection

    /// The work that `prompt(_:)` defers until after its response, or `nil`
    /// for no work.
    var deferredWork: (@Sendable () async -> Void)?

    func initialize(_ params: InitializeRequest) async throws -> InitializeResponse {
        InitializeResponse(
            info: Implementation(name: "signal-test-agent", version: "0.0.0"),
            protocolVersion: .v2,
            capabilities: AgentCapabilities(session: SessionCapabilities())
        )
    }

    func newSession(_ params: NewSessionRequest) async throws -> NewSessionResponse {
        NewSessionResponse(sessionId: SessionId(rawValue: "session-1"))
    }

    func listSessions(_ params: ListSessionsRequest) async throws -> ListSessionsResponse {
        ListSessionsResponse(sessions: [])
    }

    func resumeSession(_ params: ResumeSessionRequest) async throws -> ResumeSessionResponse {
        ResumeSessionResponse()
    }

    func closeSession(_ params: CloseSessionRequest) async throws -> CloseSessionResponse {
        CloseSessionResponse()
    }

    /// Defers `deferredWork`, when it is set, and acknowledges the prompt.
    ///
    /// - Parameter params: The prompt request.
    /// - Returns: The acknowledgement.
    func prompt(_ params: PromptRequest) async throws -> PromptResponse {
        if let deferredWork {
            connection.afterRespondingToCurrentRequest(deferredWork)
        }
        return PromptResponse.stubAcknowledgement
    }

    func sessionCancel(_ params: CancelSessionNotification) async {}
}

/// Work that a handler does after its cancellation. It ends only when the
/// test calls ``release()``, so the signal must wait for it. It uses no
/// clock.
private final class WorkPastCancellation: Sendable {
    /// Ends when the test releases the work.
    private let gate = AsyncStream<Void>.makeStream()
    /// Is set at the end of the work.
    let record = AtomicFlag()

    /// Waits until the test releases the work, also when the current task is
    /// cancelled, and then records the end.
    func run() async {
        let stream = gate.stream
        // A detached task does not get the cancellation of the current task,
        // so this work continues after the connection closed.
        await Task.detached {
            var release = stream.makeAsyncIterator()
            _ = await release.next()
        }.value
        record.set()
    }

    /// Lets the work end.
    func release() {
        gate.continuation.finish()
    }
}

/// A request handler that runs until its cancellation, then does `work`.
///
/// - Parameters:
///   - started: Gets one value when the handler starts.
///   - work: The work after the cancellation.
/// - Returns: The handler.
private func slowHandler(
    started: AsyncStream<Void>.Continuation,
    work: WorkPastCancellation
) -> Connection.RequestHandler {
    { _, _ in
        started.yield(())
        await waitForTaskCancellation()
        await work.run()
        return .null
    }
}

// MARK: - Connection

/// `Connection.closed` gives one reason, after the connection closed and
/// after each inbound handler ended.
@Suite struct ConnectionClosedSignalTests {
    @Test(arguments: CloseTrigger.allCases)
    func everyWaiterGetsTheReasonOfTheFirstClose(trigger: CloseTrigger) async throws {
        let peer = ScriptedPeer()
        defer { peer.finishInput() }
        let connection = await Connection(transport: peer.transport, requestTimeLimit: .noLimit)
        let earlyWaiter = Task { try await connection.closed }

        await peer.close(by: trigger, connection)
        let early = try await earlyWaiter.value
        await connection.close()
        let late = try await connection.closed

        #expect(early.kind == trigger.expectedKind)
        #expect(late.kind == trigger.expectedKind)
    }

    @Test
    func cancelledWaiterThrowsCancellationErrorAndTheConnectionStaysOpen() async throws {
        let (clientEnd, agentEnd) = InMemoryTransport.pair()
        let agent = await Connection(
            transport: agentEnd,
            requestTimeLimit: .noLimit,
            requestHandler: { _, _ in .string("pong") }
        )
        defer { await agent.close() }
        let connection = await Connection(transport: clientEnd, requestTimeLimit: .noLimit)
        defer { await connection.close() }
        let cancelledWaiter = Task { try await connection.closed }
        let otherWaiter = Task { try await connection.closed }

        cancelledWaiter.cancel()
        let answer = try await connection.request(method: "ping")
        // The close comes only after the cancel. A wait that ignores the
        // cancel ends with the close reason, and the test fails.
        await connection.close()

        await #expect(throws: CancellationError.self) { try await cancelledWaiter.value }
        #expect(answer == .string("pong"))
        #expect(try await otherWaiter.value.kind == .closedLocally)
    }

    @Test
    func waiterCancelledBeforeItStartsThrowsCancellationError() async {
        let peer = ScriptedPeer()
        defer { peer.finishInput() }
        let connection = await Connection(transport: peer.transport, requestTimeLimit: .noLimit)
        let waiter = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await connection.closed
        }

        // The waiter starts cancelled, before or after this close. A wait
        // that ignores the cancel ends with the close reason, and the test
        // fails.
        await connection.close()

        await #expect(throws: CancellationError.self) { try await waiter.value }
    }

    @Test
    func transportFailureGivesTheErrorOfTheInputStream() async throws {
        let peer = ScriptedPeer()
        let connection = await Connection(transport: peer.transport, requestTimeLimit: .noLimit)
        defer { await connection.close() }

        await peer.close(by: .transportFailure, connection)
        let reason = try await connection.closed

        let error = try #require(reason.transportError)
        #expect(error is WireFailure)
    }

    @Test(arguments: CloseTrigger.allCases)
    func signalComesAfterARunningRequestHandlerEnded(trigger: CloseTrigger) async throws {
        let peer = ScriptedPeer()
        let started = AsyncStream<Void>.makeStream()
        let work = WorkPastCancellation()
        defer { peer.finishInput() }
        // The test releases the work also when it fails.
        defer { work.release() }
        let connection = await Connection(
            transport: peer.transport,
            requestTimeLimit: .noLimit,
            requestHandler: slowHandler(started: started.continuation, work: work),
            // The close ends the wait of the test for the start.
            onClose: { started.continuation.finish() }
        )
        defer { await connection.close() }
        try peer.send(.object(["jsonrpc": .string("2.0"), "id": .number(1), "method": .string("slow")]))
        var startedIterator = started.stream.makeAsyncIterator()
        try #require(await startedIterator.next() != nil)

        await peer.close(by: trigger, connection)
        work.release()
        let reason = try await connection.closed

        #expect(reason.kind == trigger.expectedKind)
        #expect(work.record.isSet)
    }

    @Test
    func requestAfterCloseStartsNoHandler() async throws {
        let peer = ScriptedPeer()
        let box = ConnectionBox()
        let record = AtomicFlag()
        let connection = await Connection(
            transport: peer.transport,
            requestTimeLimit: .noLimit,
            requestHandler: { _, _ in
                record.set()
                return .null
            },
            notificationHandler: { _, _ in await box.connection?.close() }
        )
        box.connection = connection

        try peer.send(.object(["jsonrpc": .string("2.0"), "method": .string("stop")]))
        try peer.send(.object(["jsonrpc": .string("2.0"), "id": .number(1), "method": .string("late")]))
        // The read loop dispatches the frames before it reads the end of the
        // input, so the notification closes the connection first. When the
        // notification does not close it, the end of the input closes it,
        // and the wait below ends. Then the reason check fails.
        peer.finishInput()
        let reason = try await connection.closed

        #expect(reason.kind == .closedLocally)
        #expect(!record.isSet)
    }
}

// MARK: - Role connections

/// `AgentSideConnection.closed` and `ClientSideConnection.closed` give the
/// reason of the underlying connection.
@Suite struct RoleConnectionClosedSignalTests {
    @Test
    func agentSideConnectionGivesEndOfInputWhenTheClientCloses() async throws {
        let (clientEnd, agentEnd) = InMemoryTransport.pair()
        let connection = await AgentSideConnection(
            stream: agentEnd,
            requestTimeLimit: .noLimit
        ) { SignalTestAgent(connection: $0) }
        defer { await connection.close() }

        clientEnd.close()

        #expect(try await connection.closed.kind == .endOfInput)
    }

    @Test
    func agentSideConnectionGivesClosedLocallyAfterClose() async throws {
        let (clientEnd, agentEnd) = InMemoryTransport.pair()
        defer { clientEnd.close() }
        let connection = await AgentSideConnection(
            stream: agentEnd,
            requestTimeLimit: .noLimit
        ) { SignalTestAgent(connection: $0) }

        await connection.close()

        #expect(try await connection.closed.kind == .closedLocally)
    }

    @Test
    func agentSideSignalComesAfterDeferredWorkOfARespondedRequestEnded() async throws {
        let (clientEnd, agentEnd) = InMemoryTransport.pair()
        let started = AsyncStream<Void>.makeStream()
        let work = WorkPastCancellation()
        // The test releases the work also when it fails.
        defer { work.release() }
        let agent = await AgentSideConnection(stream: agentEnd, requestTimeLimit: .noLimit) { connection in
            SignalTestAgent(connection: connection) {
                started.continuation.yield(())
                await work.run()
            }
        }
        defer { await agent.close() }
        // The close of the agent ends the wait of the test for the start.
        finishStream(started.continuation) { _ = try await agent.closed }
        let client = await ClientSideConnection(stream: clientEnd, requestTimeLimit: .noLimit) { _ in HandshakeClient() }
        defer { await client.close() }
        _ = try await client.prompt(signalTestPrompt)
        var startedIterator = started.stream.makeAsyncIterator()
        try #require(await startedIterator.next() != nil)

        await agent.close()
        work.release()
        let reason = try await agent.closed

        #expect(reason.kind == .closedLocally)
        #expect(work.record.isSet)
    }

    @Test
    func cancelledClientSideWaiterThrowsCancellationErrorAndTheConnectionStaysOpen() async throws {
        let (clientEnd, agentEnd) = InMemoryTransport.pair()
        let agent = await AgentSideConnection(stream: agentEnd, requestTimeLimit: .noLimit) {
            SignalTestAgent(connection: $0)
        }
        defer { await agent.close() }
        let client = await ClientSideConnection(stream: clientEnd, requestTimeLimit: .noLimit) { _ in HandshakeClient() }
        defer { await client.close() }
        let cancelledWaiter = Task { try await client.closed }
        let otherWaiter = Task { try await client.closed }

        cancelledWaiter.cancel()
        let response = try await client.prompt(signalTestPrompt)
        // The close comes only after the cancel. A wait that ignores the
        // cancel ends with the close reason, and the test fails.
        await client.close()

        await #expect(throws: CancellationError.self) { try await cancelledWaiter.value }
        #expect(response == PromptResponse.stubAcknowledgement)
        #expect(try await otherWaiter.value.kind == .closedLocally)
    }

    @Test
    func clientSideWaiterCancelledBeforeItStartsThrowsCancellationError() async {
        let (clientEnd, agentEnd) = InMemoryTransport.pair()
        defer { agentEnd.close() }
        let client = await ClientSideConnection(stream: clientEnd, requestTimeLimit: .noLimit) { _ in HandshakeClient() }
        let waiter = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await client.closed
        }

        // The waiter starts cancelled, before or after this close. A wait
        // that ignores the cancel ends with the close reason, and the test
        // fails.
        await client.close()

        await #expect(throws: CancellationError.self) { try await waiter.value }
    }

    @Test
    func clientSideConnectionGivesEndOfInputWhenTheAgentCloses() async throws {
        let (clientEnd, agentEnd) = InMemoryTransport.pair()
        let connection = await ClientSideConnection(
            stream: clientEnd,
            requestTimeLimit: .noLimit
        ) { _ in HandshakeClient() }
        defer { await connection.close() }

        agentEnd.close()

        #expect(try await connection.closed.kind == .endOfInput)
    }

    @Test
    func clientSideConnectionGivesClosedLocallyAfterClose() async throws {
        let (clientEnd, agentEnd) = InMemoryTransport.pair()
        defer { agentEnd.close() }
        let connection = await ClientSideConnection(
            stream: clientEnd,
            requestTimeLimit: .noLimit
        ) { _ in HandshakeClient() }

        await connection.close()

        #expect(try await connection.closed.kind == .closedLocally)
    }
}
