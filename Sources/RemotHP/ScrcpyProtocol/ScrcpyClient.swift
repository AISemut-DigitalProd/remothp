import Foundation
import AppKit

public protocol ScrcpyClientDelegate: AnyObject {
    func scrcpyClient(_ client: ScrcpyClient, didUpdateStep step: String)
    func scrcpyClient(_ client: ScrcpyClient, didConnect meta: ScrcpyStreamMeta)
    func scrcpyClient(_ client: ScrcpyClient, didReceiveVideoPacket packet: ScrcpyVideoPacket)
    func scrcpyClient(_ client: ScrcpyClient, didReceiveClipboard text: String)
    func scrcpyClient(_ client: ScrcpyClient, didDisconnectWithError error: Error?)
}

/// Manages the complete scrcpy-server session: push -> spawn -> ADB forward -> video & control sockets -> clean teardown.
public final class ScrcpyClient: @unchecked Sendable {
    public weak var delegate: ScrcpyClientDelegate?

    private let adbManager: ADBManager
    private let device: ADBDevice
    private let config: ScrcpyConfig

    private let stateLock = NSLock()
    private var isStopped: Bool = false
    private var serverProcess: Process?
    private var videoSocket: ScrcpySocket?
    private var controlSocket: ScrcpySocket?
    private var localPort: UInt16 = 27183
    private var scidHex: String = ""

    public init(adbManager: ADBManager, device: ADBDevice, config: ScrcpyConfig = ScrcpyConfig()) {
        self.adbManager = adbManager
        self.device = device
        self.config = config
    }

    public func start() {
        Task.detached(priority: .userInitiated) { [weak self] in
            await self?.runSession()
        }
    }

    public func sendControl(_ data: Data) {
        let socket = stateLock.withLock { controlSocket }
        guard let socket, socket.isConnected else { return }
        DispatchQueue.global(qos: .userInteractive).async {
            try? socket.writeAll(data)
        }
    }

    public func stop(notifyDelegate: Bool = false) {
        let shouldCleanup = stateLock.withLock { () -> Bool in
            if isStopped { return false }
            isStopped = true
            return true
        }
        guard shouldCleanup else { return }

        let (vSock, cSock, proc, port) = stateLock.withLock {
            let tuple = (videoSocket, controlSocket, serverProcess, localPort)
            videoSocket = nil
            controlSocket = nil
            serverProcess = nil
            return tuple
        }

        vSock?.close()
        cSock?.close()

        if let proc, proc.isRunning {
            proc.terminate()
        }

        let serial = device.serial
        let adb = adbManager
        Task.detached(priority: .utility) {
            await adb.removeForward(serial: serial, localPort: port)
            await adb.killRemoteScrcpyServer(serial: serial)
        }

        if notifyDelegate {
            delegate?.scrcpyClient(self, didDisconnectWithError: nil)
        }
    }

    /// Synchronous teardown for applicationWillTerminate / window close so ADB tunnels & remote server are cleaned up before exit.
    public func stopSynchronously() {
        let shouldCleanup = stateLock.withLock { () -> Bool in
            if isStopped { return false }
            isStopped = true
            return true
        }
        guard shouldCleanup else { return }

        let (vSock, cSock, proc, port) = stateLock.withLock {
            let tuple = (videoSocket, controlSocket, serverProcess, localPort)
            videoSocket = nil
            controlSocket = nil
            serverProcess = nil
            return tuple
        }

        vSock?.close()
        cSock?.close()
        if let proc, proc.isRunning {
            proc.terminate()
        }
        adbManager.cleanupSynchronously(serial: device.serial, localPort: port)
    }

    // MARK: - Session Lifecycle

    private func runSession() async {
        do {
            guard let serverInfo = adbManager.resolveScrcpyServerPath() else {
                throw ADBError.scrcpyServerNotFound
            }

            // Generate random 31-bit scid and local port
            let scid = UInt32.random(in: 1...0x7FFF_FFFF)
            let scidStr = String(format: "%08x", scid)
            let port = UInt16.random(in: 27183...27999)
            stateLock.withLock {
                self.scidHex = scidStr
                self.localPort = port
            }

            delegate?.scrcpyClient(self, didUpdateStep: "Pushing scrcpy-server...")
            try await adbManager.pushScrcpyServer(serial: device.serial, localPath: serverInfo.path)
            if checkStopped() { return }

            delegate?.scrcpyClient(self, didUpdateStep: "Setting up ADB tunnel...")
            let abstractName = "scrcpy_\(scidStr)"
            try await adbManager.setupForward(serial: device.serial, localPort: port, abstractSocketName: abstractName)
            if checkStopped() { return }

            delegate?.scrcpyClient(self, didUpdateStep: "Starting scrcpy-server on device...")
            let args = config.serverArguments(scidHex: scidStr)
            let process = try adbManager.spawnScrcpyServerProcess(
                serial: device.serial,
                serverVersion: serverInfo.version,
                arguments: args
            )
            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = errPipe

            let stderrCollector = LockedStringBuffer()
            outPipe.fileHandleForReading.readabilityHandler = { handle in
                _ = handle.availableData
            }
            errPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if !data.isEmpty, let chunk = String(data: data, encoding: .utf8) {
                    stderrCollector.append(chunk)
                }
            }
            defer {
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
            }

            try process.run()
            stateLock.withLock { self.serverProcess = process }

            // Connect video socket and wait for the 1-byte dummy byte
            delegate?.scrcpyClient(self, didUpdateStep: "Connecting video stream...")
            let vSocket = try await connectVideoSocketWithHandshake(
                port: port,
                process: process,
                stderrBuffer: stderrCollector
            )
            if checkStopped() {
                vSocket.close()
                return
            }
            stateLock.withLock { self.videoSocket = vSocket }

            // Connect control socket (second connection on the same forwarded port)
            delegate?.scrcpyClient(self, didUpdateStep: "Connecting control channel...")
            let cSocket = ScrcpySocket()
            try cSocket.connect(host: "127.0.0.1", port: port)
            stateLock.withLock { self.controlSocket = cSocket }

            // Read 64B device name + 12B codec metadata
            let meta = try ScrcpyProtocol.readStreamMeta(from: vSocket)
            delegate?.scrcpyClient(self, didConnect: meta)

            // Start reading device->host control messages (e.g. clipboard) in background
            startControlReadLoop(socket: cSocket)

            // Blocking video frame receive loop
            while !checkStopped() {
                let packet = try ScrcpyProtocol.readVideoPacket(from: vSocket)
                delegate?.scrcpyClient(self, didReceiveVideoPacket: packet)
            }
        } catch {
            let wasStopped = checkStopped()
            stop(notifyDelegate: false)
            if !wasStopped {
                delegate?.scrcpyClient(self, didDisconnectWithError: error)
            }
        }
    }

    private func connectVideoSocketWithHandshake(
        port: UInt16,
        process: Process,
        stderrBuffer: LockedStringBuffer
    ) async throws -> ScrcpySocket {
        let deadline = Date().addingTimeInterval(8.0)
        var lastError: Error = ScrcpyProtocolError.handshakeTimeout

        while Date() < deadline {
            if checkStopped() {
                throw ScrcpySocketError.closed
            }
            if !process.isRunning {
                let errDetail = stderrBuffer.snapshot().trimmingCharacters(in: .whitespacesAndNewlines)
                throw ADBError.commandFailed(
                    command: "scrcpy-server",
                    exitCode: process.terminationStatus,
                    stderr: errDetail.isEmpty ? "scrcpy-server exited prematurely on device." : errDetail
                )
            }

            let candidate = ScrcpySocket()
            do {
                try candidate.connect(host: "127.0.0.1", port: port)
                // With tunnel_forward=true + send_dummy_byte=true, reading 1 byte confirms server accepted us
                _ = try candidate.readExact(count: 1)
                return candidate
            } catch {
                candidate.close()
                lastError = error
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
        }

        throw lastError
    }

    /// Reads device-to-client messages from control socket (type 0 = clipboard text, type 1 = ack).
    private func startControlReadLoop(socket: ScrcpySocket) {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            while !self.checkStopped() {
                do {
                    let typeData = try socket.readExact(count: 1)
                    guard let msgType = typeData.first else { break }
                    switch msgType {
                    case 0: // DEVICE_MSG_TYPE_CLIPBOARD
                        let lenData = try socket.readExact(count: 4)
                        let len = Int(ScrcpyProtocol.readUInt32BE(lenData, offset: 0))
                        guard len <= 4 * 1024 * 1024 else { return }
                        let textData = try socket.readExact(count: len)
                        if let text = String(data: textData, encoding: .utf8) {
                            self.delegate?.scrcpyClient(self, didReceiveClipboard: text)
                        }
                    case 1: // DEVICE_MSG_TYPE_ACK_CLIPBOARD (8 bytes sequence)
                        _ = try socket.readExact(count: 8)
                    case 2: // DEVICE_MSG_TYPE_UHID_OUTPUT
                        _ = try socket.readExact(count: 2) // id
                        let sizeData = try socket.readExact(count: 2)
                        let size = Int(UInt16(sizeData[0]) << 8 | UInt16(sizeData[1]))
                        _ = try socket.readExact(count: size)
                    default:
                        return
                    }
                } catch {
                    return
                }
            }
        }
    }

    private func checkStopped() -> Bool {
        stateLock.withLock { isStopped }
    }
}

private final class LockedStringBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer: String = ""

    func append(_ chunk: String) {
        lock.withLock {
            buffer.append(chunk)
            if buffer.count > 4096 {
                buffer = String(buffer.suffix(2048))
            }
        }
    }

    func snapshot() -> String {
        lock.withLock { buffer }
    }
}
