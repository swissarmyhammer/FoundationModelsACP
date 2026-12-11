/// Runs the work that a cancel of a stream reader must not do on its own
/// thread.
///
/// `Task.cancel()` holds the lock of the task while it runs the
/// `onTermination` of the stream that the task reads. When that handler
/// finishes another stream, it resumes the reader of that stream, and the
/// resume takes the lock of that other task. Two cancels at the same time, one
/// of each reader, then wait for each other for ever. Thus the handler gives
/// the finish to a scheduler, which runs it after the handler returned.
typealias AfterCancelScheduler = @Sendable (_ work: @escaping @Sendable () -> Void) -> Void

/// The scheduler of production code: it runs the work in a new task.
let runInNewTask: AfterCancelScheduler = { work in
    Task.detached { work() }
}
