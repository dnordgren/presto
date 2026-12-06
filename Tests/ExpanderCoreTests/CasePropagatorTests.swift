import XCTest
@testable import ExpanderCore

final class CasePropagatorTests: XCTestCase {
    func testAllLowercaseKeepsReplacement() {
        XCTAssertEqual(CasePropagator.style(of: "teh"), .asDefined)
        XCTAssertEqual(CasePropagator.apply(.asDefined, to: "the"), "the")
    }

    func testFirstCharacterUppercaseCapitalizesReplacement() {
        XCTAssertEqual(CasePropagator.style(of: "Teh"), .capitalizeFirst)
        XCTAssertEqual(CasePropagator.style(of: "T"), .capitalizeFirst)
        XCTAssertEqual(CasePropagator.apply(.capitalizeFirst, to: "the"), "The")
        XCTAssertEqual(CasePropagator.apply(.capitalizeFirst, to: "Best,\nDerek"), "Best,\nDerek")
        XCTAssertEqual(CasePropagator.apply(.capitalizeFirst, to: ""), "")
    }

    func testAllUppercaseRequiresLengthAtLeastTwo() {
        XCTAssertEqual(CasePropagator.style(of: "TEH"), .uppercase)
        XCTAssertEqual(CasePropagator.style(of: "T"), .capitalizeFirst)
        XCTAssertEqual(CasePropagator.apply(.uppercase, to: "the"), "THE")
        XCTAssertEqual(CasePropagator.apply(.uppercase, to: "Best,\nDerek"), "BEST,\nDEREK")
    }

    func testSymbolsDoNotCountAsLetters() {
        XCTAssertEqual(CasePropagator.style(of: ":Sig"), .capitalizeFirst)
        XCTAssertEqual(CasePropagator.style(of: ":SIG"), .uppercase)
        XCTAssertEqual(CasePropagator.style(of: "123"), .asDefined)
        XCTAssertEqual(CasePropagator.style(of: "A1"), .uppercase)
    }

    func testMixedCaseAfterACapitalIsFirstCharacterOnly() {
        XCTAssertEqual(CasePropagator.style(of: "TeH"), .capitalizeFirst)
        XCTAssertEqual(CasePropagator.apply(.capitalizeFirst, to: "abcd"), "Abcd")
    }
}
