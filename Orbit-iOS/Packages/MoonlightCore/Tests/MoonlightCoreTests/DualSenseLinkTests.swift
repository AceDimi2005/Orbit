import GameController
import XCTest
@testable import MoonlightCore

/// The DualSense that PC Companion plugs in: its messages, and when the controller goes through it or through Sunshine.
/// `Orbit-iOS/Tests/check_dualsense_contract.py` checks the same bytes against the PC's own code.
@MainActor
final class DualSenseLinkTests: XCTestCase {
    // MARK: Messages

    func testInputMessageLayout() {
        var input = MoonlightDualSenseInput()
        input.buttons = [.cross, .left]
        input.leftTrigger = 200
        input.sticks = [1, 2, 3, 4]
        input.touches = [nil, .init(x: 0x0102, y: 0x0304)]
        input.gyro = [1, -1, 256]
        input.acceleration = [0, 8192, -2]
        input.battery = 80
        input.batteryState = 1
        let message = [UInt8](input.message(microseconds: 0x1_0403_0201))
        XCTAssertEqual(message.count, MoonlightDualSenseInput.length)
        XCTAssertEqual(message, [1, 2, 0x02, 0, 0x08, 0, 200, 0, 1, 2, 3, 4, 0, 0, 0, 0, 2, 1, 4, 3,
                                 1, 0, 255, 255, 0, 1, 0, 0, 0, 0x20, 254, 255, 1, 2, 3, 4, 80, 1])
    }

    func testSticksTouchesAndMotionUseTheControllersUnits() {
        XCTAssertEqual([-1, 0, 1, 2].map { MoonlightDualSenseInput.axis($0) }, [0, 128, 255, 255])
        XCTAssertEqual([0, 0.5, 1, -1].map { MoonlightDualSenseInput.level($0) }, [0, 128, 255, 0])
        XCTAssertNil(MoonlightDualSenseInput.touch(x: 0, y: 0))
        XCTAssertEqual(MoonlightDualSenseInput.touch(x: -1, y: 1), .init(x: 0, y: 0))
        XCTAssertEqual(MoonlightDualSenseInput.touch(x: 1, y: -1), .init(x: 1919, y: 1079))
        var input = MoonlightDualSenseInput()
        input.setMotion(rotation: .init(x: 10, y: -10, z: 5000), acceleration: .init(x: 0, y: 9.80665, z: -9.80665))
        XCTAssertEqual(input.gyro, [164, -164, 32767])
        XCTAssertEqual(input.acceleration, [0, 8192, -8192])
    }

    func testAPadBecomesAMoment() {
        let controller = GCController.withExtendedGamepad()
        let pad = controller.extendedGamepad!
        pad.buttonX.setValue(1)
        pad.dpad.setValueForXAxis(1, yAxis: 1)
        pad.rightTrigger.setValue(1)
        pad.leftThumbstick.setValueForXAxis(-1, yAxis: 1)
        let input = MoonlightDualSenseInput(pad: pad, motion: nil, battery: nil)
        XCTAssertEqual(input.buttons, [.square, .up, .right])
        XCTAssertEqual([input.leftTrigger, input.rightTrigger], [0, 255])
        XCTAssertEqual(input.sticks, [0, 0, 128, 128], "up is 0")
        XCTAssertEqual([input.battery, input.batteryState], [255, 255])
    }

    private func state(_ change: (inout [UInt8]) -> Void = { _ in }) -> Data {
        var bytes = [UInt8](repeating: 0, count: 33)
        bytes[0] = 2; bytes[6] = 5; bytes[17] = 5; bytes[32] = 255
        change(&bytes)
        return Data(bytes)
    }

    func testMessagesFromThePC() {
        XCTAssertEqual(MoonlightDualSenseMessage(state()), .state(.init()))
        let full = MoonlightDualSenseMessage(state {
            $0[1] = 1; $0[2] = 0x34; $0[3] = 0x12; $0[5] = 0x80
            $0.replaceSubrange(6..<10, with: [0x25, 0b0100_0100, 0, 7])
            $0.replaceSubrange(28..<31, with: [1, 2, 3])
            $0[32] = 51
        })
        XCTAssertEqual(full, .state(.init(rumbleLow: 0x1234, rumbleHigh: 0x8000, leftTrigger: .weapon(start: 2 / 9, end: 6 / 9, strength: 1),
                                          rightTrigger: .off, light: [1, 2, 3], speakerVolume: 0.2)))
        XCTAssertEqual(MoonlightDualSenseMessage(Data([3, 0, 1, 0, 0xFE, 0xFF])), .haptics([1, -2]))
        XCTAssertEqual(MoonlightDualSenseMessage(Data([4, 1, 0, 0x80, 0, 0])), .speaker([-32768, 0], restarts: true))
        for bad in [Data(), Data([2]), state().dropLast(), Data([3, 0]), Data([3, 0, 1, 2]), Data([9, 0, 1, 2, 3, 4])] {
            XCTAssertNil(MoonlightDualSenseMessage(Data(bad)))
        }
    }

    // MARK: Relay

    private final class FakeLink: MoonlightDualSenseLink {
        var connections = 0, closes = 0
        var sent: [Data] = []
        var wants: [Bool] = []
        /// What happens right after each `connect`; nil: silence.
        var answer: ((Int) -> MoonlightDualSenseLinkEvent?)?
        private var events: (@Sendable (MoonlightDualSenseLinkEvent) -> Void)?

        func connect(haptics: Bool, speaker: Bool, events: @escaping @Sendable (MoonlightDualSenseLinkEvent) -> Void) {
            connections += 1
            wants = [haptics, speaker]
            self.events = events
            if let event = answer?(connections) { events(event) }
        }
        func send(_ message: Data) { sent.append(message) }
        func close() { closes += 1 }
        func tell(_ event: MoonlightDualSenseLinkEvent) { events?(event) }
    }

    private static let quick = MoonlightDualSenseRelay.Timing(connect: 0.15, reconnect: 0.15, pause: 0.02, patience: 0.03, tick: 0.005, keepAlive: 0.05)
    private var statuses: [MoonlightDualSenseStatus] = []
    private var applied: [MoonlightDualSenseMessage.State] = []
    private var moment = MoonlightDualSenseInput()

    private func relay(_ link: FakeLink, exclusive: Bool = false) -> MoonlightDualSenseRelay {
        MoonlightDualSenseRelay(link: link, haptics: true, speaker: false, exclusive: exclusive, timing: Self.quick, input: { [unowned self] in moment },
                                sound: { _ in }, apply: { [unowned self] in applied.append($0) },
                                changed: { [unowned self] in statuses.append($0) })
    }

    private func settle(_ seconds: TimeInterval = 0.03) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private func wait(for condition: @autoclosure () -> Bool, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(3)
        while !condition(), Date() < deadline { settle(0.005) }
        XCTAssertTrue(condition(), line: line)
    }

    func testInputGoesOutOnChangeAndAsAKeepAlive() {
        let link = FakeLink()
        link.answer = { _ in .ready }
        let relay = relay(link)
        relay.start()
        XCTAssertEqual(link.wants, [true, false])
        XCTAssertTrue(link.sent.isEmpty, "nothing before Windows has the controller")
        wait(for: link.sent.count == 1)
        XCTAssertEqual(statuses, [.connecting, .wired])
        moment.buttons = .cross
        relay.inputChanged()
        XCTAssertEqual(link.sent.count, 2, "a button does not wait")
        XCTAssertEqual(link.sent[1][2], 2)
        relay.inputChanged()
        XCTAssertEqual(link.sent.count, 2)
        settle(0.15)
        XCTAssertTrue((3...6).contains(link.sent.count), "only keep-alives: \(link.sent.count)")
        relay.stop()
        let count = link.sent.count
        settle(0.08)
        XCTAssertEqual([link.sent.count, link.closes], [count, 1])
        XCTAssertEqual(statuses, [.connecting, .wired], "the owner knows it stopped it")
    }

    func testAPCThatCannotHelpLeavesTheControllerToSunshineAtOnce() {
        let link = FakeLink()
        link.answer = { _ in .closed(reason: "No driver.", retry: false) }
        let relay = relay(link)
        relay.start()
        wait(for: statuses == [.connecting, .fallback("No driver.")])
        XCTAssertEqual([link.connections, link.closes], [1, 1])
        relay.stop()
        XCTAssertEqual(link.closes, 1)
    }

    func testAPCThatDoesNotAnswerIsGivenUpInTime() {
        let link = FakeLink()
        let relay = relay(link)
        relay.start()
        wait(for: statuses == [.connecting, .fallback(nil)])
        link.tell(.ready)
        settle()
        XCTAssertEqual(statuses.count, 2, "too late: Sunshine has the controller")
        XCTAssertEqual(link.closes, 1)
        withExtendedLifetime(relay) {}
    }

    func testAFailedAttemptIsRepeatedUntilTheDeadline() {
        let link = FakeLink()
        link.answer = { $0 < 3 ? .closed(reason: "Network", retry: true) : .ready }
        let relay = relay(link)
        relay.start()
        wait(for: statuses == [.connecting, .wired])
        XCTAssertEqual(link.connections, 3)
        relay.stop()

        statuses = []
        let hopeless = FakeLink()
        hopeless.answer = { _ in .closed(reason: "Network", retry: true) }
        let second = self.relay(hopeless)
        second.start()
        wait(for: statuses == [.connecting, .fallback("Network")])
        XCTAssertGreaterThan(hopeless.connections, 2)
        withExtendedLifetime(second) {}
    }

    func testADropoutLetsGoAndComesBack() {
        let link = FakeLink()
        link.answer = { _ in .ready }
        let relay = relay(link)
        relay.start()
        wait(for: statuses.last == .wired)
        link.tell(.message(state { $0[2] = 9; $0[1] = 1; $0[28] = 7 }))
        link.tell(.message(state { $0[2] = 9; $0[1] = 1; $0[28] = 7 }))
        wait(for: applied == [.init(rumbleLow: 9, light: [7, 0, 0])])
        link.tell(.closed(reason: nil, retry: true))
        wait(for: statuses == [.connecting, .wired, .connecting, .wired])
        XCTAssertEqual(applied.last, .init(light: [7, 0, 0]), "nothing keeps shaking, the light stays")
        XCTAssertEqual(link.connections, 2)
        relay.stop()
    }

    func testDualSenseOnlyKeepsTryingAndSaysItOnce() {
        let link = FakeLink()
        link.answer = { $0 < 14 ? .closed(reason: "Network", retry: true) : .ready }
        let relay = relay(link, exclusive: true)
        relay.start()
        wait(for: statuses == [.connecting, .unavailable("Network", retrying: true), .wired])
        XCTAssertEqual(link.connections, 14)
        relay.inputChanged()
        XCTAssertFalse(link.sent.isEmpty)
        // A dropout in the middle of a game is a new wait, with its own notice.
        statuses = []
        link.answer = { _ in .closed(reason: nil, retry: true) }
        link.tell(.closed(reason: nil, retry: true))
        wait(for: statuses == [.connecting, .unavailable(nil, retrying: true)])
        relay.stop()
        let connections = link.connections
        settle(0.1)
        XCTAssertEqual(link.connections, connections, "the stream ended: no more attempts")
        XCTAssertEqual(statuses.count, 2)
    }

    func testDualSenseOnlyAsksASilentPCAgain() {
        let link = FakeLink()
        link.answer = { $0 < 3 ? nil : .ready }
        let relay = relay(link, exclusive: true)
        relay.start()
        wait(for: statuses == [.connecting, .unavailable(nil, retrying: true), .wired])
        XCTAssertEqual([link.connections, link.closes], [3, 2], "every hanging attempt is dropped first")
        relay.stop()
    }

    func testDualSenseOnlyStopsWhenThePCSaysNo() {
        let link = FakeLink()
        link.answer = { _ in .ready }
        let relay = relay(link, exclusive: true)
        relay.start()
        wait(for: statuses.last == .wired)
        link.tell(.closed(reason: "Another device took over.", retry: false))
        wait(for: statuses.last == .unavailable("Another device took over.", retrying: false))
        settle(0.1)
        XCTAssertEqual([link.connections, link.closes], [1, 1], "two devices would take it from each other forever")
        relay.stop()
        XCTAssertEqual(link.closes, 1)
    }

    // MARK: In a stream

    func testAStreamFirstEmptiesTheSlotsItDoesNotUse() {
        let bridge = MoonlightControllerBridge()
        bridge.start()
        defer { bridge.stop() }
        // This Mac may have controllers of its own.
        let own = bridge.physicalControllerCount
        guard own < 3 else { return }
        bridge.attach(GCController.withExtendedGamepad())
        bridge.attach(GCController.withExtendedGamepad())
        let link = FakeLink()
        link.answer = { _ in .ready }
        bridge.startRelay(slot: own, link: link, timing: Self.quick)
        XCTAssertEqual(bridge.cleared, [])
        bridge.connectionEstablished()
        XCTAssertEqual(bridge.cleared, [own] + Array((own + 2)..<4), "also the PS4 controller Sunshine kept for the DualSense")
    }

    func testTheEndOfAStreamTakesItsControllersOffAPCWithTheSoftwareDualSense() {
        let bridge = MoonlightControllerBridge()
        bridge.start()
        defer { bridge.stop() }
        let own = bridge.physicalControllerCount
        guard own < 3 else { return }
        bridge.attach(GCController.withExtendedGamepad())
        bridge.attach(GCController.withExtendedGamepad())
        let link = FakeLink()
        link.answer = { _ in .ready }
        bridge.startRelay(slot: own, link: link, timing: Self.quick)
        bridge.connectionEstablished()
        bridge.releaseHostControllers()
        XCTAssertEqual(bridge.released, Array(0..<own) + [own + 1], "what Sunshine has, and nothing it doesn't")
        bridge.releaseHostControllers()
        XCTAssertEqual(bridge.released, Array(0..<own) + [own + 1], "once")
    }

    func testControllersStayOnAPCWithoutTheSoftwareDualSense() {
        let bridge = MoonlightControllerBridge()
        bridge.start()
        defer { bridge.stop() }
        bridge.attach(GCController.withExtendedGamepad())
        bridge.connectionEstablished()
        bridge.releaseHostControllers()
        XCTAssertEqual(bridge.released, [], "Sunshine gives them back to the next stream")
    }

    func testDualSenseOnlyNeverGivesTheControllerToSunshine() {
        let bridge = MoonlightControllerBridge(options: MoonlightControllerOptions(dualSenseOnly: true))
        bridge.start()
        defer { bridge.stop() }
        bridge.attach(GCController.withExtendedGamepad())
        var seen: [MoonlightDualSenseStatus] = []
        bridge.onDualSenseStatusChanged = { seen.append($0) }
        let link = FakeLink()
        let slot = bridge.physicalControllerCount - 1
        bridge.startRelay(slot: slot, link: link, timing: Self.quick)
        bridge.connectionEstablished()
        let announced = bridge.announced
        XCTAssertEqual(announced, slot, "only this Mac's own controllers")
        wait(for: seen == [.connecting, .unavailable(nil, retrying: true)])
        link.tell(.closed(reason: "Another device took over.", retry: false))
        link.answer = { _ in .closed(reason: "Another device took over.", retry: false) }
        wait(for: seen.last == .unavailable("Another device took over.", retrying: false))
        XCTAssertEqual(bridge.announced, announced)
        XCTAssertTrue(bridge.cleared.contains(slot))
    }

    func testTheBridgeGivesAControllerToTheLinkAndTakesItBack() {
        let bridge = MoonlightControllerBridge()
        bridge.start()
        defer { bridge.stop() }
        let controller = GCController.withExtendedGamepad()
        bridge.attach(controller)
        let before = bridge.announced
        var seen: [MoonlightDualSenseStatus] = []
        bridge.onDualSenseStatusChanged = { seen.append($0) }
        let link = FakeLink()
        link.answer = { _ in .ready }
        let slot = bridge.physicalControllerCount - 1
        bridge.startRelay(slot: slot, link: link, timing: Self.quick)
        bridge.connectionEstablished()
        XCTAssertEqual(bridge.announced, before + bridge.physicalControllerCount - 1, "Sunshine never hears of it")
        wait(for: seen == [.connecting, .wired])
        let announced = bridge.announced
        link.tell(.closed(reason: "Another device took over.", retry: false))
        wait(for: seen.last == .fallback("Another device took over."))
        XCTAssertEqual(bridge.announced, announced + 1, "now it is Sunshine's")
    }

    func testTheEndOfAStreamUnplugsTheController() {
        let bridge = MoonlightControllerBridge()
        bridge.start()
        bridge.attach(GCController.withExtendedGamepad())
        let link = FakeLink()
        link.answer = { _ in .ready }
        bridge.startRelay(slot: bridge.physicalControllerCount - 1, link: link, timing: Self.quick)
        bridge.connectionEstablished()
        wait(for: !link.sent.isEmpty)
        bridge.stop()
        XCTAssertEqual(link.closes, 1)
    }

    func testOrdinaryControllersNeverUseTheLink() {
        let bridge = MoonlightControllerBridge()
        let link = FakeLink()
        bridge.dualSenseLink = link
        bridge.start()
        bridge.attach(GCController.withExtendedGamepad())
        bridge.connectionEstablished()
        // A DualSense paired with this Mac would rightly use it.
        if !GCController.controllers().contains(where: { $0.extendedGamepad is GCDualSenseGamepad }) { XCTAssertEqual(link.connections, 0) }
        bridge.stop()
    }

    func testSpeakerVolumeAndSoundReachTheSlot() {
        let audio = MoonlightControllerAudio()
        var played: [Float] = []
        audio.configure(speaker: .device) { samples, _ in played += samples }
        audio.playSpeaker([16384, 16384], restart: true, slot: 0)
        XCTAssertTrue(played.isEmpty)
        audio.attach(slot: 0, owner: 1) { _, _ in }
        audio.playSpeaker([16384, 16384], restart: true, slot: 0)
        audio.setSpeakerVolume(0.5, slot: 0)
        audio.playSpeaker([16384, -16384], restart: false, slot: 0)
        XCTAssertEqual(played, [0.5, 0.5, 0.25, -0.25])
    }
}
