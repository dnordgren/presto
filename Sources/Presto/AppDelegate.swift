#if canImport(AppKit)
import AppKit
import ApplicationServices
import ExpanderCore
import os

final class AppDelegate: NSObject, NSApplicationDelegate, PrestoMenuDelegate {
    private let log = Logger(subsystem: "com.dnordgren.presto", category: "app")
    private let launchedAt = Date()
    private let injectQueue = DispatchQueue(label: "com.dnordgren.presto.inject")
    private let gate = InjectionGate()
    private let clipboard = ClipboardService()
    private let shell = ProcessShellRunner()
    private let store = ConfigStore()

    private var configDirectory: URL!
    private var session: ExpanderSession!
    private var injector: TextInjector!
    private var monitor: InputMonitor!
    private var context: AppContextMonitor!
    private var status: StatusBarController!
    private var watcher: ConfigWatcher?
    private var permissionTimer: DispatchSourceTimer?

    private var userPaused = false
    private var secureInput = false
    private var accessibilityTrusted = false
    private var tapRunning = false
    private var configError: String?
    private var matchCount = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        log.info("Presto launching")
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        configDirectory = ConfigPaths.resolve(
            arguments: CommandLine.arguments,
            environment: ProcessInfo.processInfo.environment,
            home: home
        )
        StarterConfig.ensureConfigDirectory(configDirectory)

        let renderer = TemplateRenderer(clipboard: clipboard, shell: shell)
        session = ExpanderSession(config: store.snapshot, renderer: renderer)
        injector = TextInjector(clipboard: clipboard, gate: gate)
        status = StatusBarController(delegate: self)

        context = AppContextMonitor()
        context.onAppChange = { [weak self] bundleID in
            self?.injectQueue.async {
                self?.session.noteFrontApp(bundleID)
            }
        }
        context.onSecureInputChange = { [weak self] secure in
            guard let self else { return }
            self.secureInput = secure
            self.injectQueue.async {
                self.session.setCaptureSuppressed(secure)
            }
            self.publishMenu()
        }
        context.start()

        monitor = InputMonitor(gate: gate, queue: injectQueue) { [weak self] input in
            self?.handle(input)
        }

        watcher = ConfigWatcher(directory: configDirectory)
        watcher?.onChange = { [weak self] in
            self?.reloadConfig()
        }
        watcher?.start()

        beginPermissionFlow()
        reloadConfig()
    }

    func applicationWillTerminate(_ notification: Notification) {
        permissionTimer?.cancel()
        watcher?.stop()
        monitor?.stop()
        context?.stop()
    }

    func prestoMenuWillOpen() {
        context.refreshSecureInput()
        publishMenu()
    }

    func prestoTogglePause() {
        userPaused.toggle()
        let paused = userPaused
        injectQueue.async { [weak self] in
            self?.session.setUserPaused(paused)
        }
        publishMenu()
    }

    func prestoReloadConfig() {
        reloadConfig()
    }

    func prestoOpenConfigFolder() {
        NSWorkspace.shared.open(configDirectory)
    }

    func prestoToggleLaunchAtLogin() {
        do {
            try StatusBarController.toggleLaunchAtLogin()
        } catch {
            log.error("Launch at login failed: \(error.localizedDescription, privacy: .public)")
        }
        publishMenu()
    }

    private func beginPermissionFlow() {
        accessibilityTrusted = promptForAccessibility()
        if accessibilityTrusted {
            tapRunning = monitor.start()
            if tapRunning {
                logStartupLatency()
            }
        }
        publishMenu()
        guard !tapRunning else { return }

        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 2, repeating: 2)
        timer.setEventHandler { [weak self] in
            self?.pollPermissions()
        }
        timer.resume()
        permissionTimer = timer
    }

    private func pollPermissions() {
        accessibilityTrusted = AXIsProcessTrusted()
        guard accessibilityTrusted else {
            publishMenu()
            return
        }
        if !tapRunning {
            tapRunning = monitor.start()
            if tapRunning {
                logStartupLatency()
            }
        }
        if tapRunning {
            permissionTimer?.cancel()
            permissionTimer = nil
        }
        publishMenu()
    }

    private func promptForAccessibility() -> Bool {
        // Newer SDKs import this CFString constant as Unmanaged<CFString>.
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [promptKey: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    private func reloadConfig() {
        let directory = configDirectory!
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = ConfigLoader.load(from: directory)
            self?.injectQueue.async {
                guard let self else { return }
                let outcome = self.store.apply(result)
                if outcome.applied {
                    self.session.replaceConfig(self.store.snapshot)
                } else {
                    self.log.error("Config reload rejected: \(outcome.errorMessage ?? "unknown", privacy: .public)")
                }
                let count = outcome.matchCount
                let error = outcome.applied ? nil : outcome.errorMessage
                DispatchQueue.main.async {
                    self.matchCount = count
                    self.configError = error
                    self.publishMenu()
                }
            }
        }
    }

    private func handle(_ input: KeyEventInput) {
        if gate.isInjecting {
            return
        }
        let action = session.handle(input)
        let delay = sessionConfigDelay()
        switch action {
        case .none:
            break
        case .expand(let command):
            for warning in command.warnings {
                log.error("Expansion warning: \(warning, privacy: .public)")
            }
            injector.perform(command, pasteRestoreDelayMs: delay)
            session.noteInjectionFinished(at: Date())
        case .undo(let command):
            injector.performUndo(command)
        }
    }

    private func sessionConfigDelay() -> Int {
        store.snapshot.settings.pasteRestoreDelayMs
    }

    private func publishMenu() {
        let model = MenuModel(
            header: headerText(),
            symbolName: symbolName(),
            userPaused: userPaused,
            configError: configError,
            launchAtLogin: StatusBarController.launchAtLoginEnabled(),
            canTogglePause: tapRunning && !secureInput
        )
        status.apply(model)
    }

    private func headerText() -> String {
        if !accessibilityTrusted {
            return "Accessibility Permission Required"
        }
        if !tapRunning {
            return "Input Monitoring Permission Required"
        }
        if secureInput {
            return "Paused (Secure Input Active)"
        }
        if userPaused {
            return "Paused"
        }
        return "Active — \(matchCount) matches loaded"
    }

    private func symbolName() -> String {
        if !accessibilityTrusted || !tapRunning {
            return "exclamationmark.triangle"
        }
        if secureInput {
            return "lock.shield"
        }
        if userPaused {
            return "pause.circle"
        }
        return "text.cursor"
    }

    private func logStartupLatency() {
        let millis = String(format: "%.1f", Date().timeIntervalSince(launchedAt) * 1000)
        log.info("Event tap active after \(millis, privacy: .public) ms")
    }
}
#endif
