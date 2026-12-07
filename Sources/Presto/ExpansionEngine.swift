#if canImport(AppKit)
import ExpanderCore
import Foundation
import os

struct ExpansionStatus: Sendable {
    var matchCount: Int
    var errorMessage: String?
    var skippedMatches: Int
}

/// Owns the injection queue and every value that queue mutates.
/// `AppDelegate` is main-actor isolated because `NSApplicationDelegate` is.
/// Keeping the session, injector, and config store here avoids crossing that
/// actor from `injectQueue`. The queue is the confinement; the class is
/// `@unchecked Sendable` so the tap thread can enqueue onto it.
final class ExpansionEngine: @unchecked Sendable {
    let gate = InjectionGate()

    private let queue = DispatchQueue(label: "com.dnordgren.presto.inject")
    private let sequencer = KeystrokeSequencer()
    private let clipboard = ClipboardService()
    private let store = ConfigStore()
    private let session: ExpanderSession
    private let injector: TextInjector
    private let log = Logger(subsystem: "com.dnordgren.presto", category: "app")
    private let statusLock = NSLock()
    private var statusHandler: (@Sendable (ExpansionStatus) -> Void)?

    init() {
        let shell = ProcessShellRunner()
        let renderer = TemplateRenderer(clipboard: clipboard, shell: shell)
        session = ExpanderSession(
            config: store.snapshot,
            renderer: renderer,
            keystrokeSequencer: sequencer
        )
        injector = TextInjector(clipboard: clipboard, gate: gate)
    }

    func setStatusHandler(_ handler: @escaping @Sendable (ExpansionStatus) -> Void) {
        statusLock.lock()
        statusHandler = handler
        statusLock.unlock()
    }

    /// Called on the event-tap thread. Bumps the sequence before the hop so a
    /// render already running on `queue` can see that newer input exists.
    func enqueueInput(_ input: KeyEventInput) {
        let sequence: UInt64?
        if invalidatesInFlightExpansion(input) {
            sequence = sequencer.bump()
        } else {
            sequence = nil
        }
        queue.async { [self] in
            self.handle(input, sequence: sequence)
        }
    }

    func noteFrontApp(_ bundleID: String?) {
        sequencer.bump()
        queue.async { [self] in
            self.session.noteFrontApp(bundleID)
        }
    }

    func setCaptureSuppressed(_ suppressed: Bool) {
        sequencer.bump()
        queue.async { [self] in
            self.session.setCaptureSuppressed(suppressed)
        }
    }

    func setUserPaused(_ paused: Bool) {
        sequencer.bump()
        queue.async { [self] in
            self.session.setUserPaused(paused)
        }
    }

    func reload(from directory: URL) {
        sequencer.bump()
        DispatchQueue.global(qos: .utility).async { [self] in
            let result = ConfigLoader.load(from: directory)
            self.queue.async {
                self.apply(result)
            }
        }
    }

    private func invalidatesInFlightExpansion(_ input: KeyEventInput) -> Bool {
        if input.mouseDown || input.commandHeld || input.controlHeld {
            return true
        }
        if MacKeyCode.isModifierOnly(input.keyCode) && input.unicode.isEmpty {
            return false
        }
        return true
    }

    private func handle(_ input: KeyEventInput, sequence: UInt64?) {
        let action = session.handle(input, sequence: sequence)
        switch action {
        case .none:
            break
        case .expand(let command):
            if let sequence, sequencer.current() != sequence {
                session.rollbackUninjectedExpansion()
                log.error("Skipped expansion because input arrived while it was rendering")
                return
            }
            for warning in command.warnings {
                log.error("Expansion warning: \(warning, privacy: .public)")
            }
            let delay = store.snapshot.settings.pasteRestoreDelayMs
            let injected = injector.perform(command, pasteRestoreDelayMs: delay) {
                guard let sequence else { return false }
                return self.sequencer.current() != sequence
            }
            if !injected {
                session.rollbackUninjectedExpansion()
                log.error("Skipped expansion because input arrived during settle window")
                return
            }
            session.noteInjectionFinished(at: Date())
        case .undo(let command):
            injector.performUndo(command)
        }
    }

    private func apply(_ result: Result<LoadedConfig, ConfigLoadError>) {
        let outcome = store.apply(result)
        let snapshot = store.snapshot
        if outcome.applied {
            session.replaceConfig(snapshot)
            for warning in snapshot.warnings {
                log.warning("\(warning, privacy: .public)")
            }
        } else {
            log.error("Config reload rejected: \(outcome.errorMessage ?? "unknown", privacy: .public)")
        }
        emit(
            ExpansionStatus(
                matchCount: outcome.matchCount,
                errorMessage: outcome.applied ? nil : outcome.errorMessage,
                skippedMatches: snapshot.warnings.count
            )
        )
    }

    private func emit(_ status: ExpansionStatus) {
        statusLock.lock()
        let handler = statusHandler
        statusLock.unlock()
        handler?(status)
    }
}
#endif
