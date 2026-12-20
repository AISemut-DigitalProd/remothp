import Foundation
import AppKit

/// Android KeyEvent keycodes and metastate flags mapped from macOS NSEvent virtual key codes.
public enum AndroidKeycode {
    // Navigation & system keys
    public static let home: UInt32 = 3
    public static let back: UInt32 = 4
    public static let dpadUp: UInt32 = 19
    public static let dpadDown: UInt32 = 20
    public static let dpadLeft: UInt32 = 21
    public static let dpadRight: UInt32 = 22
    public static let volumeUp: UInt32 = 24
    public static let volumeDown: UInt32 = 25
    public static let power: UInt32 = 26
    public static let tab: UInt32 = 61
    public static let space: UInt32 = 62
    public static let enter: UInt32 = 66
    public static let del: UInt32 = 67         // Backspace
    public static let escape: UInt32 = 111
    public static let forwardDel: UInt32 = 112
    public static let pageUp: UInt32 = 92
    public static let pageDown: UInt32 = 93
    public static let moveHome: UInt32 = 122
    public static let moveEnd: UInt32 = 123
    public static let appSwitch: UInt32 = 187  // Recents

    // Letters (subset used for shortcuts)
    public static let keyA: UInt32 = 29
    public static let keyC: UInt32 = 31
    public static let keyV: UInt32 = 50
    public static let keyX: UInt32 = 52
    public static let keyZ: UInt32 = 54

    // Android AMETA_* flags
    public static let metaShiftOn: UInt32 = 0x1
    public static let metaAltOn: UInt32 = 0x2
    public static let metaCtrlOn: UInt32 = 0x1000

    /// Maps macOS virtual keyCode to Android keycode for non-printable / control keys.
    public static func mapSpecialKey(macKeyCode: UInt16) -> UInt32? {
        switch macKeyCode {
        case 36, 76: return enter       // Return, Keypad Enter
        case 48: return tab             // Tab
        case 51: return del             // Backspace
        case 53: return escape          // Escape
        case 117: return forwardDel     // Forward Delete
        case 123: return dpadLeft       // Left Arrow
        case 124: return dpadRight      // Right Arrow
        case 125: return dpadDown       // Down Arrow
        case 126: return dpadUp         // Up Arrow
        case 115: return moveHome       // Home
        case 119: return moveEnd        // End
        case 116: return pageUp         // Page Up
        case 121: return pageDown       // Page Down
        default: return nil
        }
    }

    public static func metaState(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var meta: UInt32 = 0
        if flags.contains(.shift) { meta |= metaShiftOn }
        if flags.contains(.control) { meta |= metaCtrlOn }
        if flags.contains(.option) { meta |= metaAltOn }
        return meta
    }
}
