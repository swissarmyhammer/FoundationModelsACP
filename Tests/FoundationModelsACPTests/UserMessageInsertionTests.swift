import Foundation
import Synchronization
import Testing

@testable import FoundationModelsACP

// MARK: - The inserting agent

/// How `InsertingAgent` calls `AgentSideConnection.insertUserMessage`.
private enum InsertionMode: Sendable {
    /// The helper makes a new message identifier.
    case newMessageId

    /// The agent gives this message identifier to the helper.
    case callerMessageId(MessageId)

    /// The helper also applies the echo to the history of the agent.
    case recordInHistory

    /// The helper makes a new message identifier. Then the handler defers
    /// work that yields to `deferredWorkRan`, and throws
    /// `insertionFailure`.
    case throwAfterInsertion(deferredWorkRan: AsyncStream<Void>.Continuation)

    /// The helper also applies the echo to the history of the agent. Then the
    /// handler defers work that yields to `deferredWorkRan`, and throws
    /// `insertionFailure`.
    case recordInHistoryThenThrow(deferredWorkRan: AsyncStream<Void>.Continuation)

    /// The continuation that the deferred work of a handler that throws
    /// yields to, or `nil` when the handler does not throw.
    var deferredWorkRanBeforeThrow: AsyncStream<Void>.Continuation? {
        switch self {
        case .throwAfterInsertion(let deferredWorkRan), .recordInHistoryThenThrow(let deferredWorkRan):
            deferredWorkRan
        case .newMessageId, .callerMessageId, .recordInHistory:
            nil
        }
    }
}

/// The retained history of `InsertingAgent`. The test reads it after the
/// prompt.
private final class AgentHistory: Sendable {
    /// The merge engine that holds the history.
    let engine = Mutex(SessionMergeEngine())

    /// The number of entries in the history.
    var entryCount: Int {
        engine.withLock { $0.entries.count }
    }

    /// The event that the ordering test records for one frame that the agent
    /// writes. It names the kind of the frame and the number of history
    /// entries when the agent wrote the frame.
    ///
    /// The hook of `LoggingTransport` calls this method before the frame is
    /// written. The history closure of `insertUserMessage` runs synchronously
    /// in the same task. Thus the count shows if the history got the message
    /// before or after each frame.
    ///
    /// - Parameters:
    ///   - kind: The kind of the frame, from `LoggingTransport`.
    ///   - entryCount: The number of entries in the history.
    /// - Returns: The event that the log records.
    static func frameEvent(kind: String, entryCount: Int) -> String {
        "\(kind) with \(entryCount) history entries"
    }
}

/// An agent that inserts each prompt as a user message with
/// `AgentSideConnection.insertUserMessage`, and returns the identifier that
/// the helper gives.
private struct InsertingAgent: Agent {
    /// The connection that the factory gave this agent.
    let connection: AgentSideConnection

    /// How the agent calls the helper.
    let mode: InsertionMode

    /// The retained history, for `InsertionMode.recordInHistory` and
    /// `InsertionMode.recordInHistoryThenThrow`.
    let history: AgentHistory

    func initialize(_ params: InitializeRequest) async throws -> InitializeResponse {
        InitializeResponse(
            info: Implementation(name: "inserting-agent", version: "0.0.0"),
            protocolVersion: .v2,
            capabilities: AgentCapabilities(session: SessionCapabilities())
        )
    }

    func newSession(_ params: NewSessionRequest) async throws -> NewSessionResponse {
        NewSessionResponse(sessionId: insertionSessionId)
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

    /// Inserts the prompt as a user message, and names that message in the
    /// response.
    ///
    /// In `InsertionMode.throwAfterInsertion` and
    /// `InsertionMode.recordInHistoryThenThrow`, the method defers work after
    /// the insertion, and then throws.
    ///
    /// - Parameter params: The prompt request.
    /// - Returns: The response that names the inserted user message.
    /// - Throws: `insertionFailure` in `InsertionMode.throwAfterInsertion` and
    ///   `InsertionMode.recordInHistoryThenThrow`.
    func prompt(_ params: PromptRequest) async throws -> PromptResponse {
        let messageId = insert(params)
        if let deferredWorkRan = mode.deferredWorkRanBeforeThrow {
            // A discard of the work ends the stream. Then the test does not
            // wait for work that never runs.
            connection.afterRespondingToCurrentRequest(
                { deferredWorkRan.yield() },
                onDiscard: { deferredWorkRan.finish() }
            )
            throw insertionFailure
        }
        return PromptResponse(messageId: messageId)
    }

    func sessionCancel(_ params: CancelSessionNotification) async {}

    /// Calls the helper in the mode of this agent.
    ///
    /// - Parameter request: The prompt request.
    /// - Returns: The identifier of the inserted user message.
    private func insert(_ request: PromptRequest) -> MessageId {
        switch mode {
        case .newMessageId, .throwAfterInsertion:
            connection.insertUserMessage(request)
        case .callerMessageId(let messageId):
            connection.insertUserMessage(request, messageId: messageId)
        case .recordInHistory, .recordInHistoryThenThrow:
            connection.insertUserMessage(request) { update in
                history.engine.withLock { _ = $0.apply(update) }
            }
        }
    }
}

/// A client that only opens the connection. The tests read updates through
/// `ClientSideConnection.subscribe(to:)`.
private struct ObservingClient: Client {
    func sessionUpdate(_ notification: UpdateSessionNotification) async {}

    func requestPermission(_ params: RequestPermissionRequest) async throws -> RequestPermissionResponse {
        throw RequestError.methodNotFound("requestPermission")
    }

    func createElicitation(_ params: CreateElicitationRequest) async throws -> CreateElicitationResponse {
        throw RequestError.methodNotFound("createElicitation")
    }

    func elicitationComplete(_ notification: CompleteElicitationNotification) async {}
}

// MARK: - Fixtures

/// The one session that `InsertingAgent` makes.
private let insertionSessionId = SessionId(rawValue: "insertion-session")

/// The working directory of the test session. Its value has no effect.
private let insertionWorkingDirectory = AbsolutePath(rawValue: "/work")

/// The content of each test prompt.
private let promptContent: [ContentBlock] = [.text(TextContent(text: "hello")), .text(TextContent(text: "world"))]

/// The prompt that each test sends.
private let insertionPrompt = PromptRequest(prompt: promptContent, sessionId: insertionSessionId)

/// The number of new agent and client pairs that the ordering test uses. One
/// pass can show the correct order by chance, so the test uses many passes.
private let orderingRepetitions = 50

/// The error that `InsertingAgent` throws after the insertion, in
/// `InsertionMode.throwAfterInsertion` and
/// `InsertionMode.recordInHistoryThenThrow`.
private let insertionFailure = RequestError.internalError(detail: "the prompt failed after the insertion")

/// The kind that `LoggingTransport` records for a response frame.
private let responseFrameKind = "response"

/// The kind that `LoggingTransport` records for a `session/update` frame.
private let updateFrameKind = "update"

/// The number of history entries before the history gets the inserted user
/// message.
private let historyEntriesWithoutTheMessage = 0

/// The number of history entries after the history gets the inserted user
/// message.
private let historyEntriesWithTheMessage = 1

/// The agent and client connections of one test.
private struct ConnectionPair {
    /// The agent side.
    let agent: AgentSideConnection

    /// The client side.
    let client: ClientSideConnection

    /// Closes both sides.
    func close() async {
        await agent.close()
        await client.close()
    }
}

// MARK: - Tests

/// `AgentSideConnection.insertUserMessage` inserts the prompt as a user
/// message, echoes it as a `user_message` update after the response, and
/// returns the identifier that the response names.
@Suite struct UserMessageInsertionTests {
    /// Connects an `InsertingAgent` to a client over `InMemoryTransport`, and
    /// opens the session.
    ///
    /// - Parameters:
    ///   - mode: How the agent calls the helper.
    ///   - history: The retained history of the agent.
    ///   - wrap: Wraps the agent end of the transport.
    /// - Returns: The two connections.
    /// - Throws: Any error from `session/new`.
    private func connect(
        mode: InsertionMode,
        history: AgentHistory = AgentHistory(),
        wrap: (any ACPTransport) -> any ACPTransport = { $0 }
    ) async throws -> ConnectionPair {
        let (clientEnd, agentEnd) = InMemoryTransport.pair()
        let agent = await AgentSideConnection(stream: wrap(agentEnd), requestTimeLimit: .noLimit) { connection in
            InsertingAgent(connection: connection, mode: mode, history: history)
        }
        let client = await ClientSideConnection(stream: clientEnd, requestTimeLimit: .noLimit) { _ in ObservingClient() }
        let pair = ConnectionPair(agent: agent, client: client)
        do {
            _ = try await client.newSession(NewSessionRequest(cwd: insertionWorkingDirectory))
            return pair
        } catch {
            await pair.close()
            throw error
        }
    }

    @Test
    func theEchoCarriesThePromptAndTheMessageIdThatTheResponseNames() async throws {
        let pair = try await connect(mode: .newMessageId)
        defer { await pair.close() }
        var updates = pair.client.subscribe(to: insertionSessionId).updates.makeAsyncIterator()

        let response = try await pair.client.prompt(insertionPrompt)

        #expect(!response.messageId.rawValue.isEmpty)
        let echo = UserMessage(messageId: response.messageId, content: .value(promptContent))
        #expect(await updates.nextUpdate() == .userMessage(echo))
    }

    @Test
    func eachPromptGetsANewMessageId() async throws {
        let pair = try await connect(mode: .newMessageId)
        defer { await pair.close() }

        let first = try await pair.client.prompt(insertionPrompt)
        let second = try await pair.client.prompt(insertionPrompt)

        #expect(first.messageId != second.messageId)
    }

    @Test
    func aMessageIdFromTheCallerIsTheIdOfTheResponseAndTheEcho() async throws {
        let callerId = MessageId(rawValue: "caller-msg-1")
        let pair = try await connect(mode: .callerMessageId(callerId))
        defer { await pair.close() }
        var updates = pair.client.subscribe(to: insertionSessionId).updates.makeAsyncIterator()

        let response = try await pair.client.prompt(insertionPrompt)

        #expect(response.messageId == callerId)
        #expect(await updates.nextUpdate() == .userMessage(UserMessage(messageId: callerId, content: .value(promptContent))))
    }

    @Test
    func theEchoEntersTheHistoryWithTheMessageIdThatTheResponseNames() async throws {
        let history = AgentHistory()
        let pair = try await connect(mode: .recordInHistory, history: history)
        defer { await pair.close() }
        var updates = pair.client.subscribe(to: insertionSessionId).updates.makeAsyncIterator()

        let response = try await pair.client.prompt(insertionPrompt)
        // The history gets the message before the echo is written.
        _ = try #require(await updates.nextUpdate())

        let recorded = history.engine.withLock { $0.entries }
        let message = SessionEntry.Message(messageId: response.messageId, content: promptContent)
        #expect(recorded == [SessionEntry(id: .userMessage(response.messageId), kind: .userMessage(message))])
    }

    @Test
    func theResponseIsWrittenBeforeTheEcho() async throws {
        for _ in 0..<orderingRepetitions {
            let log = EventLog()
            let pair = try await connect(mode: .newMessageId) { LoggingTransport(underlying: $0, log: log) }
            defer { await pair.close() }
            await log.reset()
            var updates = pair.client.subscribe(to: insertionSessionId).updates.makeAsyncIterator()

            _ = try await pair.client.prompt(insertionPrompt)
            // When the client has the echo, the agent wrote both frames.
            _ = try #require(await updates.nextUpdate())

            #expect(await log.events == [responseFrameKind, updateFrameKind])
        }
    }

    @Test
    func aHandlerThatThrowsAfterTheInsertionGivesAnErrorAndNoEcho() async throws {
        let log = EventLog()
        let (deferredWorkRan, deferredWorkContinuation) = AsyncStream<Void>.makeStream()
        let pair = try await connect(mode: .throwAfterInsertion(deferredWorkRan: deferredWorkContinuation)) {
            LoggingTransport(underlying: $0, log: log)
        }
        defer { await pair.close() }
        await log.reset()

        await #expect(throws: insertionFailure) {
            try await pair.client.prompt(insertionPrompt)
        }
        // The deferred work of the handler runs after the echo would run.
        var ran = deferredWorkRan.makeAsyncIterator()
        _ = try #require(await ran.next())

        let frameKinds = await log.events
        #expect(frameKinds == [responseFrameKind])
    }

    @Test
    func aHandlerThatThrowsAfterTheInsertionLeavesTheHistoryEmpty() async throws {
        let history = AgentHistory()
        let (deferredWorkRan, deferredWorkContinuation) = AsyncStream<Void>.makeStream()
        let pair = try await connect(
            mode: .recordInHistoryThenThrow(deferredWorkRan: deferredWorkContinuation),
            history: history
        )
        defer { await pair.close() }

        await #expect(throws: insertionFailure) {
            try await pair.client.prompt(insertionPrompt)
        }
        // The deferred work of the handler runs after the history would get
        // the message.
        var ran = deferredWorkRan.makeAsyncIterator()
        _ = try #require(await ran.next())

        #expect(history.entryCount == historyEntriesWithoutTheMessage)
    }

    @Test
    func theHistoryGetsTheMessageAfterTheResponseAndBeforeTheEcho() async throws {
        let history = AgentHistory()
        let log = EventLog()
        let pair = try await connect(mode: .recordInHistory, history: history) {
            LoggingTransport(underlying: $0, log: log) { kind in
                AgentHistory.frameEvent(kind: kind, entryCount: history.entryCount)
            }
        }
        defer { await pair.close() }
        await log.reset()
        var updates = pair.client.subscribe(to: insertionSessionId).updates.makeAsyncIterator()

        _ = try await pair.client.prompt(insertionPrompt)
        // When the client has the echo, the agent wrote both frames.
        _ = try #require(await updates.nextUpdate())

        #expect(
            await log.events == [
                AgentHistory.frameEvent(kind: responseFrameKind, entryCount: historyEntriesWithoutTheMessage),
                AgentHistory.frameEvent(kind: updateFrameKind, entryCount: historyEntriesWithTheMessage),
            ])
    }

    @Test
    func theClientCorrelatorLinksThePendingPromptToTheEchoedMessage() async throws {
        let pair = try await connect(mode: .newMessageId)
        defer { await pair.close() }
        var updates = pair.client.subscribe(to: insertionSessionId).updates.makeAsyncIterator()
        var correlator = PendingPromptCorrelator<Int>()
        let localID = 1
        correlator.addPendingPrompt(localID)

        let response = try await pair.client.prompt(insertionPrompt)
        let echo = try #require(await updates.nextUpdate())

        #expect(correlator.resolve(localID, with: response) == nil)
        #expect(correlator.observe(echo) == PendingPromptCorrelator<Int>.Link(localID: localID, messageId: response.messageId))
        await pair.close()
    }
}
