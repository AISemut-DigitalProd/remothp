import Foundation

public struct ADBCommandResult: Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
}

public final class ADBManager: @unchecked Sendable {
    public static let bundledScrcpyVersion = "3.1"

    private let lock = NSLock()
    private var _customADBPath: String?
    private var _customScrcpyServerPath: String?

    public var customADBPath: String? {
        get { lock.withLock { _customADBPath } }
        set { lock.withLock { _customADBPath = newValue?.trimmingCharacters(in: .whitespacesAndNewlines) } }
    }

    public var customScrcpyServerPath: String? {
        get { lock.withLock { _customScrcpyServerPath } }
        set { lock.withLock { _customScrcpyServerPath = newValue?.trimmingCharacters(in: .whitespacesAndNewlines) } }
    }

    public init(customADBPath: String? = nil, customScrcpyServerPath: String? = nil) {
        self._customADBPath = customADBPath
        self._customScrcpyServerPath = customScrcpyServerPath
    }

    // MARK: - Binary Discovery

    public func resolveADBPath() -> String? {
        let fm = FileManager.default
        if let custom = customADBPath, !custom.isEmpty, fm.isExecutableFile(atPath: custom) {
            return custom
        }

        let home = fm.homeDirectoryForCurrentUser.path
        let candidates = [
            "/opt/homebrew/bin/adb",
            "/usr/local/bin/adb",
            "\(home)/Library/Android/sdk/platform-tools/adb",
            "/opt/homebrew/Caskroom/android-platform-tools/latest/platform-tools/adb",
            "/usr/bin/adb"
        ]

        for path in candidates where fm.isExecutableFile(atPath: path) {
            return path
        }

        // Fallback: search PATH environment variable
        if let envPath = ProcessInfo.processInfo.environment["PATH"] {
            for dir in envPath.split(separator: ":") {
                let candidate = "\(dir)/adb"
                if fm.isExecutableFile(atPath: candidate) {
                    return candidate
                }
            }
        }
        return nil
    }

    public func resolveScrcpyServerPath() -> (path: String, version: String)? {
        let fm = FileManager.default

        // 1. Custom path
        if let custom = customScrcpyServerPath, !custom.isEmpty, fm.fileExists(atPath: custom) {
            let version = Self.inferScrcpyVersion(fromPath: custom) ?? Self.bundledScrcpyVersion
            return (custom, version)
        }

        // 2. Bundled scrcpy-server-v3.1 inside SwiftPM resource bundle or .app bundle
        if let resourceURL = Bundle.module.url(forResource: "scrcpy-server-v3.1", withExtension: nil),
           fm.fileExists(atPath: resourceURL.path) {
            return (resourceURL.path, Self.bundledScrcpyVersion)
        }

        if let mainResource = Bundle.main.url(forResource: "scrcpy-server-v3.1", withExtension: nil),
           fm.fileExists(atPath: mainResource.path) {
            return (mainResource.path, Self.bundledScrcpyVersion)
        }

        // 3. Homebrew / system installations
        let systemCandidates = [
            "/opt/homebrew/share/scrcpy/scrcpy-server",
            "/usr/local/share/scrcpy/scrcpy-server"
        ]
        for path in systemCandidates where fm.fileExists(atPath: path) {
            let version = Self.detectInstalledScrcpyVersion() ?? Self.bundledScrcpyVersion
            return (path, version)
        }

        return nil
    }

    public static func inferScrcpyVersion(fromPath path: String) -> String? {
        let filename = URL(fileURLWithPath: path).lastPathComponent
        if let range = filename.range(of: #"\d+\.\d+(\.\d+)?"#, options: .regularExpression) {
            return String(filename[range])
        }
        return nil
    }

    private static func detectInstalledScrcpyVersion() -> String? {
        for bin in ["/opt/homebrew/bin/scrcpy", "/usr/local/bin/scrcpy"] {
            if FileManager.default.isExecutableFile(atPath: bin) {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: bin)
                process.arguments = ["--version"]
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = Pipe()
                if (try? process.run()) != nil {
                    process.waitUntilExit()
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    if let out = String(data: data, encoding: .utf8),
                       let range = out.range(of: #"scrcpy\s+(\d+\.\d+(?:\.\d+)?)"#, options: .regularExpression) {
                        let matched = String(out[range])
                        return matched.replacingOccurrences(of: "scrcpy", with: "").trimmingCharacters(in: .whitespaces)
                    }
                }
            }
        }
        return nil
    }

    // MARK: - Process Execution

    public func runADB(_ arguments: [String], timeout: TimeInterval = 15) async throws -> ADBCommandResult {
        guard let adbPath = resolveADBPath() else {
            throw ADBError.adbNotFound
        }

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: adbPath)
                process.arguments = arguments

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
                timer.schedule(deadline: .now() + timeout)
                timer.setEventHandler {
                    if process.isRunning {
                        process.terminate()
                    }
                }
                timer.resume()

                do {
                    try process.run()
                    let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    timer.cancel()

                    let result = ADBCommandResult(
                        exitCode: process.terminationStatus,
                        stdout: String(data: outData, encoding: .utf8) ?? "",
                        stderr: String(data: errData, encoding: .utf8) ?? ""
                    )
                    continuation.resume(returning: result)
                } catch {
                    timer.cancel()
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    // MARK: - Device Discovery

    public func listDevices() async throws -> [ADBDevice] {
        let result = try await runADB(["devices", "-l"], timeout: 8)
        guard result.exitCode == 0 else {
            throw ADBError.commandFailed(command: "adb devices -l", exitCode: result.exitCode, stderr: result.stderr)
        }
        return Self.parseDevicesOutput(result.stdout)
    }

    public static func parseDevicesOutput(_ output: String) -> [ADBDevice] {
        var devices: [ADBDevice] = []
        let lines = output.components(separatedBy: .newlines)

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty,
                  !line.hasPrefix("List of devices"),
                  !line.hasPrefix("* daemon") else {
                continue
            }

            let parts = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard parts.count >= 2 else { continue }

            let serial = parts[0]
            let state = ADBDeviceState(rawValue: parts[1]) ?? .unknown

            var model: String?
            var product: String?
            var deviceName: String?
            var transportId: String?

            for token in parts.dropFirst(2) {
                let kv = token.split(separator: ":", maxSplits: 1).map(String.init)
                guard kv.count == 2 else { continue }
                switch kv[0] {
                case "model": model = kv[1]
                case "product": product = kv[1]
                case "device": deviceName = kv[1]
                case "transport_id": transportId = kv[1]
                default: break
                }
            }

            devices.append(
                ADBDevice(
                    serial: serial,
                    state: state,
                    model: model,
                    product: product,
                    deviceName: deviceName,
                    transportId: transportId
                )
            )
        }

        return devices
    }

    // MARK: - Wireless ADB & mDNS Discovery

    public func listMDNSServices() async throws -> [MDNSService] {
        let res = try await runADB(["mdns", "services"], timeout: 5)
        guard res.exitCode == 0 else { return [] }
        return DeviceHardwareProfile.parseMDNSServices(res.stdout)
    }

    public func pairWireless(address: String, pairingCode: String) async throws -> String {
        let cleanedAddr = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedCode = pairingCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedAddr.isEmpty, cleanedAddr.contains(":") else {
            throw ADBError.invalidAddress(address)
        }
        guard !cleanedCode.isEmpty else {
            throw ADBError.commandFailed(command: "adb pair", exitCode: 1, stderr: "Pairing code cannot be empty.")
        }

        let res = try await runADB(["pair", cleanedAddr, cleanedCode], timeout: 15)
        let combined = (res.stdout + "\n" + res.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
        if res.exitCode != 0 || combined.lowercased().contains("failed") || combined.lowercased().contains("error") {
            throw ADBError.commandFailed(command: "adb pair \(cleanedAddr)", exitCode: res.exitCode, stderr: combined)
        }
        return combined
    }

    public func connectWireless(address: String) async throws -> String {
        let cleaned = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned.contains(".") else {
            throw ADBError.invalidAddress(address)
        }
        let target = cleaned.contains(":") ? cleaned : "\(cleaned):5555"
        let res = try await runADB(["connect", target], timeout: 10)
        let combined = (res.stdout + "\n" + res.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
        if res.exitCode != 0 || combined.lowercased().contains("failed") || combined.lowercased().contains("cannot") {
            throw ADBError.commandFailed(command: "adb connect \(target)", exitCode: res.exitCode, stderr: combined)
        }
        return combined
    }

    public func disconnectWireless(address: String) async throws {
        _ = try await runADB(["disconnect", address], timeout: 5)
    }

    public func enableTCPIP(serial: String, port: Int = 5555) async throws {
        let res = try await runADB(["-s", serial, "tcpip", "\(port)"], timeout: 8)
        guard res.exitCode == 0 else {
            throw ADBError.commandFailed(command: "adb tcpip \(port)", exitCode: res.exitCode, stderr: res.stderr)
        }
    }

    /// Reads the device's local Wi-Fi IPv4 address via `ip route` / `ip addr show wlan0`.
    public func getDeviceWiFiIP(serial: String) async -> String? {
        if let res = try? await runADB(["-s", serial, "shell", "ip -f inet addr show wlan0"], timeout: 5),
           res.exitCode == 0,
           let range = res.stdout.range(of: #"inet\s+(\d+\.\d+\.\d+\.\d+)"#, options: .regularExpression) {
            let match = String(res.stdout[range])
            return match.replacingOccurrences(of: "inet", with: "").trimmingCharacters(in: .whitespaces)
        }
        if let res = try? await runADB(["-s", serial, "shell", "ip route"], timeout: 5),
           res.exitCode == 0,
           let range = res.stdout.range(of: #"src\s+(\d+\.\d+\.\d+\.\d+)"#, options: .regularExpression) {
            let match = String(res.stdout[range])
            return match.replacingOccurrences(of: "src", with: "").trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    /// 1-click USB -> Wi-Fi migration: enables tcpip:5555, reads device IP, and connects wirelessly.
    public func switchUSBToWireless(serial: String, port: Int = 5555) async throws -> String {
        guard let ip = await getDeviceWiFiIP(serial: serial) else {
            throw ADBError.commandFailed(
                command: "getDeviceWiFiIP",
                exitCode: 1,
                stderr: "Could not read Wi-Fi IP from device. Make sure the phone is connected to the same Wi-Fi as this Mac."
            )
        }
        try await enableTCPIP(serial: serial, port: port)
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        return try await connectWireless(address: "\(ip):\(port)")
    }

    // MARK: - Hardware & Multi-Display Probing (1:1 Scale & Foldables)

    public func probeHardwareProfile(serial: String) async -> DeviceHardwareProfile {
        async let mfgRes = try? runADB(["-s", serial, "shell", "getprop ro.product.manufacturer"], timeout: 4)
        async let modelRes = try? runADB(["-s", serial, "shell", "getprop ro.product.model"], timeout: 4)
        async let marketRes = try? runADB(["-s", serial, "shell", "getprop ro.product.marketname"], timeout: 4)
        async let deviceNameRes = try? runADB(["-s", serial, "shell", "settings get global device_name"], timeout: 4)
        async let wmSizeRes = try? runADB(["-s", serial, "shell", "wm size"], timeout: 4)
        async let wmDensityRes = try? runADB(["-s", serial, "shell", "wm density"], timeout: 4)
        async let displaysRes = try? runADB(["-s", serial, "shell", "dumpsys display | grep -E 'mDisplayId=|DisplayDeviceInfo'"], timeout: 5)

        let manufacturer = (await mfgRes)?.stdout.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let modelCode = (await modelRes)?.stdout.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawMarket = (await marketRes)?.stdout.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawSettingName = (await deviceNameRes)?.stdout.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let marketName = !rawMarket.isEmpty ? rawMarket : (rawSettingName != "null" ? rawSettingName : "")

        let parsedSize = DeviceHardwareProfile.parseWMSize((await wmSizeRes)?.stdout ?? "")
        let width = parsedSize?.width ?? 1080
        let height = parsedSize?.height ?? 2400
        let dpi = DeviceHardwareProfile.parseWMDensity((await wmDensityRes)?.stdout ?? "") ?? 420

        let caps = DeviceHardwareProfile.detectCapabilities(
            manufacturer: manufacturer,
            modelCode: modelCode,
            marketName: marketName,
            width: width,
            height: height,
            dpi: dpi
        )

        let displays = DeviceHardwareProfile.parseDisplays(
            (await displaysRes)?.stdout ?? "",
            fallbackWidth: width,
            fallbackHeight: height,
            fallbackDPI: dpi
        )

        return DeviceHardwareProfile(
            manufacturer: manufacturer,
            modelCode: modelCode,
            marketName: caps.friendlyName,
            physicalWidth: width,
            physicalHeight: height,
            densityDPI: dpi,
            isFoldableBook: caps.isFoldableBook,
            isFlip: caps.isFlip,
            isTablet: caps.isTablet,
            displays: displays
        )
    }

    // MARK: - Scrcpy Server Push & Tunnel Management

    public func pushScrcpyServer(serial: String, localPath: String, remotePath: String = "/data/local/tmp/scrcpy-server.jar") async throws {
        let res = try await runADB(["-s", serial, "push", localPath, remotePath], timeout: 20)
        guard res.exitCode == 0 else {
            throw ADBError.commandFailed(command: "adb push scrcpy-server", exitCode: res.exitCode, stderr: res.stderr)
        }
    }

    public func setupForward(serial: String, localPort: UInt16, abstractSocketName: String) async throws {
        let res = try await runADB(["-s", serial, "forward", "tcp:\(localPort)", "localabstract:\(abstractSocketName)"], timeout: 8)
        guard res.exitCode == 0 else {
            throw ADBError.commandFailed(command: "adb forward", exitCode: res.exitCode, stderr: res.stderr)
        }
    }

    public func removeForward(serial: String, localPort: UInt16) async {
        _ = try? await runADB(["-s", serial, "forward", "--remove", "tcp:\(localPort)"], timeout: 4)
    }

    public func spawnScrcpyServerProcess(
        serial: String,
        remotePath: String = "/data/local/tmp/scrcpy-server.jar",
        serverVersion: String,
        arguments: [String]
    ) throws -> Process {
        guard let adbPath = resolveADBPath() else {
            throw ADBError.adbNotFound
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: adbPath)
        let shellCmd = ([
            "CLASSPATH=\(remotePath)",
            "app_process",
            "/",
            "com.genymobile.scrcpy.Server",
            serverVersion
        ] + arguments).joined(separator: " ")

        process.arguments = ["-s", serial, "shell", shellCmd]
        return process
    }

    public func killRemoteScrcpyServer(serial: String) async {
        _ = try? await runADB(["-s", serial, "shell", "pkill -f com.genymobile.scrcpy.Server"], timeout: 4)
    }

    /// Synchronous best-effort cleanup used during application termination (app quit / SIGTERM).
    public func cleanupSynchronously(serial: String, localPort: UInt16) {
        guard let adbPath = resolveADBPath() else { return }
        let commands: [[String]] = [
            ["-s", serial, "forward", "--remove", "tcp:\(localPort)"],
            ["-s", serial, "shell", "pkill -f com.genymobile.scrcpy.Server"]
        ]
        for args in commands {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: adbPath)
            proc.arguments = args
            proc.standardOutput = Pipe()
            proc.standardError = Pipe()
            if (try? proc.run()) != nil {
                let deadline = Date().addingTimeInterval(1.5)
                while proc.isRunning && Date() < deadline {
                    Thread.sleep(forTimeInterval: 0.05)
                }
                if proc.isRunning {
                    proc.terminate()
                }
            }
        }
    }
}
