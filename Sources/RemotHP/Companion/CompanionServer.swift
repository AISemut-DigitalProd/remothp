import Foundation
import Network
import AppKit
import CoreImage
import Darwin

public protocol CompanionServerDelegate: AnyObject {
    func companionServer(_ server: CompanionServer, didUpdateListeningState port: UInt16?, hostIP: String?)
    func companionServer(_ server: CompanionServer, didUpdateStatus message: String)
    func companionServer(_ server: CompanionServer, didAcceptHandshake meta: CompanionProtocol.HandshakeMeta)
    func companionServer(_ server: CompanionServer, didReceiveVideoPacket packet: ScrcpyVideoPacket)
    func companionServer(_ server: CompanionServer, didReceiveClipboard text: String)
    func companionServer(_ server: CompanionServer, didResizeStream width: Int, height: Int, dpi: Int)
    func companionServer(_ server: CompanionServer, didDisconnectWithError error: Error?)
}

/// Native macOS TCP + Bonjour (`_remothp._tcp`) receiver for the Android Companion App (no Developer Options required).
public final class CompanionServer: @unchecked Sendable {
    public weak var delegate: CompanionServerDelegate?

    public let pairingToken: String
    public let macDisplayName: String

    private let queue = DispatchQueue(label: "com.remothp.companion.server", qos: .userInteractive)
    private let lock = NSLock()
    private var listener: NWListener?
    private var activeConnection: NWConnection?
    private var readBuffer = Data()
    private var listeningPort: UInt16?
    private var localIP: String?

    public init() {
        let chars = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        self.pairingToken = String((0..<6).map { _ in chars.randomElement()! })
        self.macDisplayName = Host.current().localizedName ?? "Mac"
    }

    public var currentQRPayload: CompanionProtocol.QRPayload? {
        lock.withLock {
            guard let port = listeningPort, let ip = localIP else { return nil }
            return CompanionProtocol.QRPayload(
                host: ip,
                port: port,
                token: pairingToken,
                name: macDisplayName
            )
        }
    }

    public func start() {
        queue.async { [weak self] in
            self?.startListener(preferredPort: CompanionProtocol.defaultPort)
        }
    }

    public func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.activeConnection?.cancel()
            self.activeConnection = nil
            self.listener?.cancel()
            self.listener = nil
            self.lock.withLock {
                self.listeningPort = nil
            }
            self.delegate?.companionServer(self, didUpdateListeningState: nil, hostIP: nil)
        }
    }

    public func disconnectActiveClient() {
        queue.async { [weak self] in
            guard let self else { return }
            self.activeConnection?.cancel()
            self.activeConnection = nil
        }
    }

    public func sendControl(_ payload: Data) {
        queue.async { [weak self] in
            guard let conn = self?.activeConnection else { return }
            conn.send(content: payload, completion: .idempotent)
        }
    }

    // MARK: - Listener Setup

    private func startListener(preferredPort: UInt16?) {
        listener?.cancel()
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcpOptions)
        params.allowLocalEndpointReuse = true

        do {
            let newListener: NWListener
            if let portNum = preferredPort, let nwPort = NWEndpoint.Port(rawValue: portNum) {
                newListener = try NWListener(using: params, on: nwPort)
            } else {
                newListener = try NWListener(using: params)
            }

            // Advertise over Bonjour so Android NsdManager discovers this Mac automatically on Wi-Fi / Hotspot
            newListener.service = NWListener.Service(
                name: macDisplayName,
                type: CompanionProtocol.bonjourServiceType
            )

            newListener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    let actualPort = newListener.port?.rawValue ?? CompanionProtocol.defaultPort
                    let ip = Self.detectLocalIPv4() ?? "127.0.0.1"
                    self.lock.withLock {
                        self.listeningPort = actualPort
                        self.localIP = ip
                    }
                    self.delegate?.companionServer(self, didUpdateListeningState: actualPort, hostIP: ip)
                case .failed:
                    if preferredPort != nil {
                        // Fallback to an ephemeral port if 27190 is busy
                        self.startListener(preferredPort: nil)
                    } else {
                        self.delegate?.companionServer(self, didUpdateListeningState: nil, hostIP: nil)
                    }
                default:
                    break
                }
            }

            newListener.newConnectionHandler = { [weak self] connection in
                self?.handleIncomingConnection(connection)
            }

            self.listener = newListener
            newListener.start(queue: queue)
        } catch {
            if preferredPort != nil {
                startListener(preferredPort: nil)
            }
        }
    }

    // MARK: - Connection & Framing

    private func handleIncomingConnection(_ connection: NWConnection) {
        activeConnection?.cancel()
        activeConnection = connection
        readBuffer.removeAll(keepingCapacity: true)

        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.readHandshake(on: connection)
            case .failed(let error):
                if self.activeConnection === connection {
                    self.activeConnection = nil
                    self.delegate?.companionServer(self, didDisconnectWithError: error)
                }
            case .cancelled:
                if self.activeConnection === connection {
                    self.activeConnection = nil
                    self.delegate?.companionServer(self, didDisconnectWithError: nil)
                }
            default:
                break
            }
        }

        connection.start(queue: queue)
    }

    private func readHandshake(on connection: NWConnection) {
        receiveExact(4, on: connection) { [weak self] header in
            guard let self, let header else {
                connection.cancel()
                return
            }
            guard header[0] == CompanionProtocol.magicByte,
                  header[1] == CompanionProtocol.versionByte else {
                connection.cancel()
                return
            }
            let jsonLen = Int(UInt16(header[2]) << 8 | UInt16(header[3]))
            guard jsonLen > 0, jsonLen <= 16_384 else {
                connection.cancel()
                return
            }

            self.receiveExact(jsonLen, on: connection) { [weak self] body in
                guard let self, let body,
                      let meta = try? JSONDecoder().decode(CompanionProtocol.HandshakeMeta.self, from: body) else {
                    connection.cancel()
                    return
                }

                // Verify pairing token (case-insensitive)
                guard meta.token.uppercased() == self.pairingToken.uppercased() else {
                    self.delegate?.companionServer(
                        self,
                        didUpdateStatus: "Rejected \(meta.deviceName): wrong Pair Code (\(meta.token.uppercased()))"
                    )
                    connection.send(content: Data([0x00]), completion: .contentProcessed { _ in
                        connection.cancel()
                    })
                    return
                }

                // Acknowledge handshake OK (0x01)
                self.delegate?.companionServer(self, didUpdateStatus: "Connected to \(meta.deviceName), waiting for video...")
                connection.send(content: Data([0x01]), completion: .idempotent)
                self.delegate?.companionServer(self, didAcceptHandshake: meta)
                self.readNextPacket(on: connection)
            }
        }
    }

    private func readNextPacket(on connection: NWConnection) {
        receiveExact(1, on: connection) { [weak self] typeData in
            guard let self, let msgType = typeData?.first else {
                connection.cancel()
                return
            }

            switch msgType {
            case CompanionProtocol.packetTypeVideo:
                self.receiveExact(12, on: connection) { [weak self] hdr in
                    guard let self, let hdr else {
                        connection.cancel()
                        return
                    }
                    let ptsAndFlags = ScrcpyProtocol.readUInt64BE(hdr, offset: 0)
                    let payloadLen = Int(ScrcpyProtocol.readUInt32BE(hdr, offset: 8))
                    guard payloadLen > 0, payloadLen <= 16 * 1024 * 1024 else {
                        connection.cancel()
                        return
                    }

                    self.receiveExact(payloadLen, on: connection) { [weak self] payload in
                        guard let self, let payload else {
                            connection.cancel()
                            return
                        }
                        let packet = ScrcpyVideoPacket(
                            ptsMicroseconds: ptsAndFlags & CompanionProtocol.ptsMask,
                            isConfig: (ptsAndFlags & CompanionProtocol.flagConfig) != 0,
                            isKeyFrame: (ptsAndFlags & CompanionProtocol.flagKeyFrame) != 0,
                            payload: payload
                        )
                        self.delegate?.companionServer(self, didReceiveVideoPacket: packet)
                        self.readNextPacket(on: connection)
                    }
                }

            case CompanionProtocol.packetTypeClipboard:
                self.receiveExact(4, on: connection) { [weak self] lenData in
                    guard let self, let lenData else {
                        connection.cancel()
                        return
                    }
                    let len = Int(ScrcpyProtocol.readUInt32BE(lenData, offset: 0))
                    guard len >= 0, len <= 1 * 1024 * 1024 else {
                        connection.cancel()
                        return
                    }
                    self.receiveExact(len, on: connection) { [weak self] textData in
                        guard let self, let textData else {
                            connection.cancel()
                            return
                        }
                        if let text = String(data: textData, encoding: .utf8) {
                            self.delegate?.companionServer(self, didReceiveClipboard: text)
                        }
                        self.readNextPacket(on: connection)
                    }
                }

            case CompanionProtocol.packetTypeResize:
                self.receiveExact(12, on: connection) { [weak self] dimData in
                    guard let self, let dimData else {
                        connection.cancel()
                        return
                    }
                    let width = Int(ScrcpyProtocol.readUInt32BE(dimData, offset: 0))
                    let height = Int(ScrcpyProtocol.readUInt32BE(dimData, offset: 4))
                    let dpi = Int(ScrcpyProtocol.readUInt32BE(dimData, offset: 8))
                    if width > 0, height > 0 {
                        self.delegate?.companionServer(self, didResizeStream: width, height: height, dpi: dpi)
                    }
                    self.readNextPacket(on: connection)
                }

            default:
                connection.cancel()
            }
        }
    }

    /// Reliable chunked TCP reader backed by `readBuffer` so large H.264 IDR keyframes (>64 KB) never stall or truncate.
    private func receiveExact(_ length: Int, on connection: NWConnection, completion: @escaping (Data?) -> Void) {
        guard length > 0 else {
            completion(Data())
            return
        }
        guard self.activeConnection === connection else {
            completion(nil)
            return
        }

        if readBuffer.count >= length {
            let start = readBuffer.startIndex
            let end = readBuffer.index(start, offsetBy: length)
            let chunk = Data(readBuffer[start..<end])
            readBuffer.removeSubrange(start..<end)
            completion(chunk)
            return
        }

        let needed = length - readBuffer.count
        let maxChunk = min(max(needed, 4096), 256 * 1024)
        connection.receive(minimumIncompleteLength: 1, maximumLength: maxChunk) { [weak self] data, _, isComplete, error in
            guard let self else {
                completion(nil)
                return
            }
            if let data, !data.isEmpty {
                self.readBuffer.append(data)
            }
            if self.readBuffer.count >= length {
                let start = self.readBuffer.startIndex
                let end = self.readBuffer.index(start, offsetBy: length)
                let chunk = Data(self.readBuffer[start..<end])
                self.readBuffer.removeSubrange(start..<end)
                completion(chunk)
            } else if isComplete || error != nil {
                completion(nil)
            } else {
                self.receiveExact(length, on: connection, completion: completion)
            }
        }
    }

    // MARK: - Helpers (LAN IPv4 & QR Image)

    public static func detectLocalIPv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var fallbackIP: String?
        var ptr = firstAddr
        while true {
            let iface = ptr.pointee
            if iface.ifa_addr.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: iface.ifa_name)
                if name != "lo0" {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(
                        iface.ifa_addr,
                        socklen_t(iface.ifa_addr.pointee.sa_len),
                        &hostname,
                        socklen_t(hostname.count),
                        nil,
                        0,
                        NI_NUMERICHOST
                    ) == 0 {
                        let ip = String(cString: hostname)
                        if name == "en0" {
                            return ip
                        }
                        if fallbackIP == nil && !ip.hasPrefix("169.254.") {
                            fallbackIP = ip
                        }
                    }
                }
            }
            guard let next = iface.ifa_next else { break }
            ptr = next
        }
        return fallbackIP
    }

    public static func generateQRCodeImage(from string: String, size: CGFloat = 180) -> NSImage? {
        guard let data = string.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else {
            return nil
        }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }

        let scaleX = size / output.extent.size.width
        let scaleY = size / output.extent.size.height
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))

        let rep = NSCIImageRep(ciImage: scaled)
        let nsImage = NSImage(size: rep.size)
        nsImage.addRepresentation(rep)
        return nsImage
    }
}
