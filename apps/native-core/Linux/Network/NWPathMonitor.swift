/// A connection that never drops: the one path, then silence.
public struct NWPathMonitor: AsyncSequence {
    public struct Path: Sendable {
        public enum Status: Sendable { case satisfied, unsatisfied }
        public let status: Status
    }

    public init() {}

    public func makeAsyncIterator() -> AsyncStream<Path>.Iterator {
        AsyncStream { $0.yield(Path(status: .satisfied)) }.makeAsyncIterator()
    }
}
