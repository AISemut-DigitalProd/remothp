import Foundation

public enum ScrcpyVideoCodec: String, CaseIterable, Codable, Sendable {
    case h264
    case h265

    public var fourCC: UInt32 {
        switch self {
        case .h264: return 0x68323634 // "h264"
        case .h265: return 0x68323635 // "h265"
        }
    }

    public init?(fourCC: UInt32) {
        switch fourCC {
        case 0x68323634: self = .h264
        case 0x68323635: self = .h265
        default: return nil
        }
    }
}

public struct ScrcpyConfig: Sendable {
    public var codec: ScrcpyVideoCodec
    public var bitRate: Int
    public var maxFPS: Int
    public var maxSize: Int
    public var displayId: Int
    public var stayAwake: Bool
    public var powerOffOnClose: Bool

    public init(
        codec: ScrcpyVideoCodec = .h264,
        bitRate: Int = 8_000_000,
        maxFPS: Int = 60,
        maxSize: Int = 0,
        displayId: Int = 0,
        stayAwake: Bool = true,
        powerOffOnClose: Bool = false
    ) {
        self.codec = codec
        self.bitRate = bitRate
        self.maxFPS = maxFPS
        self.maxSize = maxSize
        self.displayId = displayId
        self.stayAwake = stayAwake
        self.powerOffOnClose = powerOffOnClose
    }

    public func serverArguments(scidHex: String) -> [String] {
        var args = [
            "scid=\(scidHex)",
            "log_level=info",
            "tunnel_forward=true",
            "audio=false",
            "video=true",
            "control=true",
            "display_id=\(displayId)",
            "video_codec=\(codec.rawValue)",
            "video_bit_rate=\(bitRate)",
            "max_fps=\(maxFPS)",
            "send_device_meta=true",
            "send_codec_meta=true",
            "send_frame_meta=true",
            "send_dummy_byte=true",
            "cleanup=true",
            "stay_awake=\(stayAwake ? "true" : "false")",
            "power_off_on_close=\(powerOffOnClose ? "true" : "false")"
        ]
        if maxSize > 0 {
            args.append("max_size=\(maxSize)")
        }
        return args
    }
}
