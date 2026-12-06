import Foundation
import XCTest
@testable import ExpanderCore
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

final class TemplateRendererTests: XCTestCase {
    func testEchoClipboardRandomAndChaining() {
        let shell = StubShell()
        let renderer = makeRenderer(clipboard: "https://example.com", shell: shell, randomIndex: { _ in 1 })
        let rendered = renderer.render(
            template: "Hello {{name}} {{clip}} {{choice}} {{missing}}",
            locals: [
                VariableDefinition(name: "name", type: "echo", params: VariableParams(echo: "{{who}}")),
                VariableDefinition(name: "clip", type: "clipboard"),
                VariableDefinition(
                    name: "choice",
                    type: "random",
                    params: VariableParams(choices: ["alpha", "beta", "gamma"])
                ),
                VariableDefinition(
                    name: "unused",
                    type: "shell",
                    params: VariableParams(cmd: "echo should-not-run")
                ),
            ],
            globals: [
                VariableDefinition(name: "who", type: "echo", params: VariableParams(echo: "Ada")),
            ]
        )
        XCTAssertEqual(rendered.text, "Hello Ada https://example.com beta {{missing}}")
        XCTAssertEqual(rendered.cursorBackSteps, 0)
        XCTAssertTrue(shell.commands.isEmpty)
    }

    func testLocalVariableShadowsGlobal() {
        let renderer = makeRenderer()
        let rendered = renderer.render(
            template: "{{name}}",
            locals: [
                VariableDefinition(name: "name", type: "echo", params: VariableParams(echo: "local")),
            ],
            globals: [
                VariableDefinition(name: "name", type: "echo", params: VariableParams(echo: "global")),
            ]
        )
        XCTAssertEqual(rendered.text, "local")
    }

    func testShellInterpolatesEarlierVariableTrimsAndHonorsShellPath() {
        let shell = StubShell()
        shell.result = ShellResult(stdout: "xyz\n\n", timedOut: false, terminationStatus: 0)
        let renderer = makeRenderer(shell: shell)
        let rendered = renderer.render(
            template: "{{out}}",
            locals: [
                VariableDefinition(name: "bit", type: "echo", params: VariableParams(echo: "xy")),
                VariableDefinition(
                    name: "out",
                    type: "shell",
                    params: VariableParams(cmd: "printf {{bit}}", shell: "/bin/bash", trim: true)
                ),
            ],
            globals: []
        )
        XCTAssertEqual(shell.commands, ["printf xy"])
        XCTAssertEqual(shell.shells, ["/bin/bash"])
        XCTAssertEqual(rendered.text, "xyz")
    }

    func testShellCanKeepTrailingNewlines() {
        let shell = StubShell()
        shell.result = ShellResult(stdout: "ab\n", timedOut: false, terminationStatus: 0)
        let renderer = makeRenderer(shell: shell)
        let rendered = renderer.render(
            template: "{{out}}",
            locals: [
                VariableDefinition(
                    name: "out",
                    type: "shell",
                    params: VariableParams(cmd: "printf ab", trim: false)
                ),
            ],
            globals: []
        )
        XCTAssertEqual(rendered.text, "ab\n")
        XCTAssertEqual(shell.shells, ["/bin/sh"])
    }

    func testShellTimeoutWarning() {
        let shell = StubShell()
        shell.result = ShellResult(stdout: "partial\n", timedOut: true, terminationStatus: -1)
        let renderer = makeRenderer(shell: shell)
        let rendered = renderer.render(
            template: "{{out}}",
            locals: [
                VariableDefinition(name: "out", type: "shell", params: VariableParams(cmd: "sleep 5")),
            ],
            globals: []
        )
        XCTAssertEqual(rendered.text, "partial")
        XCTAssertEqual(rendered.warnings, ["shell variable 'out' timed out"])
    }

    func testRealShellStdoutTrimAndTimeout() {
        let runner = ProcessShellRunner()
        let printed = runner.run(command: "printf 'hi\\n\\n'", shell: "/bin/sh", timeoutMs: 2000)
        XCTAssertFalse(printed.timedOut)
        XCTAssertEqual(trimTrailingNewlines(printed.stdout), "hi")

        let started = Date()
        let timed = runner.run(command: "sleep 5", shell: "/bin/sh", timeoutMs: 300)
        let elapsed = Date().timeIntervalSince(started)
        XCTAssertTrue(timed.timedOut)
        XCTAssertLessThan(elapsed, 2.0)
    }

    func testDateFormattingUsesStrftimeAndSecondOffsets() {
        setenv("TZ", "UTC", 1)
        setlocale(LC_TIME, "C")
        tzset()
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(
            DateVarProvider.format(date: base, format: "%Y-%m-%d %H:%M:%S"),
            "2023-11-14 22:13:20"
        )
        XCTAssertEqual(DateVarProvider.format(date: base, format: "%A"), "Tuesday")
        XCTAssertEqual(DateVarProvider.format(date: base, format: "%B"), "November")

        let renderer = makeRenderer(now: { base })
        let nextHour = renderer.render(
            template: "{{when}}",
            locals: [
                VariableDefinition(
                    name: "when",
                    type: "date",
                    params: VariableParams(format: "%Y-%m-%d %H:%M:%S", offset: 3600)
                ),
            ],
            globals: []
        )
        XCTAssertEqual(nextHour.text, "2023-11-14 23:13:20")

        let previousDay = renderer.render(
            template: "{{when}}",
            locals: [
                VariableDefinition(
                    name: "when",
                    type: "date",
                    params: VariableParams(format: "%Y-%m-%d", offset: -86400)
                ),
            ],
            globals: []
        )
        XCTAssertEqual(previousDay.text, "2023-11-13")
    }

    func testCursorMarkerCountsGraphemesAfterTheToken() {
        let renderer = makeRenderer(clipboard: "x")
        let rendered = renderer.render(
            template: "[$|$]({{clip}})",
            locals: [
                VariableDefinition(name: "clip", type: "clipboard"),
            ],
            globals: []
        )
        XCTAssertEqual(rendered.text, "[](x)")
        XCTAssertEqual(rendered.cursorBackSteps, 4)

        let emoji = renderer.render(template: "👋$|$ab", locals: [], globals: [])
        XCTAssertEqual(emoji.text, "👋ab")
        XCTAssertEqual(emoji.cursorBackSteps, 2)

        let secondLeftInPlace = renderer.render(template: "a$|$b$|$c", locals: [], globals: [])
        XCTAssertEqual(secondLeftInPlace.text, "ab$|$c")
        XCTAssertEqual(secondLeftInPlace.cursorBackSteps, "b$|$c".count)
    }

    func testCaseIsAppliedBeforeCursorExtraction() {
        let renderer = makeRenderer()
        let rendered = renderer.render(
            template: "ab$|$cd",
            locals: [],
            globals: [],
            caseStyle: .uppercase
        )
        XCTAssertEqual(rendered.text, "ABCD")
        XCTAssertEqual(rendered.cursorBackSteps, 2)
    }

    func testMissingShellNameWarns() {
        let renderer = makeRenderer(shell: ProcessShellRunner())
        let rendered = renderer.render(
            template: "{{o}}",
            locals: [
                VariableDefinition(
                    name: "o",
                    type: "shell",
                    params: VariableParams(cmd: "echo hi", shell: "not-a-real-shell-name")
                ),
            ],
            globals: []
        )
        XCTAssertEqual(rendered.text, "")
        XCTAssertEqual(rendered.warnings, ["shell variable 'o' failed to launch"])
    }

    func testUnknownVariableTypeBecomesEmptyAndWarns() {
        let renderer = makeRenderer()
        let rendered = renderer.render(
            template: "{{x}}",
            locals: [
                VariableDefinition(name: "x", type: "form", params: nil),
            ],
            globals: []
        )
        XCTAssertEqual(rendered.text, "")
        XCTAssertEqual(rendered.warnings, ["unknown variable type 'form' for 'x'"])
    }

    func testInjectionPlannerThresholdNewlinesAndChunks() {
        XCTAssertEqual(InjectionPlanner.plan(text: "", threshold: 20), .unicodeChunks([]))
        XCTAssertEqual(InjectionPlanner.plan(text: "hello", threshold: 20), .unicodeChunks(["hello"]))
        XCTAssertEqual(InjectionPlanner.plan(text: "a\nb", threshold: 100), .clipboard)
        XCTAssertEqual(InjectionPlanner.plan(text: "hello\r", threshold: 100), .clipboard)

        let twenty = String(repeating: "a", count: 20)
        XCTAssertEqual(InjectionPlanner.plan(text: twenty, threshold: 20), .unicodeChunks([twenty]))
        let twentyOne = String(repeating: "a", count: 21)
        XCTAssertEqual(InjectionPlanner.plan(text: twentyOne, threshold: 20), .clipboard)

        let wideThreshold = InjectionPlanner.plan(text: twentyOne, threshold: 100)
        XCTAssertEqual(wideThreshold, .unicodeChunks([twenty, "a"]))

        let emoji = String(repeating: "😀", count: 11)
        XCTAssertEqual(emoji.utf16.count, 22)
        XCTAssertEqual(InjectionPlanner.plan(text: emoji, threshold: 20), .clipboard)
        if case .unicodeChunks(let chunks) = InjectionPlanner.plan(text: emoji, threshold: 100) {
            XCTAssertEqual(chunks.count, 2)
            XCTAssertEqual(chunks[0].utf16.count, 20)
            XCTAssertEqual(chunks[1].utf16.count, 2)
        } else {
            XCTFail("expected unicode chunks")
        }

        let hugeGrapheme = "a" + String(repeating: "\u{0301}", count: 20)
        XCTAssertEqual(hugeGrapheme.count, 1)
        XCTAssertGreaterThan(hugeGrapheme.utf16.count, 20)
        XCTAssertEqual(InjectionPlanner.plan(text: hugeGrapheme, threshold: 100), .clipboard)
    }
}
