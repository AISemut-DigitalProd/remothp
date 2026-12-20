import SwiftUI
import AppKit

public struct OnboardingView: View {
    private enum ConnectionTab: String, CaseIterable {
        case easy = "Easy (No Dev Options)"
        case pro = "Pro (Zero-Install ADB)"
    }

    @ObservedObject var state: AppState
    @State private var activeTab: ConnectionTab = .easy
    @State private var showGuide: Bool = false
    @State private var showSettings: Bool = false
    @State private var showPairingForm: Bool = false

    public init(state: AppState) {
        self.state = state
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().overlay(Color.white.opacity(0.08))

            Picker("", selection: $activeTab) {
                ForEach(ConnectionTab.allCases, id: \.self) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 4)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    if activeTab == .easy {
                        easyCompanionCard
                    } else {
                        environmentCard
                        devicesSection
                        nearbyWirelessSection
                    }
                    collapsibleGuide
                    if showSettings {
                        settingsSection
                    }
                }
                .padding(18)
            }

            Divider().overlay(Color.white.opacity(0.08))
            footerBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(Color(nsColor: .windowBackgroundColor).opacity(0.65))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .preferredColorScheme(.dark)
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor.opacity(0.9), Color.blue.opacity(0.65)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 30, height: 30)
                Image(systemName: "iphone.gen3")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text("RemotHP")
                    .font(.system(size: 14, weight: .semibold))
                Text("Android Mirroring • 1:1 & Foldable Ready")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                state.alwaysOnTop.toggle()
            } label: {
                Image(systemName: state.alwaysOnTop ? "pin.fill" : "pin")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(state.alwaysOnTop ? Color.accentColor : .secondary)
                    .frame(width: 26, height: 26)
                    .background(Color.white.opacity(state.alwaysOnTop ? 0.12 : 0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .help("Always on Top")

            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    showSettings.toggle()
                }
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(showSettings ? Color.accentColor : .secondary)
                    .frame(width: 26, height: 26)
                    .background(Color.white.opacity(showSettings ? 0.12 : 0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .help("Settings & Scale")

            Button {
                NSApp.terminate(nil)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .background(Color.white.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .help("Quit RemotHP")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }

    // MARK: - Easy Mode (Companion App — No Developer Options)

    private var easyCompanionCard: some View {
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                Circle()
                    .fill(state.companionPort != nil ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)
                Text(state.companionPort != nil ? "Ready for RemotHP Android App (Wi-Fi / Hotspot)" : "Starting local receiver...")
                    .font(.system(size: 11, weight: .semibold))
                Spacer()
            }

            if let qrImage = state.companionQRImage {
                VStack(spacing: 8) {
                    Image(nsImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 158, height: 158)
                        .padding(10)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .shadow(color: .black.opacity(0.25), radius: 10, y: 4)

                    Text("Open RemotHP app on Android & scan QR or tap auto-discovered Mac")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("MAC ADDRESS")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.tertiary)
                    Text("\(state.companionHostIP ?? "—"):\(state.companionPort.map(String.init) ?? "—")")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("PAIR CODE")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.tertiary)
                    Text(state.companionServer.pairingToken)
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(10)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Label("No Developer Options & no USB cable required.", systemImage: "checkmark.seal.fill")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.green.opacity(0.9))
                Text("Install android-companion APK on your Android phone, connect to the same Wi-Fi (or phone Hotspot), and tap Start Mirroring.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    // MARK: - Environment Status

    private var environmentCard: some View {
        HStack(spacing: 10) {
            statusPill(
                title: "ADB",
                ok: state.adbPath != nil,
                detail: state.adbPath != nil ? "Ready" : "Missing"
            )
            statusPill(
                title: "scrcpy",
                ok: state.scrcpyServerPath != nil,
                detail: state.scrcpyServerPath != nil ? "v\(state.scrcpyServerVersion)" : "Missing"
            )
            Spacer()
            Button {
                state.refreshEnvironment()
                Task {
                    await state.refreshDevices()
                    await state.refreshNearbyMDNS()
                }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .background(Color.white.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .help("Refresh ADB, mDNS & Devices")
        }
        .padding(10)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.07), lineWidth: 1)
        )
    }

    private func statusPill(title: String, ok: Bool, detail: String) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(ok ? Color.green : Color.orange)
                .frame(width: 7, height: 7)
            Text(title)
                .font(.system(size: 11, weight: .medium))
            Text(detail)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.05), in: Capsule())
    }

    // MARK: - Detected Devices

    private var devicesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("DEVICES")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(state.devices.count) detected")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }

            if let error = state.lastError {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.system(size: 12))
                    Text(error)
                        .font(.system(size: 11))
                        .foregroundStyle(.primary.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button {
                        state.lastError = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(10)
                .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.3), lineWidth: 1)
                )
            }

            if state.devices.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "wifi.circle")
                        .font(.system(size: 24))
                        .foregroundStyle(.secondary)
                    Text("Waiting for Android device nearby...")
                        .font(.system(size: 12, weight: .medium))
                    Text("Pair once over Wi-Fi (Android 11+) for automatic cable-free mirroring, or plug in via USB.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
                .padding(.horizontal, 14)
                .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.06), lineWidth: 1)
                )
            } else {
                VStack(spacing: 8) {
                    ForEach(state.devices) { device in
                        deviceRow(device)
                    }
                }
            }
        }
    }

    private func deviceRow(_ device: ADBDevice) -> some View {
        let profile = state.deviceProfiles[device.serial]
        let formFactor = profile?.formFactor(forVideoSize: CGSize(width: profile?.physicalWidth ?? 0, height: profile?.physicalHeight ?? 0))
        let displayTitle = profile?.marketName ?? device.displayName

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                Image(systemName: iconName(for: device, formFactor: formFactor))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(device.state == .device ? Color.accentColor : .orange)
                    .frame(width: 28, height: 28)
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(displayTitle)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                        Text(device.connectionBadge)
                            .font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.white.opacity(0.09), in: Capsule())
                        if let ff = formFactor, ff != .standardPhone {
                            Text(ff.displayLabel)
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Color.accentColor.opacity(0.16), in: Capsule())
                        }
                    }

                    if let profile {
                        Text("\(profile.physicalWidth)×\(profile.physicalHeight) • \(profile.densityDPI) dpi")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text(device.serial)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                if device.state == .device {
                    HStack(spacing: 5) {
                        if !device.isWireless {
                            Button {
                                Task { await state.switchUSBToWireless(device: device) }
                            } label: {
                                if state.switchingWirelessSerial == device.serial {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "wifi")
                                        .font(.system(size: 11, weight: .semibold))
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help("Switch to Wi-Fi (unplug USB after)")
                        }

                        Button("Mirror") {
                            state.connect(to: device, displayId: 0)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                } else {
                    Text(device.state.displayLabel)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.orange.opacity(0.15), in: Capsule())
                }
            }

            // Multi-display picker for Foldables (Cover / Main) or dual-screen devices
            if device.state == .device, let displays = profile?.displays, displays.count > 1 {
                HStack(spacing: 6) {
                    Text("Screens:")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    ForEach(displays) { disp in
                        Button("\(disp.roleLabel) (\(disp.width)×\(disp.height))") {
                            state.connect(to: device, displayId: disp.id)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
            }

            if let guidance = device.state.guidanceMessage {
                Text(guidance)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.orange.opacity(0.95))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private func iconName(for device: ADBDevice, formFactor: DeviceFormFactor?) -> String {
        switch formFactor {
        case .foldableInner, .foldableCover:
            return "rectangle.split.2x1"
        case .tablet:
            return "ipad"
        default:
            return device.isWireless ? "wifi" : "iphone"
        }
    }

    // MARK: - Nearby Wi-Fi (mDNS) & Wireless Pairing (Zero-Cable)

    private var nearbyWirelessSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("NEARBY WI-FI & PAIRING (NO CABLE)")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(showPairingForm ? "Hide Pair" : "Pair Code") {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        showPairingForm.toggle()
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color.accentColor)
            }

            // Auto-discovered mDNS services
            if !state.nearbyServices.isEmpty {
                VStack(spacing: 6) {
                    ForEach(state.nearbyServices) { svc in
                        HStack(spacing: 8) {
                            Image(systemName: svc.kind == .tlsPairing ? "key.radiowaves.forward" : "dot.radiowaves.left.and.right")
                                .font(.system(size: 11))
                                .foregroundStyle(svc.kind == .tlsPairing ? .orange : .green)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(svc.kind == .tlsPairing ? "Ready to Pair" : "Nearby Android")
                                    .font(.system(size: 11, weight: .semibold))
                                Text(svc.address)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if svc.kind == .tlsPairing {
                                Button("Pair") {
                                    state.pairingAddressInput = svc.address
                                    withAnimation { showPairingForm = true }
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.mini)
                            } else {
                                Button("Connect") {
                                    Task { await state.connectWirelessDevice(address: svc.address) }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                        .padding(8)
                        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                }
            }

            // Android 11+ Wireless Pairing Form (IP:Port + 6-digit Pairing Code)
            if showPairingForm {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Open Android Settings -> Developer Options -> Wireless Debugging -> Pair device with pairing code")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        TextField("IP:PairPort", text: $state.pairingAddressInput)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                        TextField("6-digit code", text: $state.pairingCodeInput)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11, design: .monospaced))
                            .frame(width: 88)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                        Button {
                            Task { await state.pairWirelessDevice() }
                        } label: {
                            if state.isPairingWireless {
                                ProgressView().controlSize(.mini)
                            } else {
                                Text("Pair")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(state.pairingAddressInput.isEmpty || state.pairingCodeInput.isEmpty || state.isPairingWireless)
                    }
                }
                .padding(9)
                .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.25), lineWidth: 1)
                )
            }

            // Direct IP:Port connect
            HStack(spacing: 8) {
                TextField("192.168.1.50:5555", text: $state.wirelessAddressInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5, design: .monospaced))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.09), lineWidth: 1)
                    )
                    .onSubmit {
                        Task { await state.connectWirelessDevice() }
                    }

                Button {
                    Task { await state.connectWirelessDevice() }
                } label: {
                    if state.isConnectingWireless {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("Connect")
                            .font(.system(size: 11, weight: .semibold))
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .disabled(state.wirelessAddressInput.trimmingCharacters(in: .whitespaces).isEmpty || state.isConnectingWireless)
            }
        }
    }

    // MARK: - Guide

    private var collapsibleGuide: some View {
        DisclosureGroup(isExpanded: $showGuide) {
            VStack(alignment: .leading, spacing: 6) {
                guideStep("1", "Android 11+ (No Cable): Enable Wireless Debugging -> Pair with pairing code once. Next time RemotHP auto-detects & connects over Wi-Fi/Hotspot.")
                guideStep("2", "Foldables (Galaxy Z Fold 4/5/6): Fold or unfold anytime to auto-adapt screen ratio, or use the Cover/Main screen switcher.")
                guideStep("3", "1:1 Scale: Toggle Fit / 1:1 Real Size / 1:1 Pixel from the hover control bar or Cmd+1.")
                guideStep("4", "Move Window: Drag the top hover pill, drag the thin bezel, or hold Option + Drag anywhere.")
            }
            .padding(.top, 6)
        } label: {
            Label("Quick Guide (Wireless, Foldables & 1:1 Scale)", systemImage: "questionmark.circle")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .padding(10)
        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private func guideStep(_ num: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Text(num)
                .font(.system(size: 10, weight: .bold))
                .frame(width: 16, height: 16)
                .background(Color.accentColor.opacity(0.25), in: Circle())
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Settings

    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("DISPLAY, SCALE & PATHS")
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(.secondary)

            Picker("Window Scale", selection: $state.scaleMode) {
                ForEach(WindowScaleMode.allCases, id: \.self) { mode in
                    Text(mode.shortLabel).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .font(.system(size: 11))

            Picker("Video Codec", selection: $state.selectedCodec) {
                Text("H.264 (Low Latency)").tag(ScrcpyVideoCodec.h264)
                Text("H.265 / HEVC").tag(ScrcpyVideoCodec.h265)
            }
            .pickerStyle(.segmented)
            .font(.system(size: 11))

            Toggle("Thin Phone Bezel", isOn: $state.showBezel)
                .font(.system(size: 11.5))
            Toggle("Auto-Connect Nearby Wi-Fi (mDNS)", isOn: $state.autoConnectNearbyWiFi)
                .font(.system(size: 11.5))
            Toggle("Auto-Mirror When 1 Device Connects", isOn: $state.autoMirrorSingleDevice)
                .font(.system(size: 11.5))
            Toggle("Auto-Reconnect on Drop", isOn: $state.autoReconnect)
                .font(.system(size: 11.5))

            VStack(alignment: .leading, spacing: 4) {
                Text("ADB Path (optional)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                TextField(state.adbPath ?? "/opt/homebrew/bin/adb", text: $state.customADBPath)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("scrcpy-server Path (optional)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                TextField(state.scrcpyServerPath ?? "Bundled scrcpy-server-v3.1", text: $state.customScrcpyServerPath)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack {
            Text(state.statusMessage ?? "Drag anywhere on this card to move")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            Text("Zero-Install ADB")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
    }
}
