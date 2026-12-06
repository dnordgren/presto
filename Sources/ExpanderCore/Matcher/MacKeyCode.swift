import Foundation

/// Virtual key codes from HIToolbox/Events.h. Shared so the reset policy can be tested on Linux.
public enum MacKeyCode {
    public static let backspace: UInt16 = 0x33
    public static let forwardDelete: UInt16 = 0x75
    public static let leftArrow: UInt16 = 0x7B
    public static let rightArrow: UInt16 = 0x7C
    public static let downArrow: UInt16 = 0x7D
    public static let upArrow: UInt16 = 0x7E
    public static let home: UInt16 = 0x73
    public static let end: UInt16 = 0x77
    public static let pageUp: UInt16 = 0x74
    public static let pageDown: UInt16 = 0x79
    public static let escape: UInt16 = 0x35
    public static let letterV: UInt16 = 0x09
    public static let shift: UInt16 = 0x38
    public static let rightShift: UInt16 = 0x3C
    public static let control: UInt16 = 0x3B
    public static let rightControl: UInt16 = 0x3E
    public static let option: UInt16 = 0x3A
    public static let rightOption: UInt16 = 0x3D
    public static let command: UInt16 = 0x37
    public static let rightCommand: UInt16 = 0x36
    public static let capsLock: UInt16 = 0x39
    public static let function: UInt16 = 0x3F

    public static func isNavigation(_ keyCode: UInt16) -> Bool {
        switch keyCode {
        case forwardDelete, leftArrow, rightArrow, downArrow, upArrow, home, end, pageUp, pageDown, escape:
            return true
        default:
            return false
        }
    }

    public static func isModifierOnly(_ keyCode: UInt16) -> Bool {
        switch keyCode {
        case shift, rightShift, control, rightControl, option, rightOption, command, rightCommand, capsLock, function:
            return true
        default:
            return false
        }
    }
}

public struct KeyEventInput: Equatable, Sendable {
    public var keyCode: UInt16
    public var unicode: String
    public var commandHeld: Bool
    public var controlHeld: Bool
    public var mouseDown: Bool
    public var now: Date

    public init(
        keyCode: UInt16,
        unicode: String,
        commandHeld: Bool,
        controlHeld: Bool,
        mouseDown: Bool,
        now: Date
    ) {
        self.keyCode = keyCode
        self.unicode = unicode
        self.commandHeld = commandHeld
        self.controlHeld = controlHeld
        self.mouseDown = mouseDown
        self.now = now
    }
}
