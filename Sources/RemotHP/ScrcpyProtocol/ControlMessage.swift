import Foundation

/// Binary encoders for scrcpy v3.1 client-to-device control messages.
public enum ControlMessage {
    public static let pointerIDGenericFinger: UInt64 = 0xFFFF_FFFF_FFFF_FFFE

    public enum KeyAction: UInt8, Sendable {
        case down = 0
        case up = 1
    }

    public enum TouchAction: UInt8, Sendable {
        case down = 0
        case up = 1
        case move = 2
    }

    public enum CopyKey: UInt8, Sendable {
        case none = 0
        case copy = 1
        case cut = 2
    }

    /// Type 0: INJECT_KEYCODE (14 bytes)
    public static func injectKeycode(
        action: KeyAction,
        keycode: UInt32,
        repeatCount: UInt32 = 0,
        metaState: UInt32 = 0
    ) -> Data {
        var data = Data(capacity: 14)
        data.append(0)
        data.append(action.rawValue)
        appendBE(&data, keycode)
        appendBE(&data, repeatCount)
        appendBE(&data, metaState)
        return data
    }

    /// Type 1: INJECT_TEXT (5 + UTF-8 length bytes)
    public static func injectText(_ text: String) -> Data {
        let utf8 = Data(text.utf8.prefix(300))
        var data = Data(capacity: 5 + utf8.count)
        data.append(1)
        appendBE(&data, UInt32(utf8.count))
        data.append(utf8)
        return data
    }

    /// Type 2: INJECT_TOUCH_EVENT (32 bytes)
    public static func injectTouch(
        action: TouchAction,
        pointerId: UInt64 = pointerIDGenericFinger,
        x: Int32,
        y: Int32,
        screenWidth: UInt16,
        screenHeight: UInt16,
        pressure: Float,
        actionButton: UInt32 = 1,
        buttons: UInt32 = 1
    ) -> Data {
        var data = Data(capacity: 32)
        data.append(2)
        data.append(action.rawValue)
        appendBE(&data, pointerId)
        appendBE(&data, x)
        appendBE(&data, y)
        appendBE(&data, screenWidth)
        appendBE(&data, screenHeight)
        let clamped = max(0.0, min(1.0, pressure))
        let fixedPressure = UInt16(clamped * Float(UInt16.max))
        appendBE(&data, fixedPressure)
        appendBE(&data, actionButton)
        appendBE(&data, buttons)
        return data
    }

    /// Type 3: INJECT_SCROLL_EVENT (21 bytes)
    public static func injectScroll(
        x: Int32,
        y: Int32,
        screenWidth: UInt16,
        screenHeight: UInt16,
        hScroll: Float,
        vScroll: Float,
        buttons: UInt32 = 0
    ) -> Data {
        var data = Data(capacity: 21)
        data.append(3)
        appendBE(&data, x)
        appendBE(&data, y)
        appendBE(&data, screenWidth)
        appendBE(&data, screenHeight)
        appendBE(&data, floatToSignedFixed16(hScroll))
        appendBE(&data, floatToSignedFixed16(vScroll))
        appendBE(&data, buttons)
        return data
    }

    /// Type 4: BACK_OR_SCREEN_ON (2 bytes)
    public static func backOrScreenOn(action: KeyAction) -> Data {
        Data([4, action.rawValue])
    }

    /// Type 8: GET_CLIPBOARD (2 bytes)
    public static func getClipboard(copyKey: CopyKey) -> Data {
        Data([8, copyKey.rawValue])
    }

    /// Type 9: SET_CLIPBOARD (14 + UTF-8 length bytes)
    public static func setClipboard(_ text: String, paste: Bool, sequence: UInt64 = 1) -> Data {
        let utf8 = Data(text.utf8.prefix(262_144))
        var data = Data(capacity: 14 + utf8.count)
        data.append(9)
        appendBE(&data, sequence)
        data.append(paste ? 1 : 0)
        appendBE(&data, UInt32(utf8.count))
        data.append(utf8)
        return data
    }

    /// Type 10: SET_DISPLAY_POWER (2 bytes: 0 = turn physical screen off while mirroring, 1 = turn on)
    public static func setDisplayPower(on: Bool) -> Data {
        Data([10, on ? 1 : 0])
    }

    /// Type 11: ROTATE_DEVICE (1 byte)
    public static func rotateDevice() -> Data {
        Data([11])
    }

    // MARK: - Helpers

    private static func floatToSignedFixed16(_ value: Float) -> Int16 {
        let clamped = max(-1.0, min(1.0, value))
        if clamped >= 1.0 { return Int16.max }
        if clamped <= -1.0 { return Int16.min }
        return Int16(clamped * Float(Int16.max))
    }

    private static func appendBE<T: FixedWidthInteger>(_ data: inout Data, _ value: T) {
        var be = value.bigEndian
        withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
    }
}
