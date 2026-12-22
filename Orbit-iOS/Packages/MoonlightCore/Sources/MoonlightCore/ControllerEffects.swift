import CMoonlight
import Foundation
import GameController

/// What a game asked one DualSense trigger to do, in the terms Apple's `GCDualSenseAdaptiveTrigger` takes. The PC
/// forwards the controller's own bytes: an effect type and ten parameters, the layouts Sony's library writes
/// (documented by Nielk1, https://gist.github.com/Nielk1/6d54cc2c00d2201ccb8c2720ad7538db).
enum MoonlightTriggerEffect: Equatable {
    case off
    /// Resistance, 0…1, at each of the trigger's ten positions.
    case feedback([Float])
    /// A trigger pull: resistance between two positions (0…1) that then gives way.
    case weapon(start: Float, end: Float, strength: Float)
    /// Vibration strength, 0…1, at each position, at one frequency (0…1 of 255 Hz).
    case vibration([Float], frequency: Float)

    static let positions = 10

    init(type: UInt8, parameters: [UInt8]) {
        let p = parameters + [UInt8](repeating: 0, count: max(0, 10 - parameters.count))
        let zones = UInt16(p[0]) | UInt16(p[1]) << 8
        let first = (0..<Self.positions).first { zones & (1 << $0) != 0 }
        let last = (0..<Self.positions).last { zones & (1 << $0) != 0 }
        func position(_ zone: Int) -> Float { Float(zone) / Float(Self.positions - 1) }
        /// Three bits per zone, stored as strength - 1.
        func strengths() -> [Float] {
            let bits = UInt32(p[2]) | UInt32(p[3]) << 8 | UInt32(p[4]) << 16 | UInt32(p[5]) << 24
            return (0..<Self.positions).map { zone in
                zones & (1 << zone) == 0 ? 0 : Float((bits >> (3 * zone)) & 7) / 8 + 0.125
            }
        }
        func from(_ start: UInt8, _ value: Float) -> [Float] {
            let zone = Int((Float(start) / 255 * Float(Self.positions - 1)).rounded())
            return (0..<Self.positions).map { $0 >= zone ? value : 0 }
        }
        /// The simple effects have a force of their own, 0…255 (or 0…10), where a DualSense already resists at 1: tools
        /// for racing games ask for 1 to 10. Apple takes eight steps, so it is rounded up: light must not become nothing.
        func force(_ value: UInt8, of top: Float = 255) -> Float { min(1, (Float(value) / top * 8).rounded(.up) / 8) }
        func between(_ value: Float) -> [Float] {
            guard let first, let last else { return [] }
            return (0..<Self.positions).map { $0 >= first && $0 <= last ? value : 0 }
        }
        func weapon(_ start: Float, _ end: Float, _ strength: Float) -> MoonlightTriggerEffect {
            strength > 0 && end > start ? .weapon(start: start, end: end, strength: min(1, strength)) : .off
        }
        func feedback(_ values: [Float]) -> MoonlightTriggerEffect { values.contains { $0 > 0 } ? .feedback(values.map { min(1, $0) }) : .off }
        func vibration(_ values: [Float], _ hertz: UInt8) -> MoonlightTriggerEffect {
            hertz > 0 && values.contains { $0 > 0 } ? .vibration(values.map { min(1, $0) }, frequency: Float(hertz) / 255) : .off
        }

        switch type {
        case 0x21: self = feedback(strengths())
        case 0x25:   // Weapon
            guard let first, let last else { self = .off; return }
            self = weapon(position(first), position(last), Float(p[2] & 7) / 8 + 0.125)
        case 0x26: self = vibration(strengths(), p[8])
        case 0x22:   // Bow: Apple has no snap-back, a trigger pull is the closest feel
            guard let first, let last else { self = .off; return }
            self = weapon(position(first), position(last), Float(p[2] & 7) / 8 + 0.125)
        case 0x23: self = vibration(between(0.6), p[3])   // Galloping
        case 0x27: self = vibration(between(Float(max(p[2] & 7, (p[2] >> 3) & 7)) / 7), p[3])   // Machine
        case 0x01: self = feedback(from(p[0], force(p[1])))
        case 0x02: self = weapon(Float(p[0]) / 255, Float(p[1]) / 255, force(p[2]))
        case 0x06: self = vibration(from(p[2], force(p[1])), p[0])
        case 0x11: self = feedback(from(p[0], force(p[1], of: 10)))
        case 0x12: self = weapon(Float(p[0]) / 255, Float(p[1]) / 255, force(p[2], of: 10))
        default: self = .off
        }
    }

    func apply(to trigger: GCDualSenseAdaptiveTrigger) {
        switch self {
        case .off:
            trigger.setModeOff()
        case .feedback(let v):
            trigger.setModeFeedback(resistiveStrengths: .init(values: (v[0], v[1], v[2], v[3], v[4], v[5], v[6], v[7], v[8], v[9])))
        case .weapon(let start, let end, let strength):
            trigger.setModeWeaponWithStartPosition(start, endPosition: end, resistiveStrength: strength)
        case .vibration(let v, let frequency):
            trigger.setModeVibration(amplitudes: .init(values: (v[0], v[1], v[2], v[3], v[4], v[5], v[6], v[7], v[8], v[9])), frequency: frequency)
        }
    }
}

/// What the PC is told about a controller when it arrives: the host picks the controller it emulates from it.
struct MoonlightControllerProfile: Equatable {
    enum Kind { case xbox, dualShock, dualSense, nintendo, other }

    var type: Int32
    var capabilities: Int32
    var buttons: Int32

    static let standardButtons = A_FLAG | B_FLAG | X_FLAG | Y_FLAG | UP_FLAG | DOWN_FLAG | LEFT_FLAG | RIGHT_FLAG | LB_FLAG | RB_FLAG
        | PLAY_FLAG | BACK_FLAG | LS_CLK_FLAG | RS_CLK_FLAG | SPECIAL_FLAG

    init(kind: Kind, rumble: Bool, triggerRumble: Bool = false, gyro: Bool = false, accelerometer: Bool = false, light: Bool = false,
         battery: Bool = false, options: MoonlightControllerOptions) {
        let playStation = kind == .dualShock || kind == .dualSense
        buttons = Self.standardButtons
        capabilities = LI_CCAP_ANALOG_TRIGGERS
        if rumble, options.vibration { capabilities |= LI_CCAP_RUMBLE }
        if triggerRumble, options.vibration { capabilities |= LI_CCAP_TRIGGER_RUMBLE }
        if battery { capabilities |= LI_CCAP_BATTERY_STATE }
        switch kind {
        case .xbox: type = LI_CTYPE_XBOX
        case .nintendo: type = LI_CTYPE_NINTENDO
        case .other: type = LI_CTYPE_UNKNOWN
        // "PlayStation features" off: an ordinary Xbox controller, for games that only know that one.
        case .dualShock, .dualSense: type = options.playStationFeatures ? LI_CTYPE_PS : LI_CTYPE_XBOX
        }
        guard playStation, options.playStationFeatures else { return }
        buttons |= TOUCHPAD_FLAG
        capabilities |= LI_CCAP_TOUCHPAD
        if gyro { capabilities |= LI_CCAP_GYRO }
        if accelerometer { capabilities |= LI_CCAP_ACCEL }
        if light { capabilities |= LI_CCAP_RGB_LED }
        guard kind == .dualSense else { return }
        if options.wantsHapticSamples, rumble { capabilities |= Int32(ORBIT_CCAP_CONTROLLER_HAPTICS) }
        if options.wantsSpeakerSamples { capabilities |= Int32(ORBIT_CCAP_CONTROLLER_SPEAKER) }
    }
}

/// The stream settings that concern controllers.
struct MoonlightControllerOptions: Equatable, Sendable {
    var playStationFeatures = true
    var adaptiveTriggers = true
    var vibration = true
    var speaker: MoonlightStreamSettings.ControllerSpeaker = .device
    /// The DualSense that PC Companion plugs in, or nothing: never a controller from Sunshine in its place.
    var dualSenseOnly = false

    var wantsHapticSamples: Bool { playStationFeatures && vibration }
    var wantsSpeakerSamples: Bool { playStationFeatures && speaker != .off }
    /// `x-ml-general.featureFlags` bits for the host.
    var featureFlags: UInt32 {
        (wantsHapticSamples ? UInt32(ORBIT_FF_CONTROLLER_HAPTICS) : 0) | (wantsSpeakerSamples ? UInt32(ORBIT_FF_CONTROLLER_SPEAKER) : 0)
    }
}

extension MoonlightStreamSettings {
    var controllerOptions: MoonlightControllerOptions {
        MoonlightControllerOptions(playStationFeatures: playStationFeatures, adaptiveTriggers: adaptiveTriggers, vibration: controllerVibration,
                                   speaker: muteLocalAudio ? .off : effectiveControllerSpeaker, dualSenseOnly: dualSenseOnly)
    }
}

/// Apple's sensor and touchpad values in the units and axes the host expects (the DualSense's own).
enum MoonlightControllerSensors {
    struct Vector: Equatable { var x: Float; var y: Float; var z: Float }

    /// g → m/s², gravity included.
    static func acceleration(x: Double, y: Double, z: Double) -> Vector {
        Vector(x: Float(-x * 9.80665), y: Float(-y * 9.80665), z: Float(-z * 9.80665))
    }

    /// rad/s → degrees per second.
    static func rotation(x: Double, y: Double, z: Double) -> Vector {
        let degrees = 180 / Double.pi
        return Vector(x: Float(x * degrees), y: Float(z * degrees), z: Float(-y * degrees))
    }

    /// One finger on the touchpad. Apple reports -1…1 with up positive and exactly (0, 0) for no finger.
    struct Touch {
        private(set) var last: CGPoint?

        mutating func update(x: Float, y: Float) -> (event: MoonlightTouchEvent, x: Float, y: Float)? {
            let point = CGPoint(x: CGFloat((1 + x) / 2), y: CGFloat((1 - y) / 2))
            if x == 0, y == 0 {
                guard let released = last else { return nil }
                last = nil
                return (.up, Float(released.x), Float(released.y))
            }
            guard point != last else { return nil }
            let event: MoonlightTouchEvent = last == nil ? .down : .move
            last = point
            return (event, Float(point.x), Float(point.y))
        }
    }

    /// Battery state and percentage as `LiSendControllerBatteryEvent` takes them.
    static func battery(_ battery: GCDeviceBattery) -> (state: UInt8, percentage: UInt8) {
        let level = UInt8(max(0, min(100, (battery.batteryLevel * 100).rounded())))
        switch battery.batteryState {
        case .discharging: return (UInt8(LI_BATTERY_STATE_DISCHARGING), level)
        case .charging: return (UInt8(LI_BATTERY_STATE_CHARGING), level)
        case .full: return (UInt8(LI_BATTERY_STATE_FULL), 100)
        default: return (UInt8(LI_BATTERY_STATE_UNKNOWN), UInt8(LI_BATTERY_PERCENTAGE_UNKNOWN))
        }
    }
}

/// Sends a controller's gyroscope and accelerometer at the rates the PC asks for, only while it asks.
final class MoonlightMotionForwarder {
    private let slot: UInt8
    private let motion: GCMotion
    private var timers: [UInt8: DispatchSourceTimer] = [:]
    private var last: [UInt8: MoonlightControllerSensors.Vector] = [:]

    init(slot: Int, motion: GCMotion) {
        self.slot = UInt8(slot)
        self.motion = motion
    }

    /// Main queue. A rate of 0 stops that sensor.
    func set(type: UInt8, rate: Int) {
        timers.removeValue(forKey: type)?.cancel()
        last.removeValue(forKey: type)
        if rate > 0, type == LI_MOTION_TYPE_ACCEL || type == LI_MOTION_TYPE_GYRO {
            let timer = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
            timer.schedule(deadline: .now(), repeating: 1 / Double(min(rate, 250)), leeway: .milliseconds(1))
            timer.setEventHandler { [weak self] in self?.send(type) }
            timers[type] = timer
            timer.resume()
        }
        if motion.sensorsRequireManualActivation { motion.sensorsActive = !timers.isEmpty }
    }

    private func send(_ type: UInt8) {
        let value: MoonlightControllerSensors.Vector
        if type == LI_MOTION_TYPE_GYRO {
            let rate = motion.rotationRate
            value = MoonlightControllerSensors.rotation(x: rate.x, y: rate.y, z: rate.z)
        } else {
            let acceleration = motion.acceleration
            value = MoonlightControllerSensors.acceleration(x: acceleration.x, y: acceleration.y, z: acceleration.z)
        }
        guard last[type] != value else { return }
        last[type] = value
        LiSendControllerMotionEvent(slot, type, value.x, value.y, value.z)
    }

    func stop() {
        guard !timers.isEmpty else { return }
        timers.values.forEach { $0.cancel() }
        timers.removeAll()
        if motion.sensorsRequireManualActivation { motion.sensorsActive = false }
    }

    deinit { timers.values.forEach { $0.cancel() } }
}
