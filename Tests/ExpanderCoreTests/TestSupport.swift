import Foundation
@testable import ExpanderCore

final class TempDirectory {
    let url: URL

    init() {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("presto-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(
            at: url.appendingPathComponent("match", isDirectory: true),
            withIntermediateDirectories: true
        )
    }

    func write(_ relativePath: String, _ contents: String) {
        let file = url.appendingPathComponent(relativePath)
        try! FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try! contents.write(to: file, atomically: true, encoding: .utf8)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}

final class StubShell: ShellRunning {
    var commands: [String] = []
    var shells: [String] = []
    var result = ShellResult(stdout: "", timedOut: false, terminationStatus: 0)

    func run(command: String, shell: String, timeoutMs: Int) -> ShellResult {
        commands.append(command)
        shells.append(shell)
        return result
    }
}

final class StubClipboard: ClipboardReading {
    var text: String
    init(_ text: String) { self.text = text }
    func plainText() -> String { text }
}

func makeRenderer(
    clipboard: String = "",
    shell: ShellRunning = StubShell(),
    randomIndex: @escaping (Int) -> Int = { _ in 0 },
    now: @escaping () -> Date = { Date(timeIntervalSince1970: 1_700_000_000) }
) -> TemplateRenderer {
    TemplateRenderer(
        clipboard: StubClipboard(clipboard),
        shell: shell,
        randomIndex: randomIndex,
        now: now
    )
}

func makeSession(
    rules: [MatchRule],
    settings: EffectiveSettings = .defaults,
    globals: [VariableDefinition] = [],
    clipboard: String = "",
    shell: ShellRunning = StubShell(),
    capacity: Int = RollingBuffer.defaultCapacity,
    sequencer: KeystrokeSequencer? = nil
) -> ExpanderSession {
    let config = LoadedConfig(
        settings: settings,
        globalVars: globals,
        index: MatchIndex(rules: rules)
    )
    return ExpanderSession(
        config: config,
        renderer: makeRenderer(clipboard: clipboard, shell: shell),
        bufferCapacity: capacity,
        keystrokeSequencer: sequencer
    )
}

func type(
    _ session: ExpanderSession,
    _ text: String,
    at time: Date = Date(timeIntervalSince1970: 1_000_000)
) -> SessionAction {
    var last: SessionAction = .none
    for character in text {
        last = session.handle(
            KeyEventInput(
                keyCode: 0,
                unicode: String(character),
                commandHeld: false,
                controlHeld: false,
                mouseDown: false,
                now: time
            )
        )
    }
    return last
}

func rule(
    _ trigger: String,
    _ replace: String,
    word: Bool = false,
    propagateCase: Bool = false,
    vars: [VariableDefinition] = []
) -> MatchRule {
    MatchRule(trigger: trigger, replace: replace, word: word, propagateCase: propagateCase, vars: vars)
}
