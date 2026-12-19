import Foundation

/// Runs `work` off the main actor and cancels it with the task awaiting it.
/// A bare `Task.detached(...).value` keeps reading files after the page that
/// asked has gone (Memory, collections, the graph).
func cancellableDetached<T: Sendable>(
    priority: TaskPriority = .userInitiated,
    _ work: @escaping @Sendable () async -> T
) async -> T {
    let task = Task.detached(priority: priority, operation: work)
    return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
}
