import Foundation
import Testing

@testable import FoundationModelsACP

/// A long-lived child that stays alive until reaped: `cat` blocks reading its
/// piped stdin.
private let longLivedChild = URL(fileURLWithPath: "/bin/cat")

@Test func closingTransportReapsSpawnedChild() async throws {
    let transport = try SubprocessTransport(executableURL: longLivedChild)
    #expect(transport.isRunning)

    transport.close()

    // close() signals termination; the exit itself lands asynchronously via
    // terminationHandler rather than a blocking wait (see SubprocessTransport's
    // class doc), so wait for that exit.
    _ = try await transport.waitForExit()
    #expect(!transport.isRunning)
    #expect(transport.terminationStatus != nil)
}

@Test func cancellingAWaitForExitEndsItWithCancellationError() async throws {
    let transport = try SubprocessTransport(executableURL: longLivedChild)
    let waiter = Task { try await transport.waitForExit() }

    waiter.cancel()
    // The child exits only after the cancel. A wait that ignores the cancel
    // ends with the exit status, and the test fails.
    transport.close()

    await #expect(throws: CancellationError.self) { try await waiter.value }
}

@Test func closingConnectionReapsChildAgent() async throws {
    let transport = try SubprocessTransport(executableURL: TransportTestSupport.helperAgentURL)
    let client = await ClientSideConnection(stream: transport, requestTimeLimit: .noLimit) { _ in HandshakeClient() }
    #expect(transport.isRunning)

    await client.close()

    // Closing the connection cancels its read loop, tearing down the byte
    // stream, which reaps the child — no zombie survives the connection.
    _ = try await transport.waitForExit()
    #expect(!transport.isRunning)
}
