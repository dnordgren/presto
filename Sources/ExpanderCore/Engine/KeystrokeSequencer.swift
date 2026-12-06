import Foundation

/// Monotonic count of real input accepted onto the injection queue.
/// The event tap bumps it before enqueueing. A slow expansion compares the count
/// after rendering so backspaces are not sent if the user kept typing.
public final class KeystrokeSequencer: @unchecked Sendable {
    private let lock = NSLock()
    private var value: UInt64 = 0

    public init() {}

    @discardableResult
    public func bump() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }

    public func current() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}
