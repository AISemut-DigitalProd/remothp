import SwiftUI

/// Auto-hiding macOS floating glassmorphism control bar displayed on hover.
public struct FloatingControlBar: View {
    @ObservedObject var state: AppState
    public let onBack: () -> Void
    public let onHome: () -> Void
    public let onRecents: () -> Void
    public let onRotate: () -> Void
    public let onDisconnect: () -> Void

    public init(
        state: AppState,
        onBack: @escaping () -> Void,
        onHome: @escaping () -> Void,
        onRecents: @escaping () -> Void,
        onRotate: @escaping () -> Void,
        onDisconnect: @escaping () -> Void
    ) {
        self.state = state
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
        HStack(spacing: 4) {
            controlButton(icon: "chevron.backward", help: "Back", action: onBack)
            controlButton(icon: "circle", help: "Home", action: onHome)
            controlButton(icon: "square.on.square", help: "Recents", action: onRecents)

            divider

            // Switch Cover / Main display on Foldables or multi-display phones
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

            // Scale Mode toggle (Fit / 1:1 Real Size / 1:1 Pixel)
            Button {
                state.cycleScaleMode()
            } label: {
                Text(state.scaleMode.shortLabel)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(state.scaleMode == .fit ? .white.opacity(0.9) : Color.accentColor)
                    .padding(.horizontal, 7)
                    .frame(height: 24)
                    .background(
                        Capsule()
                            .fill(state.scaleMode == .fit ? Color.white.opacity(0.08) : Color.accentColor.opacity(0.2))
                    )
            }
            .buttonStyle(.plain)
            .help("Scale Mode: Fit / 1:1 Real Physical Size / 1:1 Pixel (Cmd+1)")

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
                tint: .red.opacity(0.9),
                action: onDisconnect
            )
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            Capsule(style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    Capsule(style: .continuous)
                        .fill(Color.black.opacity(0.38))
                )
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8)
        )
        .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.16))
            .frame(width: 1, height: 15)
            .padding(.horizontal, 2)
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
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isActive ? Color.accentColor : tint.opacity(0.92))
                .frame(width: 28, height: 28)
                .background(
                    Circle()
                        .fill(isActive ? Color.accentColor.opacity(0.18) : Color.white.opacity(0.001))
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
