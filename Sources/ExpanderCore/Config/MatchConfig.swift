import Foundation

/// One Espanso-style variable declaration (`global_vars` or match-local `vars`).
public struct VariableDefinition: Codable, Equatable {
    public var name: String
    public var type: String
    public var params: VariableParams?

    public init(name: String, type: String, params: VariableParams? = nil) {
        self.name = name
        self.type = type
        self.params = params
    }

    enum CodingKeys: String, CodingKey {
        case name
        case type
        case params
    }
}

/// Type-specific parameters. Unknown keys in YAML are ignored.
public struct VariableParams: Codable, Equatable {
    public var format: String?
    public var offset: Int?
    public var echo: String?
    public var choices: [String]?
    public var cmd: String?
    public var shell: String?
    public var trim: Bool?

    public init(
        format: String? = nil,
        offset: Int? = nil,
        echo: String? = nil,
        choices: [String]? = nil,
        cmd: String? = nil,
        shell: String? = nil,
        trim: Bool? = nil
    ) {
        self.format = format
        self.offset = offset
        self.echo = echo
        self.choices = choices
        self.cmd = cmd
        self.shell = shell
        self.trim = trim
    }
}

/// A single trigger compiled from a match entry. One YAML entry with `triggers:`
/// becomes one rule per trigger string.
public struct MatchRule: Equatable {
    public var trigger: String
    public var replace: String
    public var word: Bool
    public var propagateCase: Bool
    public var vars: [VariableDefinition]

    public init(
        trigger: String,
        replace: String,
        word: Bool,
        propagateCase: Bool,
        vars: [VariableDefinition]
    ) {
        self.trigger = trigger
        self.replace = replace
        self.word = word
        self.propagateCase = propagateCase
        self.vars = vars
    }
}

/// Resolved settings. Omitted YAML keys keep these defaults.
public struct EffectiveSettings: Equatable {
    public var disabledApps: Set<String>
    public var clipboardThreshold: Int
    public var pasteRestoreDelayMs: Int
    public var undoBackspace: Bool
    public var wordSeparators: Set<Character>
    public var shellTimeoutMs: Int

    public static let defaultClipboardThreshold = 20
    public static let defaultPasteRestoreDelayMs = 120
    public static let defaultShellTimeoutMs = 2000

    /// Space, tab, LF, CR, and the punctuation list from the spec.
    /// CR is included because the Return key on macOS inserts U+000D.
    public static let defaultWordSeparators: Set<Character> = {
        var set = Set<Character>()
        for character in " \t\n\r.,;:!?()[]{}\"'/-" {
            set.insert(character)
        }
        return set
    }()

    public static let defaults = EffectiveSettings(
        disabledApps: [],
        clipboardThreshold: defaultClipboardThreshold,
        pasteRestoreDelayMs: defaultPasteRestoreDelayMs,
        undoBackspace: true,
        wordSeparators: defaultWordSeparators,
        shellTimeoutMs: defaultShellTimeoutMs
    )

    public init(
        disabledApps: Set<String>,
        clipboardThreshold: Int,
        pasteRestoreDelayMs: Int,
        undoBackspace: Bool,
        wordSeparators: Set<Character>,
        shellTimeoutMs: Int
    ) {
        self.disabledApps = disabledApps
        self.clipboardThreshold = clipboardThreshold
        self.pasteRestoreDelayMs = pasteRestoreDelayMs
        self.undoBackspace = undoBackspace
        self.wordSeparators = wordSeparators
        self.shellTimeoutMs = shellTimeoutMs
    }

    public static func separators(from listed: [String]) -> Set<Character> {
        var set = Set<Character>()
        for entry in listed {
            for character in interpretEscapes(entry) {
                set.insert(character)
            }
        }
        return set
    }

    /// YAML single-quoted `\n` / `\t` / `\r` arrive as two characters. Double-quoted
    /// escapes are already decoded by the YAML parser and pass through unchanged.
    static func interpretEscapes(_ string: String) -> String {
        guard string.contains("\\") else { return string }
        var result = ""
        var index = string.startIndex
        while index < string.endIndex {
            let character = string[index]
            let next = string.index(after: index)
            if character == "\\", next < string.endIndex {
                let escaped = string[next]
                switch escaped {
                case "n": result.append("\n")
                case "t": result.append("\t")
                case "r": result.append("\r")
                case "\\": result.append("\\")
                default:
                    result.append(character)
                    result.append(escaped)
                }
                index = string.index(after: next)
            } else {
                result.append(character)
                index = next
            }
        }
        return result
    }
}

public struct LoadedConfig: Equatable {
    public var settings: EffectiveSettings
    public var globalVars: [VariableDefinition]
    public var index: MatchIndex

    public var matchCount: Int { index.rules.count }

    public init(settings: EffectiveSettings, globalVars: [VariableDefinition], index: MatchIndex) {
        self.settings = settings
        self.globalVars = globalVars
        self.index = index
    }

    public static let empty = LoadedConfig(
        settings: .defaults,
        globalVars: [],
        index: MatchIndex(rules: [])
    )
}

struct RawMatchFile: Codable {
    var globalVars: [VariableDefinition]? = nil
    var matches: [RawMatch]? = nil
    var disabledApps: [String]? = nil
    var clipboardThreshold: Int? = nil
    var pasteRestoreDelayMs: Int? = nil
    var undoBackspace: Bool? = nil
    var wordSeparators: [String]? = nil
    var shellTimeoutMs: Int? = nil

    enum CodingKeys: String, CodingKey {
        case globalVars = "global_vars"
        case matches
        case disabledApps = "disabled_apps"
        case clipboardThreshold = "clipboard_threshold"
        case pasteRestoreDelayMs = "paste_restore_delay_ms"
        case undoBackspace = "undo_backspace"
        case wordSeparators = "word_separators"
        case shellTimeoutMs = "shell_timeout_ms"
    }
}

struct RawMatch: Codable {
    var trigger: String?
    var triggers: [String]?
    var replace: String
    var word: Bool?
    var propagateCase: Bool?
    var vars: [VariableDefinition]?

    enum CodingKeys: String, CodingKey {
        case trigger
        case triggers
        case replace
        case word
        case propagateCase = "propagate_case"
        case vars
    }

    var allTriggers: [String] {
        var names: [String] = []
        if let trigger {
            let trimmed = trigger
            if !trimmed.isEmpty {
                names.append(trimmed)
            }
        }
        if let triggers {
            for item in triggers where !item.isEmpty {
                names.append(item)
            }
        }
        return names
    }
}
