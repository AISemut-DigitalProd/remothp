<p align="center">
  <img src="assets/logo.png" alt="RemotHP — Android Mirroring for macOS" width="260" />
</p>

<h2 align="center">
  <a href="https://remothp.aisemut.org">https://remothp.aisemut.org</a>
</h2>

<p align="center">
  <strong>Frameless, Native Android Mirroring for macOS — Inspired by Apple iPhone Mirroring.</strong>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B%20(Apple%20Silicon%20%26%20Intel)-000000?style=flat-square&logo=apple" alt="macOS 14+" />
  <img src="https://img.shields.io/badge/Swift-SwiftUI%20%2B%20AppKit-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift" />
  <img src="https://img.shields.io/badge/VideoToolbox-H.264%20%2F%20H.265-3B82F6?style=flat-square" alt="VideoToolbox" />
  <img src="https://img.shields.io/badge/Android-Zero--Install%20ADB%20%2B%20Companion%20App-3DDC84?style=flat-square&logo=android&logoColor=white" alt="Android" />
</p>

---

## Screenshots

<p align="center">
  <img src="assets/screenshot-easy-mode.png" alt="RemotHP Easy Mode (QR & No Developer Options)" width="360" />
  &nbsp;&nbsp;&nbsp;&nbsp;
  <img src="assets/screenshot-pro-mode.png" alt="RemotHP Pro Mode (Zero-Install ADB)" width="360" />
</p>

<p align="center">
  <em>Left: <strong>Easy Mode</strong> (QR / Bonjour Wi-Fi Auto-Discovery, No Developer Options) &nbsp;•&nbsp; Right: <strong>Pro Mode</strong> (Zero-Install ADB USB & Wireless mDNS)</em>
</p>

---

## Key Features

### 1. Apple iPhone Mirroring–Style Frameless UX
- **Borderless & Transparent Window:** Built with native AppKit `NSWindow` (`.borderless`, `.resizable`, `isOpaque = false`, `backgroundColor = .clear`), continuous rounded corners, and native macOS desktop drop shadow.
- **Optional Thin Bezel:** Toggle a sleek dark titanium bezel or go completely edge-to-edge (`Cmd+B`).
- **Middle-Right Expandable Control Bar:** Click-to-expand vertical glassmorphism menu (`Back`, `Home`, `Recents`, `Screen Off / Ultra-Dim`, `Switch Screen`, `Scale 1:1`, `Rotate`, `Bezel`, `Pin`, `Disconnect`) anchored at the middle-right edge so it **never blocks Android's bottom navigation bar or keyboard**, paired with a draggable **Top Hover Pill**.
- **Edge-Gesture-Safe Window Dragging:** Move the frameless window by dragging the **Top Hover Pill**, the thin outer bezel, or holding **`Option + Drag`** anywhere on the screen — without intercepting Android's native edge-swipe Back/Home gestures.
- **Always on Top:** Pin your Android device above other macOS windows (`Cmd+T`).

### 2. Hybrid Connection Modes (Everyday Users & Power Users)
| Capability | Easy Mode *(Everyday Users)* | Pro Mode *(Zero-Install)* |
|---|---|---|
| **Requires Developer Options?** | **No** | Yes (USB / Wireless Debugging) |
| **Android App Required?** | Yes (`remothp.apk` Companion) | **No** (`scrcpy-server v3.1` pushed via ADB) |
| **Cable-Free Wireless** | Bonjour/mDNS Auto-Discovery + Large 6-char Pair Code & QR | Android 11+ Wireless Pairing (`adb pair`) + mDNS Auto-Connect + 1-Click USB → Wi-Fi |
| **Standby / Screen-Off Control** | **Never-Sleep Standby** (`FLAG_KEEP_SCREEN_ON` overlay) + **1% Ultra-Dim Mode** (Moon icon) | **True Physical Screen Off** (`POWER_MODE_OFF`, manual Moon icon or Auto-Off on connect) |
| **Foldable Live Resize** | Live `VirtualDisplay.resize()` + `0x12` resize packet (Android 14+ safe) | Live `scrcpy-server` dynamic resolution & `display_id` switcher |
| **Full Input Control** | Tap, swipe, scroll, typing, clipboard (`AccessibilityService`) | Tap, swipe, scroll, typing, 2-way clipboard (`scrcpy-server v3.1`) |

### 3. Screen-Off & Standby Never-Sleep Control (iPhone Mirroring Experience)
- **Pro Mode — True Physical Screen Off:** Click the **Moon icon (`🌙`)** in the control bar — or enable **"Turn Off Phone Screen on Mirror (Pro)"** in Settings — to turn your Android phone's physical screen completely off (`POWER_MODE_OFF`) while continuing to view and control everything on your Mac.
- **Easy Mode — Never-Sleep Standby & 1% Ultra-Dim:** Uses a 1×1 transparent `TYPE_ACCESSIBILITY_OVERLAY` (`FLAG_KEEP_SCREEN_ON`) plus `PARTIAL_WAKE_LOCK` so Android never times out or kills `MediaProjection` mid-session. Tap the **Moon icon (`🌙`)** to toggle **1% Ultra-Dim Standby** — dimming the physical OLED panel to 1% to save battery while the Mac stream stays at full brightness.

### 4. True 1:1 Physical Scale & Device Profiling
- **Automatic Hardware Detection:** Queries device manufacturer, model, resolution (`wm size`), and pixel density (`wm density` DPI) to adapt window geometry automatically.
- **3 Window Scale Modes (`Cmd+1`):**
  - **`Fit`** — Comfortably fits your macOS desktop while locking exact aspect ratio.
  - **`1:1 Real`** — Maps your Mac display's physical millimeters (`CGDisplayScreenSize`) against Android's physical DPI so the mirrored phone matches its **true real-world 1:1 physical size**.
  - **`1:1 Px`** — Native 1:1 macOS backing pixel scale.

### 5. Foldable & Dual-Screen Support (Live Fold / Unfold)
- Automatically identifies book-style foldables and flip devices including **Samsung Galaxy Z Fold 2/3/4/5/6/7**, **Galaxy Z Flip**, **Google Pixel Fold**, **OnePlus Open**, **OPPO Find N**, **Xiaomi Mix Fold**, and **Honor Magic V**.
- **Live Fold / Unfold Window Resize:** Opening or closing a foldable dynamically resizes the macOS window frame, aspect ratio, DPI, and corner radius between **Cover Screen** (`28pt`) and **Main Inner Screen** (`18pt`) — works seamlessly in both **Easy Mode** (Android 14+ compliant `VirtualDisplay.resize()` without interrupting `MediaProjection`) and **Pro Mode**, with fresh touch coordinate mapping.
- **Dual-Display Switcher (`display_id`):** Switch directly between the Front Cover display and Main Inner display from the device card or the Floating Control Bar.

### 6. Native Hardware Performance & Resilience
- **Ultra-Low-Latency Hardware Decoding:** Custom H.264/H.265 Annex-B NAL parser feeding **VideoToolbox** (`VTDecompressionSession`) and **`AVSampleBufferDisplayLayer`** (`DisplayImmediately`) for smooth 60 FPS playback with minimal CPU/RAM overhead (even on 8 GB Apple Silicon Macs).
- **Direct Input & Clipboard Sync:** Click to tap, drag to swipe, right-click for Back/Screen On, trackpad/mouse wheel scroll, direct macOS keyboard typing, plus **`Cmd+C`**, **`Cmd+X`**, **`Cmd+V`**, and **`Cmd+A`**.
- **Auto-Reconnect & Clean Teardown:** Automatically retries dropped connections and synchronously terminates `scrcpy-server` and removes ADB port forwards when the window closes or the app quits.

---

## Project Architecture

<p align="center">
  <img src="assets/architecture-blueprint.png" alt="RemotHP System Architecture Blueprint" width="100%" />
</p>

```text
remothp/
├── Package.swift                        # SwiftPM manifest (macOS 14+)
├── scripts/
│   └── build-app.sh                     # Builds release RemotHP.app bundle with AppIcon.icns
├── assets/
│   ├── logo.png                         # RemotHP brand wordmark lockup
│   ├── icon.png                         # Minimalist square squircle app icon
│   ├── AppIcon.icns                     # Native macOS application icon
│   ├── architecture-blueprint.png       # System architecture blueprint diagram
│   ├── screenshot-easy-mode.png         # Easy Mode screenshot (QR & Bonjour)
│   └── screenshot-pro-mode.png          # Pro Mode screenshot (Zero-Install ADB)
├── Sources/RemotHP/
│   ├── App/                             # main.swift (AppDelegate, menu, signals), AppState.swift
│   ├── ADB/                             # ADBDevice, ADBManager (mDNS, pair, USB->Wi-Fi), DeviceHardwareProfile
│   ├── ScrcpyProtocol/                  # ScrcpyConfig, ScrcpySocket, ScrcpyProtocol, ControlMessage, ScrcpyClient
│   ├── Companion/                       # CompanionProtocol, CompanionServer (Bonjour + TCP + QR)
│   ├── Decoder/                         # AnnexBParser (H.264/H.265), VideoDecoder (VideoToolbox + AVSampleBufferDisplayLayer)
│   ├── Input/                           # AndroidKeycode, InputHandler (dual scrcpy & companion transport)
│   ├── UI/                              # FramelessWindow, VideoDisplayView, FloatingControlBar, OnboardingView, MirrorContentView
│   └── Resources/
│       └── scrcpy-server-v3.1           # Bundled scrcpy-server binary (zero external setup)
├── Tests/RemotHPTests/                  # Unit tests (ADB, mDNS, Foldable, Annex-B, ControlMessage, Companion)
└── android-companion/                   # Android Companion App (Kotlin, MediaProjection, AccessibilityService, NSD)
```

---

## Build & Run

### 1. macOS App (`RemotHP.app`)
**Requirements:** macOS 14+, Xcode / Swift 5.10+, and `adb` (optional if using Easy Mode only; for Pro Mode, `adb` is auto-detected from Homebrew or Android SDK).

```bash
# Run unit tests
swift test

# Build & package release bundle at build/RemotHP.app
./scripts/build-app.sh

# Optional: package distributable DMG installer
./scripts/build-dmg.sh

# Launch the app
open build/RemotHP.app
```

### 2. Android Companion App (Easy Mode — No Developer Options)
**Requirements:** Android SDK & Gradle (or open `android-companion/` in Android Studio).

```bash
cd android-companion
gradle assembleRelease --no-daemon
```

The signed release APK is generated at:
`android-companion/app/build/outputs/apk/release/remothp.apk`

Install the APK on your Android phone, ensure both devices share the same Wi-Fi (or connect your Mac to your phone's Hotspot), open **RemotHP** on both devices, enter the **6-character Pair Code**, and tap **Start Mirroring**.

---

## Keyboard Shortcuts (macOS)

| Shortcut | Action |
|---|---|
| `Option + Drag` | Move the frameless window from anywhere |
| `Right Click` | Android **Back** / Wake screen |
| `Cmd + C` / `Cmd + X` / `Cmd + V` | Two-way copy, cut, and paste (macOS ↔ Android) |
| `Cmd + A` | Select All in Android text fields |
| `Cmd + 1` | Cycle window scale (**Fit** / **1:1 Real** / **1:1 Px**) |
| `Cmd + R` | Rotate Android screen orientation |
| `Cmd + B` | Toggle thin phone bezel |
| `Cmd + T` | Toggle **Always on Top** |
| `Cmd + W` | Disconnect mirroring / close window |
| `Cmd + Q` | Quit and clean up ADB tunnels & remote server |

---

<p align="center">
  Built with native Swift (SwiftUI + AppKit + VideoToolbox) & Kotlin by <strong>AISemutOrg</strong>.
</p>
