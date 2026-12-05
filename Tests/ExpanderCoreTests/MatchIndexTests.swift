import Foundation
import XCTest
@testable import ExpanderCore

final class MatchIndexTests: XCTestCase {
    func testRollingBufferDropsOldestAndBackspacePops() {
        var buffer = RollingBuffer(capacity: 3)
        buffer.append(contentsOf: "abcd")
        XCTAssertEqual(buffer.count, 3)
        XCTAssertEqual(buffer.content, "bcd")
        XCTAssertEqual(buffer.popLast(), "d")
        XCTAssertEqual(buffer.content, "bc")
        buffer.append("e")
        XCTAssertEqual(buffer.content, "bce")
        buffer.clear()
        XCTAssertEqual(buffer.content, "")
        XCTAssertNil(buffer.popLast())
    }

    func testDefaultCapacityStaysBounded() {
        var buffer = RollingBuffer()
        let digits: [Character] = ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9"]
        for index in 0..<10_000 {
            buffer.append(digits[index % 10])
        }
        XCTAssertEqual(buffer.count, RollingBuffer.defaultCapacity)
        XCTAssertEqual(buffer.capacity, 128)
    }

    func testExactMatchAndLongestTriggerWins() {
        let index = MatchIndex(rules: [
            rule(":d", "SHORT"),
            rule(":date", "LONG"),
            rule(":dt", "MID"),
        ])
        var buffer = RollingBuffer()
        buffer.append(contentsOf: ":d")
        XCTAssertEqual(index.match(in: buffer, separators: EffectiveSettings.defaultWordSeparators)?.rule.replace, "SHORT")
        buffer.append(contentsOf: "ate")
        let hit = index.match(in: buffer, separators: EffectiveSettings.defaultWordSeparators)
        XCTAssertEqual(hit?.rule.replace, "LONG")
        XCTAssertEqual(hit?.typedTrigger, ":date")
        XCTAssertNil(hit?.preservedSeparator)
    }

    func testWordMatchRequiresBothBoundariesAndKeepsSeparator() {
        let index = MatchIndex(rules: [
            rule("teh", "the", word: true, propagateCase: true),
        ])
        let separators = EffectiveSettings.defaultWordSeparators
        var inside = RollingBuffer()
        inside.append(contentsOf: "xthe ")
        XCTAssertNil(index.match(in: inside, separators: separators))

        var unfinished = RollingBuffer()
        unfinished.append(contentsOf: "teh")
        XCTAssertNil(index.match(in: unfinished, separators: separators))

        var ready = RollingBuffer()
        ready.append(contentsOf: "teh ")
        let hit = index.match(in: ready, separators: separators)
        XCTAssertEqual(hit?.typedTrigger, "teh")
        XCTAssertEqual(hit?.preservedSeparator, " ")
        XCTAssertEqual(hit?.caseStyle, .asDefined)

        var capital = RollingBuffer()
        capital.append(contentsOf: "Teh ")
        XCTAssertEqual(index.match(in: capital, separators: separators)?.caseStyle, .capitalizeFirst)

        var shouting = RollingBuffer()
        shouting.append(contentsOf: "TEH ")
        XCTAssertEqual(index.match(in: shouting, separators: separators)?.caseStyle, .uppercase)

        var punctuated = RollingBuffer()
        punctuated.append(contentsOf: "teh.")
        XCTAssertEqual(index.match(in: punctuated, separators: separators)?.preservedSeparator, ".")
    }

    func testCaseSensitiveRuleDoesNotFold() {
        let index = MatchIndex(rules: [rule("teh", "the", word: true)])
        var buffer = RollingBuffer()
        buffer.append(contentsOf: "TEH ")
        XCTAssertNil(index.match(in: buffer, separators: EffectiveSettings.defaultWordSeparators))
    }

    func testWordMatchAtStartOfBufferIsABoundary() {
        let index = MatchIndex(rules: [rule("hi", "hello", word: true)])
        var buffer = RollingBuffer()
        buffer.append(contentsOf: "hi ")
        XCTAssertEqual(index.match(in: buffer, separators: EffectiveSettings.defaultWordSeparators)?.rule.replace, "hello")
    }

    func testLongerWordMatchBeatsShorterPlainMatch() {
        let index = MatchIndex(rules: [
            rule(":", "COLON"),
            rule("teh", "the", word: true),
        ])
        var buffer = RollingBuffer()
        buffer.append(contentsOf: "teh:")
        let hit = index.match(in: buffer, separators: EffectiveSettings.defaultWordSeparators)
        XCTAssertEqual(hit?.rule.replace, "the")
        XCTAssertEqual(hit?.preservedSeparator, ":")
    }

    func testSyntheticEventTagMatchesSpec() {
        XCTAssertEqual(SyntheticEventTag.value, 0x455850414E444552)
    }
}
