import Foundation
import FoundationModelsACP

/// One running agent process with a connection and a recorder.
final class AgentProcess: Sendable {
    /// How often `wait` looks at the recorder. It limits nothing.
    private static let pollMilliseconds = 20
    private static let pollInterval = Duration.milliseconds(pollMilliseconds)

    let client: ClientSideConnection
    let recorder: WireRecorder
    private let transport: SubprocessTransport
    private let consumer: Task<Void, Never>
    private let configuration: ConformanceConfiguration

    /// Starts the agent.
    /// - Throws: An error when the process cannot start.
    init(_ configuration: ConformanceConfiguration) async throws {
        self.configuration = configuration
        transport = try SubprocessTransport(
            executableURL: configuration.executable, arguments: configuration.arguments,
            environment: configuration.environment)
        let recorder = WireRecorder()
        self.recorder = recorder
        client = await ClientSideConnection(
            stream: transport,
            requestTimeLimit: .noLimit
        ) { _ in ConformanceClient(recorder: recorder) }
        let events = client.subscribeToAllSessions().events
        consumer = Task {
            for await event in events {
                switch event.event {
                case .update(let update):
                    await recorder.add(sequence: event.sequence, .update(event.sessionId, update))
                case .requestFinished(let id, let method, let outcome):
                    await recorder.add(
                        sequence: event.sequence, .response(id: id, method: method, succeeded: outcome == .succeeded))
                }
            }
            await recorder.close()
        }
    }

    /// Stops the agent.
    func close() async {
        await client.close()
        transport.close()
        consumer.cancel()
    }

    /// Waits until `condition` holds for the entries, or until the agent closes
    /// the connection. The timeout and the quiet time of the configuration
    /// also end the wait, when the person gave them.
    ///
    /// - Parameter needsCondition: When true, the quiet time does not end the wait.
    /// - Returns: Whether the condition held.
    @discardableResult
    func wait(needsCondition: Bool = false, until condition: ([RecordedRun.Entry]) -> Bool) async -> Bool {
        let clock = ContinuousClock()
        let start = clock.now
        var lastCount = await recorder.count
        var lastChange = start
        while !Task.isCancelled {
            // Read before the entries: after a close, the entries are complete.
            let isClosed = await recorder.isClosed
            if condition(await recorder.entries) { return true }
            if isClosed { return false }
            if let timeout = configuration.timeout, clock.now - start >= timeout { return false }
            let count = await recorder.count
            if count != lastCount {
                lastCount = count
                lastChange = clock.now
            } else if !needsCondition, let quiet = configuration.quiet, clock.now - lastChange >= quiet {
                return false
            }
            try? await Task.sleep(for: Self.pollInterval)
        }
        return false
    }

    /// Waits until the wire has been quiet for the quiet time. Without a quiet
    /// time, it does not wait.
    func settle() async {
        guard configuration.quiet != nil else { return }
        await wait { _ in false }
    }
}
