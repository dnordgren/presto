import XCTest
@testable import ExpanderCore

private func key(_ code: UInt16, _ s: String = "", cmd: Bool = false, ctrl: Bool = false, mouse: Bool = false) -> KeyEventInput {
    KeyEventInput(keyCode: code, unicode: s, commandHeld: cmd, controlHeld: ctrl, mouseDown: mouse, now: Date(timeIntervalSince1970: 1_000_000))
}
private func expansion(_ a: SessionAction) -> ExpansionCommand? {
    if case .expand(let c) = a { return c }
    return nil
}
private func writeConfig(_ files: [String: String]) throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("presto-adv-\(UUID().uuidString)")
    for (path, text) in files {
        let url = dir.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }
    try FileManager.default.createDirectory(at: dir.appendingPathComponent("match"), withIntermediateDirectories: true)
    return dir
}

final class AdversarialMatchTests: XCTestCase {
    func testEmojiTrigger() {
        let s = makeSession(rules: [rule(":👍", "thumbs up")])
        let c = expansion(type(s, "x:👍"))
        XCTAssertEqual(c?.renderedText, "thumbs up")
        XCTAssertEqual(c?.backspaces, 2)
    }
    func testZWJEmojiTriggerCountsAsOneGrapheme() {
        let s = makeSession(rules: [rule("👨‍👩‍👧", "family")])
        // A ZWJ sequence arrives as one keyboard event (emoji picker inserts whole string).
        let a = s.handle(key(0, "👨‍👩‍👧"))
        XCTAssertEqual(expansion(a)?.backspaces, 1)
    }
    func testCombiningCharacterTypedSeparately() {
        // User types "e" then U+0301 (combining acute) as separate events; trigger is precomposed "é".
        let s = makeSession(rules: [rule("caf\u{e9}", "coffee")])
        _ = type(s, "caf")
        _ = s.handle(key(0, "e"))
        let a = s.handle(key(0, "\u{301}"))
        XCTAssertEqual(expansion(a)?.renderedText, "coffee", "decomposed input should match precomposed trigger")
    }
    func testDecomposedTriggerMatchesPrecomposedInput() {
        let s = makeSession(rules: [rule("cafe\u{301}", "coffee")])
        let a = type(s, "caf\u{e9}")
        XCTAssertEqual(expansion(a)?.renderedText, "coffee")
    }
    func testOverlappingPrefixTriggerShorterFiresFirst() {
        // Documented Espanso-like behavior: ":d" fires before ":date" can be typed.
        let s = makeSession(rules: [rule(":d", "D"), rule(":date", "DATE")])
        let a = type(s, ":d")
        XCTAssertEqual(expansion(a)?.renderedText, "D")
    }
    func testSuffixOverlapLongestWins() {
        let s = makeSession(rules: [rule("ab", "1"), rule("xab", "2")])
        XCTAssertEqual(expansion(type(s, "xab"))?.renderedText, "2")
    }
    func testBufferResetOnNavigationAndShortcutsAndMouse() {
        for reset in [key(MacKeyCode.leftArrow), key(MacKeyCode.escape), key(MacKeyCode.forwardDelete), key(0, "c", cmd: true), key(0, "a", ctrl: true), key(0, mouse: true), key(MacKeyCode.home), key(MacKeyCode.pageDown)] {
            let s = makeSession(rules: [rule(":sig", "X")])
            _ = type(s, ":si")
            _ = s.handle(reset)
            XCTAssertNil(expansion(type(s, "g")), "reset \(reset) should clear buffer")
        }
    }
    func testOptionKeyDoesNotReset() {
        let s = makeSession(rules: [rule(":sig", "X")])
        _ = type(s, ":si")
        _ = s.handle(key(MacKeyCode.option))
        XCTAssertNotNil(expansion(type(s, "g")))
    }
    func testTabAndReturnUnicodeWordSeparators() {
        let s = makeSession(rules: [rule("teh", "the", word: true)])
        XCTAssertEqual(expansion(type(s, "teh\r"))?.reemitSeparator, "\r")
        let s2 = makeSession(rules: [rule("teh", "the", word: true)])
        XCTAssertEqual(expansion(type(s2, "teh\t"))?.reemitSeparator, "\t")
    }
    func testWordBoundaryWithPunctuationBefore() {
        let s = makeSession(rules: [rule("teh", "the", word: true)])
        XCTAssertNotNil(expansion(type(s, "(teh)")))
        let s2 = makeSession(rules: [rule("teh", "the", word: true)])
        XCTAssertNil(expansion(type(s2, "xteh ")))
    }
    func testWordTriggerEndingInSeparatorChar() {
        // Trigger "e.g." with word: true -> trailing "." is part of trigger AND a separator.
        let s = makeSession(rules: [rule("e.g.", "for example", word: true)])
        let a = type(s, " e.g. ")
        XCTAssertEqual(expansion(a)?.renderedText, "for example")
    }
    func testCasePropagationVariants() {
        let r = rule("teh", "the world", word: true, propagateCase: true)
        XCTAssertEqual(expansion(type(makeSession(rules: [r]), "Teh "))?.renderedText, "The world")
        XCTAssertEqual(expansion(type(makeSession(rules: [r]), "TEH "))?.renderedText, "THE WORLD")
        XCTAssertEqual(expansion(type(makeSession(rules: [r]), "tEH "))?.renderedText, "the world")
        XCTAssertEqual(expansion(type(makeSession(rules: [r]), "TeH "))?.renderedText, "The world")
    }
    func testCasePropagationWithLeadingPunctuationTrigger() {
        // Espanso semantics: case is taken from the first *letter*; ":Sig" should capitalize.
        let r = rule(":sig", "best", propagateCase: true)
        XCTAssertEqual(expansion(type(makeSession(rules: [r]), ":Sig"))?.renderedText, "Best")
        XCTAssertEqual(expansion(type(makeSession(rules: [r]), ":SIG"))?.renderedText, "BEST")
    }
    func testCasePropagationNonASCII() {
        let r = rule("über", "over", propagateCase: true)
        XCTAssertEqual(expansion(type(makeSession(rules: [r]), "ÜBER"))?.renderedText, "OVER")
        XCTAssertEqual(expansion(type(makeSession(rules: [r]), "Über"))?.renderedText, "Over")
    }
    func testCasePropagationDoesNotUppercaseCursorMarkerSemantics() {
        let r = rule("btn", "<b>$|$</b>", propagateCase: true)
        let c = expansion(type(makeSession(rules: [r]), "BTN"))
        XCTAssertEqual(c?.renderedText, "<B></B>")
        XCTAssertEqual(c?.cursorBackSteps, 4)
    }
    func testBackspaceEditsBuffer() {
        let s = makeSession(rules: [rule(":sig", "X")])
        _ = type(s, ":sx")
        _ = s.handle(key(MacKeyCode.backspace))
        _ = type(s, "i")
        XCTAssertNotNil(expansion(type(s, "g")))
    }
    func testBufferWrapAt128KeepsMatching() {
        let s = makeSession(rules: [rule(":sig", "X")])
        _ = type(s, String(repeating: "a", count: 1000))
        XCTAssertNotNil(expansion(type(s, ":sig")))
        XCTAssertEqual(s.bufferContent.count <= 128, true)
    }
    func testTinyBufferCapacityLongerTrigger() {
        let s = makeSession(rules: [rule("abcdef", "X")], capacity: 3)
        XCTAssertNil(expansion(type(s, "abcdef")))
    }
    func testUndoRestoresTriggerAfterSeparatorExpansion() {
        let s = makeSession(rules: [rule("teh", "the", word: true)])
        _ = type(s, "teh ")
        let a = s.handle(key(MacKeyCode.backspace))
        guard case .undo(let u) = a else { return XCTFail("expected undo, got \(a)") }
        XCTAssertEqual(u.restoreText, "teh")
        XCTAssertEqual(u.additionalBackspaces, 3)
    }
    func testUndoRestoreLongTriggerFitsInOneUnicodeEvent() throws {
        // The original assertion required the session to truncate restoreText to 20
        // UTF-16 units because TextInjector posted it in one CGEvent. That expectation
        // was wrong: the session must restore the whole trigger, and TextInjector
        // splits it with InjectionPlanner.chunks (20 UTF-16 units per event).
        let trig = String(repeating: "z", count: 25)
        let s = makeSession(rules: [rule(trig, "X")])
        _ = type(s, trig)
        let a = s.handle(key(MacKeyCode.backspace))
        guard case .undo(let u) = a else { return XCTFail("expected undo") }
        XCTAssertEqual(u.restoreText, trig)
        let pieces = InjectionPlanner.chunks(of: u.restoreText, limit: InjectionPlanner.unicodeChunkLimit)
        let chunks = try XCTUnwrap(pieces)
        XCTAssertGreaterThan(chunks.count, 1)
        XCTAssertEqual(chunks.joined(), trig)
        XCTAssertTrue(chunks.allSatisfy { $0.utf16.count <= InjectionPlanner.unicodeChunkLimit })
    }
    func testReplacementContainingTriggerDoesNotLoopImmediately() {
        let s = makeSession(rules: [rule("aa", "aaa")])
        XCTAssertNotNil(expansion(type(s, "aa")))
        // After expansion the buffer ends with "aaa"; one more char "a" -> "aaaa" ends with "aa" again.
        // Not a loop (requires user keystroke) but note it re-fires on every subsequent 'a'.
        XCTAssertNotNil(expansion(type(s, "a")))
    }
}

final class AdversarialRenderTests: XCTestCase {
    func testCRLFUsesClipboardPath() {
        XCTAssertEqual(InjectionPlanner.plan(text: "a\r\nb", threshold: 20), .clipboard, "CRLF grapheme must be treated as a newline")
    }
    func testTrimHandlesCRLF() {
        XCTAssertEqual(trimTrailingNewlines("abc\r\n"), "abc")
        XCTAssertEqual(trimTrailingNewlines("abc\n\n"), "abc")
    }
    func testNestedAndUnknownVars() {
        let r = makeRenderer()
        let globals = [VariableDefinition(name: "a", type: "echo", params: VariableParams(echo: "A"))]
        let locals = [VariableDefinition(name: "b", type: "echo", params: VariableParams(echo: "[{{a}}]"))]
        XCTAssertEqual(r.render(template: "{{b}} {{nope}} {{ a }} {{{a}}} {{a", locals: locals, globals: globals).text, "[A] {{nope}} A {A} {{a")
    }
    func testSelfReferentialVarDoesNotHang() {
        let r = makeRenderer()
        let locals = [VariableDefinition(name: "x", type: "echo", params: VariableParams(echo: "{{x}}{{x}}"))]
        XCTAssertEqual(r.render(template: "{{x}}", locals: locals, globals: []).text, "{{x}}{{x}}")
    }
    func testForwardReferenceLeftLiteral() {
        let r = makeRenderer()
        let locals = [
            VariableDefinition(name: "a", type: "echo", params: VariableParams(echo: "<{{b}}>")),
            VariableDefinition(name: "b", type: "echo", params: VariableParams(echo: "B")),
        ]
        XCTAssertEqual(r.render(template: "{{a}}", locals: locals, globals: []).text, "<{{b}}>")
    }
    func testValueContainingCursorMarkerIsNotTreatedAsMarker() {
        let r = makeRenderer(clipboard: "cost $|$ 5")
        let locals = [VariableDefinition(name: "c", type: "clipboard")]
        let out = r.render(template: "[{{c}}]", locals: locals, globals: [])
        XCTAssertEqual(out.text, "[cost $|$ 5]", "a $|$ inside a variable value should not move the cursor")
    }
    func testDateOffsetsAcrossMonthAndDST() {
        setenv("TZ", "America/Chicago", 1)
        defer { unsetenv("TZ") }
        // 2026-03-08 01:30 CST is just before spring-forward (2:00 -> 3:00).
        let before = Date(timeIntervalSince1970: 1_772_955_000) // 2026-03-08T07:30:00Z
        XCTAssertEqual(DateVarProvider.format(date: before, format: "%Y-%m-%d %H:%M %Z"), "2026-03-08 01:30 CST")
        XCTAssertEqual(DateVarProvider.format(date: before.addingTimeInterval(3600), format: "%H:%M %Z"), "03:30 CDT")
        // Month boundary with negative offset.
        let r = makeRenderer(now: { Date(timeIntervalSince1970: 1_772_323_200 + 6 * 3600) }) // 2026-03-01 00:00 CST
        let v = [VariableDefinition(name: "d", type: "date", params: VariableParams(format: "%Y-%m-%d", offset: -86400))]
        XCTAssertEqual(r.render(template: "{{d}}", locals: v, globals: []).text, "2026-02-28")
        let big = [VariableDefinition(name: "d", type: "date", params: VariableParams(format: "%A %B %j", offset: 86400 * 365))]
        XCTAssertFalse(r.render(template: "{{d}}", locals: big, globals: []).text.isEmpty)
    }
    func testEmptyAndLongDateFormat() {
        let d = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(DateVarProvider.format(date: d, format: ""), "")
        XCTAssertEqual(DateVarProvider.format(date: d, format: String(repeating: "%Y", count: 2000)).count, 8000)
    }
}

final class AdversarialShellTests: XCTestCase {
    let runner = ProcessShellRunner()
    func testStderrAndNonzeroExit() {
        let r = runner.run(command: "echo out; echo err 1>&2; exit 3", shell: "/bin/sh", timeoutMs: 2000)
        XCTAssertEqual(r.stdout, "out\n")
        XCTAssertEqual(r.terminationStatus, 3)
        XCTAssertFalse(r.timedOut)
    }
    func testHugeStderrDoesNotDeadlock() {
        let start = Date()
        let r = runner.run(command: "head -c 2000000 /dev/zero | tr '\\0' x 1>&2; echo ok", shell: "/bin/sh", timeoutMs: 3000)
        XCTAssertEqual(r.stdout, "ok\n")
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
    }
    func testStdoutCap() {
        let r = runner.run(command: "head -c 3000000 /dev/zero | tr '\\0' y", shell: "/bin/sh", timeoutMs: 5000)
        XCTAssertEqual(r.stdout.utf8.count, ProcessShellRunner.maxStdoutBytes)
    }
    func testTimeoutWithGrandchildHoldingPipe() {
        let start = Date()
        let r = runner.run(command: "sleep 5; echo late", shell: "/bin/sh", timeoutMs: 300)
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertTrue(r.timedOut)
        XCTAssertLessThan(elapsed, 1.0, "timeout should return promptly even when sh has a child (took \(elapsed)s)")
    }
    func testTimeoutKillsGrandchildProcessGroup() {
        let r = runner.run(command: "sleep 30 & echo $!; wait", shell: "/bin/sh", timeoutMs: 250)
        XCTAssertTrue(r.timedOut)
        let pidStr = r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let grandchild = pid_t(pidStr), grandchild > 0 else {
            return XCTFail("expected grandchild pid in stdout, got '\(pidStr)'")
        }
        // Give the OS a brief moment to finish reaping after SIGTERM/SIGKILL.
        var alive = true
        for _ in 0..<20 {
            if kill(grandchild, 0) != 0 && errno == ESRCH {
                alive = false
                break
            }
            usleep(25_000)
        }
        if alive {
            kill(grandchild, SIGKILL)
        }
        XCTAssertFalse(alive, "grandchild pid \(grandchild) should be terminated on shell timeout")
    }
    func testBackgroundedGrandchildDoesNotBlock() {
        let start = Date()
        let r = runner.run(command: "(sleep 3 &) ; echo hi", shell: "/bin/sh", timeoutMs: 2000)
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertEqual(r.stdout, "hi\n")
        XCTAssertLessThan(elapsed, 1.5, "background grandchild holding stdout delayed return by \(elapsed)s")
    }
    func testMissingShellBinaryReturnsEmptyAndWarns() {
        let r = makeRenderer(shell: runner)
        let v = [VariableDefinition(name: "o", type: "shell", params: VariableParams(cmd: "echo hi", shell: "bash"))]
        let out = r.render(template: "{{o}}", locals: v, globals: [])
        XCTAssertEqual(out.text, "hi", "Espanso uses shell names like 'bash'/'zsh', not absolute paths")
    }
    func testNonzeroExitProducesWarning() {
        let r = makeRenderer(shell: runner)
        let v = [VariableDefinition(name: "o", type: "shell", params: VariableParams(cmd: "exit 7"))]
        XCTAssertFalse(r.render(template: "{{o}}", locals: v, globals: []).warnings.isEmpty, "nonzero exit should surface a warning")
    }
    func testZeroTimeout() {
        let r = runner.run(command: "echo hi", shell: "/bin/sh", timeoutMs: 0)
        _ = r // should not crash or hang
    }
}

final class AdversarialConfigTests: XCTestCase {
    func testMalformedYamlFails() throws {
        let dir = try writeConfig(["match/a.yml": "matches:\n  - trigger: \":a\"\n    replace: [unclosed\n"])
        guard case .failure = ConfigLoader.load(from: dir) else { return XCTFail("expected failure") }
    }
    func testTabsIndentationFails() throws {
        let dir = try writeConfig(["match/a.yml": "matches:\n\t- trigger: x\n\t  replace: y\n"])
        guard case .failure = ConfigLoader.load(from: dir) else { return XCTFail("expected failure") }
    }
    func testMissingReplaceFails() throws {
        let dir = try writeConfig(["match/a.yml": "matches:\n  - trigger: \":a\"\n"])
        guard case .failure = ConfigLoader.load(from: dir) else { return XCTFail("expected failure") }
    }
    func testEspansoFormOrHtmlMatchDoesNotBreakWholeConfig() throws {
        // Espanso users pointing at ~/.config/espanso commonly have form:/html:/markdown:/image_path: matches.
        let yaml = """
        matches:
          - trigger: ":ok"
            replace: "fine"
          - trigger: ":form"
            form: "Hi [[name]]"
          - trigger: ":md"
            markdown: "**bold**"
        """
        let dir = try writeConfig(["match/base.yml": yaml])
        switch ConfigLoader.load(from: dir) {
        case .success(let c): XCTAssertEqual(c.matchCount, 1, "unsupported match kinds should be skipped, not fatal")
        case .failure(let e): XCTFail("one unsupported Espanso match broke the whole config: \(e)")
        }
    }
    func testEspansoConfigDefaultYmlKeysIgnored() throws {
        // Espanso stores settings in config/default.yml; match files may contain `imports:` and `filter_*`.
        let yaml = "imports:\n  - ../other.yml\nmatches:\n  - trigger: \":x\"\n    replace: y\n    label: L\n    search_terms: [a]\n"
        let dir = try writeConfig(["match/base.yml": yaml])
        guard case .success(let c) = ConfigLoader.load(from: dir) else { return XCTFail() }
        XCTAssertEqual(c.matchCount, 1)
    }
    func testScalarCoercion() throws {
        let yaml = "matches:\n  - trigger: \":n\"\n    replace: 123\n  - trigger: \":b\"\n    replace: yes\n  - trigger: \":nul\"\n    replace: ~\n"
        let dir = try writeConfig(["match/base.yml": yaml])
        switch ConfigLoader.load(from: dir) {
        case .success(let c):
            XCTAssertEqual(c.index.rules.first?.replace, "123")
        case .failure(let e): XCTFail("numeric replace should coerce: \(e)")
        }
    }
    func testWrongTypeForSetting() throws {
        let dir = try writeConfig(["config.yml": "shell_timeout_ms: soon\n"])
        if case .success = ConfigLoader.load(from: dir) { XCTFail("bad setting type should fail") }
    }
    func testEmptyTriggersListFails() throws {
        let dir = try writeConfig(["match/a.yml": "matches:\n  - triggers: []\n    replace: y\n"])
        guard case .failure = ConfigLoader.load(from: dir) else { return XCTFail() }
    }
    func testNestedDirsAndYamlExtAndHiddenSkipped() throws {
        let dir = try writeConfig([
            "match/a/b/c.yaml": "matches:\n  - trigger: \":c\"\n    replace: c\n",
            "match/.hidden.yml": "matches:\n  - trigger: \":h\"\n    replace: h\n",
            "match/x.YML": "matches:\n  - trigger: \":x\"\n    replace: x\n",
            "match/notes.txt": "garbage: [",
        ])
        guard case .success(let c) = ConfigLoader.load(from: dir) else { return XCTFail() }
        XCTAssertEqual(Set(c.index.rules.map(\.trigger)), [":c", ":x"])
    }
    func testDuplicateTriggerFirstFileWins() throws {
        let dir = try writeConfig([
            "match/a.yml": "matches:\n  - trigger: \":d\"\n    replace: A\n",
            "match/b.yml": "matches:\n  - trigger: \":d\"\n    replace: B\n",
        ])
        guard case .success(let c) = ConfigLoader.load(from: dir) else { return XCTFail() }
        let s = ExpanderSession(config: c, renderer: makeRenderer())
        XCTAssertEqual(expansion(type(s, ":d"))?.renderedText, "A")
    }
    func testNonUTF8FileFails() throws {
        let dir = try writeConfig([:])
        try Data([0x6d, 0x61, 0xff, 0xfe]).write(to: dir.appendingPathComponent("match/bad.yml"))
        guard case .failure = ConfigLoader.load(from: dir) else { return XCTFail() }
    }
    func testInvalidKeepsPreviousSnapshot() throws {
        let store = ConfigStore()
        let good = try writeConfig(["match/a.yml": "matches:\n  - trigger: \":a\"\n    replace: A\n"])
        store.apply(ConfigLoader.load(from: good))
        try "matches: [".write(to: good.appendingPathComponent("match/a.yml"), atomically: true, encoding: .utf8)
        let o = store.apply(ConfigLoader.load(from: good))
        XCTAssertFalse(o.applied)
        XCTAssertEqual(store.snapshot.matchCount, 1)
    }
    func testRandomVarWithEmptyChoicesWarns() {
        let r = makeRenderer()
        let v = [VariableDefinition(name: "r", type: "random", params: VariableParams(choices: []))]
        XCTAssertEqual(r.render(template: "<{{r}}>", locals: v, globals: []).warnings.count, 1)
    }
}
