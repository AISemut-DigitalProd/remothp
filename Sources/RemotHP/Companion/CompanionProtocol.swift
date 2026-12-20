import Foundation

/// Wire protocol shared between RemotHP macOS CompanionServer and RemotHP Android Companion App.
public enum CompanionProtocol {
    public static let magicByte: UInt8 = 0x52 // 'R'
    public static let versionByte: UInt8 = 0x01
    public static let bonjourServiceType = "_remothp._tcp"
    public static let defaultPort: UInt16 = 27190

    public static let packetTypeVideo: UInt8 = 0x10
    public static let packetTypeClipboard: UInt8 = 0x11
    public static let packetTypeResize: UInt8 = 0x12

    public static let flagConfig: UInt64 = 1 << 63
    public static let flagKeyFrame: UInt64 = 1 << 62
    public static let ptsMask: UInt64 = 0x3FFF_FFFF_FFFF_FFFF

    public struct QRPayload: Codable, Equatable, Sendable {
        public let host: String
        public let port: UInt16
        public let token: String
        public let name: String

        public init(host: String, port: UInt16, token: String, name: String) {
            self.host = host
            self.port = port
            self.token = token
            self.name = name
        }

        public func encodedString() -> String {
            guard let data = try? JSONEncoder().encode(self),
                  let str = String(data: data, encoding: .utf8) else {
                return ""
            }
            return str
        }
    }

    public struct HandshakeMeta: Codable, Equatable, Sendable {
        public let token: String
        public let deviceName: String
        public let manufacturer: String
        public let model: String
        public let width: Int
        public let height: Int
        public let dpi: Int
        public let codec: String
    }

    /// Encodes a length-prefixed JSON control message (4-byte big-endian length + UTF-8 JSON).
    public static func encodeControl(_ dict: [String: Any]) -> Data? {
        guard let json = try? JSONSerialization.data(withJSONObject: dict, options: []) else {
            return nil
        }
        var out = Data(capacity: 4 + json.count)
        var lenBE = UInt32(json.count).bigEndian
        withUnsafeBytes(of: &lenBE) { out.append(contentsOf: $0) }
        out.append(json)
        return out
    }
}
