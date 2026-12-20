import SwiftUI

/// Click-to-expand vertical floating control bar anchored at the middle-right edge of the mirrored screen.
public struct FloatingControlBar: View {
    @ObservedObject var state: AppState
    @Binding var isExpanded: Bool

    public let onBack: () -> Void
    public let onHome: () -> Void
    public let onRecents: () -> Void
    public let onRotate: () -> Void
    public let onDisconnect: () -> Void

    public init(
        state: AppState,
        isExpanded: Binding<Bool>,
        onBack: @escaping () -> Void,
        onHome: @escaping () -> Void,
        onRecents: @escaping () -> Void,
        onRotate: @escaping () -> Void,
        onDisconnect: @escaping () -> Void
    ) {
        self.state = state
        self._isExpanded = isExpanded
        self.onBack = onBack
        self.onHome = onHome
        self.onRecents = onRecents
        self.onRotate = onRotate
        self.onDisconnect = onDisconnect
    }

    private var availableDisplays: [AndroidDisplayInfo] {
        state.activeProfile?.displays ?? []
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 6) {
            if isExpanded {
                verticalMenu
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }

            // Compact middle-right toggle handle button
            Button {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                    isExpanded.toggle()
                }
            } label: {
                Image(systemName: isExpanded ? "chevron.right" : "chevron.left")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white.opacity(0.92))
                    .frame(width: 22, height: 48)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(.ultraThinMaterial)
                            .overlay(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(Color.black.opacity(0.42))
                            )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.20), lineWidth: 0.8)
                    )
                    .shadow(color: .black.opacity(0.32), radius: 8, x: -2, y: 2)
            }
            .buttonStyle(.plain)
            .help(isExpanded ? "Hide Controls" : "Show Controls")
        }
    }

    private var verticalMenu: some View {
        VStack(spacing: 4) {
            controlButton(icon: "chevron.backward", help: "Back", action: onBack)
            controlButton(icon: "circle", help: "Home", action: onHome)
            controlButton(icon: "square.on.square", help: "Recents", action: onRecents)

            divider

            // Physical Screen Off (Pro Mode / scrcpy) or 1% Ultra-Dim Standby (Easy Mode / Companion)
            controlButton(
                icon: state.isPhoneScreenOff ? "moon.fill" : "moon",
                help: state.activeTransportMode == .scrcpy
                    ? (state.isPhoneScreenOff ? "Turn Phone Screen On" : "Turn Phone Screen Off (iPhone Mode)")
                    : (state.isPhoneScreenOff ? "Restore Phone Screen Brightness" : "Ultra-Dim Standby 1% (Never Sleep)"),
                isActive: state.isPhoneScreenOff
            ) {
                state.togglePhoneScreenPower()
            }

            // Switch Cover / Main display on Foldables
            if availableDisplays.count > 1 {
                controlButton(
                    icon: "rectangle.2.swap",
                    help: "Switch Display (Cover / Main)",
                    isActive: state.selectedDisplayId != 0
                ) {
                    if let currentIndex = availableDisplays.firstIndex(where: { $0.id == state.selectedDisplayId }) {
                        let nextDisp = availableDisplays[(currentIndex + 1) % availableDisplays.count]
                        state.switchDisplay(to: nextDisp.id)
                    } else if let firstAlt = availableDisplays.first(where: { $0.id != state.selectedDisplayId }) {
                        state.switchDisplay(to: firstAlt.id)
                    }
                }
            }

            // Scale Mode toggle (Fit / 1:1 Real / 1:1 Px)
            Button {
                state.cycleScaleMode()
            } label: {
                Text(state.scaleMode == .fit ? "Fit" : "1:1")
                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                    .foregroundStyle(state.scaleMode == .fit ? .white.opacity(0.92) : Color.accentColor)
                    .frame(width: 30, height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(state.scaleMode == .fit ? Color.white.opacity(0.08) : Color.accentColor.opacity(0.22))
                    )
            }
            .buttonStyle(.plain)
            .help("Scale: \(state.scaleMode.shortLabel) (Cmd+1)")

            controlButton(icon: "rotate.right", help: "Rotate Screen (Cmd+R)", action: onRotate)
            controlButton(
                icon: state.showBezel ? "iphone.gen3" : "rectangle.roundedtop",
                help: state.showBezel ? "Hide Bezel (Cmd+B)" : "Show Bezel (Cmd+B)",
                isActive: state.showBezel
            ) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    state.showBezel.toggle()
                }
            }
            controlButton(
                icon: state.alwaysOnTop ? "pin.fill" : "pin",
                help: state.alwaysOnTop ? "Unpin Window (Cmd+T)" : "Always on Top (Cmd+T)",
                isActive: state.alwaysOnTop
            ) {
                state.alwaysOnTop.toggle()
            }

            divider

            controlButton(
                icon: "xmark",
                help: "Disconnect (Cmd+W)",
                tint: .red.opacity(0.92),
                action: onDisconnect
            )
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 5)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color.black.opacity(0.45))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8)
        )
        .shadow(color: .black.opacity(0.38), radius: 14, x: -3, y: 6)
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.16))
            .frame(width: 18, height: 1)
            .padding(.vertical, 2)
    }

    private func controlButton(
        icon: String,
        help: String,
        isActive: Bool = false,
        tint: Color = .white,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(isActive ? Color.accentColor : tint.opacity(0.92))
                .frame(width: 30, height: 30)
                .background(
                    Circle()
                        .fill(isActive ? Color.accentColor.opacity(0.20) : Color.white.opacity(0.001))
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
