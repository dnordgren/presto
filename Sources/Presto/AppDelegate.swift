#if canImport(AppKit)
import AppKit
import ApplicationServices
import ExpanderCore
import Foundation
import os

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, PrestoMenuDelegate {
    private let log = Logger(subsystem: "com.dnordgren.presto", category: "app")
    private let launchedAt = Date()
    private let engine = ExpansionEngine()

    private var configDirectory: URL!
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
    private var skippedMatches = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        log.info("Presto launching")
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let directory = ConfigPaths.resolve(
            arguments: CommandLine.arguments,
            environment: ProcessInfo.processInfo.environment,
            home: home
        )
        configDirectory = directory
        StarterConfig.ensureConfigDirectory(directory)

        let engine = self.engine
        engine.setStatusHandler { @Sendable [weak self] status in
            Task { @MainActor in
                self?.applyStatus(status)
            }
        }

        status = StatusBarController(delegate: self)

        context = AppContextMonitor()
        context.onAppChange = { [engine] bundleID in
            engine.noteFrontApp(bundleID)
        }
        context.onSecureInputChange = { @Sendable [weak self] secure in
            Task { @MainActor in
                self?.applySecureInput(secure)
            }
        }
        context.start()

        monitor = InputMonitor(gate: engine.gate) { [engine] input in
            engine.enqueueInput(input)
        }

        watcher = ConfigWatcher(directory: directory)
        watcher?.onChange = { @Sendable [engine] in
            engine.reload(from: directory)
        }
        watcher?.start()

        beginPermissionFlow()
        engine.reload(from: directory)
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
        engine.setUserPaused(userPaused)
        publishMenu()
    }

    func prestoReloadConfig() {
        engine.reload(from: configDirectory)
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

    private func applyStatus(_ status: ExpansionStatus) {
        matchCount = status.matchCount
        configError = status.errorMessage
        skippedMatches = status.skippedMatches
        publishMenu()
    }

    private func applySecureInput(_ secure: Bool) {
        secureInput = secure
        engine.setCaptureSuppressed(secure)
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
            Task { @MainActor in
                self?.pollPermissions()
            }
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
        // The C header declares `kAXTrustedCheckOptionPrompt` as a mutable global
        // (`extern CFStringRef`), which triggers a Swift 6 concurrency diagnostic.
        // Its documented string value is "AXTrustedCheckOptionPrompt".
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    private func publishMenu() {
        let model = MenuModel(
            header: headerText(),
            symbolName: symbolName(),
            userPaused: userPaused,
            configError: configError,
            launchAtLogin: StatusBarController.launchAtLoginEnabled(),
            canTogglePause: tapRunning && !secureInput,
            skippedMatches: skippedMatches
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
