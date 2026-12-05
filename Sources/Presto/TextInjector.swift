#if canImport(AppKit)
import AppKit
import CoreGraphics
import Darwin
import ExpanderCore
import os

/// Posts tagged synthetic key events on the injection queue. Never call this from the event-tap thread.
final class TextInjector {
    /// Lets the triggering keystroke land in the target app before the first backspace.
    /// The tap is listen-only, so this process cannot swallow that key.
    static let settleDelayMicroseconds: useconds_t = 8_000
    static let interKeyDelayMicroseconds: useconds_t = 2_000

    private let clipboard: ClipboardService
    private let gate: InjectionGate
    private let log = Logger(subsystem: "com.dnordgren.presto", category: "inject")

    init(clipboard: ClipboardService, gate: InjectionGate) {
        self.clipboard = clipboard
        self.gate = gate
    }

    func perform(_ command: ExpansionCommand, pasteRestoreDelayMs: Int) {
        gate.begin()
        releaseShiftIfHeld()
        usleep(TextInjector.settleDelayMicroseconds)
        repeatKey(MacKeyCode.backspace, times: command.backspaces)
        switch command.insertion {
        case .unicodeChunks(let chunks):
            for chunk in chunks where !chunk.isEmpty {
                postUnicode(chunk)
            }
        case .clipboard:
            pasteViaClipboard(command.renderedText, restoreDelayMs: pasteRestoreDelayMs)
        }
        if !command.reemitSeparator.isEmpty {
            postUnicode(command.reemitSeparator)
        }
        repeatKey(MacKeyCode.leftArrow, times: command.cursorBackSteps)
        gate.end()
    }

    func performUndo(_ command: UndoCommand) {
        gate.begin()
        releaseShiftIfHeld()
        usleep(TextInjector.settleDelayMicroseconds)
        repeatKey(MacKeyCode.backspace, times: command.additionalBackspaces)
        postUnicode(command.restoreText)
        gate.end()
    }

    private func pasteViaClipboard(_ text: String, restoreDelayMs: Int) {
        let snapshot = clipboard.snapshot()
        let postWrite = clipboard.writeString(text)
        postKey(MacKeyCode.letterV, flags: .maskCommand)
        // The sleep stays on the injection queue, never the tap thread.
        // End the gate first so a slow target app does not cause us to drop the
        // user's next real keystrokes for the whole restore delay. The restore
        // itself only touches the pasteboard.
        gate.end()
        let milliseconds = UInt32(min(max(0, restoreDelayMs), 60_000))
        if milliseconds > 0 {
            usleep(milliseconds * 1000)
        }
        gate.begin()
        let restored = clipboard.restore(snapshot, ifChangeCountEquals: postWrite)
        if !restored {
            log.info("Left the pasteboard alone because it changed during paste")
        }
    }

    private func releaseShiftIfHeld() {
        let state = CGEventSourceStateID.hidSystemState
        if CGEventSource.keyState(state, key: CGKeyCode(MacKeyCode.shift)) {
            postKeyUp(MacKeyCode.shift)
        }
        if CGEventSource.keyState(state, key: CGKeyCode(MacKeyCode.rightShift)) {
            postKeyUp(MacKeyCode.rightShift)
        }
    }

    private func repeatKey(_ keyCode: UInt16, times: Int) {
        guard times > 0 else { return }
        for _ in 0..<times {
            postKey(keyCode, flags: [])
        }
    }

    private func postKey(_ keyCode: UInt16, flags: CGEventFlags) {
        postKeyboard(keyCode: keyCode, keyDown: true, flags: flags, unicode: nil)
        postKeyboard(keyCode: keyCode, keyDown: false, flags: flags, unicode: nil)
        usleep(TextInjector.interKeyDelayMicroseconds)
    }

    private func postKeyUp(_ keyCode: UInt16) {
        postKeyboard(keyCode: keyCode, keyDown: false, flags: [], unicode: nil)
    }

    private func postUnicode(_ text: String) {
        postKeyboard(keyCode: 0, keyDown: true, flags: [], unicode: text)
        postKeyboard(keyCode: 0, keyDown: false, flags: [], unicode: text)
        usleep(TextInjector.interKeyDelayMicroseconds)
    }

    private func postKeyboard(keyCode: UInt16, keyDown: Bool, flags: CGEventFlags, unicode: String?) {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let event = CGEvent(
            keyboardEventSource: source,
            virtualKey: CGKeyCode(keyCode),
            keyDown: keyDown
        ) else {
            return
        }
        event.flags = flags
        if let unicode {
            let units = Array(unicode.utf16)
            units.withUnsafeBufferPointer { buffer in
                guard let base = buffer.baseAddress else { return }
                event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: base)
            }
        }
        event.setIntegerValueField(.eventSourceUserData, value: SyntheticEventTag.value)
        event.post(tap: .cghidEventTap)
    }
}
#endif
