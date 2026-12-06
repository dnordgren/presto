#if canImport(AppKit)
import Foundation

/// Set for the duration of a synthetic injection burst so the tap callback can
/// drop re-entrant deliveries of events this process just posted.
final class InjectionGate: @unchecked Sendable {
    private let lock = NSLock()
    private var injecting = false

    var isInjecting: Bool {
        lock.lock()
        defer { lock.unlock() }
        return injecting
    }

    func begin() {
        lock.lock()
        injecting = true
        lock.unlock()
    }

    func end() {
        lock.lock()
        injecting = false
        lock.unlock()
    }
}
#endif
