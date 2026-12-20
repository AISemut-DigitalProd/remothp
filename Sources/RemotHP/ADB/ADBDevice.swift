import Foundation

public enum ADBDeviceState: String, Codable, Equatable, Sendable {
    case device
    case unauthorized
    case offline
    case recovery
    case sideload
    case unknown

    public var displayLabel: String {
        switch self {
        case .device: return "Ready"
        case .unauthorized: return "Unauthorized"
        case .offline: return "Offline"
        case .recovery: return "Recovery"
        case .sideload: return "Sideload"
        case .unknown: return "Unknown"
        }
    }

    public var guidanceMessage: String? {
        switch self {
        case .unauthorized:
            return "Tap \"Allow USB debugging\" on your Android phone screen, then check \"Always allow from this computer\"."
        case .offline:
            return "Device is offline. Unplug and reconnect the USB cable, or toggle USB Debugging off/on."
        case .recovery, .sideload:
            return "Device is not booted into Android OS."
        case .device, .unknown:
            return nil
        }
    }
}

public struct ADBDevice: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let serial: String
    public let state: ADBDeviceState
    public let model: String?
    public let product: String?
    public let deviceName: String?
    public let transportId: String?

    public init(
        serial: String,
        state: ADBDeviceState,
        model: String? = nil,
        product: String? = nil,
        deviceName: String? = nil,
        transportId: String? = nil
    ) {
        self.id = serial
        self.serial = serial
        self.state = state
        self.model = model
        self.product = product
        self.deviceName = deviceName
        self.transportId = transportId
    }

    public var isWireless: Bool {
        serial.contains(":") || serial.contains("._adb-tls-connect._tcp")
    }

    public var displayName: String {
        if let model = model, !model.isEmpty {
            return model.replacingOccurrences(of: "_", with: " ")
        }
        return serial
    }

    public var connectionBadge: String {
        isWireless ? "Wi-Fi" : "USB"
    }
}

public enum ADBError: LocalizedError, Sendable {
    case adbNotFound
    case scrcpyServerNotFound
    case commandFailed(command: String, exitCode: Int32, stderr: String)
    case deviceNotReady(ADBDevice)
    case invalidAddress(String)

    public var errorDescription: String? {
        switch self {
        case .adbNotFound:
            return "ADB binary not found. Install Android Platform Tools (brew install --cask android-platform-tools) or set a custom path."
        case .scrcpyServerNotFound:
            return "scrcpy-server binary not found. Ensure the bundled server exists or configure a custom path."
        case let .commandFailed(command, exitCode, stderr):
            let detail = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return detail.isEmpty
                ? "ADB command failed (\(exitCode)): \(command)"
                : "ADB error (\(exitCode)): \(detail)"
        case let .deviceNotReady(device):
            return device.state.guidanceMessage ?? "Device \(device.displayName) is not ready (\(device.state.rawValue))."
        case let .invalidAddress(addr):
            return "Invalid IP:Port address: \(addr)"
        }
    }
}
