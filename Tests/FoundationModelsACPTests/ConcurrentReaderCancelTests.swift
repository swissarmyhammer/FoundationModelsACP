import Foundation
import Synchronization
import Testing

@testable import FoundationModelsACP

/// The cancel of both readers of one transport at the same time does not
/// deadlock.
///
/// `Task.cancel()` holds the lock of the task while it runs the
/// `onTermination` of the stream that the task reads. When that handler
/// resumes the other reader on the same thread, it takes the lock of the
/// other task. Two cancels at the same time then wait for each other for ever.
///
/// The first tests hold the work that a handler defers, and show that the
/// handler itself finishes no other stream. The deadlock itself needs both
/// cancels inside their handlers at the same time, which a test cannot force,
/// so the tests of attempts make many of them. A correct transport passes each
/// attempt. A wrong one stops the test run. No test uses a clock or a sleep.
@Suite struct ConcurrentReaderCancelTests {
    /// The number of pairs that each test of attempts cancels.
    private static let attempts = 5_000

    /// One message, as bytes.
    private static let message = Data("{}\n".utf8)

    @Test func theCancelOfAnInMemoryReaderDoesNotFinishTheOtherStreamItself() async throws {
        let deferred = DeferredWork()
        let (first, second) = InMemoryTransport.pair { deferred.add($0) }
        defer { second.close() }
        let task = await directReader(of: first.bytes)

        task.cancel()
        await task.value

        // The other stream is still open: the handler resumed no reader of it.
        try await first.write(Self.message)
        deferred.run()
        await #expect(throws: InMemoryTransport.ClosedError.self) { try await first.write(Self.message) }
    }

    @Test func theCancelOfTheHTTPInputReaderDoesNotFinishTheOutputItself() async throws {
        let deferred = DeferredWork()
        let transport = makeHTTPTransport { deferred.add($0) }
        defer { transport.close() }
        let task = await directReader(of: transport.bytes)

        task.cancel()
        await task.value

        try await transport.write(Self.message)
        deferred.run()
        await #expect(throws: HTTPConnectionTransport.ClosedError.self) { try await transport.write(Self.message) }
    }

    @Test func theCancelOfTheHTTPOutputReaderDoesNotFinishTheInputItself() async {
        let deferred = DeferredWork()
        let transport = makeHTTPTransport { deferred.add($0) }
        defer { transport.close() }
        let task = await outgoingReader(of: transport)

        task.cancel()
        await task.value

        #expect(transport.deliver(Self.message))
        deferred.run()
        #expect(!transport.deliver(Self.message))
    }

    @Test func bothConnectionsCloseAtTheSameTimeWithAPendingRequest() async throws {
        for _ in 0..<Self.attempts {
            let (clientEnd, agentEnd) = InMemoryTransport.pair()
            let received = AsyncStream<Void>.makeStream()
            let agent = await Connection(
                transport: agentEnd,
                requestTimeLimit: .noLimit,
                requestHandler: { _, _ in
                    received.continuation.finish()
                    // Never answers: the request stays pending until the close.
                    for await _ in AsyncStream<Never>.makeStream().stream {}
                    throw CancellationError()
                })
            let client = await Connection(transport: clientEnd, requestTimeLimit: .noLimit)
            let call = Task { try await client.request(method: "test/wait") }
            for await _ in received.stream {}

            async let clientClose: Void = client.close()
            async let agentClose: Void = agent.close()
            _ = await (clientClose, agentClose)

            await #expect(throws: ConnectionError.closed) { try await call.value }
            _ = try await client.closed
            _ = try await agent.closed
        }
    }

    @Test func aCloseFromInsideAHandlerEndsBothConnections() async throws {
        let (clientEnd, agentEnd) = InMemoryTransport.pair()
        let holder = AsyncStream<Connection>.makeStream()
        let agent = await Connection(
            transport: agentEnd,
            requestTimeLimit: .noLimit,
            requestHandler: { _, _ in
                for await connection in holder.stream {
                    await connection.close()
                    break
                }
                return .null
            })
        holder.continuation.yield(agent)
        let client = await Connection(transport: clientEnd, requestTimeLimit: .noLimit)

        await #expect(throws: ConnectionError.closed) { try await client.request(method: "test/close") }

        _ = try await agent.closed
        _ = try await client.closed
    }

    @Test func bothEndsOfAnInMemoryPairCancelTheirReaders() async {
        for _ in 0..<Self.attempts {
            let (first, second) = InMemoryTransport.pair()
            await cancelTogether(await reader(of: first.bytes), await reader(of: second.bytes))
        }
    }

    @Test func bothReadersOfAnHTTPConnectionAreCancelled() async {
        for _ in 0..<Self.attempts {
            let transport = makeHTTPTransport(afterCancel: runInNewTask)
            await cancelTogether(await reader(of: transport.bytes), await outgoingReader(of: transport))
        }
    }

    /// Makes one connection of the HTTP server.
    ///
    /// - Parameter afterCancel: The scheduler of the transport.
    /// - Returns: The transport.
    private func makeHTTPTransport(afterCancel: @escaping AfterCancelScheduler) -> HTTPConnectionTransport {
        HTTPConnectionTransport(
            info: ACPConnectionInfo(id: ACPConnectionId(rawValue: "connection"), bearerToken: nil),
            afterCancel: afterCancel, onClose: {})
    }

    /// Starts a task that reads `bytes` as a connection does, through the
    /// frame decoder.
    ///
    /// - Parameter bytes: The stream to read.
    /// - Returns: The task, after it started.
    private func reader(of bytes: AsyncThrowingStream<Data, any Error>) async -> Task<Void, Never> {
        let started = AsyncStream<Void>.makeStream()
        let task = Task {
            started.continuation.finish()
            do {
                for try await _ in NDJSONCodec.frames(from: bytes, logger: .disabled) {}
            } catch {
                Issue.record(error, "The read of the transport failed.")
            }
        }
        for await _ in started.stream {}
        return task
    }

    /// Starts a task that reads `bytes` itself, with no frame decoder.
    ///
    /// The `onTermination` of `bytes` thus ran when the task ended. The frame
    /// decoder reads in a task of its own, which can end later.
    ///
    /// - Parameter bytes: The stream to read.
    /// - Returns: The task, after it started.
    private func directReader(of bytes: AsyncThrowingStream<Data, any Error>) async -> Task<Void, Never> {
        let started = AsyncStream<Void>.makeStream()
        let task = Task {
            started.continuation.finish()
            do {
                for try await _ in bytes {}
            } catch {
                Issue.record(error, "The read of the transport failed.")
            }
        }
        for await _ in started.stream {}
        return task
    }

    /// Starts a task that reads the agent-to-client stream of `transport`.
    ///
    /// - Parameter transport: The transport to read.
    /// - Returns: The task, after it started.
    private func outgoingReader(of transport: HTTPConnectionTransport) async -> Task<Void, Never> {
        let started = AsyncStream<Void>.makeStream()
        let task = Task {
            started.continuation.finish()
            for await _ in transport.outgoing {}
        }
        for await _ in started.stream {}
        return task
    }

    /// Cancels both tasks at the same time, and waits for their end.
    ///
    /// - Parameters:
    ///   - first: One reader.
    ///   - second: The other reader.
    private func cancelTogether(_ first: Task<Void, Never>, _ second: Task<Void, Never>) async {
        async let firstCancel: Void = first.cancel()
        async let secondCancel: Void = second.cancel()
        _ = await (firstCancel, secondCancel)
        await first.value
        await second.value
    }
}

/// Holds the work that a transport defers, until the test runs it.
private final class DeferredWork: Sendable {
    /// The work that did not run.
    private let waiting = Mutex<[@Sendable () -> Void]>([])

    /// Keeps `work` for a later `run()`.
    func add(_ work: @escaping @Sendable () -> Void) {
        waiting.withLock { $0.append(work) }
    }

    /// Runs the work that waits.
    func run() {
        let work = waiting.withLock { waiting in
            defer { waiting = [] }
            return waiting
        }
        for item in work { item() }
    }
}
