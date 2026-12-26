/// Apple's log of the same name. Linux keeps none.
public struct Logger: Sendable {
    public init(subsystem: String, category: String) {}
    public func notice(_ message: String) {}
    public func error(_ message: String) {}
}
