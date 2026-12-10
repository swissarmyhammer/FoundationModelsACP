import Foundation
import Testing

@testable import FoundationModelsACP

// MARK: - Fixtures

/// The kind that `LoggingTransport` records for a response frame.
private let responseFrame = "response"

/// The kind that `LoggingTransport` records for a frame that is not a
/// response and not a `session/update`, such as `session/cancel`.
private let notificationFrame = "other"

/// The session whose work the client cancels.
private let cancelledSession = StubAgent.sessionId

/// A session that the client does not cancel.
private let otherSession = SessionId(rawValue: "other-session")

/// The two ends of one test connection, and the probes of the client.
private struct PermissionHarness {
    /// The agent side, which sends `session/request_permission`.
    let agent: AgentSideConnection

    /// The client side, whose outgoing frames go to `log`, and the probes of
    /// its permission handler.
    let connection: GatedPermissionConnection

    /// Gets the kind of each frame that the client writes.
    let log: EventLog

    /// Connects a `StubAgent` to a `GatedPermissionClient` over
    /// `InMemoryTransport`.
    ///
    /// - Returns: The harness.
    static func connect() async -> PermissionHarness {
        let log = EventLog()
        let connection = await GatedPermissionConnection.connect(outcome: .selectedStubOption) { clientEnd in
            LoggingTransport(underlying: clientEnd, log: log)
        }
        let agent = await connection.connectStubAgent()
        return PermissionHarness(agent: agent, connection: connection, log: log)
    }

    /// Sends one permission request from the agent, and waits until the
    /// handler of the client started.
    ///
    /// - Parameter sessionId: The session of the request.
    /// - Returns: The task that gives the answer of the client.
    func sendPermissionRequest(for sessionId: SessionId) async throws -> Task<RequestPermissionResponse, any Error> {
        let agent = agent
        let connection = connection
        let answer = Task {
            do {
                return try await agent.requestPermission(.stub(for: sessionId))
            } catch {
                // The handler step does not come after a failed request, so
                // the wait below must not wait for it.
                connection.endWaits()
                throw error
            }
        }
        #expect(try #require(await connection.waitUntilEntered()) == sessionId)
        return answer
    }

    /// Waits for the answer of the client to one permission request.
    ///
    /// When the test is cancelled (for example, at its time limit), the wait
    /// cancels the request. Thus a missing answer fails the test, and the
    /// test does not wait forever.
    ///
    /// - Parameter request: The task that `sendPermissionRequest(for:)` gave.
    /// - Returns: The answer of the client.
    /// - Throws: Any error of the request.
    func answer(to request: Task<RequestPermissionResponse, any Error>) async throws -> RequestPermissionResponse {
        try await withTaskCancellationHandler {
            try await request.value
        } onCancel: {
            request.cancel()
        }
    }

    /// Cancels the work of one session from the client.
    ///
    /// - Parameter sessionId: The session to cancel.
    func cancel(_ sessionId: SessionId) async throws {
        try await connection.client.sessionCancel(CancelSessionNotification(sessionId: sessionId))
    }

    /// Opens the gate, and closes the two sides. Each test calls it in a
    /// `defer`, so that it runs also when the test body throws.
    func close() async {
        await connection.close()
        await agent.close()
    }
}

// MARK: - Tests

/// `ClientSideConnection.sessionCancel(_:)` answers each pending
/// `session/request_permission` of the session with the `cancelled` outcome.
/// It does not wait for the `Client` handler, and the connection ignores the
/// late result of the handler.
@Suite struct PermissionCancellationTests {
    @Test
    func sessionCancelAnswersAPendingPermissionRequestWithCancelled() async throws {
        let harness = await PermissionHarness.connect()
        defer { await harness.close() }
        let answer = try await harness.sendPermissionRequest(for: cancelledSession)

        try await harness.cancel(cancelledSession)

        #expect(try await harness.answer(to: answer).outcome == .cancelled(CancelledPermissionOutcome()))
    }

    @Test
    func theCancelNotificationIsWrittenBeforeTheCancelledAnswer() async throws {
        let harness = await PermissionHarness.connect()
        defer { await harness.close() }
        let answer = try await harness.sendPermissionRequest(for: cancelledSession)

        try await harness.cancel(cancelledSession)
        _ = try await harness.answer(to: answer)

        #expect(await harness.log.events == [notificationFrame, responseFrame])
    }

    @Test
    func theLateResultOfTheHandlerIsIgnored() async throws {
        let harness = await PermissionHarness.connect()
        defer { await harness.close() }
        let answer = try await harness.sendPermissionRequest(for: cancelledSession)
        try await harness.cancel(cancelledSession)
        _ = try await harness.answer(to: answer)

        harness.connection.gate.open()
        try #require(await harness.connection.waitUntilExited())
        await harness.connection.close()
        _ = try await harness.connection.client.closed

        #expect(await harness.log.events == [notificationFrame, responseFrame])
        await harness.agent.close()
    }

    @Test
    func aPermissionRequestOfAnotherSessionStaysWithTheHandler() async throws {
        let harness = await PermissionHarness.connect()
        defer { await harness.close() }
        let cancelledAnswer = try await harness.sendPermissionRequest(for: cancelledSession)
        let otherAnswer = try await harness.sendPermissionRequest(for: otherSession)

        try await harness.cancel(cancelledSession)
        _ = try await harness.answer(to: cancelledAnswer)
        harness.connection.gate.open()

        #expect(try await harness.answer(to: otherAnswer).outcome == .selectedStubOption)
    }

    @Test
    func aPermissionRequestAfterTheCancelReachesTheHandler() async throws {
        let harness = await PermissionHarness.connect()
        defer { await harness.close() }
        try await harness.cancel(cancelledSession)
        harness.connection.gate.open()

        let answer = try await harness.sendPermissionRequest(for: cancelledSession)

        #expect(try await harness.answer(to: answer).outcome == .selectedStubOption)
    }
}
