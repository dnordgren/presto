import Foundation
import Yams

public struct ConfigLoadError: Error, Equatable, Sendable, CustomStringConvertible {
    public var message: String

    public init(message: String) {
        self.message = message
    }

    public var description: String { message }
}

/// Loads `config.yml` plus every `match/**/*.yml` / `*.yaml` file.
/// A syntax or schema error fails the whole load so the caller can keep the previous snapshot.
public enum ConfigLoader {
    public static func load(from directory: URL) -> Result<LoadedConfig, ConfigLoadError> {
        do {
            return .success(try loadThrowing(from: directory))
        } catch let error as ConfigLoadError {
            return .failure(error)
        } catch {
            return .failure(ConfigLoadError(message: String(describing: error)))
        }
    }

    static func loadThrowing(from directory: URL) throws -> LoadedConfig {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw ConfigLoadError(message: "Config directory does not exist: \(directory.path)")
        }

        let settings = try loadSettings(directory: directory)
        let matchRoot = directory.appendingPathComponent("match", isDirectory: true)
        let files = yamlFiles(under: matchRoot)

        var globalVars: [VariableDefinition] = []
        var rules: [MatchRule] = []
        var warnings: [String] = []
        let decoder = YAMLDecoder()

        for file in files {
            let text = try readUTF8(file)
            let document = try decodeDocument(text, file: file, decoder: decoder)
            if let vars = document.globalVars {
                globalVars.append(contentsOf: vars)
            }
            for match in document.matches ?? [] {
                let path = displayPath(file, root: directory)
                if match.replace == nil, match.hasUnsupportedBody {
                    let name = match.allTriggers.first ?? "(no trigger)"
                    warnings.append(
                        "\(path): skipped unsupported match '\(name)' (form/markdown/html/image_path without replace)"
                    )
                    continue
                }
                let triggers = match.allTriggers
                if triggers.isEmpty {
                    throw ConfigLoadError(message: "\(path): match is missing trigger")
                }
                guard let replace = match.replace else {
                    throw ConfigLoadError(message: "\(path): match '\(triggers[0])' is missing replace")
                }
                for trigger in triggers {
                    rules.append(
                        MatchRule(
                            trigger: trigger,
                            replace: replace,
                            word: match.word ?? false,
                            propagateCase: match.propagateCase ?? false,
                            vars: match.vars ?? []
                        )
                    )
                }
            }
        }

        return LoadedConfig(
            settings: settings,
            globalVars: mergeVariables(globalVars),
            index: MatchIndex(rules: rules),
            warnings: warnings
        )
    }

    private static func loadSettings(directory: URL) throws -> EffectiveSettings {
        let fileManager = FileManager.default
        let candidates = ["config.yml", "config.yaml"].map {
            directory.appendingPathComponent($0)
        }
        var settings = EffectiveSettings.defaults
        let decoder = YAMLDecoder()
        for file in candidates where fileManager.fileExists(atPath: file.path) {
            let text = try readUTF8(file)
            let document = try decodeDocument(text, file: file, decoder: decoder)
            settings = overlay(settings, with: document)
        }
        return settings
    }

    private static func overlay(_ base: EffectiveSettings, with document: RawMatchFile) -> EffectiveSettings {
        var settings = base
        if let apps = document.disabledApps {
            settings.disabledApps = Set(
                apps.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            )
        }
        if let threshold = document.clipboardThreshold {
            settings.clipboardThreshold = max(0, threshold)
        }
        if let delay = document.pasteRestoreDelayMs {
            settings.pasteRestoreDelayMs = max(0, delay)
        }
        if let undo = document.undoBackspace {
            settings.undoBackspace = undo
        }
        if let separators = document.wordSeparators {
            settings.wordSeparators = EffectiveSettings.separators(from: separators)
        }
        if let timeout = document.shellTimeoutMs {
            settings.shellTimeoutMs = max(0, timeout)
        }
        return settings
    }

    private static func decodeDocument(_ text: String, file: URL, decoder: YAMLDecoder) throws -> RawMatchFile {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return RawMatchFile()
        }
        do {
            guard let node = try Yams.compose(yaml: text) else {
                return RawMatchFile()
            }
            if node.null != nil {
                return RawMatchFile()
            }
            return try decoder.decode(RawMatchFile.self, from: text)
        } catch let error as ConfigLoadError {
            throw error
        } catch {
            throw ConfigLoadError(
                message: "\(file.path): \(yamlMessage(error))"
            )
        }
    }

    private static func yamlMessage(_ error: Error) -> String {
        let text = String(describing: error)
        if text.isEmpty {
            return "invalid YAML"
        }
        return text
    }

    private static func readUTF8(_ file: URL) throws -> String {
        do {
            var text = try String(contentsOf: file, encoding: .utf8)
            if text.hasPrefix("\u{feff}") {
                text.removeFirst()
            }
            return text
        } catch {
            throw ConfigLoadError(message: "\(file.path): file is not valid UTF-8")
        }
    }

    private static func yamlFiles(under directory: URL) -> [URL] {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return []
        }
        guard let enumerator = fileManager.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        var files: [URL] = []
        for case let url as URL in enumerator {
            let ext = url.pathExtension.lowercased()
            if ext == "yml" || ext == "yaml" {
                files.append(url)
            }
        }
        return files.sorted { $0.path < $1.path }
    }

    /// Last declaration of a given name wins. Evaluation order follows that winning declaration.
    static func mergeVariables(_ variables: [VariableDefinition]) -> [VariableDefinition] {
        var lastIndex: [String: Int] = [:]
        for (index, variable) in variables.enumerated() {
            lastIndex[variable.name] = index
        }
        return lastIndex.sorted { $0.value < $1.value }.map { variables[$0.value] }
    }

    private static func displayPath(_ file: URL, root: URL) -> String {
        let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
        if file.path.hasPrefix(rootPath) {
            return String(file.path.dropFirst(rootPath.count))
        }
        return file.lastPathComponent
    }
}
