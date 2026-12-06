import Foundation

public struct ExpansionCommand: Equatable, Sendable {
    public var backspaces: Int
    public var insertion: InjectionMethod
    public var renderedText: String
    /// Retyped after the replacement so a word-terminator the user already pressed is kept.
    public var reemitSeparator: String
    /// Left-arrow count after insertion. Includes one extra step when a separator was retyped
    /// and the cursor marker sits inside the replacement.
    public var cursorBackSteps: Int
    public var warnings: [String]

    public init(
        backspaces: Int,
        insertion: InjectionMethod,
        renderedText: String,
        reemitSeparator: String,
        cursorBackSteps: Int,
        warnings: [String]
    ) {
        self.backspaces = backspaces
        self.insertion = insertion
        self.renderedText = renderedText
        self.reemitSeparator = reemitSeparator
        self.cursorBackSteps = cursorBackSteps
        self.warnings = warnings
    }
}

public struct UndoCommand: Equatable, Sendable {
    /// Backspaces still to send. The user's own Backspace already deleted one grapheme
    /// because the event tap is listen-only and cannot swallow it.
    public var additionalBackspaces: Int
    public var restoreText: String

    public init(additionalBackspaces: Int, restoreText: String) {
        self.additionalBackspaces = additionalBackspaces
        self.restoreText = restoreText
    }
}

public enum SessionAction: Equatable, Sendable {
    case none
    case expand(ExpansionCommand)
    case undo(UndoCommand)
}

private struct LastExpansion {
    var triggerText: String
    var replacementGraphemeCount: Int
    var trailingSeparator: Bool
    var timestamp: Date
}

/// Applies key policy, the rolling buffer, matching, rendering, and undo bookkeeping.
/// The macOS tap thread only forwards a `KeyEventInput` onto this type.
public final class ExpanderSession {
    public static let defaultUndoWindow: TimeInterval = 2

    private var config: LoadedConfig
    private var renderer: TemplateRenderer
    private var buffer: RollingBuffer
    private var lastExpansion: LastExpansion?
    private let undoWindow: TimeInterval
    private let keystrokeSequencer: KeystrokeSequencer?
    /// Buffer contents from before the expansion most recently committed and not yet injected.
    private var uninjectedSnapshot: String?

    public private(set) var userPaused: Bool = false
    public private(set) var captureSuppressed: Bool = false
    public private(set) var frontBundleID: String?

    public init(
        config: LoadedConfig,
        renderer: TemplateRenderer,
        undoWindow: TimeInterval = ExpanderSession.defaultUndoWindow,
        bufferCapacity: Int = RollingBuffer.defaultCapacity,
        keystrokeSequencer: KeystrokeSequencer? = nil
    ) {
        self.config = config
        self.renderer = renderer
        self.undoWindow = undoWindow
        self.buffer = RollingBuffer(capacity: bufferCapacity)
        self.keystrokeSequencer = keystrokeSequencer
    }

    public var bufferContent: String { buffer.content }

    public func replaceConfig(_ config: LoadedConfig) {
        self.config = config
    }

    public func setUserPaused(_ paused: Bool) {
        userPaused = paused
        if paused {
            buffer.clear()
            lastExpansion = nil
        }
    }

    public func setCaptureSuppressed(_ suppressed: Bool) {
        if suppressed && !captureSuppressed {
            buffer.clear()
            lastExpansion = nil
        }
        captureSuppressed = suppressed
    }

    public func noteFrontApp(_ bundleID: String?) {
        if bundleID != frontBundleID {
            frontBundleID = bundleID
            buffer.clear()
            lastExpansion = nil
        }
    }

    /// Call when injection of an expansion finishes so the undo window starts from the
    /// moment the replacement is on screen, not from the key that triggered it.
    public func noteInjectionFinished(at date: Date) {
        uninjectedSnapshot = nil
        lastExpansion?.timestamp = date
    }

    /// Drop an expansion that was committed but not injected, restoring the buffer
    /// to the text the user had actually typed. Used when keystrokes arrive while a
    /// slow shell variable is rendering.
    public func rollbackUninjectedExpansion() {
        guard let snapshot = uninjectedSnapshot else { return }
        buffer.clear()
        buffer.append(contentsOf: snapshot)
        lastExpansion = nil
        uninjectedSnapshot = nil
    }

    public func handle(_ event: KeyEventInput, sequence: UInt64? = nil) -> SessionAction {
        uninjectedSnapshot = nil
        if shouldIgnoreInput {
            if isReset(event) {
                buffer.clear()
                lastExpansion = nil
            }
            return .none
        }

        if isReset(event) {
            buffer.clear()
            lastExpansion = nil
            return .none
        }

        if event.keyCode == MacKeyCode.backspace {
            return handleBackspace(at: event.now)
        }

        if MacKeyCode.isModifierOnly(event.keyCode) || event.unicode.isEmpty {
            return .none
        }

        lastExpansion = nil
        for character in event.unicode {
            buffer.append(character)
        }
        return attemptMatch(at: event.now, sequence: sequence)
    }

    private var shouldIgnoreInput: Bool {
        if userPaused || captureSuppressed {
            return true
        }
        if let frontBundleID, config.settings.disabledApps.contains(frontBundleID) {
            return true
        }
        return false
    }

    private func isReset(_ event: KeyEventInput) -> Bool {
        if event.mouseDown || event.commandHeld || event.controlHeld {
            return true
        }
        return MacKeyCode.isNavigation(event.keyCode)
    }

    private func handleBackspace(at now: Date) -> SessionAction {
        if config.settings.undoBackspace, let last = lastExpansion, now.timeIntervalSince(last.timestamp) <= undoWindow {
            let additional: Int
            if last.trailingSeparator {
                additional = last.replacementGraphemeCount
            } else {
                additional = max(0, last.replacementGraphemeCount - 1)
            }
            let restore = last.triggerText
            let drop = last.replacementGraphemeCount + (last.trailingSeparator ? 1 : 0)
            buffer.removeLast(drop)
            buffer.append(contentsOf: restore)
            lastExpansion = nil
            return .undo(UndoCommand(additionalBackspaces: additional, restoreText: restore))
        }
        buffer.popLast()
        lastExpansion = nil
        return .none
    }

    private func attemptMatch(at now: Date, sequence: UInt64?) -> SessionAction {
        guard let hit = config.index.match(in: buffer, separators: config.settings.wordSeparators) else {
            return .none
        }
        let rendered = renderer.render(
            template: hit.rule.replace,
            locals: hit.rule.vars,
            globals: config.globalVars,
            timeoutMs: config.settings.shellTimeoutMs,
            caseStyle: hit.caseStyle
        )
        // Keys that arrived while a shell variable was running are already in the
        // target app. Leave the trigger in the buffer so those queued events append
        // to it instead of backspacing the user's new text.
        if expansionIsStale(sequence) {
            return .none
        }
        let snapshot = buffer.content
        let separatorCount = hit.preservedSeparator == nil ? 0 : 1
        buffer.removeLast(hit.typedTrigger.count + separatorCount)

        let markerSteps = rendered.cursorBackSteps
        if markerSteps > 0 {
            buffer.clear()
        } else {
            buffer.append(contentsOf: rendered.text)
            if let separator = hit.preservedSeparator {
                buffer.append(separator)
            }
        }

        var cursor = markerSteps
        if hit.preservedSeparator != nil && cursor > 0 {
            cursor += 1
        }

        uninjectedSnapshot = snapshot
        let recordUndo = config.settings.undoBackspace && markerSteps == 0 && !rendered.text.isEmpty
        if recordUndo {
            lastExpansion = LastExpansion(
                triggerText: hit.typedTrigger,
                replacementGraphemeCount: rendered.text.count,
                trailingSeparator: hit.preservedSeparator != nil,
                timestamp: now
            )
        } else {
            lastExpansion = nil
        }

        let separatorText = hit.preservedSeparator.map(String.init) ?? ""
        return .expand(
            ExpansionCommand(
                backspaces: hit.typedTrigger.count + separatorCount,
                insertion: InjectionPlanner.plan(
                    text: rendered.text,
                    threshold: config.settings.clipboardThreshold
                ),
                renderedText: rendered.text,
                reemitSeparator: separatorText,
                cursorBackSteps: cursor,
                warnings: rendered.warnings
            )
        )
    }

    private func expansionIsStale(_ sequence: UInt64?) -> Bool {
        guard let sequence, let keystrokeSequencer else { return false }
        return keystrokeSequencer.current() != sequence
    }
}
