import Foundation

public struct MatchHit: Equatable, Sendable {
    public var rule: MatchRule
    public var typedTrigger: String
    public var preservedSeparator: Character?
    public var caseStyle: CaseStyle

    public init(
        rule: MatchRule,
        typedTrigger: String,
        preservedSeparator: Character?,
        caseStyle: CaseStyle
    ) {
        self.rule = rule
        self.typedTrigger = typedTrigger
        self.preservedSeparator = preservedSeparator
        self.caseStyle = caseStyle
    }
}

/// Length-bucketed matcher. A keystroke walks triggers from longest to shortest
/// and compares characters in the ring buffer in place.
public struct MatchIndex: Equatable, Sendable {
    public let rules: [MatchRule]
    private let buckets: [Int: [Int]]
    public let maxTriggerLength: Int

    public init(rules: [MatchRule]) {
        self.rules = rules
        var grouped: [Int: [Int]] = [:]
        var longest = 0
        for (index, rule) in rules.enumerated() {
            let length = rule.trigger.count
            guard length > 0 else { continue }
            grouped[length, default: []].append(index)
            if length > longest {
                longest = length
            }
        }
        self.buckets = grouped
        self.maxTriggerLength = longest
    }

    /// Longest matching trigger wins. An equal-length tie prefers the non-word rule,
    /// which consumed the characters the user just typed, including a trailing separator
    /// when that separator is itself part of the trigger.
    public func match(in buffer: RollingBuffer, separators: Set<Character>) -> MatchHit? {
        let plain = longestMatch(in: buffer, endSkip: 0, word: false, separators: separators)
        let worded: MatchHit?
        if let last = buffer.last, separators.contains(last) {
            worded = longestMatch(in: buffer, endSkip: 1, word: true, separators: separators)
        } else {
            worded = nil
        }
        switch (plain, worded) {
        case (nil, nil):
            return nil
        case (let plain?, nil):
            return plain
        case (nil, let worded?):
            return worded
        case (let plain?, let worded?):
            if worded.typedTrigger.count > plain.typedTrigger.count {
                return worded
            }
            return plain
        }
    }

    private func longestMatch(
        in buffer: RollingBuffer,
        endSkip: Int,
        word: Bool,
        separators: Set<Character>
    ) -> MatchHit? {
        let available = buffer.count - endSkip
        guard available > 0, maxTriggerLength > 0 else { return nil }
        let upper = min(maxTriggerLength, available)
        for length in stride(from: upper, through: 1, by: -1) {
            guard let indices = buckets[length] else { continue }
            for index in indices {
                let rule = rules[index]
                guard rule.word == word else { continue }
                guard triggerMatches(rule, buffer: buffer, endSkip: endSkip, length: length) else {
                    continue
                }
                if word {
                    let start = available - length
                    if start > 0, !separators.contains(buffer.character(at: start - 1)) {
                        continue
                    }
                }
                let typed = buffer.substring(from: available - length, length: length)
                let style: CaseStyle = rule.propagateCase ? CasePropagator.style(of: typed) : .asDefined
                let separator: Character? = word ? buffer.last : nil
                return MatchHit(
                    rule: rule,
                    typedTrigger: typed,
                    preservedSeparator: separator,
                    caseStyle: style
                )
            }
        }
        return nil
    }

    private func triggerMatches(
        _ rule: MatchRule,
        buffer: RollingBuffer,
        endSkip: Int,
        length: Int
    ) -> Bool {
        let available = buffer.count - endSkip
        guard length <= available else { return false }
        let start = available - length
        var triggerIndex = rule.trigger.startIndex
        for offset in 0..<length {
            let typed = buffer.character(at: start + offset)
            let expected = rule.trigger[triggerIndex]
            if rule.propagateCase {
                if !CasePropagator.charsEqualFolded(typed, expected) {
                    return false
                }
            } else if typed != expected {
                return false
            }
            triggerIndex = rule.trigger.index(after: triggerIndex)
        }
        return true
    }
}
