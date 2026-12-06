import Foundation

public enum CaseStyle: Equatable, Sendable {
    /// Trigger had no leading capital. Keep the replacement as written.
    case asDefined
    /// First cased character of the typed trigger is uppercase, and the trigger is not all-caps.
    case capitalizeFirst
    /// Every cased character is uppercase and the trigger is at least 2 characters.
    case uppercase
}

public enum CasePropagator {
    public static func style(of trigger: String) -> CaseStyle {
        var hasUpper = false
        var hasLower = false
        for character in trigger {
            if character.isUppercase {
                hasUpper = true
            } else if character.isLowercase {
                hasLower = true
            }
            if hasUpper && hasLower {
                break
            }
        }
        if hasUpper && !hasLower && trigger.count >= 2 {
            return .uppercase
        }
        // Espanso reads case from the first letter, so ":Sig" capitalizes even though
        // the trigger begins with punctuation.
        if let firstCased = trigger.first(where: { $0.isUppercase || $0.isLowercase }), firstCased.isUppercase {
            return .capitalizeFirst
        }
        return .asDefined
    }

    public static func apply(_ style: CaseStyle, to replacement: String) -> String {
        switch style {
        case .asDefined:
            return replacement
        case .uppercase:
            return replacement.uppercased()
        case .capitalizeFirst:
            guard let first = replacement.first else { return replacement }
            return String(first).uppercased() + replacement.dropFirst()
        }
    }

    /// ASCII letters compare without allocating. Other characters fall back to Unicode case fold.
    static func charsEqualFolded(_ lhs: Character, _ rhs: Character) -> Bool {
        if lhs == rhs {
            return true
        }
        if let left = lhs.asciiValue, let right = rhs.asciiValue {
            return foldASCII(left) == foldASCII(right)
        }
        return String(lhs).lowercased() == String(rhs).lowercased()
    }

    private static func foldASCII(_ value: UInt8) -> UInt8 {
        if value >= 65 && value <= 90 {
            return value &+ 32
        }
        return value
    }
}
