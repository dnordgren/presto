import Foundation
import XCTest
@testable import ExpanderCore

final class ConfigLoaderTests: XCTestCase {
    func testLoadsMatchesGlobalsAndSettings() throws {
        let dir = TempDirectory()
        dir.write(
            "config.yml",
            """
            disabled_apps:
              - com.1password.1password
              - "  "
            clipboard_threshold: 40
            paste_restore_delay_ms: 80
            undo_backspace: false
            shell_timeout_ms: 1500
            word_separators: ["|", "\\n"]
            """
        )
        dir.write(
            "match/a.yml",
            """
            global_vars:
              - name: greet
                type: echo
                params:
                  echo: hi
            matches:
              - trigger: ":sig"
                replace: "Best"
              - triggers: [":dt", ":date"]
                replace: "{{mydate}}"
                vars:
                  - name: mydate
                    type: date
                    params:
                      format: "%Y-%m-%d"
                      offset: 0
            """
        )
        dir.write(
            "match/nested/b.yaml",
            """
            global_vars:
              - name: greet
                type: echo
                params:
                  echo: hello
            matches:
              - trigger: "teh"
                replace: "the"
                word: true
                propagate_case: true
            """
        )
        dir.write("match/notes.md", "not yaml")
        dir.write("match/empty.yml", "# comment only\n")

        let loaded = try ConfigLoader.load(from: dir.url).get()
        XCTAssertEqual(loaded.matchCount, 4)
        XCTAssertEqual(loaded.globalVars.map(\.name), ["greet"])
        XCTAssertEqual(loaded.globalVars.first?.params?.echo, "hello")
        XCTAssertEqual(loaded.settings.disabledApps, ["com.1password.1password"])
        XCTAssertEqual(loaded.settings.clipboardThreshold, 40)
        XCTAssertEqual(loaded.settings.pasteRestoreDelayMs, 80)
        XCTAssertFalse(loaded.settings.undoBackspace)
        XCTAssertEqual(loaded.settings.shellTimeoutMs, 1500)
        XCTAssertTrue(loaded.settings.wordSeparators.contains("|"))
        XCTAssertTrue(loaded.settings.wordSeparators.contains("\n"))
        XCTAssertFalse(loaded.settings.wordSeparators.contains(" "))
        XCTAssertEqual(loaded.index.rules.map(\.trigger), [":sig", ":dt", ":date", "teh"])
    }

    func testInvalidYAMLDoesNotReplacePreviousSnapshot() throws {
        let dir = TempDirectory()
        dir.write(
            "match/ok.yml",
            """
            matches:
              - trigger: ":sig"
                replace: "Best"
            """
        )
        let store = ConfigStore()
        let first = store.apply(ConfigLoader.load(from: dir.url))
        XCTAssertTrue(first.applied)
        XCTAssertEqual(first.matchCount, 1)
        XCTAssertNil(store.lastError)

        dir.write(
            "match/bad.yml",
            """
            matches:
              - trigger: ":broken"
                replace: "unterminated
            """
        )
        let second = store.apply(ConfigLoader.load(from: dir.url))
        XCTAssertFalse(second.applied)
        XCTAssertEqual(second.matchCount, 1)
        XCTAssertEqual(store.snapshot.matchCount, 1)
        XCTAssertEqual(store.snapshot.index.rules.first?.trigger, ":sig")
        XCTAssertNotNil(second.errorMessage)
        XCTAssertNotNil(store.lastError)

        try FileManager.default.removeItem(at: dir.url.appendingPathComponent("match/bad.yml"))
        let third = store.apply(ConfigLoader.load(from: dir.url))
        XCTAssertTrue(third.applied)
        XCTAssertEqual(third.matchCount, 1)
        XCTAssertNil(store.lastError)
    }

    func testUnsupportedEspansoMatchIsSkippedWithAWarning() throws {
        let dir = TempDirectory()
        dir.write(
            "match/base.yml",
            """
            matches:
              - trigger: ":ok"
                replace: "fine"
              - trigger: ":form"
                form: "Hi [[name]]"
            """
        )
        let loaded = try ConfigLoader.load(from: dir.url).get()
        XCTAssertEqual(loaded.matchCount, 1)
        XCTAssertEqual(loaded.warnings.count, 1)
        XCTAssertTrue(loaded.warnings[0].contains(":form"))
    }

    func testMissingTriggerFailsTheLoad() {
        let dir = TempDirectory()
        dir.write(
            "match/bad.yml",
            """
            matches:
              - replace: "no trigger"
            """
        )
        let result = ConfigLoader.load(from: dir.url)
        guard case .failure(let error) = result else {
            return XCTFail("expected failure")
        }
        XCTAssertTrue(error.message.contains("missing trigger"))
    }

    func testMissingDirectoryFails() {
        let missing = URL(fileURLWithPath: "/tmp/presto-missing-\(UUID().uuidString)")
        let result = ConfigLoader.load(from: missing)
        guard case .failure = result else {
            return XCTFail("expected failure")
        }
    }

    func testDefaultsWhenConfigFileIsAbsent() throws {
        let dir = TempDirectory()
        dir.write(
            "match/a.yml",
            """
            matches:
              - trigger: ":x"
                replace: "y"
            """
        )
        let loaded = try ConfigLoader.load(from: dir.url).get()
        XCTAssertEqual(loaded.settings, .defaults)
        XCTAssertTrue(loaded.settings.wordSeparators.contains(" "))
        XCTAssertTrue(loaded.settings.wordSeparators.contains("\t"))
        XCTAssertTrue(loaded.settings.wordSeparators.contains("\n"))
        XCTAssertTrue(loaded.settings.wordSeparators.contains("\r"))
        XCTAssertTrue(loaded.settings.wordSeparators.contains("."))
        XCTAssertEqual(loaded.settings.clipboardThreshold, 20)
        XCTAssertEqual(loaded.settings.pasteRestoreDelayMs, 120)
        XCTAssertTrue(loaded.settings.undoBackspace)
        XCTAssertEqual(loaded.settings.shellTimeoutMs, 2000)
    }

    func testSampleConfigurationParses() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Samples")
        let loaded = try ConfigLoader.load(from: root).get()
        XCTAssertEqual(
            loaded.index.rules.map(\.trigger),
            [":sig", ":dt", ":date", "teh", ":mdlink", ":uuid", ":greet", ":pick"]
        )
        XCTAssertEqual(loaded.globalVars.map(\.name), ["today"])
        XCTAssertTrue(loaded.settings.disabledApps.contains("com.1password.1password"))
        let teh = try XCTUnwrap(loaded.index.rules.first { $0.trigger == "teh" })
        XCTAssertTrue(teh.word)
        XCTAssertTrue(teh.propagateCase)
    }

    func testConfigPathPrecedence() {
        let home = "/Users/ada"
        let fallback = ConfigPaths.resolve(arguments: ["Presto"], environment: [:], home: home)
        XCTAssertEqual(fallback.path, "/Users/ada/.config/presto")

        let fromEnv = ConfigPaths.resolve(
            arguments: ["Presto"],
            environment: [ConfigPaths.environmentVariable: "~/dot/presto"],
            home: home
        )
        XCTAssertEqual(fromEnv.path, "/Users/ada/dot/presto")

        let fromFlag = ConfigPaths.resolve(
            arguments: ["Presto", "--config", "/tmp/custom"],
            environment: [ConfigPaths.environmentVariable: "/env/presto"],
            home: home
        )
        XCTAssertEqual(fromFlag.path, "/tmp/custom")
    }

    func testShippedSampleSurvivesABadReload() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Samples")
        let store = ConfigStore()
        XCTAssertTrue(store.apply(ConfigLoader.load(from: root)).applied)
        let broken = ConfigLoader.load(from: URL(fileURLWithPath: "/tmp/does-not-exist-presto"))
        let outcome = store.apply(broken)
        XCTAssertFalse(outcome.applied)
        XCTAssertEqual(store.snapshot.matchCount, 8)
    }
}
