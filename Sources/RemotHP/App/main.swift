import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: FramelessWindow!
    private let appState = AppState()
    private var sigIntSource: DispatchSourceSignal?
    private var sigTermSource: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        setupMenuBar()
        installSignalHandlers()

        let initialRect = NSRect(x: 0, y: 0, width: 400, height: 560)
        window = FramelessWindow(contentRect: initialRect)
        appState.window = window
        window.setAlwaysOnTop(appState.alwaysOnTop)
        window.bezelDragMargin = appState.showBezel ? 10 : 0

        let hostingView = NSHostingView(rootView: MirrorContentView(state: appState))
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        window.contentView = hostingView

        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        appState.startDevicePolling()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        appState.cleanupForTermination()
    }

    private func installSignalHandlers() {
        signal(SIGINT, SIG_IGN)
        signal(SIGTERM, SIG_IGN)

        let intSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        intSource.setEventHandler {
            NSApp.terminate(nil)
        }
        intSource.resume()
        self.sigIntSource = intSource

        let termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        termSource.setEventHandler {
            NSApp.terminate(nil)
        }
        termSource.resume()
        self.sigTermSource = termSource
    }

    @objc private func toggleAlwaysOnTop() {
        appState.alwaysOnTop.toggle()
    }

    @objc private func toggleBezel() {
        appState.showBezel.toggle()
    }

    @objc private func cycleScaleMode() {
        appState.cycleScaleMode()
    }

    @objc private func rotateScreen() {
        if case .streaming = appState.connectionState {
            appState.inputHandler.sendRotate()
        }
    }

    @objc private func disconnectOrClose() {
        if appState.connectionState.isMirroring {
            appState.disconnect()
        } else {
            window.close()
        }
    }

    private func setupMenuBar() {
        let mainMenu = NSMenu()

        // App menu
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(
            withTitle: "Quit RemotHP",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu

        // Device / Window menu
        let deviceMenuItem = NSMenuItem()
        mainMenu.addItem(deviceMenuItem)
        let deviceMenu = NSMenu(title: "Device")
        deviceMenu.addItem(withTitle: "Cycle Scale (Fit / 1:1 Real / 1:1 Px)", action: #selector(cycleScaleMode), keyEquivalent: "1")
        deviceMenu.addItem(withTitle: "Rotate Screen", action: #selector(rotateScreen), keyEquivalent: "r")
        deviceMenu.addItem(withTitle: "Toggle Bezel", action: #selector(toggleBezel), keyEquivalent: "b")
        deviceMenu.addItem(withTitle: "Toggle Always on Top", action: #selector(toggleAlwaysOnTop), keyEquivalent: "t")
        deviceMenu.addItem(.separator())
        deviceMenu.addItem(withTitle: "Disconnect / Close", action: #selector(disconnectOrClose), keyEquivalent: "w")
        deviceMenuItem.submenu = deviceMenu

        NSApp.mainMenu = mainMenu
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
