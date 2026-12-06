#if canImport(AppKit)
import AppKit
import ApplicationServices
import CoreGraphics
import ExpanderCore
import os

/// Listen-only session event tap. The callback only reads the key code, modifiers, and
/// Unicode string, then hops to `com.dnordgren.presto.inject`.
final class InputMonitor {
    private let gate: InjectionGate
    private let onEvent: (KeyEventInput) -> Void
    private let log = Logger(subsystem: "com.dnordgren.presto", category: "tap")
    private var machPort: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var running = false

    init(gate: InjectionGate, onEvent: @escaping (KeyEventInput) -> Void) {
        self.gate = gate
        self.onEvent = onEvent
    }

    var isRunning: Bool { running }

    func start() -> Bool {
        if running { return true }
        let mask = eventMask()
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: InputMonitor.tapCallback,
            userInfo: userInfo
        ) else {
            log.error("CGEvent.tapCreate failed. Input Monitoring permission is probably missing.")
            return false
        }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            log.error("CFMachPortCreateRunLoopSource failed")
            return false
        }
        machPort = tap
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        running = true
        log.info("Event tap enabled")
        return true
    }

    func stop() {
        if let tap = machPort {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        machPort = nil
        runLoopSource = nil
        running = false
    }

    private static let tapCallback: CGEventTapCallBack = { _, type, event, userInfo in
        guard let userInfo else {
            return Unmanaged.passUnretained(event)
        }
        let monitor = Unmanaged<InputMonitor>.fromOpaque(userInfo).takeUnretainedValue()
        return monitor.handleTap(type: type, event: event)
    }

    private func handleTap(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = machPort {
                CGEvent.tapEnable(tap: tap, enable: true)
                log.info("Re-enabled event tap after \(type == .tapDisabledByTimeout ? "timeout" : "user input", privacy: .public)")
            }
            return Unmanaged.passUnretained(event)
        }

        if event.getIntegerValueField(.eventSourceUserData) == SyntheticEventTag.value {
            return Unmanaged.passUnretained(event)
        }
        // The tap is installed on the main run loop, so this does not see ordinary
        // user keys. It only drops a re-entrant delivery if `CGEvent.post` invokes
        // the callback off the main thread while a burst is in flight. Self-loop
        // prevention for events posted on the main thread is the tag check above.
        // UNVERIFIED on macOS: confirm a replacement that contains its own trigger
        // expands once and that this branch is not required for that.
        if gate.isInjecting && Thread.isMainThread == false {
            return Unmanaged.passUnretained(event)
        }

        let input = decode(type: type, event: event)
        onEvent(input)
        return Unmanaged.passUnretained(event)
    }

    private func decode(type: CGEventType, event: CGEvent) -> KeyEventInput {
        let mouse = type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown
        let flags = event.flags
        let keyCode = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        return KeyEventInput(
            keyCode: mouse ? 0 : keyCode,
            unicode: mouse ? "" : unicodeString(from: event),
            commandHeld: flags.contains(.maskCommand),
            controlHeld: flags.contains(.maskControl),
            mouseDown: mouse,
            now: Date()
        )
    }

    private func unicodeString(from event: CGEvent) -> String {
        let maxLength = 16
        var buffer = [UniChar](repeating: 0, count: maxLength)
        var length = 0
        return buffer.withUnsafeMutableBufferPointer { pointer in
            guard let base = pointer.baseAddress else { return "" }
            event.keyboardGetUnicodeString(
                maxStringLength: maxLength,
                actualStringLength: &length,
                unicodeString: base
            )
            guard length > 0 else { return "" }
            return String(utf16CodeUnits: base, count: length)
        }
    }

    private func eventMask() -> CGEventMask {
        // `.tapDisabledByTimeout` and `.tapDisabledByUserInput` are delivered even
        // when they are absent from the mask. Their raw values are 0xFFFFFFFE and
        // 0xFFFFFFFF, so folding them into the bit mask is not a meaningful bit.
        // `handleTap` still re-enables the tap when those types arrive.
        let types: [CGEventType] = [
            .keyDown,
            .leftMouseDown,
            .rightMouseDown,
            .otherMouseDown,
        ]
        return types.reduce(CGEventMask(0)) { mask, type in
            mask | (CGEventMask(1) << type.rawValue)
        }
    }
}
#endif
