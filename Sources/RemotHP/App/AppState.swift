import Foundation
import Combine
import AppKit

public enum MirrorConnectionState: Equatable {
    case idle
    case connecting(deviceName: String, step: String)
    case streaming(deviceName: String, videoSize: CGSize)
    case reconnecting(deviceName: String, attempt: Int)
    case error(message: String)

    public var isMirroring: Bool {
        switch self {
        case .streaming, .connecting, .reconnecting:
            return true
        case .idle, .error:
            return false
        }
    }
}

@MainActor
public final class AppState: ObservableObject {
    public let adbManager: ADBManager
    public let videoDecoder: VideoDecoder
    public let companionServer: CompanionServer
    public private(set) var inputHandler: InputHandler!
    public weak var window: FramelessWindow?

    // Companion (No Developer Options) Receiver state
    @Published public var companionHostIP: String?
    @Published public var companionPort: UInt16?
    @Published public var companionQRImage: NSImage?
    @Published public var activeTransportMode: InputTransportMode = .scrcpy
    @Published public var isPhoneScreenOff: Bool = false

    // Environment status
    @Published public var adbPath: String?
    @Published public var scrcpyServerPath: String?
    @Published public var scrcpyServerVersion: String = ADBManager.bundledScrcpyVersion

    // Custom paths (persisted via UserDefaults)
    @Published public var customADBPath: String {
        didSet {
            UserDefaults.standard.set(customADBPath, forKey: "remothp.customADBPath")
            adbManager.customADBPath = customADBPath.isEmpty ? nil : customADBPath
            refreshEnvironment()
        }
    }

    @Published public var customScrcpyServerPath: String {
        didSet {
            UserDefaults.standard.set(customScrcpyServerPath, forKey: "remothp.customScrcpyServerPath")
            adbManager.customScrcpyServerPath = customScrcpyServerPath.isEmpty ? nil : customScrcpyServerPath
            refreshEnvironment()
        }
    }

    // Devices, mDNS & Hardware Profiles
    @Published public var devices: [ADBDevice] = []
    @Published public var nearbyServices: [MDNSService] = []
    @Published public var deviceProfiles: [String: DeviceHardwareProfile] = [:]
    @Published public var activeDevice: ADBDevice?
    @Published public var activeProfile: DeviceHardwareProfile?
    @Published public var selectedDisplayId: Int = 0
    @Published public var activeVideoSize: CGSize = CGSize(width: 1080, height: 2400)
    @Published public var connectionState: MirrorConnectionState = .idle
    @Published public var lastError: String?
    @Published public var statusMessage: String?

    // UI Preferences
    @Published public var showBezel: Bool = true {
        didSet {
            UserDefaults.standard.set(showBezel, forKey: "remothp.showBezel")
            window?.bezelDragMargin = showBezel ? 10 : 0
            applyWindowSizeForCurrentStream(animated: true)
        }
    }

    @Published public var scaleMode: WindowScaleMode = .fit {
        didSet {
            UserDefaults.standard.set(scaleMode.rawValue, forKey: "remothp.scaleMode")
            applyWindowSizeForCurrentStream(animated: true)
        }
    }

    @Published public var alwaysOnTop: Bool = false {
        didSet {
            UserDefaults.standard.set(alwaysOnTop, forKey: "remothp.alwaysOnTop")
            window?.setAlwaysOnTop(alwaysOnTop)
        }
    }

    @Published public var autoReconnect: Bool = true {
        didSet {
            UserDefaults.standard.set(autoReconnect, forKey: "remothp.autoReconnect")
        }
    }

    @Published public var autoConnectNearbyWiFi: Bool = true {
        didSet {
            UserDefaults.standard.set(autoConnectNearbyWiFi, forKey: "remothp.autoConnectNearbyWiFi")
        }
    }

    @Published public var autoMirrorSingleDevice: Bool = false {
        didSet {
            UserDefaults.standard.set(autoMirrorSingleDevice, forKey: "remothp.autoMirrorSingleDevice")
        }
    }

    @Published public var turnScreenOffOnConnect: Bool = false {
        didSet {
            UserDefaults.standard.set(turnScreenOffOnConnect, forKey: "remothp.turnScreenOffOnConnect")
        }
    }

    @Published public var selectedCodec: ScrcpyVideoCodec = .h264

    // Wireless Connect & Pairing Inputs
    @Published public var wirelessAddressInput: String = ""
    @Published public var isConnectingWireless: Bool = false
    @Published public var pairingAddressInput: String = ""
    @Published public var pairingCodeInput: String = ""
    @Published public var isPairingWireless: Bool = false
    @Published public var switchingWirelessSerial: String?

    public var bezelPadding: CGFloat { showBezel ? 10 : 0 }

    public var activeFormFactor: DeviceFormFactor {
        if let profile = activeProfile {
            return profile.formFactor(forVideoSize: activeVideoSize)
        }
        return .standardPhone
    }

    public var activeDisplayDPI: Int? {
        if let display = activeProfile?.displays.first(where: { $0.id == selectedDisplayId }), display.densityDPI > 0 {
            return display.densityDPI
        }
        return activeProfile?.densityDPI
    }

    private var pollingTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var scrcpyClient: ScrcpyClient?
    private var intentionalDisconnect: Bool = false
    private var autoConnectedAddresses: Set<String> = []
    private var probingSerials: Set<String> = []

    public init() {
        let savedADB = UserDefaults.standard.string(forKey: "remothp.customADBPath") ?? ""
        let savedServer = UserDefaults.standard.string(forKey: "remothp.customScrcpyServerPath") ?? ""
        self.customADBPath = savedADB
        self.customScrcpyServerPath = savedServer
        self.showBezel = UserDefaults.standard.object(forKey: "remothp.showBezel") as? Bool ?? true
        if let savedScale = UserDefaults.standard.string(forKey: "remothp.scaleMode"),
           let parsedScale = WindowScaleMode(rawValue: savedScale) {
            self.scaleMode = parsedScale
        }
        self.alwaysOnTop = UserDefaults.standard.object(forKey: "remothp.alwaysOnTop") as? Bool ?? false
        self.autoReconnect = UserDefaults.standard.object(forKey: "remothp.autoReconnect") as? Bool ?? true
        self.autoConnectNearbyWiFi = UserDefaults.standard.object(forKey: "remothp.autoConnectNearbyWiFi") as? Bool ?? true
        self.autoMirrorSingleDevice = UserDefaults.standard.object(forKey: "remothp.autoMirrorSingleDevice") as? Bool ?? false
        self.turnScreenOffOnConnect = UserDefaults.standard.object(forKey: "remothp.turnScreenOffOnConnect") as? Bool ?? false

        self.adbManager = ADBManager(
            customADBPath: savedADB.isEmpty ? nil : savedADB,
            customScrcpyServerPath: savedServer.isEmpty ? nil : savedServer
        )
        self.videoDecoder = VideoDecoder()
        self.companionServer = CompanionServer()
        self.inputHandler = nil
        self.inputHandler = InputHandler(
            videoSizeProvider: { [weak self] in
                self?.activeVideoSize ?? CGSize(width: 1080, height: 2400)
            },
            sendScrcpy: { [weak self] data in
                self?.sendControlData(data)
            },
            sendCompanion: { [weak self] data in
                self?.companionServer.sendControl(data)
            }
        )
        self.companionServer.delegate = self
        self.videoDecoder.onVideoSizeChanged = { [weak self] newSize in
            Task { @MainActor in
                self?.handleVideoSizeChanged(newSize)
            }
        }
        refreshEnvironment()
        companionServer.start()
    }

    public func refreshEnvironment() {
        self.adbPath = adbManager.resolveADBPath()
        if let resolved = adbManager.resolveScrcpyServerPath() {
            self.scrcpyServerPath = resolved.path
            self.scrcpyServerVersion = resolved.version
        } else {
            self.scrcpyServerPath = nil
        }
    }

    public func startDevicePolling() {
        pollingTask?.cancel()
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refreshDevices()
                await self.refreshNearbyMDNS()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    public func stopDevicePolling() {
        pollingTask?.cancel()
        pollingTask = nil
    }

    public func refreshDevices() async {
        guard adbPath != nil else {
            devices = []
            return
        }
        do {
            let found = try await adbManager.listDevices()
            if found != self.devices {
                self.devices = found
            }

            // Probe hardware/display profile for any newly ready devices
            for dev in found where dev.state == .device {
                if deviceProfiles[dev.serial] == nil && !probingSerials.contains(dev.serial) {
                    probingSerials.insert(dev.serial)
                    Task { [weak self] in
                        guard let self else { return }
                        let profile = await self.adbManager.probeHardwareProfile(serial: dev.serial)
                        await MainActor.run {
                            self.deviceProfiles[dev.serial] = profile
                            self.probingSerials.remove(dev.serial)
                            if self.activeDevice?.serial == dev.serial {
                                self.activeProfile = profile
                                self.applyWindowSizeForCurrentStream(animated: true)
                            }
                        }
                    }
                }
            }

            if self.autoMirrorSingleDevice,
               case .idle = self.connectionState,
               !self.intentionalDisconnect {
                let readyDevices = found.filter { $0.state == .device }
                if readyDevices.count == 1, let only = readyDevices.first {
                    self.connect(to: only)
                }
            }
        } catch {
            if case .idle = connectionState {
                self.statusMessage = error.localizedDescription
            }
        }
    }

    /// Discovers nearby Android 11+ Wireless Debugging services via mDNS (Bonjour).
    public func refreshNearbyMDNS() async {
        guard adbPath != nil else {
            nearbyServices = []
            return
        }
        do {
            let services = try await adbManager.listMDNSServices()
            if services != self.nearbyServices {
                self.nearbyServices = services
            }

            // Auto-fill pairing address if a phone enters "Pair with pairing code" mode
            if pairingAddressInput.isEmpty,
               let pairingSvc = services.first(where: { $0.kind == .tlsPairing }) {
                pairingAddressInput = pairingSvc.address
            }

            // Automatically connect nearby already-paired Android 11+ devices (Apple-like proximity Wi-Fi flow)
            if autoConnectNearbyWiFi {
                let connectedSerials = Set(devices.map { $0.serial })
                for svc in services where svc.kind == .tlsConnect {
                    let alreadyConnected = connectedSerials.contains(svc.address) ||
                        connectedSerials.contains(where: { $0.contains(svc.instanceName) })
                    if !alreadyConnected && !autoConnectedAddresses.contains(svc.address) {
                        autoConnectedAddresses.insert(svc.address)
                        _ = try? await adbManager.connectWireless(address: svc.address)
                        await refreshDevices()
                    }
                }
            }
        } catch {
            // mDNS may not be available on older ADB builds; ignore silently
        }
    }

    // MARK: - Wireless Connect, Pairing & USB-to-Wi-Fi

    public func connectWirelessDevice(address overrideAddr: String? = nil) async {
        let address = (overrideAddr ?? wirelessAddressInput).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty else { return }
        isConnectingWireless = true
        lastError = nil
        defer { isConnectingWireless = false }

        do {
            let response = try await adbManager.connectWireless(address: address)
            statusMessage = response
            await refreshDevices()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func pairWirelessDevice() async {
        let addr = pairingAddressInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = pairingCodeInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !addr.isEmpty, !code.isEmpty else { return }

        isPairingWireless = true
        lastError = nil
        defer { isPairingWireless = false }

        do {
            let response = try await adbManager.pairWireless(address: addr, pairingCode: code)
            statusMessage = response
            pairingCodeInput = ""
            autoConnectedAddresses.removeAll()
            await refreshNearbyMDNS()
            await refreshDevices()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func switchUSBToWireless(device: ADBDevice) async {
        switchingWirelessSerial = device.serial
        lastError = nil
        defer { switchingWirelessSerial = nil }

        do {
            let response = try await adbManager.switchUSBToWireless(serial: device.serial)
            statusMessage = "\(response) — You can unplug the USB cable now!"
            await refreshDevices()
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: - Mirroring & Multi-Display Switching

    public func connect(to device: ADBDevice, displayId: Int = 0) {
        guard device.state == .device else {
            lastError = device.state.guidanceMessage ?? "Device is not ready."
            return
        }
        reconnectTask?.cancel()
        reconnectTask = nil
        scrcpyClient?.stop(notifyDelegate: false)
        videoDecoder.reset()

        intentionalDisconnect = false
        activeTransportMode = .scrcpy
        inputHandler.transportMode = .scrcpy
        activeDevice = device
        activeProfile = deviceProfiles[device.serial]
        selectedDisplayId = displayId
        lastError = nil

        let displayTitle = activeProfile?.marketName ?? device.displayName
        connectionState = .connecting(deviceName: displayTitle, step: "Initializing...")
        window?.allowsBackgroundDrag = false

        // Probe hardware profile if not cached yet
        if activeProfile == nil {
            Task { [weak self] in
                guard let self else { return }
                let profile = await self.adbManager.probeHardwareProfile(serial: device.serial)
                await MainActor.run {
                    self.deviceProfiles[device.serial] = profile
                    if self.activeDevice?.serial == device.serial {
                        self.activeProfile = profile
                        self.applyWindowSizeForCurrentStream(animated: true)
                    }
                }
            }
        }

        let config = ScrcpyConfig(
            codec: selectedCodec,
            bitRate: 8_000_000,
            maxFPS: 60,
            displayId: displayId
        )
        let client = ScrcpyClient(adbManager: adbManager, device: device, config: config)
        client.delegate = self
        self.scrcpyClient = client
        client.start()
    }

    /// Switches between Cover Screen / Main Inner Screen / External Display on foldables or multi-display phones.
    public func switchDisplay(to displayId: Int) {
        guard let device = activeDevice, displayId != selectedDisplayId else { return }
        connect(to: device, displayId: displayId)
    }

    public func cycleScaleMode() {
        scaleMode = scaleMode.next
    }

    public func togglePhoneScreenPower() {
        isPhoneScreenOff.toggle()
        inputHandler.setDisplayPower(on: !isPhoneScreenOff)
    }

    public func sendControlData(_ data: Data) {
        scrcpyClient?.sendControl(data)
    }

    public func disconnect() {
        intentionalDisconnect = true
        reconnectTask?.cancel()
        reconnectTask = nil
        scrcpyClient?.stop(notifyDelegate: false)
        scrcpyClient = nil
        companionServer.disconnectActiveClient()
        videoDecoder.reset()

        activeDevice = nil
        activeProfile = nil
        selectedDisplayId = 0
        isPhoneScreenOff = false
        connectionState = .idle
        window?.allowsBackgroundDrag = true
        window?.resizeToOnboarding(animated: true)
    }

    public func cleanupForTermination() {
        intentionalDisconnect = true
        stopDevicePolling()
        reconnectTask?.cancel()
        reconnectTask = nil
        scrcpyClient?.stopSynchronously()
        scrcpyClient = nil
        companionServer.stop()
        videoDecoder.reset()
    }

    private func applyWindowSizeForCurrentStream(animated: Bool) {
        guard case .streaming(_, let size) = connectionState else { return }
        window?.fitToDeviceAspect(
            videoSize: size,
            bezelPadding: bezelPadding,
            scaleMode: scaleMode,
            deviceDPI: activeDisplayDPI,
            animated: animated
        )
    }

    private func handleVideoSizeChanged(_ newSize: CGSize) {
        guard newSize.width > 0, newSize.height > 0 else { return }
        activeVideoSize = newSize
        if case .streaming(let name, _) = connectionState {
            connectionState = .streaming(deviceName: name, videoSize: newSize)
        }
        window?.fitToDeviceAspect(
            videoSize: newSize,
            bezelPadding: bezelPadding,
            scaleMode: scaleMode,
            deviceDPI: activeDisplayDPI,
            animated: true
        )
    }

    private func scheduleAutoReconnect(for device: ADBDevice) {
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            for attempt in 1...5 {
                guard let self, !Task.isCancelled, !self.intentionalDisconnect else { return }
                let label = self.activeProfile?.marketName ?? device.displayName
                self.connectionState = .reconnecting(deviceName: label, attempt: attempt)
                try? await Task.sleep(nanoseconds: UInt64(attempt) * 1_500_000_000)
                guard !Task.isCancelled, !self.intentionalDisconnect else { return }

                await self.refreshDevices()
                if let matched = self.devices.first(where: { $0.serial == device.serial && $0.state == .device }) {
                    self.connect(to: matched, displayId: self.selectedDisplayId)
                    return
                }
            }

            guard let self, !Task.isCancelled, !self.intentionalDisconnect else { return }
            self.lastError = "Connection to \(device.displayName) was lost."
            self.disconnect()
        }
    }
}

extension AppState: ScrcpyClientDelegate {
    nonisolated public func scrcpyClient(_ client: ScrcpyClient, didUpdateStep step: String) {
        Task { @MainActor [weak self] in
            guard let self, self.scrcpyClient === client else { return }
            let name = self.activeProfile?.marketName ?? self.activeDevice?.displayName ?? "Android"
            self.connectionState = .connecting(deviceName: name, step: step)
        }
    }

    nonisolated public func scrcpyClient(_ client: ScrcpyClient, didConnect meta: ScrcpyStreamMeta) {
        let initialSize = CGSize(width: meta.width, height: meta.height)
        self.videoDecoder.configure(codec: meta.codec, initialSize: initialSize)
        Task { @MainActor [weak self] in
            guard let self, self.scrcpyClient === client else { return }
            self.activeVideoSize = initialSize
            let friendlyName = self.activeProfile?.marketName ?? meta.deviceName
            self.connectionState = .streaming(deviceName: friendlyName, videoSize: initialSize)
            self.window?.allowsBackgroundDrag = false
            self.window?.fitToDeviceAspect(
                videoSize: initialSize,
                bezelPadding: self.bezelPadding,
                scaleMode: self.scaleMode,
                deviceDPI: self.activeDisplayDPI,
                animated: true
            )
            if self.turnScreenOffOnConnect {
                self.isPhoneScreenOff = true
                self.inputHandler.setDisplayPower(on: false)
            }
        }
    }

    nonisolated public func scrcpyClient(_ client: ScrcpyClient, didReceiveVideoPacket packet: ScrcpyVideoPacket) {
        self.videoDecoder.decode(packet: packet)
    }

    nonisolated public func scrcpyClient(_ client: ScrcpyClient, didReceiveClipboard text: String) {
        Task { @MainActor in
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(text, forType: .string)
        }
    }

    nonisolated public func scrcpyClient(_ client: ScrcpyClient, didDisconnectWithError error: Error?) {
        Task { @MainActor [weak self] in
            guard let self, self.scrcpyClient === client else { return }
            self.scrcpyClient = nil
            self.videoDecoder.reset()

            if self.intentionalDisconnect {
                return
            }

            if self.autoReconnect, let device = self.activeDevice {
                self.scheduleAutoReconnect(for: device)
            } else {
                self.lastError = error?.localizedDescription ?? "Disconnected from device."
                self.disconnect()
            }
        }
    }
}

extension AppState: CompanionServerDelegate {
    nonisolated public func companionServer(_ server: CompanionServer, didUpdateListeningState port: UInt16?, hostIP: String?) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.companionPort = port
            self.companionHostIP = hostIP
            if let payload = server.currentQRPayload {
                self.companionQRImage = CompanionServer.generateQRCodeImage(from: payload.encodedString(), size: 170)
            } else {
                self.companionQRImage = nil
            }
        }
    }

    nonisolated public func companionServer(_ server: CompanionServer, didUpdateStatus message: String) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.statusMessage = message
        }
    }

    nonisolated public func companionServer(_ server: CompanionServer, didAcceptHandshake meta: CompanionProtocol.HandshakeMeta) {
        let codec = ScrcpyVideoCodec(rawValue: meta.codec.lowercased()) ?? .h264
        let initialSize = CGSize(width: meta.width, height: meta.height)
        self.videoDecoder.configure(codec: codec, initialSize: initialSize)

        let caps = DeviceHardwareProfile.detectCapabilities(
            manufacturer: meta.manufacturer,
            modelCode: meta.model,
            marketName: meta.deviceName,
            width: meta.width,
            height: meta.height,
            dpi: meta.dpi
        )
        let profile = DeviceHardwareProfile(
            manufacturer: meta.manufacturer,
            modelCode: meta.model,
            marketName: caps.friendlyName,
            physicalWidth: meta.width,
            physicalHeight: meta.height,
            densityDPI: meta.dpi > 0 ? meta.dpi : 420,
            isFoldableBook: caps.isFoldableBook,
            isFlip: caps.isFlip,
            isTablet: caps.isTablet,
            displays: [
                AndroidDisplayInfo(id: 0, name: "Screen", width: meta.width, height: meta.height, densityDPI: meta.dpi)
            ]
        )

        Task { @MainActor [weak self] in
            guard let self else { return }
            self.scrcpyClient?.stop(notifyDelegate: false)
            self.scrcpyClient = nil
            self.intentionalDisconnect = false
            self.activeTransportMode = .companion
            self.inputHandler.transportMode = .companion
            self.activeProfile = profile
            self.activeVideoSize = initialSize
            self.connectionState = .streaming(deviceName: caps.friendlyName, videoSize: initialSize)
            self.window?.allowsBackgroundDrag = false
            self.window?.fitToDeviceAspect(
                videoSize: initialSize,
                bezelPadding: self.bezelPadding,
                scaleMode: self.scaleMode,
                deviceDPI: self.activeDisplayDPI,
                animated: true
            )
            if self.turnScreenOffOnConnect {
                self.isPhoneScreenOff = true
                self.inputHandler.setDisplayPower(on: false)
            }
        }
    }

    nonisolated public func companionServer(_ server: CompanionServer, didReceiveVideoPacket packet: ScrcpyVideoPacket) {
        self.videoDecoder.decode(packet: packet)
    }

    nonisolated public func companionServer(_ server: CompanionServer, didReceiveClipboard text: String) {
        Task { @MainActor in
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(text, forType: .string)
        }
    }

    nonisolated public func companionServer(_ server: CompanionServer, didResizeStream width: Int, height: Int, dpi: Int) {
        let newSize = CGSize(width: width, height: height)
        Task { @MainActor [weak self] in
            guard let self, self.activeTransportMode == .companion else { return }
            if let old = self.activeProfile {
                let effectiveDPI = dpi > 0 ? dpi : old.densityDPI
                self.activeProfile = DeviceHardwareProfile(
                    manufacturer: old.manufacturer,
                    modelCode: old.modelCode,
                    marketName: old.marketName,
                    physicalWidth: width,
                    physicalHeight: height,
                    densityDPI: effectiveDPI,
                    isFoldableBook: old.isFoldableBook,
                    isFlip: old.isFlip,
                    isTablet: old.isTablet,
                    displays: [
                        AndroidDisplayInfo(id: 0, name: "Screen", width: width, height: height, densityDPI: effectiveDPI)
                    ]
                )
            }
            self.handleVideoSizeChanged(newSize)
        }
    }

    nonisolated public func companionServer(_ server: CompanionServer, didDisconnectWithError error: Error?) {
        Task { @MainActor [weak self] in
            guard let self, self.activeTransportMode == .companion else { return }
            if self.intentionalDisconnect { return }
            self.videoDecoder.reset()
            self.statusMessage = "Android Companion disconnected."
            self.disconnect()
        }
    }
}
