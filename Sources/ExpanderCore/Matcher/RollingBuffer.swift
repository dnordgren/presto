import Foundation

/// Fixed-capacity ring of recently typed grapheme clusters.
/// The storage array is allocated once. Appends after that do not grow the heap.
public struct RollingBuffer: Equatable, Sendable {
    public static let defaultCapacity = 128

    public let capacity: Int
    private var slots: [Character]
    private var start: Int
    public private(set) var count: Int

    public init(capacity: Int = RollingBuffer.defaultCapacity) {
        let resolved = max(1, capacity)
        self.capacity = resolved
        self.slots = Array(repeating: "\0", count: resolved)
        self.start = 0
        self.count = 0
    }

    public var isEmpty: Bool { count == 0 }

    public var last: Character? {
        guard count > 0 else { return nil }
        return character(at: count - 1)
    }

    public var content: String {
        substring(from: 0, length: count)
    }

    public mutating func append(_ character: Character) {
        if count > 0, Self.isCombiningMark(character) {
            let previous = self.character(at: count - 1)
            var combined = String(previous)
            combined.unicodeScalars.append(contentsOf: character.unicodeScalars)
            if combined.count == 1, let merged = combined.first {
                let index = (start + count - 1) % capacity
                slots[index] = merged
                return
            }
        }
        if count == capacity {
            start = (start + 1) % capacity
            count -= 1
        }
        let index = (start + count) % capacity
        slots[index] = character
        count += 1
    }

    public mutating func append(contentsOf text: String) {
        for character in text {
            append(character)
        }
    }

    @discardableResult
    public mutating func popLast() -> Character? {
        guard count > 0 else { return nil }
        let character = self.character(at: count - 1)
        count -= 1
        return character
    }

    public mutating func removeLast(_ n: Int) {
        count -= min(max(0, n), count)
    }

    public mutating func clear() {
        start = 0
        count = 0
    }

    /// A combining mark typed as its own event (dead key delivered separately)
    /// belongs to the previous grapheme. macOS usually delivers the precomposed
    /// character instead; this keeps a decomposed sequence matchable.
    private static func isCombiningMark(_ character: Character) -> Bool {
        guard character.unicodeScalars.count == 1, let scalar = character.unicodeScalars.first else {
            return false
        }
        return scalar.properties.isGraphemeExtend
    }

    public func character(at logicalIndex: Int) -> Character {
        precondition(logicalIndex >= 0 && logicalIndex < count)
        return slots[(start + logicalIndex) % capacity]
    }

    public func substring(from logicalStart: Int, length: Int) -> String {
        guard length > 0 else { return "" }
        var characters: [Character] = []
        characters.reserveCapacity(length)
        for offset in 0..<length {
            characters.append(character(at: logicalStart + offset))
        }
        return String(characters)
    }
}
