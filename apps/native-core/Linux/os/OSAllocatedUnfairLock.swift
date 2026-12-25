import Foundation

/// Apple's lock of the same name, over the one Linux has.
public final class OSAllocatedUnfairLock<State>: @unchecked Sendable {
    private var state: State
    private let lock = NSLock()

    public init(initialState: State) { state = initialState }
    public init(uncheckedState: State) { state = uncheckedState }

    public func withLock<Result>(_ body: (inout State) throws -> Result) rethrows -> Result {
        lock.lock()
        defer { lock.unlock() }
        return try body(&state)
    }

    public func withLockUnchecked<Result>(_ body: (inout State) throws -> Result) rethrows -> Result {
        try withLock(body)
    }
}

/// Apple's log, for the plain messages the shared code writes: nothing reads them on Linux.
public struct Logger: Sendable {
    public init(subsystem: String, category: String) {}
    public func notice(_ message: String) {}
    public func error(_ message: String) {}
}
