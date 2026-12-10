import Synchronization

/// Gives the close reason of one `Connection` to each task that waits for it.
///
/// The signal fires one time. Each waiter, also a waiter that starts after the
/// signal fired, gets the same reason. A cancel of a waiting task ends only
/// the wait of that task.
///
/// A plain class guarded by a lock rather than an actor: `wait()` must record
/// the waiter and `fire(_:)` must read the waiters in one step. Then no
/// waiter can come between the two steps and never get the reason.
final class ConnectionCloseSignal: Sendable {
    /// The life cycle of the signal.
    private enum State {
        /// The signal did not fire. The continuations of the tasks that wait,
        /// by the key of each wait, so that the cancel of one wait finds it.
        case waiting([UInt64: CheckedContinuation<ConnectionCloseReason, any Error>])

        /// The signal fired with this reason.
        case fired(ConnectionCloseReason)
    }

    /// The guarded state and the key of the next wait.
    private struct Guarded {
        /// The life cycle of the signal.
        var state = State.waiting([:])

        /// The key of the next wait.
        var nextWaiterKey: UInt64 = 0
    }

    /// The guarded state.
    private let guarded = Mutex(Guarded())

    /// Waits until the signal fires, and gives its reason. Gives the reason
    /// at once when the signal already fired.
    ///
    /// A cancel of the task ends the wait at once. A task that is cancelled
    /// when it calls this method gets `CancellationError`, also when the
    /// signal already fired. The cancel does not touch the other waiters.
    ///
    /// - Returns: The reason of the signal.
    /// - Throws: `CancellationError` when the task is cancelled before the
    ///   signal gives the reason.
    func wait() async throws -> ConnectionCloseReason {
        let key = guarded.withLock { guarded in
            defer { guarded.nextWaiterKey += 1 }
            return guarded.nextWaiterKey
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                // The cancel sets the flag of the task before its handler
                // takes the lock, so a cancel that comes first is seen here.
                let outcome = guarded.withLock { guarded -> Result<ConnectionCloseReason, any Error>? in
                    if Task.isCancelled { return .failure(CancellationError()) }
                    switch guarded.state {
                    case .waiting(var waiters):
                        waiters[key] = continuation
                        guarded.state = .waiting(waiters)
                        return nil
                    case .fired(let reason):
                        return .success(reason)
                    }
                }
                if let outcome { continuation.resume(with: outcome) }
            }
        } onCancel: {
            removeWaiter(forKey: key)?.resume(throwing: CancellationError())
        }
    }

    /// Takes the continuation of one wait out of the waiters.
    ///
    /// - Parameter key: The key of the wait.
    /// - Returns: The continuation, or `nil` when the wait is not in the
    ///   waiters: it did not start yet, or the signal fired.
    private func removeWaiter(forKey key: UInt64) -> CheckedContinuation<ConnectionCloseReason, any Error>? {
        guarded.withLock { guarded in
            guard case .waiting(var waiters) = guarded.state else { return nil }
            let waiter = waiters.removeValue(forKey: key)
            guarded.state = .waiting(waiters)
            return waiter
        }
    }

    /// Fires the signal: gives `reason` to each waiter. A call after the
    /// first call has no effect.
    ///
    /// - Parameter reason: The reason that each waiter gets.
    func fire(_ reason: ConnectionCloseReason) {
        let waiters = guarded.withLock { guarded -> [CheckedContinuation<ConnectionCloseReason, any Error>] in
            guard case .waiting(let waiters) = guarded.state else { return [] }
            guarded.state = .fired(reason)
            return Array(waiters.values)
        }
        for waiter in waiters {
            waiter.resume(returning: reason)
        }
    }
}
