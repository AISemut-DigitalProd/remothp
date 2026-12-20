import Foundation
import AppKit

public enum InputTransportMode: Equatable, Sendable {
    case scrcpy
    case companion
}

/// Translates macOS mouse, trackpad scroll, and keyboard events into scrcpy binary or Companion JSON control messages.
@MainActor
public final class InputHandler {
    public var transportMode: InputTransportMode = .scrcpy

    private let sendScrcpy: (Data) -> Void
    private let sendCompanion: (Data) -> Void
    private let videoSizeProvider: () -> CGSize
    private var clipboardSeq: UInt64 = 1

    public init(
        videoSizeProvider: @escaping () -> CGSize,
        sendScrcpy: @escaping (Data) -> Void,
        sendCompanion: @escaping (Data) -> Void
    ) {
        self.videoSizeProvider = videoSizeProvider
        self.sendScrcpy = sendScrcpy
        self.sendCompanion = sendCompanion
    }

    private func emitCompanion(_ dict: [String: Any]) {
        if let data = CompanionProtocol.encodeControl(dict) {
            sendCompanion(data)
        }
    }

    // MARK: - Mouse / Touch / Swipe

    public func handleMouseEvent(_ event: NSEvent, localPoint: CGPoint, in viewBounds: CGRect) {
        if event.type == .rightMouseDown {
            switch transportMode {
            case .scrcpy:
                sendScrcpy(ControlMessage.backOrScreenOn(action: .down))
            case .companion:
                emitCompanion(["t": "nav", "k": "back"])
            }
            return
        }
        if event.type == .rightMouseUp {
            if transportMode == .scrcpy {
                sendScrcpy(ControlMessage.backOrScreenOn(action: .up))
            }
            return
        }

        guard let coords = mapPoint(localPoint: localPoint, in: viewBounds) else { return }

        let action: ControlMessage.TouchAction
        let pressure: Float
        let buttons: UInt32

        switch event.type {
        case .leftMouseDown:
            action = .down
            pressure = 1.0
            buttons = 1
        case .leftMouseDragged:
            action = .move
            pressure = 1.0
            buttons = 1
        case .leftMouseUp:
            action = .up
            pressure = 0.0
            buttons = 0
        default:
            return
        }

        switch transportMode {
        case .scrcpy:
            let msg = ControlMessage.injectTouch(
                action: action,
                x: coords.x,
                y: coords.y,
                screenWidth: coords.width,
                screenHeight: coords.height,
                pressure: pressure,
                actionButton: 1,
                buttons: buttons
            )
            sendScrcpy(msg)

        case .companion:
            emitCompanion([
                "t": "touch",
                "a": Int(action.rawValue),
                "x": Int(coords.x),
                "y": Int(coords.y),
                "w": Int(coords.width),
                "h": Int(coords.height)
            ])
        }
    }

    // MARK: - Scroll (Mouse Wheel & Trackpad)

    public func handleScrollEvent(_ event: NSEvent, localPoint: CGPoint, in viewBounds: CGRect) {
        guard let coords = mapPoint(localPoint: localPoint, in: viewBounds) else { return }

        switch transportMode {
        case .scrcpy:
            let scale: Float = event.hasPreciseScrollingDeltas ? 0.035 : 0.25
            let dx = max(-1.0, min(1.0, Float(event.scrollingDeltaX) * scale))
            let dy = max(-1.0, min(1.0, Float(event.scrollingDeltaY) * scale))
            guard abs(dx) > 0.001 || abs(dy) > 0.001 else { return }

            let msg = ControlMessage.injectScroll(
                x: coords.x,
                y: coords.y,
                screenWidth: coords.width,
                screenHeight: coords.height,
                hScroll: dx,
                vScroll: dy
            )
            sendScrcpy(msg)

        case .companion:
            let dx = Int(round(event.scrollingDeltaX * (event.hasPreciseScrollingDeltas ? 3.0 : 28.0)))
            let dy = Int(round(event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 3.0 : 28.0)))
            guard abs(dx) > 2 || abs(dy) > 2 else { return }
            emitCompanion([
                "t": "scroll",
                "x": Int(coords.x),
                "y": Int(coords.y),
                "dx": dx,
                "dy": dy,
                "w": Int(coords.width),
                "h": Int(coords.height)
            ])
        }
    }

    // MARK: - Keyboard & macOS Shortcuts (Cmd+C / Cmd+V / Cmd+X / Cmd+A)

    public func handleKeyEvent(_ event: NSEvent) -> Bool {
        let isDown = (event.type == .keyDown)
        let action: ControlMessage.KeyAction = isDown ? .down : .up
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if mods.contains(.command) {
            guard isDown else { return true }
            let char = event.charactersIgnoringModifiers?.lowercased() ?? ""
            switch char {
            case "c":
                if transportMode == .scrcpy {
                    sendScrcpy(ControlMessage.getClipboard(copyKey: .copy))
                } else {
                    emitCompanion(["t": "key", "k": "copy"])
                }
                return true
            case "x":
                if transportMode == .scrcpy {
                    sendScrcpy(ControlMessage.getClipboard(copyKey: .cut))
                } else {
                    emitCompanion(["t": "key", "k": "cut"])
                }
                return true
            case "v":
                if let text = NSPasteboard.general.string(forType: .string), !text.isEmpty {
                    if transportMode == .scrcpy {
                        clipboardSeq &+= 1
                        sendScrcpy(ControlMessage.setClipboard(text, paste: true, sequence: clipboardSeq))
                    } else {
                        emitCompanion(["t": "clipboard", "s": text, "paste": true])
                    }
                }
                return true
            case "a":
                if transportMode == .scrcpy {
                    sendKeyPress(keycode: AndroidKeycode.keyA, metaState: AndroidKeycode.metaCtrlOn)
                } else {
                    emitCompanion(["t": "key", "k": "select_all"])
                }
                return true
            case "z":
                if transportMode == .scrcpy {
                    sendKeyPress(keycode: AndroidKeycode.keyZ, metaState: AndroidKeycode.metaCtrlOn)
                }
                return true
            case "q":
                return false
            default:
                return false
            }
        }

        if let androidKey = AndroidKeycode.mapSpecialKey(macKeyCode: event.keyCode) {
            switch transportMode {
            case .scrcpy:
                let meta = AndroidKeycode.metaState(from: mods)
                let repeatCount: UInt32 = event.isARepeat ? 1 : 0
                sendScrcpy(ControlMessage.injectKeycode(
                    action: action,
                    keycode: androidKey,
                    repeatCount: repeatCount,
                    metaState: meta
                ))
            case .companion:
                if isDown {
                    switch androidKey {
                    case AndroidKeycode.enter: emitCompanion(["t": "key", "k": "enter"])
                    case AndroidKeycode.del: emitCompanion(["t": "key", "k": "backspace"])
                    case AndroidKeycode.escape: emitCompanion(["t": "nav", "k": "back"])
                    default: break
                    }
                }
            }
            return true
        }

        if isDown, let chars = event.characters, !chars.isEmpty {
            let filtered = chars.filter { !$0.isNewline && $0 != "\u{7F}" }
            if !filtered.isEmpty {
                switch transportMode {
                case .scrcpy:
                    sendScrcpy(ControlMessage.injectText(filtered))
                case .companion:
                    emitCompanion(["t": "text", "s": filtered])
                }
                return true
            }
        }

        return true
    }

    // MARK: - Navigation Bar Actions

    public func sendBack() {
        switch transportMode {
        case .scrcpy:
            sendScrcpy(ControlMessage.backOrScreenOn(action: .down))
            sendScrcpy(ControlMessage.backOrScreenOn(action: .up))
        case .companion:
            emitCompanion(["t": "nav", "k": "back"])
        }
    }

    public func sendHome() {
        switch transportMode {
        case .scrcpy:
            sendKeyPress(keycode: AndroidKeycode.home)
        case .companion:
            emitCompanion(["t": "nav", "k": "home"])
        }
    }

    public func sendRecents() {
        switch transportMode {
        case .scrcpy:
            sendKeyPress(keycode: AndroidKeycode.appSwitch)
        case .companion:
            emitCompanion(["t": "nav", "k": "recents"])
        }
    }

    public func sendRotate() {
        switch transportMode {
        case .scrcpy:
            sendScrcpy(ControlMessage.rotateDevice())
        case .companion:
            emitCompanion(["t": "rotate"])
        }
    }

    /// Turns the physical Android screen off/on (Pro Mode / scrcpy) or toggles 1% ultra-dim standby (Easy Mode / Companion).
    public func setDisplayPower(on: Bool) {
        switch transportMode {
        case .scrcpy:
            sendScrcpy(ControlMessage.setDisplayPower(on: on))
        case .companion:
            emitCompanion(["t": "screen_dim", "on": !on])
        }
    }

    private func sendKeyPress(keycode: UInt32, metaState: UInt32 = 0) {
        sendScrcpy(ControlMessage.injectKeycode(action: .down, keycode: keycode, metaState: metaState))
        sendScrcpy(ControlMessage.injectKeycode(action: .up, keycode: keycode, metaState: metaState))
    }

    // MARK: - Coordinate Mapping (macOS AppKit bottom-left -> Android top-left)

    private struct MappedPoint {
        let x: Int32
        let y: Int32
        let width: UInt16
        let height: UInt16
    }

    private func mapPoint(localPoint: CGPoint, in viewBounds: CGRect) -> MappedPoint? {
        let videoSize = videoSizeProvider()
        guard videoSize.width > 0, videoSize.height > 0,
              viewBounds.width > 0, viewBounds.height > 0 else {
            return nil
        }

        let localX = localPoint.x
        let localY = localPoint.y

        let videoAspect = videoSize.width / videoSize.height
        let viewAspect = viewBounds.width / viewBounds.height

        let fittedRect: CGRect
        if viewAspect > videoAspect {
            let h = viewBounds.height
            let w = h * videoAspect
            fittedRect = CGRect(x: (viewBounds.width - w) / 2, y: 0, width: w, height: h)
        } else {
            let w = viewBounds.width
            let h = w / videoAspect
            fittedRect = CGRect(x: 0, y: (viewBounds.height - h) / 2, width: w, height: h)
        }

        let normX = max(0.0, min(1.0, (localX - fittedRect.minX) / fittedRect.width))
        let normY = max(0.0, min(1.0, 1.0 - (localY - fittedRect.minY) / fittedRect.height))

        let devW = UInt16(clamping: Int(videoSize.width))
        let devH = UInt16(clamping: Int(videoSize.height))
        let devX = Int32(round(normX * Double(videoSize.width)))
        let devY = Int32(round(normY * Double(videoSize.height)))

        return MappedPoint(
            x: max(0, min(Int32(devW) - 1, devX)),
            y: max(0, min(Int32(devH) - 1, devY)),
            width: devW,
            height: devH
        )
    }
}
