import CoreGraphics
import Foundation
import GameController
import XCTest
@testable import MoonlightCore

/// Saved stream settings, the unlocked bitrate, frame rates and the on-screen controller.
final class StreamSettingsTests: XCTestCase {
    private typealias Settings = MoonlightStreamSettings
    private var suiteNames: [String] = []

    override func tearDown() {
        for name in suiteNames { UserDefaults().removePersistentDomain(forName: name) }
        suiteNames.removeAll()
        super.tearDown()
    }

    private func freshDefaults() -> UserDefaults {
        let name = "orbit.moonlight.tests.\(UUID().uuidString)"
        suiteNames.append(name)
        return UserDefaults(suiteName: name)!
    }

    /// Every saved field set away from its default.
    private func everythingChanged() -> Settings {
        var settings = Settings()
        settings.resolution = .qhd1440
        settings.aspect = .native
        settings.frameRate = 120
        settings.customBitrateKbps = 320_000
        settings.usesRecommendedBitrate = false
        settings.codec = .hevc
        settings.hdr = true
        settings.audio = .surround71
        settings.playAudioOnHost = true
        settings.optimizeGameSettings = false
        settings.framePacing = true
        settings.quitAppOnDisconnect = true
        settings.showStatistics = true
        settings.touchMode = .touchscreen
        settings.packetSize = .remote
        settings.trackpadSensitivity = 1.7
        settings.unlockBitrate = true
        settings.onScreenController = .always
        settings.playStationFeatures = false
        settings.adaptiveTriggers = false
        settings.controllerVibration = false
        settings.controllerSpeaker = .off
        settings.dualSenseOnly = true
        return settings
    }

    // MARK: Persistence

    @MainActor
    func testEverySettingSurvivesAnAppRestart() {
        let defaults = freshDefaults()
        let store = MoonlightStreamSettingsStore(defaults: defaults)
        XCTAssertEqual(store.settings, Settings(), "nothing saved yet: Moonlight's defaults")
        let changed = everythingChanged()
        // Every stored property differs from the default, so a field that is not saved cannot pass by luck.
        let defaultMirror = Mirror(reflecting: Settings()).children.map { "\($0.value)" }
        let changedMirror = Mirror(reflecting: changed).children
        for (index, child) in changedMirror.enumerated() where child.label != "muteLocalAudio" {
            XCTAssertNotEqual("\(child.value)", defaultMirror[index], "\(child.label ?? "?") is not changed by the test")
        }
        store.settings = changed

        let reopened = MoonlightStreamSettingsStore(defaults: defaults)
        XCTAssertEqual(reopened.settings, changed)

        // Changing one field through a binding-style mutation saves too.
        reopened.settings.frameRate = 60
        XCTAssertEqual(MoonlightStreamSettingsStore(defaults: defaults).settings.frameRate, 60)
    }

    @MainActor
    func testMutedLocalAudioIsNeverSaved() {
        let defaults = freshDefaults()
        let store = MoonlightStreamSettingsStore(defaults: defaults)
        store.settings.muteLocalAudio = true
        XCTAssertFalse(MoonlightStreamSettingsStore(defaults: defaults).settings.muteLocalAudio)
    }

    @MainActor
    func testUnknownOrDamagedValuesKeepEveryOtherSetting() throws {
        let defaults = freshDefaults()
        // A newer build's codec and controller mode, a frame rate of the wrong type, an unknown key.
        let json = """
        {"resolution":"qhd1440","aspect":"native","frameRate":"fast","customBitrateKbps":45000,"usesRecommendedBitrate":false,
         "codec":"av1","hdr":true,"audio":"surround51","playAudioOnHost":true,"touchMode":"touchscreen","packetSize":"remote",
         "trackpadSensitivity":1.4,"unlockBitrate":true,"onScreenController":"sometimes","futureSetting":{"a":1}}
        """
        defaults.set(Data(json.utf8), forKey: "orbit.stream.settings")
        let settings = MoonlightStreamSettingsStore(defaults: defaults).settings
        XCTAssertEqual(settings.resolution, .qhd1440)
        XCTAssertEqual(settings.aspect, .native)
        XCTAssertEqual(settings.frameRate, 60, "unreadable: the default")
        XCTAssertEqual(settings.customBitrateKbps, 45_000)
        XCTAssertFalse(settings.usesRecommendedBitrate)
        XCTAssertEqual(settings.codec, .auto, "unknown: the default")
        XCTAssertTrue(settings.hdr)
        XCTAssertEqual(settings.audio, .surround51)
        XCTAssertTrue(settings.playAudioOnHost)
        XCTAssertEqual(settings.touchMode, .touchscreen)
        XCTAssertEqual(settings.packetSize, .remote)
        XCTAssertEqual(settings.trackpadSensitivity, 1.4)
        XCTAssertTrue(settings.unlockBitrate)
        XCTAssertEqual(settings.onScreenController, .off, "unknown: the default")
    }

    @MainActor
    func testSettingsSavedBeforeTheNewOptionsKeepTheirValues() throws {
        let defaults = freshDefaults()
        // As Orbit 1.1 saved them: no unlockBitrate, no onScreenController.
        let json = #"{"resolution":"uhd2160","aspect":"widescreen","frameRate":120,"customBitrateKbps":80000,"usesRecommendedBitrate":false,"codec":"hevc","hdr":false,"audio":"stereo","playAudioOnHost":false,"optimizeGameSettings":true,"framePacing":false,"quitAppOnDisconnect":false,"showStatistics":true,"touchMode":"trackpad","packetSize":"auto","trackpadSensitivity":1.2}"#
        defaults.set(Data(json.utf8), forKey: "orbit.stream.settings")
        let settings = MoonlightStreamSettingsStore(defaults: defaults).settings
        XCTAssertEqual(settings.resolution, .uhd2160)
        XCTAssertEqual(settings.frameRate, 120)
        XCTAssertEqual(settings.customBitrateKbps, 80_000)
        XCTAssertTrue(settings.showStatistics)
        XCTAssertFalse(settings.unlockBitrate)
        XCTAssertEqual(settings.onScreenController, .off)
    }

    @MainActor
    func testDataThatIsNotSettingsFallsBackToDefaults() {
        let defaults = freshDefaults()
        defaults.set(Data("not json".utf8), forKey: "orbit.stream.settings")
        XCTAssertEqual(MoonlightStreamSettingsStore(defaults: defaults).settings, Settings())
    }

    @MainActor
    func testEveryConnectionChoiceIsSavedAndKeepsItsOldName() throws {
        let defaults = freshDefaults()
        for choice in Settings.PacketSize.allCases {
            let store = MoonlightStreamSettingsStore(defaults: defaults)
            store.settings.packetSize = choice
            XCTAssertEqual(MoonlightStreamSettingsStore(defaults: defaults).settings.packetSize, choice)
        }
        // "Away" is still saved as "remote", so settings from before the Home choice keep meaning the same.
        XCTAssertEqual(Settings.PacketSize.remote.rawValue, "remote")
        XCTAssertEqual(Settings.PacketSize.remote.bytes, 1024)
        XCTAssertEqual(Settings.PacketSize.home.bytes, 1392)
        XCTAssertEqual(Settings.PacketSize.auto.bytes, 1392)
        // A choice this build does not know (a newer build's) falls back to Automatic and keeps the rest.
        let json = #"{"packetSize":"satellite","frameRate":120}"#
        let decoded = try JSONDecoder().decode(Settings.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.packetSize, .auto)
        XCTAssertEqual(decoded.frameRate, 120)
    }

    /// Full-size packets do not fit through a VPN: the stream would connect and stay black.
    func testAStreamThroughAVPNAlwaysUsesSmallPackets() {
        for choice in Settings.PacketSize.allCases {
            var settings = Settings()
            settings.packetSize = choice
            for address in ["192.168.1.20", "100.128.0.1", "pc.example.com"] {
                XCTAssertEqual(settings.packetSize(for: address), choice, address)
            }
            for address in ["100.64.0.1", "100.127.255.254", "pc.tail1234.ts.net", "[fd7a:115c:a1e0::1]"] {
                XCTAssertEqual(settings.packetSize(for: address), .remote, address)
            }
            XCTAssertEqual(settings.packetSize(for: "192.168.1.196", narrowPath: true), .remote, "a home address reached through a tunnel")
        }
    }

    @MainActor
    func testAStreamThatLostItsVideoOnTheWayDoesNotBlameTheCodec() {
        let settings = Settings()
        for address in ["192.168.1.20", "10.0.0.2", "172.20.1.1", "169.254.3.4", "PC2.local"] {
            XCTAssertFalse(settings.isRemote(address: address, narrowPath: false), address)
            XCTAssertTrue(settings.isRemote(address: address, narrowPath: true), address)
        }
        for address in ["100.101.102.103", "pc.tail1234.ts.net", "203.0.113.7", "172.32.0.1"] {
            XCTAssertTrue(settings.isRemote(address: address, narrowPath: false), address)
        }
        XCTAssertTrue(MoonlightStreamSession.terminationMessage(-101)?.contains("H.264") == true)
        XCTAssertTrue(MoonlightStreamSession.terminationMessage(-101, remote: true)?.contains("lower the bitrate") == true)
        XCTAssertEqual(MoonlightStreamSession.terminationMessage(-100, remote: true), MoonlightStreamSession.terminationMessage(-100))
        XCTAssertNil(MoonlightStreamSession.terminationMessage(0, remote: true))
    }

    // MARK: Bitrate

    func testTheManualBitrateStopsAt150MbpsUnlessUnlocked() {
        let size = MoonlightStreamSize(width: 3840, height: 2160)
        var settings = Settings()
        settings.usesRecommendedBitrate = false
        settings.customBitrateKbps = 400_000
        XCTAssertEqual(settings.bitrateRangeKbps, 500...150_000)
        XCTAssertEqual(settings.bitrateKbps(for: size), 150_000)
        settings.unlockBitrate = true
        XCTAssertEqual(settings.bitrateRangeKbps, 500...500_000)
        XCTAssertEqual(settings.bitrateKbps(for: size), 400_000)
        settings.customBitrateKbps = 900_000
        XCTAssertEqual(settings.bitrateKbps(for: size), 500_000)
        settings.customBitrateKbps = 100
        XCTAssertEqual(settings.bitrateKbps(for: size), 500)
    }

    func testLockingTheBitrateAgainBringsTheManualValueBackInRange() {
        var settings = Settings()
        settings.setUnlockBitrate(true)
        settings.customBitrateKbps = 300_000
        settings.setUnlockBitrate(false)
        XCTAssertFalse(settings.unlockBitrate)
        XCTAssertEqual(settings.customBitrateKbps, 150_000)
        settings.customBitrateKbps = 80_000
        settings.setUnlockBitrate(true)
        settings.setUnlockBitrate(false)
        XCTAssertEqual(settings.customBitrateKbps, 80_000, "a value within the range stays")
    }

    // MARK: Frame rates

    func testHighFrameRatesOnlyWhereTheDisplayShowsThem() {
        XCTAssertEqual(MoonlightDeviceCapabilities.frameRateOptions(maximum: 60), [30, 60])
        XCTAssertEqual(MoonlightDeviceCapabilities.frameRateOptions(maximum: 120), [30, 60, 90, 120])
        XCTAssertEqual(MoonlightDeviceCapabilities.frameRateOptions(maximum: 144), [30, 60, 90, 120, 144])
        XCTAssertEqual(MoonlightDeviceCapabilities.frameRateOptions(maximum: 240), [30, 60, 90, 120, 144, 165, 240])
    }

    func testTheSavedFrameRateStaysSelectableOnASlowerDisplay() {
        // Low Power Mode, or the Mac's settings opened on a 60 Hz display.
        XCTAssertEqual(MoonlightDeviceCapabilities.frameRateOptions(maximum: 60, keeping: 120), [30, 60, 120])
        XCTAssertEqual(MoonlightDeviceCapabilities.frameRateOptions(maximum: 120, keeping: 60), [30, 60, 90, 120])
    }

    // MARK: On-screen controller

    private let screens: [(name: String, safeArea: CGRect)] = [
        ("iPhone 15 landscape", CGRect(x: 59, y: 0, width: 852 - 118, height: 393 - 21)),
        ("iPhone SE landscape", CGRect(x: 0, y: 0, width: 667, height: 375)),
        ("iPhone 15 portrait", CGRect(x: 0, y: 59, width: 393, height: 852 - 59 - 34)),
        ("iPhone SE portrait", CGRect(x: 0, y: 20, width: 375, height: 667 - 20)),
        ("iPad Pro 13 landscape", CGRect(x: 0, y: 24, width: 1376, height: 1032 - 24 - 20)),
        ("iPad mini portrait", CGRect(x: 0, y: 24, width: 744, height: 1133 - 24 - 20)),
        ("iPad split view", CGRect(x: 0, y: 24, width: 507, height: 834 - 24 - 20)),
    ]

    func testTheControllerFitsTheScreenWithoutOverlaps() {
        for screen in screens {
            let layout = MoonlightGamepadLayout.make(in: screen.safeArea)
            XCTAssertEqual(Set(layout.frames.keys), Set(MoonlightGamepadLayout.Control.allCases), screen.name)
            for (control, frame) in layout.frames {
                XCTAssertTrue(screen.safeArea.contains(frame), "\(screen.name): \(control) at \(frame) leaves the safe area")
                XCTAssertGreaterThanOrEqual(min(frame.width, frame.height), 26, "\(screen.name): \(control) is too small to hit")
            }
            // A/B/X/Y are circles in a diamond: their squares may overlap at the corners, the circles must not.
            let faceButtons: Set<MoonlightGamepadLayout.Control> = [.a, .b, .x, .y]
            let controls = Array(layout.frames)
            for i in controls.indices {
                for j in controls.indices where j > i {
                    let (first, second) = (controls[i], controls[j])
                    if faceButtons.contains(first.key), faceButtons.contains(second.key) {
                        let distance = hypot(first.value.midX - second.value.midX, first.value.midY - second.value.midY)
                        XCTAssertGreaterThan(distance, (first.value.width + second.value.width) / 2 + 4,
                                             "\(screen.name): \(first.key) touches \(second.key)")
                        continue
                    }
                    XCTAssertFalse(first.value.intersects(second.value), "\(screen.name): \(first.key) overlaps \(second.key)")
                }
            }
            XCTAssertGreaterThanOrEqual(layout.frame(.a).width, 56, "\(screen.name): face buttons are at least 56 pt")
            XCTAssertLessThanOrEqual(layout.frame(.a).width, 64, "\(screen.name): and at most 64 pt")
        }
    }

    func testTheControllerLeavesTheMiddleOfALandscapePictureFree() {
        let safeArea = CGRect(x: 59, y: 0, width: 852 - 118, height: 393 - 21)
        let layout = MoonlightGamepadLayout.make(in: safeArea)
        let middle = CGRect(x: safeArea.midX - 100, y: 0, width: 200, height: safeArea.maxY - 40)
        for (control, frame) in layout.frames {
            XCTAssertFalse(frame.intersects(middle), "\(control) covers the middle of the picture")
        }
        let iPad = MoonlightGamepadLayout.make(in: CGRect(x: 0, y: 24, width: 1376, height: 988))
        XCTAssertGreaterThan(iPad.frame(.leftStick).width, layout.frame(.leftStick).width, "larger on an iPad")
        XCTAssertLessThanOrEqual(iPad.scale, 1.3, "but not huge")
    }

    func testDpadDirectionsIncludeDiagonals() {
        let size: CGFloat = 108
        XCTAssertEqual(MoonlightGamepadLayout.dpadButtons(offset: CGVector(dx: 0, dy: -40), size: size), UP_FLAG)
        XCTAssertEqual(MoonlightGamepadLayout.dpadButtons(offset: CGVector(dx: 0, dy: 40), size: size), DOWN_FLAG)
        XCTAssertEqual(MoonlightGamepadLayout.dpadButtons(offset: CGVector(dx: -40, dy: 0), size: size), LEFT_FLAG)
        XCTAssertEqual(MoonlightGamepadLayout.dpadButtons(offset: CGVector(dx: 40, dy: 0), size: size), RIGHT_FLAG)
        XCTAssertEqual(MoonlightGamepadLayout.dpadButtons(offset: CGVector(dx: 30, dy: -30), size: size), UP_FLAG | RIGHT_FLAG)
        XCTAssertEqual(MoonlightGamepadLayout.dpadButtons(offset: CGVector(dx: -30, dy: 30), size: size), DOWN_FLAG | LEFT_FLAG)
        XCTAssertEqual(MoonlightGamepadLayout.dpadButtons(offset: CGVector(dx: 3, dy: 3), size: size), 0, "dead zone in the middle")
    }

    func testStickValuesStayInTheCircleWithUpPositive() {
        let up = MoonlightGamepadLayout.stickValue(offset: CGVector(dx: 0, dy: -52), radius: 52)
        XCTAssertEqual(up.x, 0, accuracy: 0.001)
        XCTAssertEqual(up.y, 1, accuracy: 0.001)
        let far = MoonlightGamepadLayout.stickValue(offset: CGVector(dx: 200, dy: 200), radius: 52)
        XCTAssertEqual((far.x * far.x + far.y * far.y).squareRoot(), 1, accuracy: 0.001)
        XCTAssertLessThan(far.y, 0, "down is negative")
        let rest = MoonlightGamepadLayout.stickValue(offset: CGVector(dx: 2, dy: 1), radius: 52)
        XCTAssertEqual(rest.x, 0)
        XCTAssertEqual(rest.y, 0)
        XCTAssertEqual(MoonlightGamepadState.axis(1), 32767)
        XCTAssertEqual(MoonlightGamepadState.axis(-1), -32767)
    }

    @MainActor
    func testTheOnScreenControllerStepsAsideForAPhysicalController() throws {
        let pad = GCController.withExtendedGamepad()
        guard pad.extendedGamepad != nil else { throw XCTSkip("No virtual gamepad here") }
        let bridge = MoonlightControllerBridge()
        var counts: [Int] = []
        var yielded = 0
        bridge.onPhysicalControllersChanged = { counts.append($0) }
        bridge.onVirtualYielded = { yielded += 1 }
        bridge.start()
        XCTAssertTrue(bridge.setVirtualGamepad(active: true, yieldsToPhysical: true))
        XCTAssertEqual(bridge.virtualSlot, 0)

        bridge.attach(pad)
        XCTAssertNil(bridge.virtualSlot, "Automatic: the on-screen controller let go of its slot")
        XCTAssertEqual(yielded, 1)
        XCTAssertEqual(bridge.physicalControllerCount, 1)
        XCTAssertEqual(counts.last, 1)
        bridge.stop()
    }

    @MainActor
    func testAlwaysKeepsTheOnScreenControllerInItsOwnSlot() throws {
        let pad = GCController.withExtendedGamepad()
        guard pad.extendedGamepad != nil else { throw XCTSkip("No virtual gamepad here") }
        let bridge = MoonlightControllerBridge()
        bridge.start()
        XCTAssertTrue(bridge.setVirtualGamepad(active: true, yieldsToPhysical: false))
        bridge.attach(pad)
        XCTAssertEqual(bridge.virtualSlot, 0, "Always: it stays")
        XCTAssertEqual(bridge.physicalControllerCount, 1, "and the physical controller takes another slot")
        bridge.setVirtualGamepad(active: false, yieldsToPhysical: false)
        XCTAssertNil(bridge.virtualSlot)
        bridge.stop()
        XCTAssertFalse(bridge.setVirtualGamepad(active: true, yieldsToPhysical: false), "no slot once the stream ended")
    }
}
