import Foundation

public struct ScrcpyStreamMeta: Sendable {
    public let deviceName: String
    public let codec: ScrcpyVideoCodec
    public let width: Int
    public let height: Int
}

public struct ScrcpyVideoPacket: Sendable {
    public let ptsMicroseconds: UInt64
    public let isConfig: Bool
    public let isKeyFrame: Bool
    public let payload: Data
}

public enum ScrcpyProtocolError: LocalizedError, Sendable {
    case unsupportedCodec(UInt32)
    case invalidPacketSize(UInt32)
    case handshakeTimeout

    public var errorDescription: String? {
        switch self {
        case .unsupportedCodec(let fourCC):
            return String(format: "Unsupported video codec fourCC: 0x%08X", fourCC)
        case .invalidPacketSize(let size):
            return "Invalid video packet size: \(size)"
        case .handshakeTimeout:
            return "Timed out waiting for scrcpy-server handshake."
        }
    }
}

public enum ScrcpyProtocol {
    public static let deviceNameFieldLength = 64
    public static let codecMetaLength = 12
    public static let frameHeaderLength = 12
    public static let packetFlagConfig: UInt64 = 1 << 63
    public static let packetFlagKeyFrame: UInt64 = 1 << 62
    public static let packetPTSMask: UInt64 = 0x3FFF_FFFF_FFFF_FFFF
    public static let maxPacketSize: UInt32 = 32 * 1024 * 1024 // 32 MB safety cap

    /// Reads 64-byte device name + 12-byte codec metadata (codecId, width, height).
    public static func readStreamMeta(from socket: ScrcpySocket) throws -> ScrcpyStreamMeta {
        let nameData = try socket.readExact(count: deviceNameFieldLength)
        let trimmedName = nameData.prefix(while: { $0 != 0 })
        let deviceName = String(data: trimmedName, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "Android"

        let codecMeta = try socket.readExact(count: codecMetaLength)
        let codecFourCC = readUInt32BE(codecMeta, offset: 0)
        let width = Int(readUInt32BE(codecMeta, offset: 4))
        let height = Int(readUInt32BE(codecMeta, offset: 8))

        guard let codec = ScrcpyVideoCodec(fourCC: codecFourCC) else {
            throw ScrcpyProtocolError.unsupportedCodec(codecFourCC)
        }

        return ScrcpyStreamMeta(
            deviceName: deviceName.isEmpty ? "Android" : deviceName,
            codec: codec,
            width: width,
            height: height
        )
    }

    /// Reads one 12-byte frame header + raw Annex-B payload.
    public static func readVideoPacket(from socket: ScrcpySocket) throws -> ScrcpyVideoPacket {
        let header = try socket.readExact(count: frameHeaderLength)
        let ptsAndFlags = readUInt64BE(header, offset: 0)
        let packetSize = readUInt32BE(header, offset: 8)

        guard packetSize <= maxPacketSize else {
            throw ScrcpyProtocolError.invalidPacketSize(packetSize)
        }

        let payload = try socket.readExact(count: Int(packetSize))
        return ScrcpyVideoPacket(
            ptsMicroseconds: ptsAndFlags & packetPTSMask,
            isConfig: (ptsAndFlags & packetFlagConfig) != 0,
            isKeyFrame: (ptsAndFlags & packetFlagKeyFrame) != 0,
            payload: payload
        )
    }

    public static func readUInt32BE(_ data: Data, offset: Int) -> UInt32 {
        data.withUnsafeBytes { ptr in
            let b0 = UInt32(ptr[offset])
            let b1 = UInt32(ptr[offset + 1])
            let b2 = UInt32(ptr[offset + 2])
            let b3 = UInt32(ptr[offset + 3])
            return (b0 << 24) | (b1 << 16) | (b2 << 8) | b3
        }
    }

    public static func readUInt64BE(_ data: Data, offset: Int) -> UInt64 {
        let hi = UInt64(readUInt32BE(data, offset: offset))
        let lo = UInt64(readUInt32BE(data, offset: offset + 4))
        return (hi << 32) | lo
    }
}
