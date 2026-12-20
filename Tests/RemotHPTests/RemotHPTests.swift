import XCTest
@testable import RemotHP

final class RemotHPTests: XCTestCase {
    func testParseADBDevicesOutput() {
        let sample = """
        List of devices attached
        R5CT123456A            device usb:1-1 product:dm1qxxx model:SM_S911B device:dm1q transport_id:1
        192.168.1.42:5555      device product:panther model:Pixel_7 device:panther transport_id:2
        ABCD9999               unauthorized usb:1-2 transport_id:3
        DEAD0000               offline transport_id:4
        """

        let devices = ADBManager.parseDevicesOutput(sample)
        XCTAssertEqual(devices.count, 4)

        XCTAssertEqual(devices[0].serial, "R5CT123456A")
        XCTAssertEqual(devices[0].state, .device)
        XCTAssertEqual(devices[0].displayName, "SM S911B")
        XCTAssertFalse(devices[0].isWireless)

        XCTAssertEqual(devices[1].serial, "192.168.1.42:5555")
        XCTAssertEqual(devices[1].displayName, "Pixel 7")
        XCTAssertTrue(devices[1].isWireless)

        XCTAssertEqual(devices[2].state, .unauthorized)
        XCTAssertNotNil(devices[2].state.guidanceMessage)

        XCTAssertEqual(devices[3].state, .offline)
        XCTAssertNotNil(devices[3].state.guidanceMessage)
    }

    func testInferScrcpyVersion() {
        XCTAssertEqual(ADBManager.inferScrcpyVersion(fromPath: "/tmp/scrcpy-server-v3.1"), "3.1")
        XCTAssertEqual(ADBManager.inferScrcpyVersion(fromPath: "/opt/scrcpy-server-v3.3.1"), "3.3.1")
        XCTAssertNil(ADBManager.inferScrcpyVersion(fromPath: "/opt/homebrew/share/scrcpy/scrcpy-server"))
    }

    func testAnnexBSplitAndAVCCPack() {
        // 4-byte start code + SPS (0x67 ...) + 3-byte start code + PPS (0x68 ...) + 4-byte start code + IDR (0x65 ...)
        let stream = Data([
            0x00, 0x00, 0x00, 0x01, 0x67, 0x42, 0xC0, 0x1E,
            0x00, 0x00, 0x01, 0x68, 0xCE, 0x3C,
            0x00, 0x00, 0x00, 0x01, 0x65, 0x88, 0x84, 0x00, 0x10
        ])

        let nals = AnnexBParser.splitNALUnits(stream)
        XCTAssertEqual(nals.count, 3)
        XCTAssertEqual(nals[0], Data([0x67, 0x42, 0xC0, 0x1E]))
        XCTAssertEqual(nals[1], Data([0x68, 0xCE, 0x3C]))
        XCTAssertEqual(nals[2], Data([0x65, 0x88, 0x84, 0x00, 0x10]))

        let vcl = AnnexBParser.filterVCLUnits(nals, codec: .h264)
        XCTAssertEqual(vcl.count, 1)
        XCTAssertEqual(vcl[0].first, 0x65)

        let avcc = AnnexBParser.packLengthPrefixed(vcl)
        XCTAssertEqual(avcc.count, 4 + 5)
        XCTAssertEqual(Array(avcc.prefix(4)), [0x00, 0x00, 0x00, 0x05])
    }

    func testControlMessageEncodings() {
        let keyMsg = ControlMessage.injectKeycode(action: .down, keycode: AndroidKeycode.home, repeatCount: 0, metaState: 0)
        XCTAssertEqual(keyMsg.count, 14)
        XCTAssertEqual(keyMsg[0], 0)
        XCTAssertEqual(keyMsg[1], 0)
        XCTAssertEqual(ScrcpyProtocol.readUInt32BE(keyMsg, offset: 2), 3)

        let touchMsg = ControlMessage.injectTouch(
            action: .down,
            x: 540,
            y: 1200,
            screenWidth: 1080,
            screenHeight: 2400,
            pressure: 1.0
        )
        XCTAssertEqual(touchMsg.count, 32)
        XCTAssertEqual(touchMsg[0], 2)
        XCTAssertEqual(touchMsg[1], 0)
        XCTAssertEqual(ScrcpyProtocol.readUInt32BE(touchMsg, offset: 10), 540)
        XCTAssertEqual(ScrcpyProtocol.readUInt32BE(touchMsg, offset: 14), 1200)

        let scrollMsg = ControlMessage.injectScroll(
            x: 200,
            y: 400,
            screenWidth: 1080,
            screenHeight: 2400,
            hScroll: 0.0,
            vScroll: -0.5
        )
        XCTAssertEqual(scrollMsg.count, 21)
        XCTAssertEqual(scrollMsg[0], 3)

        let textMsg = ControlMessage.injectText("Halo")
        XCTAssertEqual(textMsg.count, 9)
        XCTAssertEqual(textMsg[0], 1)
        XCTAssertEqual(ScrcpyProtocol.readUInt32BE(textMsg, offset: 1), 4)

        let clipMsg = ControlMessage.setClipboard("test", paste: true, sequence: 7)
        XCTAssertEqual(clipMsg.count, 18)
        XCTAssertEqual(clipMsg[0], 9)
        XCTAssertEqual(clipMsg[9], 1)
        XCTAssertEqual(ScrcpyProtocol.readUInt32BE(clipMsg, offset: 10), 4)

        XCTAssertEqual(ControlMessage.backOrScreenOn(action: .down), Data([4, 0]))
        XCTAssertEqual(ControlMessage.setDisplayPower(on: false), Data([10, 0]))
        XCTAssertEqual(ControlMessage.setDisplayPower(on: true), Data([10, 1]))
        XCTAssertEqual(ControlMessage.rotateDevice(), Data([11]))
    }

    func testAndroidKeycodeMapping() {
        XCTAssertEqual(AndroidKeycode.mapSpecialKey(macKeyCode: 36), AndroidKeycode.enter)
        XCTAssertEqual(AndroidKeycode.mapSpecialKey(macKeyCode: 51), AndroidKeycode.del)
        XCTAssertEqual(AndroidKeycode.mapSpecialKey(macKeyCode: 53), AndroidKeycode.escape)
        XCTAssertEqual(AndroidKeycode.mapSpecialKey(macKeyCode: 126), AndroidKeycode.dpadUp)
        XCTAssertNil(AndroidKeycode.mapSpecialKey(macKeyCode: 0)) // 'a' handled via text injection
    }

    func testParseMDNSServices() {
        let sample = """
        List of discovered mdns services
        adb-R5CT123456A-abc123\t_adb-tls-connect._tcp\t192.168.1.55:41235
        studio-998877\t_adb-tls-pairing._tcp\t192.168.1.55:38911
        """
        let services = DeviceHardwareProfile.parseMDNSServices(sample)
        XCTAssertEqual(services.count, 2)
        XCTAssertEqual(services[0].kind, .tlsConnect)
        XCTAssertEqual(services[0].address, "192.168.1.55:41235")
        XCTAssertEqual(services[1].kind, .tlsPairing)
        XCTAssertEqual(services[1].port, 38911)
    }

    func testFoldableDetectionAndDualScreenFormFactor() {
        // Samsung Galaxy Z Fold5 (SM-F946B)
        let caps = DeviceHardwareProfile.detectCapabilities(
            manufacturer: "samsung",
            modelCode: "SM-F946B",
            marketName: "",
            width: 1812,
            height: 2176,
            dpi: 374
        )
        XCTAssertTrue(caps.isFoldableBook)
        XCTAssertEqual(caps.friendlyName, "Galaxy Z Fold5")

        let dumpsys = """
        mDisplayId=0
        DisplayDeviceInfo{"Built-in Screen": uniqueId="local:0", 1812 x 2176, modeId 1, density 374, TYPE_INTERNAL}
        mDisplayId=1
        DisplayDeviceInfo{"Cover Screen": uniqueId="local:1", 904 x 2316, modeId 2, density 402, TYPE_INTERNAL}
        """
        let displays = DeviceHardwareProfile.parseDisplays(dumpsys, fallbackWidth: 1812, fallbackHeight: 2176, fallbackDPI: 374)
        XCTAssertEqual(displays.count, 2)
        XCTAssertEqual(displays[0].id, 0)
        XCTAssertEqual(displays[0].roleLabel, "Main (Inner)")
        XCTAssertEqual(displays[1].id, 1)
        XCTAssertEqual(displays[1].roleLabel, "Cover (Front)")

        let profile = DeviceHardwareProfile(
            manufacturer: "samsung",
            modelCode: "SM-F946B",
            marketName: caps.friendlyName,
            physicalWidth: 1812,
            physicalHeight: 2176,
            densityDPI: 374,
            isFoldableBook: caps.isFoldableBook,
            isFlip: caps.isFlip,
            isTablet: caps.isTablet,
            displays: displays
        )

        // Unfolded inner display -> foldableInner (18pt corner radius)
        XCTAssertEqual(profile.formFactor(forVideoSize: CGSize(width: 1812, height: 2176)), .foldableInner)
        // Folded cover display -> foldableCover (28pt corner radius)
        XCTAssertEqual(profile.formFactor(forVideoSize: CGSize(width: 904, height: 2316)), .foldableCover)
        // Physical size in mm should be ~123mm x 147mm
        let mm = profile.physicalSizeMM
        XCTAssertNotNil(mm)
        XCTAssertEqual(mm!.width, 123.0, accuracy: 2.0)
        XCTAssertEqual(mm!.height, 147.8, accuracy: 2.0)
    }

    func testWMSizeAndDensityParsing() {
        let sizeOut = "Physical size: 1080x2400\nOverride size: 904x2316"
        let parsedSize = DeviceHardwareProfile.parseWMSize(sizeOut)
        XCTAssertEqual(parsedSize?.width, 904)
        XCTAssertEqual(parsedSize?.height, 2316)

        let dpiOut = "Physical density: 420\nOverride density: 374"
        XCTAssertEqual(DeviceHardwareProfile.parseWMDensity(dpiOut), 374)
    }

    func testCompanionProtocolFramingAndQR() throws {
        let qr = CompanionProtocol.QRPayload(host: "192.168.1.10", port: 27190, token: "A7K9P2", name: "MacBook Pro")
        let encoded = qr.encodedString()
        let decoded = try JSONDecoder().decode(CompanionProtocol.QRPayload.self, from: Data(encoded.utf8))
        XCTAssertEqual(decoded, qr)

        let ctrl = CompanionProtocol.encodeControl(["t": "nav", "k": "back"])
        XCTAssertNotNil(ctrl)
        let len = ScrcpyProtocol.readUInt32BE(ctrl!, offset: 0)
        XCTAssertEqual(Int(len) + 4, ctrl!.count)
    }
}
