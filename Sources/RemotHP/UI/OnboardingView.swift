import SwiftUI
import AppKit

public struct OnboardingView: View {
    private enum ConnectionTab: String, CaseIterable {
        case easy = "Easy Wi-Fi"
        case pro = "Pro (USB / ADB)"
    }

    @ObservedObject var state: AppState
    @State private var activeTab: ConnectionTab = .easy
    @State private var showSettings: Bool = false
    @State private var showPairingForm: Bool = false
    @State private var copiedCode: Bool = false

    public init(state: AppState) {
        self.state = state
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar

            // Clean pill tab switcher
            Picker("", selection: $activeTab) {
                ForEach(ConnectionTab.allCases, id: \.self) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 20)
            .padding(.bottom, 12)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 14) {
                    if activeTab == .easy {
                        easyCompanionCard
                    } else {
                        environmentRow
                        devicesSection
                        nearbyWirelessSection
                    }

                    if showSettings {
                        settingsSection
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 18)
            }

            footerBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .fill(Color(nsColor: .windowBackgroundColor).opacity(0.76))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .preferredColorScheme(.dark)
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.accentColor)
                    .frame(width: 30, height: 30)
                Image(systemName: "iphone.gen3")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 0) {
                Text("RemotHP")
                    .font(.system(size: 15, weight: .bold))
                Text(state.companionPort != nil ? "Ready to connect" : "Starting receiver...")
                    .font(.system(size: 11))
                    .foregroundStyle(state.companionPort != nil ? Color.green.opacity(0.95) : .secondary)
            }

            Spacer()

            Button {
                state.alwaysOnTop.toggle()
            } label: {
                Image(systemName: state.alwaysOnTop ? "pin.fill" : "pin")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(state.alwaysOnTop ? Color.accentColor : .secondary)
                    .frame(width: 28, height: 28)
                    .background(Color.white.opacity(state.alwaysOnTop ? 0.14 : 0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .help("Always on Top (Cmd+T)")

            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    showSettings.toggle()
                }
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(showSettings ? Color.accentColor : .secondary)
                    .frame(width: 28, height: 28)
                    .background(Color.white.opacity(showSettings ? 0.14 : 0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .help("Settings")

            Button {
                NSApp.terminate(nil)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .background(Color.white.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .help("Quit RemotHP")
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    // MARK: - Easy Mode (Clean, Large Pair Code for Everyday Users)

    private var easyCompanionCard: some View {
        VStack(spacing: 16) {
            // HUGE, High-Contrast Pair Code Card
            VStack(spacing: 8) {
                Text("PAIR CODE")
                    .font(.system(size: 10.5, weight: .bold))
                    .tracking(1.6)
                    .foregroundStyle(.secondary)

                Text(state.companionServer.pairingToken)
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .tracking(6)
                    .foregroundStyle(.white)
                    .textSelection(.enabled)
                    .padding(.vertical, 2)

                HStack(spacing: 8) {
                    Button {
                        let pb = NSPasteboard.general
                        pb.clearContents()
                        pb.setString(state.companionServer.pairingToken, forType: .string)
                        withAnimation(.easeInOut(duration: 0.15)) { copiedCode = true }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            withAnimation(.easeInOut(duration: 0.2)) { copiedCode = false }
                        }
                    } label: {
                        Label(copiedCode ? "Copied" : "Copy Code", systemImage: copiedCode ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Text("\(state.companionHostIP ?? "—"):\(state.companionPort.map(String.init) ?? "—")")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.06), in: Capsule())
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
            .padding(.horizontal, 14)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor.opacity(0.22), Color.white.opacity(0.04)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.35), lineWidth: 1)
            )

            // Compact QR Code + 3 Simple Steps
            HStack(alignment: .center, spacing: 14) {
                if let qrImage = state.companionQRImage {
                    Image(nsImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 104, height: 104)
                        .padding(7)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .shadow(color: .black.opacity(0.22), radius: 8, y: 3)
                }

                VStack(alignment: .leading, spacing: 9) {
                    stepRow("1", "Open RemotHP app on your Android phone.")
                    stepRow("2", "Use the same Wi-Fi (or phone Hotspot).")
                    stepRow("3", "Type the big code above & tap Start.")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.07), lineWidth: 1)
            )

            // Clear status line
            HStack(spacing: 6) {
                Image(systemName: "checkmark.shield")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.green)
                Text("No cable & no Developer Options needed.")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 2)
        }
    }

    private func stepRow(_ num: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(num)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(Color.accentColor.opacity(0.85), in: Circle())
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(.primary.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Pro Mode (ADB)

    private var environmentRow: some View {
        HStack(spacing: 8) {
            statusPill(title: "ADB", ok: state.adbPath != nil, detail: state.adbPath != nil ? "Ready" : "Missing")
            statusPill(title: "scrcpy", ok: state.scrcpyServerPath != nil, detail: state.scrcpyServerPath != nil ? "v\(state.scrcpyServerVersion)" : "Missing")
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
            .help("Refresh devices")
        }
        .padding(9)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func statusPill(title: String, ok: Bool, detail: String) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(ok ? Color.green : Color.orange)
                .frame(width: 6.5, height: 6.5)
            Text(title)
                .font(.system(size: 11, weight: .semibold))
            Text(detail)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.white.opacity(0.05), in: Capsule())
    }

    private var devicesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("DEVICES")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(state.devices.count) found")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }

            if let error = state.lastError {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.system(size: 11.5))
                    Text(error)
                        .font(.system(size: 11))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button { state.lastError = nil } label: {
                        Image(systemName: "xmark").font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(10)
                .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if state.devices.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "cable.connector.horizontal")
                        .font(.system(size: 20))
                        .foregroundStyle(.secondary)
                    Text("No USB or Wireless ADB device")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Plug in via USB with USB Debugging enabled, or pair over Wi-Fi below.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
                .padding(.horizontal, 14)
                .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: formFactor == .foldableInner || formFactor == .foldableCover ? "rectangle.split.2x1" : (device.isWireless ? "wifi" : "iphone"))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(device.state == .device ? Color.accentColor : .orange)
                    .frame(width: 30, height: 30)
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(displayTitle)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)
                        Text(device.connectionBadge)
                            .font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.white.opacity(0.1), in: Capsule())
                    }
                    if let profile {
                        Text("\(profile.physicalWidth)×\(profile.physicalHeight) • \(profile.densityDPI) dpi")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                    } else {
                        Text(device.serial)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                if device.state == .device {
                    if !device.isWireless {
                        Button {
                            Task { await state.switchUSBToWireless(device: device) }
                        } label: {
                            if state.switchingWirelessSerial == device.serial {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "wifi").font(.system(size: 11, weight: .semibold))
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Switch to Wi-Fi")
                    }

                    Button("Mirror") {
                        state.connect(to: device, displayId: 0)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                } else {
                    Text(device.state.displayLabel)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.orange.opacity(0.15), in: Capsule())
                }
            }

            if device.state == .device, let displays = profile?.displays, displays.count > 1 {
                HStack(spacing: 6) {
                    ForEach(displays) { disp in
                        Button("\(disp.roleLabel)") {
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
            }
        }
        .padding(11)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
    }

    private var nearbyWirelessSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("WI-FI ADB")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(showPairingForm ? "Hide Pair" : "Pair Code") {
                    withAnimation(.easeInOut(duration: 0.16)) { showPairingForm.toggle() }
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color.accentColor)
            }

            if showPairingForm {
                HStack(spacing: 6) {
                    TextField("IP:PairPort", text: $state.pairingAddressInput)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    TextField("Code", text: $state.pairingCodeInput)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11, design: .monospaced))
                        .frame(width: 72)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    Button("Pair") {
                        Task { await state.pairWirelessDevice() }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(state.pairingAddressInput.isEmpty || state.pairingCodeInput.isEmpty || state.isPairingWireless)
                }
            }

            HStack(spacing: 8) {
                TextField("192.168.1.50:5555", text: $state.wirelessAddressInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5, design: .monospaced))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .onSubmit { Task { await state.connectWirelessDevice() } }

                Button("Connect") {
                    Task { await state.connectWirelessDevice() }
                }
                .buttonStyle(.bordered)
                .disabled(state.wirelessAddressInput.trimmingCharacters(in: .whitespaces).isEmpty || state.isConnectingWireless)
            }
        }
    }

    // MARK: - Settings

    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("PREFERENCES")
                .font(.system(size: 10, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(.secondary)

            Picker("Scale", selection: $state.scaleMode) {
                ForEach(WindowScaleMode.allCases, id: \.self) { mode in
                    Text(mode.shortLabel).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            Picker("Codec", selection: $state.selectedCodec) {
                Text("H.264").tag(ScrcpyVideoCodec.h264)
                Text("H.265").tag(ScrcpyVideoCodec.h265)
            }
            .pickerStyle(.segmented)

            Toggle("Thin Phone Bezel", isOn: $state.showBezel).font(.system(size: 11.5))
            Toggle("Turn Off Phone Screen on Mirror (Pro)", isOn: $state.turnScreenOffOnConnect).font(.system(size: 11.5))
            Toggle("Auto-Connect Nearby Wi-Fi", isOn: $state.autoConnectNearbyWiFi).font(.system(size: 11.5))
            Toggle("Auto-Mirror Single Device", isOn: $state.autoMirrorSingleDevice).font(.system(size: 11.5))
            Toggle("Auto-Reconnect", isOn: $state.autoReconnect).font(.system(size: 11.5))
        }
        .padding(12)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack {
            Text(state.statusMessage ?? "Drag anywhere on this card to move")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            Text("AISemut.org")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.02))
    }
}
