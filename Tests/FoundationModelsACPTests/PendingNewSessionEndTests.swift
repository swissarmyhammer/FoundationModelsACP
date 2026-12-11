import Foundation
import Testing

import FoundationModelsACP

/// A `ClientSideConnection.newSession` call whose agent never answers ends
/// when the input of the transport ends.
///
/// `OutgoingRequestEventTests` proves the other two ends of a pending
/// `newSession`: the cancel of the caller (`cancelledCallStartsThenFinishes`)
/// and `close()` (`callInFlightAtCloseFinishesAndTheStreamEnds`).
///
/// The connection writes a request only after it registered the request, so
/// the request frame on the wire shows that the call waits for its response.
/// The close of the client ends the wait for that frame, so a broken close
/// fails the test at once. No test uses a clock, a sleep, a poll, a retry or
/// a time limit.
@Suite struct PendingNewSessionEndTests {
    /// How the peer ends the input of the transport.
    enum InputEnd: CaseIterable, Sendable {
        /// The input stream finishes: the agent closed its side.
        case finished

        /// The input stream fails with an error.
        case failed

        /// Ends `input` in this way.
        ///
        /// - Parameter input: The input stream of the transport.
        func end(_ input: AsyncThrowingStream<Data, any Error>.Continuation) {
            switch self {
            case .finished:
                input.finish()
            case .failed:
                input.finish(throwing: InputFailure())
            }
        }
    }

    /// The error that a failed input stream throws.
    struct InputFailure: Error {}

    /// The working directory of the new session.
    private static let workingDirectory = AbsolutePath(rawValue: "/work")

    @Test(arguments: InputEnd.allCases)
    func newSessionEndsWithClosedWhenTheInputEnds(_ inputEnd: InputEnd) async throws {
        let input = AsyncThrowingStream<Data, any Error>.makeStream()
        let writes = AsyncStream<Data>.makeStream()
        let client = await ClientSideConnection(
            stream: ScriptedTransport(bytes: input.stream, written: writes.continuation),
            requestTimeLimit: .noLimit
        ) { _ in HandshakeClient() }
        defer { input.continuation.finish() }
        defer { await client.close() }
        finishStream(writes.continuation) { _ = try await client.closed }
        let caller = Task { _ = try await client.newSession(NewSessionRequest(cwd: Self.workingDirectory)) }
        var written = writes.stream.makeAsyncIterator()
        try #require(await written.next() != nil)

        inputEnd.end(input.continuation)

        await #expect(throws: ConnectionError.closed) { try await caller.value }
    }
}
