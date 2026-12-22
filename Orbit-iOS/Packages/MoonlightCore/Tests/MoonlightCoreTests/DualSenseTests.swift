import CMoonlight
import GameController
#if os(macOS)
import CoreAudio
#endif
import XCTest
@testable import MoonlightCore

/// The DualSense's side of a stream: trigger effects, touchpad and motion, what the PC is told about the controller,
/// and the haptic and speaker samples some hosts send.
final class DualSenseTests: XCTestCase {
    // MARK: Adaptive triggers

    /// Zone bits and three bits of strength per zone, as Sony's library packs them.
    private func zones(_ strengths: [Int: Int], frequency: UInt8 = 0) -> [UInt8] {
        var active = 0, bits = 0
        for (zone, strength) in strengths { active |= 1 << zone; bits |= (strength - 1) << (3 * zone) }
        return [UInt8(active & 255), UInt8(active >> 8)] + (0..<4).map { UInt8((bits >> (8 * $0)) & 255) } + [0, 0, frequency, 0]
    }

    func testFeedbackKeepsEachZonesStrength() {
        let effect = MoonlightTriggerEffect(type: 0x21, parameters: zones([0: 1, 4: 5, 9: 8]))
        XCTAssertEqual(effect, .feedback([0.125, 0, 0, 0, 0.625, 0, 0, 0, 0, 1]))
    }

    func testWeaponAndBowPullBetweenTheirZones() {
        // Zones 2 and 6, strength 8 (stored as 7).
        XCTAssertEqual(MoonlightTriggerEffect(type: 0x25, parameters: [0b0100_0100, 0, 7]), .weapon(start: 2 / 9, end: 6 / 9, strength: 1))
        XCTAssertEqual(MoonlightTriggerEffect(type: 0x22, parameters: [0b0100_0100, 0, 3 | 5 << 3]), .weapon(start: 2 / 9, end: 6 / 9, strength: 0.5))
        XCTAssertEqual(MoonlightTriggerEffect(type: 0x25, parameters: [0b100, 0, 7]), .off, "one zone is no pull")
    }

    func testVibrationsKeepFrequencyAndZones() {
        XCTAssertEqual(MoonlightTriggerEffect(type: 0x26, parameters: zones([8: 4, 9: 8], frequency: 51)),
                       .vibration([0, 0, 0, 0, 0, 0, 0, 0, 0.5, 1], frequency: 0.2))
        XCTAssertEqual(MoonlightTriggerEffect(type: 0x26, parameters: zones([8: 4])), .off, "no frequency, nothing to feel")
        guard case .vibration(let machine, let frequency) = MoonlightTriggerEffect(type: 0x27, parameters: [0b10, 0b10, 7 | 2 << 3, 255, 1]) else {
            return XCTFail("machine is a vibration")
        }
        XCTAssertEqual(machine, [0, 1, 1, 1, 1, 1, 1, 1, 1, 1])
        XCTAssertEqual(frequency, 1)
    }

    func testSimpleEffectsAndOff() {
        XCTAssertEqual(MoonlightTriggerEffect(type: 0x01, parameters: [0, 255]), .feedback([Float](repeating: 1, count: 10)))
        XCTAssertEqual(MoonlightTriggerEffect(type: 0x02, parameters: [51, 102, 255]), .weapon(start: 0.2, end: 0.4, strength: 1))
        // Racing tools ask for forces of 1 to 10 out of 255: the lightest step Apple has, not nothing.
        let light = [Float](repeating: 0.125, count: 10)
        for force in [UInt8(1), 2, 8, 31] {
            XCTAssertEqual(MoonlightTriggerEffect(type: 0x01, parameters: [0, force]), .feedback(light))
            XCTAssertEqual(MoonlightTriggerEffect(type: 0x06, parameters: [51, force, 0]), .vibration(light, frequency: 0.2))
            XCTAssertEqual(MoonlightTriggerEffect(type: 0x02, parameters: [51, 102, force]), .weapon(start: 0.2, end: 0.4, strength: 0.125))
        }
        XCTAssertEqual(MoonlightTriggerEffect(type: 0x01, parameters: [0, 80]), .feedback([Float](repeating: 0.375, count: 10)))
        XCTAssertEqual(MoonlightTriggerEffect(type: 0x11, parameters: [0, 1]), .feedback(light))
        XCTAssertEqual(MoonlightTriggerEffect(type: 0x01, parameters: [0, 0]), .off)
        XCTAssertEqual(MoonlightTriggerEffect(type: 0x06, parameters: [51, 0, 0]), .off)
        for type in [0x00, 0x05, 0xFC] { XCTAssertEqual(MoonlightTriggerEffect(type: UInt8(type), parameters: [255, 255, 255]), .off) }
    }

    func testEveryEffectStaysWithinWhatAppleAccepts() {
        for type in UInt8.min...UInt8.max {
            for fill in [UInt8(0), 0x11, 0x5A, 0x80, 0xFF] {
                switch MoonlightTriggerEffect(type: type, parameters: [UInt8](repeating: fill, count: 10)) {
                case .off: break
                case .feedback(let values): XCTAssertEqual(values.count, 10); XCTAssertTrue(values.allSatisfy { (0...1).contains($0) })
                case .weapon(let start, let end, let strength):
                    XCTAssertTrue(start >= 0 && end > start && end <= 1 && strength > 0 && strength <= 1)
                case .vibration(let values, let frequency):
                    XCTAssertEqual(values.count, 10)
                    XCTAssertTrue(values.allSatisfy { (0...1).contains($0) } && frequency > 0 && frequency <= 1)
                }
            }
        }
    }

    // MARK: What the PC is told

    private func dualSense(_ options: MoonlightControllerOptions = MoonlightControllerOptions()) -> MoonlightControllerProfile {
        MoonlightControllerProfile(kind: .dualSense, rumble: true, gyro: true, accelerometer: true, light: true, battery: true, options: options)
    }

    func testADualSenseReportsEverythingItHas() {
        let profile = dualSense()
        XCTAssertEqual(profile.type, LI_CTYPE_PS)
        XCTAssertNotEqual(profile.buttons & TOUCHPAD_FLAG, 0)
        let all = LI_CCAP_ANALOG_TRIGGERS | LI_CCAP_RUMBLE | LI_CCAP_TOUCHPAD | LI_CCAP_ACCEL | LI_CCAP_GYRO | LI_CCAP_BATTERY_STATE | LI_CCAP_RGB_LED
            | Int32(ORBIT_CCAP_CONTROLLER_HAPTICS) | Int32(ORBIT_CCAP_CONTROLLER_SPEAKER)
        XCTAssertEqual(profile.capabilities, all)
    }

    func testPlayStationFeaturesOffLooksLikeAnXboxController() {
        var options = MoonlightControllerOptions()
        options.playStationFeatures = false
        let profile = dualSense(options)
        XCTAssertEqual(profile.type, LI_CTYPE_XBOX)
        XCTAssertEqual(profile.buttons, MoonlightControllerProfile.standardButtons)
        XCTAssertEqual(profile.capabilities, LI_CCAP_ANALOG_TRIGGERS | LI_CCAP_RUMBLE | LI_CCAP_BATTERY_STATE)
        XCTAssertEqual(options.featureFlags, 0)
    }

    func testVibrationAndSpeakerSwitchesReachTheHost() {
        var options = MoonlightControllerOptions()
        XCTAssertEqual(options.featureFlags, 0x0C)
        options.vibration = false
        XCTAssertEqual(options.featureFlags, 0x08)
        XCTAssertEqual(dualSense(options).capabilities & (LI_CCAP_RUMBLE | Int32(ORBIT_CCAP_CONTROLLER_HAPTICS)), 0)
        options.speaker = .off
        XCTAssertEqual(options.featureFlags, 0)
        XCTAssertEqual(dualSense(options).capabilities & Int32(ORBIT_CCAP_CONTROLLER_SPEAKER), 0)
        var muted = MoonlightStreamSettings()
        muted.muteLocalAudio = true
        XCTAssertEqual(muted.controllerOptions.speaker, .off, "a muted stream asks for no speaker sound either")
    }

    func testOtherControllersClaimNoPlayStationFeatures() {
        let xbox = MoonlightControllerProfile(kind: .xbox, rumble: true, triggerRumble: true, options: MoonlightControllerOptions())
        XCTAssertEqual(xbox.capabilities, LI_CCAP_ANALOG_TRIGGERS | LI_CCAP_RUMBLE | LI_CCAP_TRIGGER_RUMBLE)
        let nintendo = MoonlightControllerProfile(kind: .nintendo, rumble: true, gyro: true, accelerometer: true, options: MoonlightControllerOptions())
        XCTAssertEqual(nintendo.capabilities, LI_CCAP_ANALOG_TRIGGERS | LI_CCAP_RUMBLE)
        let dualShock = MoonlightControllerProfile(kind: .dualShock, rumble: true, options: MoonlightControllerOptions())
        XCTAssertEqual(dualShock.capabilities & Int32(ORBIT_CCAP_CONTROLLER_HAPTICS), 0)
    }

    // MARK: Touchpad and motion

    func testATouchGoesDownMovesAndLifts() throws {
        var touch = MoonlightControllerSensors.Touch()
        XCTAssertNil(touch.update(x: 0, y: 0))
        let down = try XCTUnwrap(touch.update(x: -1, y: 1))
        XCTAssertEqual(down.event, .down)
        XCTAssertEqual([down.x, down.y], [0, 0], "Apple's top left is the PC's origin")
        XCTAssertNil(touch.update(x: -1, y: 1), "a resting finger sends nothing")
        let move = try XCTUnwrap(touch.update(x: 1, y: -1))
        XCTAssertEqual(move.event, .move)
        XCTAssertEqual([move.x, move.y], [1, 1])
        let up = try XCTUnwrap(touch.update(x: 0, y: 0))
        XCTAssertEqual(up.event, .up)
        XCTAssertEqual([up.x, up.y], [1, 1], "it lifts where it was")
        XCTAssertNil(touch.update(x: 0, y: 0))
    }

    func testMotionUsesTheHostsUnitsAndAxes() {
        XCTAssertEqual(MoonlightControllerSensors.acceleration(x: 0, y: -1, z: 0).y, 9.80665, accuracy: 0.0001)
        let turn = MoonlightControllerSensors.rotation(x: .pi, y: .pi / 2, z: .pi / 4)
        XCTAssertEqual(turn.x, 180, accuracy: 0.001)
        XCTAssertEqual(turn.y, 45, accuracy: 0.001)
        XCTAssertEqual(turn.z, -90, accuracy: 0.001)
    }

    // MARK: Haptic waveform

    private func le<T: FixedWidthInteger>(_ value: T) -> [UInt8] { withUnsafeBytes(of: value.littleEndian) { Array($0) } }

    private func hapticsBytes(controller: UInt16 = 0, sequence: UInt32 = 1, samples: [Int16]) -> [UInt8] {
        [1, 1] + le(controller) + le(sequence) + le(UInt16(samples.count / 2)) + le(UInt16(0)) + samples.flatMap { le($0) }
    }

    private func speakerBytes(owner: UInt64, generation: UInt32 = 1, sequence: UInt32, flags: UInt16 = 0, value: Int16 = 16384) -> [UInt8] {
        [2, 1] + le(UInt16(0)) + le(generation) + le(sequence) + le(UInt64(0)) + le(UInt16(240)) + le(flags) + le(owner)
            + [Int16](repeating: value, count: 480).flatMap { le($0) }
    }

    func testHapticPacketsAreReadAndBadOnesRefused() throws {
        let bytes = hapticsBytes(controller: 2, sequence: 7, samples: [1, -2, 300, -32768])
        let packet = try XCTUnwrap(bytes.withUnsafeBytes { MoonlightHapticsPacket($0) })
        XCTAssertEqual(packet.controller, 2)
        XCTAssertEqual(packet.sequence, 7)
        XCTAssertEqual(packet.samples, [1, -2, 300, -32768])
        func refused(_ bytes: [UInt8]) -> Bool { bytes.withUnsafeBytes { MoonlightHapticsPacket($0) } == nil }
        XCTAssertTrue(refused([]))
        XCTAssertTrue(refused(Array(bytes.dropLast())), "cut short")
        XCTAssertTrue(refused(bytes + [0]), "too long")
        XCTAssertTrue(refused([2] + bytes.dropFirst()), "another version")
        XCTAssertTrue(refused(hapticsBytes(controller: 16, samples: [0, 0])))
        XCTAssertTrue(refused(hapticsBytes(samples: [])))
    }

    private func tone(_ hertz: Double, amplitude: Double, frames: Int) -> [Int16] {
        (0..<frames).flatMap { frame -> [Int16] in
            let value = Int16(sin(2 * .pi * hertz * Double(frame) / 48_000) * amplitude * 32767)
            return [value, 0]
        }
    }

    func testTheEnvelopeFollowsStrengthPitchAndSide() throws {
        func settle(_ hertz: Double, _ amplitude: Double) throws -> (left: MoonlightHapticLevel, right: MoonlightHapticLevel) {
            var envelope = MoonlightHapticEnvelope()
            return try XCTUnwrap(envelope.push(tone(hertz, amplitude: amplitude, frames: 4800)))
        }
        let low = try settle(60, 0.5), high = try settle(400, 0.5), soft = try settle(400, 0.05)
        XCTAssertGreaterThan(low.left.intensity, 0.4)
        XCTAssertEqual(low.right.intensity, 0, "the right actuator is silent")
        XCTAssertGreaterThan(high.left.sharpness, low.left.sharpness + 0.4)
        XCTAssertGreaterThan(high.left.intensity, soft.left.intensity)
        XCTAssertGreaterThan(soft.left.intensity, 0)

        var envelope = MoonlightHapticEnvelope()
        XCTAssertNil(envelope.push(tone(100, amplitude: 1, frames: 240)), "half a window says nothing yet")
        XCTAssertNotNil(envelope.push(tone(100, amplitude: 1, frames: 240)))
        XCTAssertEqual(try XCTUnwrap(envelope.push([Int16](repeating: 0, count: 480 * 2 * 12))).left.intensity, 0, "silence ends it")
    }

    func testRumbleAndWaveformShareTheActuators() {
        var mix = MoonlightControllerHaptics.Mix()
        mix.rumbleLow = 0.4
        mix.waveLeft = MoonlightHapticLevel(intensity: 0.8, sharpness: 0.9)
        mix.rumbleHigh = 0.3
        XCTAssertEqual(mix.left.intensity, 0.8)
        XCTAssertEqual(mix.right.intensity, 0.3)
        XCTAssertEqual(mix.whole.intensity, 0.8)
    }

    // MARK: Routing

    private final class FakeOutput: MoonlightControllerAudio.Output {
        var haptics = 0, speaker = 0, works = true
        func playHaptics(_ samples: [Float]) -> Bool { haptics += 1; return works }
        func playSpeaker(_ samples: [Float], restart: Bool) -> Bool { speaker += 1; return works }
    }

    private func send(_ bytes: [UInt8], type: Int32, to audio: MoonlightControllerAudio) {
        bytes.withUnsafeBytes { audio.receive(type: UInt16(type), bytes: $0) }
    }

    func testSpeakerSoundIsPlayedOnceInOrderAndOnlyForItsOwner() {
        let audio = MoonlightControllerAudio()
        var played: [Bool] = []
        audio.configure(speaker: .device) { samples, restart in
            XCTAssertEqual(samples.count, 480)
            XCTAssertEqual(samples[0], 0.5)
            played.append(restart)
        }
        audio.attach(slot: 0, owner: 42) { _, _ in }
        func speak(owner: UInt64 = 42, generation: UInt32 = 1, _ sequence: UInt32, flags: UInt16 = 0) {
            send(speakerBytes(owner: owner, generation: generation, sequence: sequence, flags: flags), type: ORBIT_PACKET_CONTROLLER_SPEAKER, to: audio)
        }
        speak(5); speak(6); speak(6); speak(4)
        XCTAssertEqual(played, [true, false], "repeats and stragglers are dropped")
        speak(owner: 41, 7)
        XCTAssertEqual(played.count, 2, "data for the controller that was here before")
        speak(8, flags: 1)
        XCTAssertEqual(played, [true, false, true])
        speak(generation: 2, 0); speak(generation: 1, 9)
        XCTAssertEqual(played, [true, false, true, true], "a new generation starts over, the old one is done")
        audio.detach(slot: 0)
        speak(generation: 2, 1)
        XCTAssertEqual(played.count, 4)
    }

    func testAControllerOnACableGetsTheSamplesAndTheStreamIsTheFallback() {
        let audio = MoonlightControllerAudio()
        var mixed = 0, levels = 0
        audio.configure(speaker: .controller) { _, _ in mixed += 1 }
        audio.attach(slot: 0, owner: 1) { _, _ in levels += 1 }
        let output = FakeOutput()
        audio.setOutput(output, slot: 0)
        let loud = [Int16](repeating: 20_000, count: 480)
        func both(_ sequence: UInt32) {
            for part in 0..<2 {
                send(hapticsBytes(sequence: sequence * 2 + UInt32(part), samples: loud), type: ORBIT_PACKET_CONTROLLER_HAPTICS, to: audio)
            }
            send(speakerBytes(owner: 1, sequence: sequence), type: ORBIT_PACKET_CONTROLLER_SPEAKER, to: audio)
        }
        both(1)
        XCTAssertEqual([output.haptics, output.speaker, levels, mixed], [2, 1, 0, 0])
        output.works = false
        both(2)
        XCTAssertEqual([levels, mixed], [1, 1], "a device that will not play falls back")
        audio.setOutput(nil, slot: 0)
        both(3)
        XCTAssertEqual([output.haptics, output.speaker, levels, mixed], [4, 2, 2, 2])
    }

    func testSequencesWrapAround() {
        XCTAssertTrue(MoonlightControllerAudio.isNewer(0, than: UInt32.max))
        XCTAssertFalse(MoonlightControllerAudio.isNewer(UInt32.max, than: 0))
        XCTAssertFalse(MoonlightControllerAudio.isNewer(3, than: 3))
        XCTAssertTrue(MoonlightControllerAudio.isNewer(3, than: nil))
    }

    func testTheLibraryHandsOverOnlyTheExtensionsPackets() {
        struct Seen { static var types: [UInt16] = [] }
        Seen.types = []
        OrbitSetControllerAudioHandler({ type, payload, length in
            XCTAssertEqual(length, 3)
            XCTAssertEqual(payload?[2], 9)
            Seen.types.append(type)
        }, 0x0C)
        defer { OrbitSetControllerAudioHandler(nil, 0) }
        XCTAssertEqual(OrbitControllerAudioFeatureFlags(), 0x0C)
        let bytes: [UInt8] = [7, 8, 9]
        XCTAssertTrue(OrbitHandleControllerAudioPacket(0x5601, bytes, 3))
        XCTAssertTrue(OrbitHandleControllerAudioPacket(0x5602, bytes, 3))
        XCTAssertFalse(OrbitHandleControllerAudioPacket(0x5503, bytes, 3), "adaptive triggers go the library's own way")
        XCTAssertEqual(Seen.types, [0x5601, 0x5602])
        OrbitSetControllerAudioHandler(nil, 0x0C)
        XCTAssertEqual(OrbitControllerAudioFeatureFlags(), 0, "no handler, nothing asked of the host")
        XCTAssertTrue(OrbitHandleControllerAudioPacket(0x5601, bytes, 3))
    }

    // MARK: Ring buffer

    func testSpeakerPlaybackWaitsForALittleReserve() {
        let ring = MoonlightAudioRing()
        ring.configure(channels: 2, capacityFrames: 1024, prerollFrames: 4)
        var output = [Float](repeating: 9, count: 4 * 2)
        func read(_ frames: Int) -> [Float] {
            output.withUnsafeMutableBufferPointer { ring.read(frames: frames, interleaved: $0.baseAddress!, stride: 2) }
            return Array(output.prefix(frames * 2))
        }
        ring.write([1, 1, 2, 2], frames: 2)
        XCTAssertEqual(read(2), [0, 0, 0, 0], "two frames are not enough to start")
        ring.write([3, 3, 4, 4], frames: 2)
        XCTAssertEqual(read(3), [1, 1, 2, 2, 3, 3])
        XCTAssertEqual(read(2), [4, 4, 0, 0], "it ran dry")
        ring.write([5, 5], frames: 1)
        XCTAssertEqual(read(1), [0, 0], "and collects again")
    }

    #if os(macOS)
    func testTheControllersFourChannels() {
        let speaker = MoonlightAudioRing(), haptics = MoonlightAudioRing()
        speaker.configure(channels: 2, capacityFrames: 512)
        haptics.configure(channels: 2, capacityFrames: 512)
        speaker.write([0.1, 0.2], frames: 1)
        haptics.write([0.3, 0.4], frames: 1)
        var samples = [Float](repeating: 7, count: 8)
        samples.withUnsafeMutableBytes { raw in
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 4, mDataByteSize: UInt32(raw.count), mData: raw.baseAddress))
            MoonlightControllerUSBAudio.fill(UnsafeMutableAudioBufferListPointer(&list), speaker: speaker, haptics: haptics)
        }
        XCTAssertEqual(samples, [0.1, 0.2, 0.3, 0.4, 0, 0, 0, 0])
    }

    func testTheSpeakerReportAndDeviceNames() {
        let on = DualSenseSpeakerSwitch.report(on: true)
        XCTAssertEqual(on.count, 63)
        XCTAssertEqual([on[0], on[1], on[2], on[6], on[8], on[38]], [0x02, 0xA0, 0x80, 0x64, 0x30, 0x02])
        XCTAssertEqual(DualSenseSpeakerSwitch.report(on: false).prefix(3), [0x02, 0x80, 0x00])
        XCTAssertTrue(MoonlightControllerUSBAudio.isDualSense(model: "Wireless Controller:054C:0CE6", name: nil))
        XCTAssertTrue(MoonlightControllerUSBAudio.isDualSense(model: nil, name: "DualSense Edge Wireless Controller"))
        XCTAssertFalse(MoonlightControllerUSBAudio.isDualSense(model: "Scarlett 4i4:1235:8212", name: "Scarlett 4i4 USB"))
    }
    #endif

    // MARK: Settings

    func testControllerSettingsSurviveAndOlderOnesGetTheDefaults() throws {
        var settings = MoonlightStreamSettings()
        settings.playStationFeatures = false
        settings.adaptiveTriggers = false
        settings.controllerVibration = false
        settings.controllerSpeaker = .off
        let copy = try JSONDecoder().decode(MoonlightStreamSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(copy, settings)
        let old = try JSONDecoder().decode(MoonlightStreamSettings.self, from: Data(#"{"frameRate":120,"controllerSpeaker":"somewhere"}"#.utf8))
        XCTAssertEqual(old.frameRate, 120)
        XCTAssertTrue(old.playStationFeatures && old.adaptiveTriggers && old.controllerVibration)
        XCTAssertEqual(old.controllerSpeaker, .device)
    }

    func testHomeStepsAsideForAStreamOverTailscale() {
        var settings = MoonlightStreamSettings()
        settings.packetSize = .home
        XCTAssertEqual(settings.packetSize(for: "192.168.1.20"), .home)
        XCTAssertEqual(settings.packetSize(for: "100.128.0.1"), .home)
        for address in ["100.64.0.1", "100.127.255.254", "pc.tail1234.ts.net", "[fd7a:115c:a1e0::1]"] {
            XCTAssertEqual(settings.packetSize(for: address), .auto, address)
        }
        settings.packetSize = .remote
        XCTAssertEqual(settings.packetSize(for: "100.64.0.1"), .remote)
    }

    // MARK: Before the connection

    @MainActor
    func testAControllerThatWasAlreadyThereIsAnnouncedOnceConnected() throws {
        let pad = GCController.withExtendedGamepad()
        guard pad.extendedGamepad != nil else { throw XCTSkip("No virtual gamepad here") }
        let bridge = MoonlightControllerBridge()
        bridge.start()
        let before = bridge.announced
        bridge.attach(pad)
        XCTAssertEqual(bridge.announced, before, "the host ignores what is sent before the connection is up")
        bridge.connectionEstablished()
        XCTAssertEqual(bridge.announced, bridge.physicalControllerCount)
        bridge.connectionEstablished()
        XCTAssertEqual(bridge.announced, bridge.physicalControllerCount, "once each")
        bridge.stop()
    }
}
