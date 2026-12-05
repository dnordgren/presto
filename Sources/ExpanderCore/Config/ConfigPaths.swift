import Foundation

/// Resolves the configuration directory.
///
/// Precedence: `--config <path>`, then `PRESTO_CONFIG`, then `~/.config/presto`.
public enum ConfigPaths {
    public static let environmentVariable = "PRESTO_CONFIG"
    public static let defaultRelativePath = ".config/presto"

    public static func resolve(
        arguments: [String],
        environment: [String: String],
        home: String
    ) -> URL {
        if let flag = value(after: "--config", in: arguments) {
            return URL(fileURLWithPath: expandTilde(flag, home: home))
        }
        if let fromEnv = environment[environmentVariable], !fromEnv.isEmpty {
            return URL(fileURLWithPath: expandTilde(fromEnv, home: home))
        }
        let root = home.hasSuffix("/") ? String(home.dropLast()) : home
        return URL(fileURLWithPath: root).appendingPathComponent(defaultRelativePath)
    }

    private static func value(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else {
            return nil
        }
        let value = arguments[index + 1]
        if value.hasPrefix("-") {
            return nil
        }
        return value
    }

    private static func expandTilde(_ path: String, home: String) -> String {
        if path == "~" {
            return home
        }
        if path.hasPrefix("~/") {
            let root = home.hasSuffix("/") ? String(home.dropLast()) : home
            return root + String(path.dropFirst())
        }
        return path
    }
}
