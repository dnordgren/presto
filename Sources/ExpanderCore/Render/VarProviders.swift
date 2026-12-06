import Foundation

public protocol ClipboardReading: AnyObject {
    /// UTF-8 plain text currently on the clipboard, or an empty string when the clipboard is not text.
    func plainText() -> String
}

public final class StaticClipboard: ClipboardReading {
    public var text: String

    public init(text: String) {
        self.text = text
    }

    public func plainText() -> String {
        text
    }
}

public enum CursorMarker {
    public static let token = "$|$"
    /// Private-use stand-in for a `$|$` that appears in the template itself.
    /// Case conversion does not change it, and variable values are never rewritten
    /// to it, so a clipboard string that contains `$|$` stays literal.
    static let sentinel = "\u{E000}"

    static func protect(_ template: String) -> String {
        template.replacingOccurrences(of: token, with: sentinel)
    }

    /// Removes the first template cursor sentinel and reports how many grapheme
    /// clusters follow it. Later sentinels are restored to the literal `$|$`.
    public static func extract(_ text: String) -> (text: String, backSteps: Int) {
        guard let range = text.range(of: sentinel) else {
            return (text, 0)
        }
        let after = text[range.upperBound...].replacingOccurrences(of: sentinel, with: token)
        var stripped = text
        stripped.removeSubrange(range)
        let restored = stripped.replacingOccurrences(of: sentinel, with: token)
        return (restored, after.count)
    }
}

public enum InjectionMethod: Equatable, Sendable {
    /// Each string is at most 20 UTF-16 code units, so `CGEventKeyboardSetUnicodeString` will not truncate it.
    case unicodeChunks([String])
    case clipboard
}

public enum InjectionPlanner {
    public static let unicodeChunkLimit = 20

    /// Newlines, or a UTF-16 length above `threshold`, use the clipboard paste path.
    /// A single grapheme longer than 20 UTF-16 units also uses the clipboard, because
    /// splitting it would corrupt the character.
    public static func plan(text: String, threshold: Int) -> InjectionMethod {
        if text.isEmpty {
            return .unicodeChunks([])
        }
        // Apple's grapheme breaker treats CRLF as one Character, so contains("\n")
        // and contains("\r") miss it. isNewline is true for that grapheme on both.
        if text.contains(where: \.isNewline) || text.utf16.count > threshold {
            return .clipboard
        }
        guard let chunks = chunks(of: text, limit: unicodeChunkLimit) else {
            return .clipboard
        }
        return .unicodeChunks(chunks)
    }

    public static func chunks(of text: String, limit: Int) -> [String]? {
        var pieces: [String] = []
        var current = ""
        var units = 0
        for character in text {
            let characterUnits = String(character).utf16.count
            if characterUnits > limit {
                return nil
            }
            if units + characterUnits > limit {
                pieces.append(current)
                current = String(character)
                units = characterUnits
            } else {
                current.append(character)
                units += characterUnits
            }
        }
        if !current.isEmpty {
            pieces.append(current)
        }
        return pieces
    }
}
