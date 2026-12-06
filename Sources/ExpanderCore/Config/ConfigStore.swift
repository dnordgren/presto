import Foundation

public struct ReloadOutcome: Equatable, Sendable {
    public var applied: Bool
    public var matchCount: Int
    public var errorMessage: String?

    public init(applied: Bool, matchCount: Int, errorMessage: String?) {
        self.applied = applied
        self.matchCount = matchCount
        self.errorMessage = errorMessage
    }
}

/// Holds the active configuration. A failed parse does not replace a good snapshot.
public final class ConfigStore {
    private let lock = NSLock()
    private var current: LoadedConfig
    public private(set) var lastError: String?

    public init(initial: LoadedConfig = .empty) {
        self.current = initial
    }

    public var snapshot: LoadedConfig {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    @discardableResult
    public func apply(_ result: Result<LoadedConfig, ConfigLoadError>) -> ReloadOutcome {
        lock.lock()
        defer { lock.unlock() }
        switch result {
        case .success(let loaded):
            current = loaded
            lastError = nil
            return ReloadOutcome(applied: true, matchCount: loaded.matchCount, errorMessage: nil)
        case .failure(let error):
            lastError = error.message
            return ReloadOutcome(applied: false, matchCount: current.matchCount, errorMessage: error.message)
        }
    }
}
