import Foundation
import GameController

// A DualSense as a wired one on the PC. Sunshine shows games a controller without a sound device, so they send it no
// haptics. PC Companion can plug in a software DualSense instead (`Orbit-Windows-Agent/orbit_dualsense.py`): the
// controller in the player's hands then talks to it over the app's own connection to the PC, beside the stream.

/// The app's connection to PC Companion's `/ws/dualsense`. Used from the main queue; events may come from any queue.
public protocol MoonlightDualSenseLink: AnyObject {
    /// Connects (again, after `closed`). `haptics` and `speaker`: which sound this device wants.
    func connect(haptics: Bool, speaker: Bool, events: @escaping @Sendable (MoonlightDualSenseLinkEvent) -> Void)
    func send(_ message: Data)
    /// Unplugs the controller on the PC. No event follows.
    func close()
}

public enum MoonlightDualSenseLinkEvent: Equatable, Sendable {
    /// Windows accepted the controller.
    case ready
    /// A binary message, as it arrived.
    case message(Data)
    /// `retry` is false when trying again cannot help: no driver, or another device took over.
    case closed(reason: String?, retry: Bool)
}

/// How the DualSense reaches the PC during this stream.
public enum MoonlightDualSenseStatus: Equatable, Sendable {
    /// No DualSense, or a stream without a link: controllers go through Sunshine.
    case unused
    case connecting
    /// Games see a wired DualSense.
    case wired
    /// It goes through Sunshine after all, and why when the PC said so.
    case fallback(String?)
    /// "DualSense only": the PC doesn't have it, and Sunshine isn't asked to stand in. `retrying`: it still may.
    case unavailable(String?, retrying: Bool)
}

// MARK: - Messages

/// One moment of the controller: `ControllerInput` in `orbit_virtual_dualsense.py`, 38 bytes little-endian.
struct MoonlightDualSenseInput: Equatable {
    struct Buttons: OptionSet {
        let rawValue: UInt32
        static let square = Buttons(rawValue: 1 << 0), cross = Buttons(rawValue: 1 << 1), circle = Buttons(rawValue: 1 << 2)
        static let triangle = Buttons(rawValue: 1 << 3), l1 = Buttons(rawValue: 1 << 4), r1 = Buttons(rawValue: 1 << 5)
        static let l2 = Buttons(rawValue: 1 << 6), r2 = Buttons(rawValue: 1 << 7), create = Buttons(rawValue: 1 << 8)
        static let options = Buttons(rawValue: 1 << 9), l3 = Buttons(rawValue: 1 << 10), r3 = Buttons(rawValue: 1 << 11)
        static let home = Buttons(rawValue: 1 << 12), touchpad = Buttons(rawValue: 1 << 13)
        static let up = Buttons(rawValue: 1 << 16), right = Buttons(rawValue: 1 << 17), down = Buttons(rawValue: 1 << 18)
        static let left = Buttons(rawValue: 1 << 19)
    }
    struct Point: Equatable { var x: UInt16; var y: UInt16 }

    static let length = 38
    static let unknown: UInt8 = 255
    static let gyroUnitsPerDegree: Float = 16.4
    static let accelerometerUnitsPerG: Float = 8192

    var buttons: Buttons = []
    var leftTrigger: UInt8 = 0
    var rightTrigger: UInt8 = 0
    /// Left x, left y, right x, right y; 0 is left and up.
    var sticks: [UInt8] = [128, 128, 128, 128]
    var touches: [Point?] = [nil, nil]
    /// The controller's own axes and units: pitch, yaw, roll and x, y, z.
    var gyro: [Int16] = [0, 0, 0]
    var acceleration: [Int16] = [0, 8192, 0]
    var battery = unknown
    var batteryState = unknown

    /// `microseconds`: any clock that keeps running; it only has to say how far apart two moments are.
    func message(microseconds: UInt64) -> Data {
        var data = Data(capacity: Self.length)
        func add<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        data.append(1)
        data.append((touches[0] == nil ? 0 : 1) | (touches[1] == nil ? 0 : 2))
        add(buttons.rawValue)
        data.append(leftTrigger)
        data.append(rightTrigger)
        data.append(contentsOf: sticks)
        for touch in touches { add(touch?.x ?? 0); add(touch?.y ?? 0) }
        for value in gyro + acceleration { add(value) }
        add(UInt32(truncatingIfNeeded: microseconds))
        data.append(battery)
        data.append(batteryState)
        return data
    }

    init() {}

    init(pad: GCExtendedGamepad, motion: GCMotion?, battery: GCDeviceBattery?) {
        func set(_ pressed: Bool?, _ button: Buttons) { if pressed == true { buttons.insert(button) } }
        set(pad.buttonA.isPressed, .cross); set(pad.buttonB.isPressed, .circle)
        set(pad.buttonX.isPressed, .square); set(pad.buttonY.isPressed, .triangle)
        set(pad.leftShoulder.isPressed, .l1); set(pad.rightShoulder.isPressed, .r1)
        set(pad.buttonOptions?.isPressed, .create); set(pad.buttonMenu.isPressed, .options)
        set(pad.leftThumbstickButton?.isPressed, .l3); set(pad.rightThumbstickButton?.isPressed, .r3)
        set(pad.buttonHome?.isPressed, .home)
        set(pad.dpad.up.isPressed, .up); set(pad.dpad.right.isPressed, .right)
        set(pad.dpad.down.isPressed, .down); set(pad.dpad.left.isPressed, .left)
        leftTrigger = Self.level(pad.leftTrigger.value)
        rightTrigger = Self.level(pad.rightTrigger.value)
        sticks = [Self.axis(pad.leftThumbstick.xAxis.value), Self.axis(-pad.leftThumbstick.yAxis.value),
                  Self.axis(pad.rightThumbstick.xAxis.value), Self.axis(-pad.rightThumbstick.yAxis.value)]
        if let dualSense = pad as? GCDualSenseGamepad {
            set(dualSense.touchpadButton.isPressed, .touchpad)
            touches = [dualSense.touchpadPrimary, dualSense.touchpadSecondary].map { Self.touch(x: $0.xAxis.value, y: $0.yAxis.value) }
        }
        if let motion {
            let turn = motion.rotationRate, pull = motion.acceleration
            setMotion(rotation: MoonlightControllerSensors.rotation(x: turn.x, y: turn.y, z: turn.z),
                      acceleration: MoonlightControllerSensors.acceleration(x: pull.x, y: pull.y, z: pull.z))
        }
        if let battery {
            let reading = MoonlightControllerSensors.battery(battery)
            switch battery.batteryState {
            case .discharging: (batteryState, self.battery) = (0, reading.percentage)
            case .charging: (batteryState, self.battery) = (1, reading.percentage)
            case .full: (batteryState, self.battery) = (2, 100)
            default: break
            }
        }
    }

    /// Degrees per second and m/s², the units the rest of the stream uses.
    mutating func setMotion(rotation: MoonlightControllerSensors.Vector, acceleration pull: MoonlightControllerSensors.Vector) {
        func units(_ value: Float) -> Int16 { value.isFinite ? Int16(max(-32768, min(32767, value.rounded()))) : 0 }
        gyro = [rotation.x, rotation.y, rotation.z].map { units($0 * Self.gyroUnitsPerDegree) }
        acceleration = [pull.x, pull.y, pull.z].map { units($0 / 9.80665 * Self.accelerometerUnitsPerG) }
    }

    static func level(_ value: Float) -> UInt8 { UInt8(max(0, min(255, (value * 255).rounded()))) }
    static func axis(_ value: Float) -> UInt8 { UInt8(max(0, min(255, ((value + 1) * 127.5).rounded()))) }

    /// Apple reports -1…1 with up positive, and exactly (0, 0) for no finger.
    static func touch(x: Float, y: Float) -> Point? {
        guard x != 0 || y != 0 else { return nil }
        return Point(x: UInt16(max(0, min(1919, ((x + 1) / 2 * 1919).rounded()))), y: UInt16(max(0, min(1079, ((1 - y) / 2 * 1079).rounded()))))
    }
}

/// What the PC sends back.
enum MoonlightDualSenseMessage: Equatable {
    struct State: Equatable {
        var rumbleLow: UInt16 = 0
        var rumbleHigh: UInt16 = 0
        var leftTrigger = MoonlightTriggerEffect.off
        var rightTrigger = MoonlightTriggerEffect.off
        /// nil until the game sets it.
        var light: [UInt8]?
        /// 0…1, Windows' own volume for the controller.
        var speakerVolume: Float = 1
    }

    case state(State)
    /// Interleaved left/right actuator, 48 kHz.
    case haptics([Int16])
    /// Interleaved stereo, 48 kHz.
    case speaker([Int16], restarts: Bool)

    static let stateLength = 33

    init?(_ data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count >= 2 else { return nil }
        func little(_ offset: Int) -> UInt16 { UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8 }
        func samples() -> [Int16]? {
            guard bytes.count > 2, (bytes.count - 2) % 4 == 0 else { return nil }
            return stride(from: 2, to: bytes.count, by: 2).map { Int16(bitPattern: little($0)) }
        }
        switch bytes[0] {
        case 2:
            guard bytes.count == Self.stateLength else { return nil }
            func effect(_ offset: Int) -> MoonlightTriggerEffect {
                MoonlightTriggerEffect(type: bytes[offset], parameters: Array(bytes[(offset + 1)..<(offset + 11)]))
            }
            self = .state(State(rumbleLow: little(2), rumbleHigh: little(4), leftTrigger: effect(6), rightTrigger: effect(17),
                                light: bytes[1] & 1 != 0 ? Array(bytes[28..<31]) : nil, speakerVolume: Float(bytes[32]) / 255))
        case 3:
            guard let samples = samples() else { return nil }
            self = .haptics(samples)
        case 4:
            guard let samples = samples() else { return nil }
            self = .speaker(samples, restarts: bytes[1] & 1 != 0)
        default:
            return nil
        }
    }
}

// MARK: - Relay

/// Keeps one DualSense connected to its counterpart on the PC: sends its input, hands over what comes back, tries
/// again after a dropout, and gives up in time for the controller to go through Sunshine instead. When Sunshine may not
/// have it (`exclusive`), it keeps trying for as long as trying can help. Main queue only.
final class MoonlightDualSenseRelay: @unchecked Sendable {
    struct Timing {
        /// How long a stream's first connection may take before Sunshine gets the controller.
        var connect: TimeInterval = 6
        /// The PC keeps the controller plugged in for 10 s after a dropout. Sunshine may only have it afterwards, or games
        /// see two.
        var reconnect: TimeInterval = 10.5
        var pause: TimeInterval = 0.5
        /// Between attempts once the time is up, `exclusive` only.
        var patience: TimeInterval = 2
        /// 125 Hz, half of what a wired DualSense sends; buttons and sticks do not wait for it.
        var tick: TimeInterval = 0.008
        /// The PC lets go of every button after 1.5 s without a message.
        var keepAlive: TimeInterval = 0.25
    }

    private let link: MoonlightDualSenseLink
    private let haptics: Bool, speaker: Bool
    private let exclusive: Bool
    private let timing: Timing
    private let input: () -> MoonlightDualSenseInput
    /// Haptics and speaker sound, on the link's queue.
    private let sound: @Sendable (MoonlightDualSenseMessage) -> Void
    private let apply: (MoonlightDualSenseMessage.State) -> Void
    private let changed: (MoonlightDualSenseStatus) -> Void

    private var status = MoonlightDualSenseStatus.unused
    /// From `start` until `stop`, or until there is nothing left to try.
    private var isRunning = false
    /// Events of an earlier connection are ignored.
    private var generation = 0
    private var deadline = DispatchTime.distantFuture
    private var ticking: DispatchSourceTimer?
    private var lastSent: (input: MoonlightDualSenseInput, at: DispatchTime)?
    private var lastState = MoonlightDualSenseMessage.State()

    init(link: MoonlightDualSenseLink, haptics: Bool, speaker: Bool, exclusive: Bool = false, timing: Timing = Timing(), input: @escaping () -> MoonlightDualSenseInput,
         sound: @escaping @Sendable (MoonlightDualSenseMessage) -> Void, apply: @escaping (MoonlightDualSenseMessage.State) -> Void,
         changed: @escaping (MoonlightDualSenseStatus) -> Void) {
        self.link = link
        self.haptics = haptics
        self.speaker = speaker
        self.exclusive = exclusive
        self.timing = timing
        self.input = input
        self.sound = sound
        self.apply = apply
        self.changed = changed
    }

    func start() {
        guard status == .unused else { return }
        isRunning = true
        setStatus(.connecting)
        begin(within: timing.connect)
    }

    /// The controller is gone or the stream ended.
    func stop() {
        guard isRunning else { return }
        status = .unused
        finish()
    }

    /// A button, stick, trigger or finger moved.
    func inputChanged() { send() }

    private func setStatus(_ new: MoonlightDualSenseStatus) {
        guard status != new else { return }
        status = new
        changed(new)
    }

    private func begin(within seconds: TimeInterval) {
        deadline = .now() + seconds
        attempt()
        let limit = deadline
        DispatchQueue.main.asyncAfter(deadline: limit) { [weak self] in
            guard let self, self.isRunning, self.status != .wired, self.deadline == limit else { return }
            self.outOfTime(nil)
        }
    }

    private func attempt() {
        generation += 1
        let mine = generation, sound = self.sound
        link.connect(haptics: haptics, speaker: speaker) { [weak self] event in
            if case .message(let data) = event {
                guard let message = MoonlightDualSenseMessage(data) else { return }
                guard case .state(let state) = message else { sound(message); return }
                DispatchQueue.main.async { self?.received(state, from: mine) }
                return
            }
            DispatchQueue.main.async { self?.handle(event, from: mine) }
        }
    }

    private func handle(_ event: MoonlightDualSenseLinkEvent, from connection: Int) {
        guard connection == generation, isRunning else { return }
        switch event {
        case .ready:
            deadline = .distantFuture
            setStatus(.wired)
            startTicking()
        case .message:
            break
        case .closed(let reason, let retry):
            generation += 1
            let wasWired = status == .wired
            letGo()
            guard retry else { giveUp(reason); return }
            if wasWired {
                setStatus(.connecting)
                begin(within: timing.reconnect)
            } else if status == .connecting, .now() + timing.pause < deadline {
                again(after: timing.pause) { $0.attempt() }
            } else {
                outOfTime(reason)
            }
        }
    }

    private func again(after pause: TimeInterval, _ body: @escaping (MoonlightDualSenseRelay) -> Void) {
        let mine = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + pause) { [weak self] in
            guard let self, self.isRunning, self.generation == mine else { return }
            body(self)
        }
    }

    /// The PC had its time. Sunshine takes the controller now, unless it may not: then the PC is asked on and on.
    private func outOfTime(_ reason: String?) {
        guard exclusive else { giveUp(reason); return }
        // An attempt that hangs is over too: nothing it still says counts.
        generation += 1
        deadline = .distantFuture
        link.close()
        // Said once, not after every attempt.
        if status == .connecting { setStatus(.unavailable(reason, retrying: true)) }
        again(after: timing.patience) { $0.begin(within: $0.timing.reconnect) }
    }

    private func giveUp(_ reason: String?) {
        finish()
        setStatus(exclusive ? .unavailable(reason, retrying: false) : .fallback(reason))
    }

    private func finish() {
        isRunning = false
        generation += 1
        deadline = .distantFuture
        letGo()
        link.close()
    }

    /// Nothing may keep shaking or resisting without the game behind it.
    private func letGo() {
        ticking?.cancel()
        ticking = nil
        lastSent = nil
        received(MoonlightDualSenseMessage.State(light: lastState.light), from: generation)
    }

    private func received(_ state: MoonlightDualSenseMessage.State, from connection: Int) {
        guard connection == generation, state != lastState else { return }
        lastState = state
        apply(state)
    }

    // MARK: Input

    private func startTicking() {
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
        timer.schedule(deadline: .now(), repeating: timing.tick, leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in self?.send() }
        ticking = timer
        timer.resume()
    }

    private func send() {
        guard status == .wired else { return }
        let now = DispatchTime.now(), moment = input()
        if let lastSent, lastSent.input == moment, now < lastSent.at + timing.keepAlive { return }
        lastSent = (moment, now)
        link.send(moment.message(microseconds: now.uptimeNanoseconds / 1000))
    }

    deinit { ticking?.cancel() }
}
