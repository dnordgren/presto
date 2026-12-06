import Foundation
import XCTest
@testable import ExpanderCore

final class ExpanderSessionTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    func testPlainTriggerExpandsAndWordTriggerWaitsForSeparator() {
        let session = makeSession(rules: [
            rule(":sig", "Best,\nDerek"),
            rule("teh", "the", word: true, propagateCase: true),
        ])
        let partial = type(session, "teh", at: t0)
        XCTAssertEqual(partial, .none)
        XCTAssertEqual(session.bufferContent, "teh")

        let word = type(session, " ", at: t0)
        guard case .expand(let command) = word else {
            return XCTFail("expected expansion, got \(word)")
        }
        XCTAssertEqual(command.renderedText, "the")
        XCTAssertEqual(command.backspaces, 4)
        XCTAssertEqual(command.reemitSeparator, " ")
        XCTAssertEqual(command.insertion, .unicodeChunks(["the"]))
        XCTAssertEqual(command.cursorBackSteps, 0)
        XCTAssertEqual(session.bufferContent, "the ")

        session.noteFrontApp("com.apple.Notes")
        let signature = type(session, ":sig", at: t0)
        guard case .expand(let multiline) = signature else {
            return XCTFail("expected expansion")
        }
        XCTAssertEqual(multiline.renderedText, "Best,\nDerek")
        XCTAssertEqual(multiline.backspaces, 4)
        XCTAssertEqual(multiline.insertion, .clipboard)
        XCTAssertEqual(multiline.reemitSeparator, "")
    }

    func testCasePropagationThroughTheSession() {
        let session = makeSession(rules: [
            rule("teh", "the", word: true, propagateCase: true),
        ])
        guard case .expand(let capital) = type(session, "Teh ", at: t0) else {
            return XCTFail("expected expansion")
        }
        XCTAssertEqual(capital.renderedText, "The")

        guard case .expand(let upper) = type(session, "TEH ", at: t0) else {
            return XCTFail("expected expansion")
        }
        XCTAssertEqual(upper.renderedText, "THE")
        XCTAssertEqual(session.bufferContent, "The THE ")
    }

    func testUndoRestoresTriggerUntilTheWindowPasses() {
        var settings = EffectiveSettings.defaults
        settings.undoBackspace = true
        let session = makeSession(rules: [rule("teh", "the", word: true)], settings: settings)
        guard case .expand = type(session, "teh ", at: t0) else {
            return XCTFail("expected expansion")
        }
        session.noteInjectionFinished(at: t0)
        let undo = session.handle(backspace(at: t0.addingTimeInterval(0.4)))
        guard case .undo(let command) = undo else {
            return XCTFail("expected undo, got \(undo)")
        }
        XCTAssertEqual(command.restoreText, "teh")
        XCTAssertEqual(command.additionalBackspaces, 3)
        XCTAssertEqual(session.bufferContent, "teh")

        guard case .expand = type(session, " ", at: t0) else {
            return XCTFail("expected second expansion")
        }
        session.noteInjectionFinished(at: t0)
        let late = session.handle(backspace(at: t0.addingTimeInterval(2.5)))
        XCTAssertEqual(late, .none)
        XCTAssertEqual(session.bufferContent, "the")
    }

    func testUndoIsSuppressedWhenDisabledOrWhenAnotherKeyIntervenes() {
        var settings = EffectiveSettings.defaults
        settings.undoBackspace = false
        let session = makeSession(rules: [rule(":a", "abc")], settings: settings)
        guard case .expand = type(session, ":a", at: t0) else {
            return XCTFail("expected expansion")
        }
        XCTAssertEqual(session.handle(backspace(at: t0.addingTimeInterval(0.1))), .none)

        let live = makeSession(rules: [rule(":a", "abc")])
        guard case .expand = type(live, ":a", at: t0) else {
            return XCTFail("expected expansion")
        }
        _ = type(live, "z", at: t0)
        XCTAssertEqual(live.handle(backspace(at: t0.addingTimeInterval(0.1))), .none)
        XCTAssertEqual(live.bufferContent, "abc")
    }

    func testCursorMarkerSkipsUndoAndClearsTheBuffer() {
        let session = makeSession(rules: [rule(":go", "ab$|$cd")])
        guard case .expand(let command) = type(session, ":go", at: t0) else {
            return XCTFail("expected expansion")
        }
        XCTAssertEqual(command.renderedText, "abcd")
        XCTAssertEqual(command.cursorBackSteps, 2)
        XCTAssertEqual(session.bufferContent, "")
        XCTAssertEqual(session.handle(backspace(at: t0.addingTimeInterval(0.1))), .none)
    }

    func testWordMatchCursorHopsOverTheRetypedSeparator() {
        let session = makeSession(rules: [
            rule("teh", "ab$|$cd", word: true, propagateCase: true),
        ])
        guard case .expand(let command) = type(session, "TEH ", at: t0) else {
            return XCTFail("expected expansion")
        }
        XCTAssertEqual(command.renderedText, "ABCD")
        XCTAssertEqual(command.reemitSeparator, " ")
        XCTAssertEqual(command.cursorBackSteps, 3)
        XCTAssertEqual(command.backspaces, 4)
    }

    func testResetsClearTheBuffer() {
        let session = makeSession(rules: [rule("teh", "the", word: true)])
        _ = type(session, "teh", at: t0)
        XCTAssertEqual(session.bufferContent, "teh")

        _ = session.handle(
            KeyEventInput(keyCode: 0, unicode: "x", commandHeld: true, controlHeld: false, mouseDown: false, now: t0)
        )
        XCTAssertEqual(session.bufferContent, "")

        _ = type(session, "te", at: t0)
        _ = session.handle(
            KeyEventInput(keyCode: MacKeyCode.leftArrow, unicode: "", commandHeld: false, controlHeld: false, mouseDown: false, now: t0)
        )
        XCTAssertEqual(session.bufferContent, "")

        _ = type(session, "teh", at: t0)
        _ = session.handle(
            KeyEventInput(keyCode: 0, unicode: "", commandHeld: false, controlHeld: false, mouseDown: true, now: t0)
        )
        XCTAssertEqual(session.bufferContent, "")

        _ = type(session, "teh", at: t0)
        session.noteFrontApp("com.apple.Terminal")
        XCTAssertEqual(session.bufferContent, "")
        session.noteFrontApp("com.apple.Terminal")
        _ = type(session, "teh", at: t0)
        XCTAssertEqual(session.bufferContent, "teh")
    }

    func testBackspacePopsWhenItIsNotAnUndo() {
        let session = makeSession(rules: [rule("hello", "hi", word: true)])
        _ = type(session, "hel", at: t0)
        _ = session.handle(backspace(at: t0))
        XCTAssertEqual(session.bufferContent, "he")
    }

    func testModifierOnlyDoesNotChangeTheBufferOrCancelUndo() {
        let session = makeSession(rules: [rule(":a", "abc")])
        guard case .expand = type(session, ":a", at: t0) else {
            return XCTFail("expected expansion")
        }
        let shift = session.handle(
            KeyEventInput(
                keyCode: MacKeyCode.shift,
                unicode: "",
                commandHeld: false,
                controlHeld: false,
                mouseDown: false,
                now: t0
            )
        )
        XCTAssertEqual(shift, .none)
        let undo = session.handle(backspace(at: t0.addingTimeInterval(0.2)))
        guard case .undo(let command) = undo else {
            return XCTFail("expected undo")
        }
        XCTAssertEqual(command.restoreText, ":a")
        XCTAssertEqual(command.additionalBackspaces, 2)
    }

    func testPauseSecureInputAndDisabledAppsDoNotExpand() {
        let session = makeSession(rules: [rule(":a", "abc")])
        session.setUserPaused(true)
        XCTAssertEqual(type(session, ":a", at: t0), .none)
        XCTAssertEqual(session.bufferContent, "")
        session.setUserPaused(false)

        session.setCaptureSuppressed(true)
        _ = type(session, "secret", at: t0)
        XCTAssertEqual(session.bufferContent, "")
        session.setCaptureSuppressed(false)

        var settings = EffectiveSettings.defaults
        settings.disabledApps = ["com.1password.1password"]
        session.replaceConfig(
            LoadedConfig(settings: settings, globalVars: [], index: MatchIndex(rules: [rule(":a", "abc")]))
        )
        session.noteFrontApp("com.1password.1password")
        XCTAssertEqual(type(session, ":a", at: t0), .none)
        session.noteFrontApp("com.apple.Notes")
        guard case .expand(let command) = type(session, ":a", at: t0) else {
            return XCTFail("expected expansion after leaving the disabled app")
        }
        XCTAssertEqual(command.renderedText, "abc")
    }

    func testRollbackRestoresTheTypedTriggerWhenInjectionDoesNotHappen() {
        let session = makeSession(rules: [rule("teh", "the", word: true)])
        guard case .expand = type(session, " teh ", at: t0) else {
            return XCTFail("expected expansion")
        }
        XCTAssertEqual(session.bufferContent, " the ")
        session.rollbackUninjectedExpansion()
        XCTAssertEqual(session.bufferContent, " teh ")
        session.rollbackUninjectedExpansion()
        XCTAssertEqual(session.bufferContent, " teh ")
    }

    func testNoteInjectionFinishedDropsTheRollbackSnapshot() {
        let session = makeSession(rules: [rule(":a", "abc")])
        guard case .expand = type(session, "qq:a", at: t0) else {
            return XCTFail("expected expansion")
        }
        session.noteInjectionFinished(at: t0)
        session.rollbackUninjectedExpansion()
        XCTAssertEqual(session.bufferContent, "qqabc")
    }

    func testKeyArrivingDuringShellRenderLeavesTheTriggerInPlace() {
        let clock = KeystrokeSequencer()
        let shell = InterruptShell(clock: clock)
        let session = makeSession(
            rules: [
                rule(":id", "{{o}}", vars: [
                    VariableDefinition(name: "o", type: "shell", params: VariableParams(cmd: "echo x")),
                ]),
            ],
            shell: shell,
            sequencer: clock
        )
        _ = type(session, ":i", at: t0)
        let sequence = clock.bump()
        let action = session.handle(
            KeyEventInput(keyCode: 0, unicode: "d", commandHeld: false, controlHeld: false, mouseDown: false, now: t0),
            sequence: sequence
        )
        XCTAssertEqual(action, .none)
        XCTAssertEqual(session.bufferContent, ":id")
        XCTAssertEqual(shell.runs, 1)
    }

    func testExpansionStillCommitsWhenNothingArrivesDuringRender() {
        let clock = KeystrokeSequencer()
        let session = makeSession(rules: [rule(":id", "ok")], sequencer: clock)
        _ = type(session, ":i", at: t0)
        let sequence = clock.bump()
        let action = session.handle(
            KeyEventInput(keyCode: 0, unicode: "d", commandHeld: false, controlHeld: false, mouseDown: false, now: t0),
            sequence: sequence
        )
        guard case .expand(let command) = action else {
            return XCTFail("expected expansion, got \(action)")
        }
        XCTAssertEqual(command.renderedText, "ok")
    }

    func testNavigationKeysAreResets() {
        for keyCode in [
            MacKeyCode.forwardDelete,
            MacKeyCode.leftArrow,
            MacKeyCode.rightArrow,
            MacKeyCode.upArrow,
            MacKeyCode.downArrow,
            MacKeyCode.home,
            MacKeyCode.end,
            MacKeyCode.pageUp,
            MacKeyCode.pageDown,
            MacKeyCode.escape,
        ] {
            XCTAssertTrue(MacKeyCode.isNavigation(keyCode))
        }
        XCTAssertFalse(MacKeyCode.isNavigation(MacKeyCode.backspace))
        XCTAssertFalse(MacKeyCode.isNavigation(0))
    }

    private final class InterruptShell: ShellRunning {
        let clock: KeystrokeSequencer
        var runs = 0
        init(clock: KeystrokeSequencer) { self.clock = clock }
        func run(command: String, shell: String, timeoutMs: Int) -> ShellResult {
            runs += 1
            clock.bump()
            return ShellResult(stdout: "nope\n", timedOut: false, terminationStatus: 0)
        }
    }

    private func backspace(at date: Date) -> KeyEventInput {
        KeyEventInput(
            keyCode: MacKeyCode.backspace,
            unicode: "",
            commandHeld: false,
            controlHeld: false,
            mouseDown: false,
            now: date
        )
    }
}
