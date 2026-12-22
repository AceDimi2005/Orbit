import Foundation
import GameController
#if canImport(CoreHaptics)
import CoreHaptics
#endif

/// How strong a controller's actuator shakes and how sharp it feels, both 0…1.
struct MoonlightHapticLevel: Equatable, Sendable {
    var intensity: Float = 0
    var sharpness: Float = 0.5
}

/// Turns the DualSense's haptic waveform (two channels at 48 kHz) into levels Core Haptics can follow, for every
/// controller whose actuators cannot be fed the samples themselves (Bluetooth, iPhone, iPad, Apple TV).
struct MoonlightHapticEnvelope {
    /// 10 ms: fast enough for a tap, long enough to tell a rumble from a buzz.
    static let window = 480

    private struct Channel {
        var sum = 0.0
        var crossings = 0
        var positive = false
        var level: Float = 0
        var sharpness: Float = 0.5

        mutating func add(_ sample: Int16) {
            let value = Double(sample) / 32768
            sum += value * value
            guard abs(value) > 0.004 else { return }
            if (value > 0) != positive { positive.toggle(); crossings += 1 }
        }

        mutating func close(_ frames: Int) -> MoonlightHapticLevel {
            let rms = Float((sum / Double(frames)).squareRoot())
            let heard: Float = rms < 0.003 ? 0 : pow(min(1, rms * 1.6), 0.75)
            // Rises at once, falls over a few windows: a low note is longer than one window.
            level = max(heard, level * 0.55)
            if level < 0.02 { level = 0 }
            if heard > 0 {
                let hertz = Float(crossings) / 2 * 48_000 / Float(frames)
                // 50 Hz is a dull thud, 500 Hz and up a sharp tick.
                let target = max(0, min(1, log10(max(50, hertz) / 50)))
                sharpness += (target - sharpness) * 0.6
            }
            sum = 0
            crossings = 0
            return MoonlightHapticLevel(intensity: level, sharpness: sharpness)
        }
    }

    private var left = Channel()
    private var right = Channel()
    private var frames = 0

    /// Interleaved left/right samples; the newest levels once a window is complete.
    mutating func push(_ samples: [Int16]) -> (left: MoonlightHapticLevel, right: MoonlightHapticLevel)? {
        var result: (left: MoonlightHapticLevel, right: MoonlightHapticLevel)?
        for frame in 0..<(samples.count / 2) {
            left.add(samples[frame * 2])
            right.add(samples[frame * 2 + 1])
            frames += 1
            if frames == Self.window {
                result = (left.close(frames), right.close(frames))
                frames = 0
            }
        }
        return result
    }
}

/// Everything that shakes in one controller: the two rumble motors (or the DualSense's two actuators), the trigger
/// motors where the controller has them, and the levels taken from a haptic waveform. Rumble and waveform share the
/// actuators, so the stronger one wins.
final class MoonlightControllerHaptics {
    struct Mix: Equatable {
        var rumbleLow: Float = 0
        var rumbleHigh: Float = 0
        var waveLeft = MoonlightHapticLevel()
        var waveRight = MoonlightHapticLevel()

        /// The low-frequency motor is the heavy one in the left grip, the high-frequency one the light one in the right.
        var left: MoonlightHapticLevel { Self.stronger(MoonlightHapticLevel(intensity: rumbleLow, sharpness: 0.15), waveLeft) }
        var right: MoonlightHapticLevel { Self.stronger(MoonlightHapticLevel(intensity: rumbleHigh, sharpness: 0.7), waveRight) }
        /// For a controller with a single actuator.
        var whole: MoonlightHapticLevel { Self.stronger(left, right) }

        private static func stronger(_ a: MoonlightHapticLevel, _ b: MoonlightHapticLevel) -> MoonlightHapticLevel {
            a.intensity >= b.intensity ? a : b
        }
    }

    static func hasTriggerMotors(_ controller: GCController) -> Bool {
        guard let localities = controller.haptics?.supportedLocalities else { return false }
        return localities.contains(.leftTrigger) && localities.contains(.rightTrigger)
    }

    #if canImport(CoreHaptics)
    private let queue = DispatchQueue(label: "com.dimitrie.orbit.controller-haptics", qos: .userInteractive)
    private let left: MoonlightHapticVoice?
    private let right: MoonlightHapticVoice?
    private let leftTrigger: MoonlightHapticVoice?
    private let rightTrigger: MoonlightHapticVoice?
    private var mix = Mix()
    private var waveformGeneration = 0

    init(controller: GCController) {
        guard let haptics = controller.haptics else {
            left = nil; right = nil; leftTrigger = nil; rightTrigger = nil
            return
        }
        let localities = haptics.supportedLocalities
        let grips = localities.contains(.leftHandle) && localities.contains(.rightHandle)
        left = MoonlightHapticVoice(haptics, grips ? .leftHandle : .default, queue)
        right = grips ? MoonlightHapticVoice(haptics, .rightHandle, queue) : nil
        let triggers = Self.hasTriggerMotors(controller)
        leftTrigger = triggers ? MoonlightHapticVoice(haptics, .leftTrigger, queue) : nil
        rightTrigger = triggers ? MoonlightHapticVoice(haptics, .rightTrigger, queue) : nil
    }

    func rumble(low: UInt16, high: UInt16) {
        queue.async { [self] in
            mix.rumbleLow = Float(low) / 65535
            mix.rumbleHigh = Float(high) / 65535
            apply()
        }
    }

    func rumbleTriggers(left leftMotor: UInt16, right rightMotor: UInt16) {
        queue.async { [self] in
            leftTrigger?.set(MoonlightHapticLevel(intensity: Float(leftMotor) / 65535, sharpness: 0.6))
            rightTrigger?.set(MoonlightHapticLevel(intensity: Float(rightMotor) / 65535, sharpness: 0.6))
        }
    }

    func waveform(left leftLevel: MoonlightHapticLevel, right rightLevel: MoonlightHapticLevel) {
        queue.async { [self] in
            waveformGeneration += 1
            mix.waveLeft = leftLevel
            mix.waveRight = rightLevel
            apply()
            guard leftLevel.intensity > 0 || rightLevel.intensity > 0 else { return }
            // The PC stops sending samples when the game falls silent; nothing may keep shaking then.
            let generation = waveformGeneration
            queue.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                guard let self, self.waveformGeneration == generation else { return }
                self.mix.waveLeft = MoonlightHapticLevel()
                self.mix.waveRight = MoonlightHapticLevel()
                self.apply()
            }
        }
    }

    private func apply() {
        if let right {
            left?.set(mix.left)
            right.set(mix.right)
        } else {
            left?.set(mix.whole)
        }
    }

    func stop() {
        queue.async { [self] in
            waveformGeneration += 1
            mix = Mix()
            [left, right, leftTrigger, rightTrigger].forEach { $0?.shutDown() }
        }
    }
    #else
    init(controller: GCController) {}
    func rumble(low: UInt16, high: UInt16) {}
    func rumbleTriggers(left: UInt16, right: UInt16) {}
    func waveform(left: MoonlightHapticLevel, right: MoonlightHapticLevel) {}
    func stop() {}
    #endif
}

#if canImport(CoreHaptics)
/// One actuator: an endless haptic event whose strength and sharpness follow `set`. Used on its owner's queue.
private final class MoonlightHapticVoice {
    private let haptics: GCDeviceHaptics
    private let locality: GCHapticsLocality
    private let queue: DispatchQueue
    private var engine: CHHapticEngine?
    private var player: CHHapticAdvancedPatternPlayer?
    private var playing = false
    private var current = MoonlightHapticLevel()
    private var silence = 0
    private var closed = false
    private var retry = DispatchTime.now()

    init(_ haptics: GCDeviceHaptics, _ locality: GCHapticsLocality, _ queue: DispatchQueue) {
        self.haptics = haptics
        self.locality = locality
        self.queue = queue
    }

    func set(_ level: MoonlightHapticLevel) {
        guard !closed else { return }
        let wanted = level.intensity <= 0.02 ? MoonlightHapticLevel(intensity: 0, sharpness: current.sharpness) : level
        guard wanted != current else { return }
        current = wanted
        play()
    }

    private func play() {
        silence += 1
        if current.intensity == 0 {
            guard playing else { return }
            send()
            // Leave the player running for a moment: starting it again costs more than silence does.
            let mark = silence
            queue.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self, self.silence == mark, self.playing else { return }
                try? self.player?.stop(atTime: CHHapticTimeImmediate)
                self.playing = false
            }
            return
        }
        guard prepare() else { return }
        if !playing {
            do {
                try engine?.start()
                try player?.start(atTime: CHHapticTimeImmediate)
                playing = true
            } catch {
                discard()
                retry = .now() + 1
                return
            }
        }
        send()
    }

    private func send() {
        try? player?.sendParameters([
            CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: current.intensity, relativeTime: 0),
            // Added to the event's own 0.5.
            CHHapticDynamicParameter(parameterID: .hapticSharpnessControl, value: current.sharpness - 0.5, relativeTime: 0),
        ], atTime: CHHapticTimeImmediate)
    }

    private func prepare() -> Bool {
        if player != nil { return true }
        // An engine that would not start is not asked again for every haptic update.
        guard DispatchTime.now() >= retry else { return false }
        guard let engine = engine ?? haptics.createEngine(withLocality: locality) else { return false }
        self.engine = engine
        // The controller slept or the haptic server restarted: build everything again and carry on.
        engine.resetHandler = { [weak self, weak engine] in self?.lost(engine, resume: true) }
        engine.stoppedHandler = { [weak self, weak engine] _ in self?.lost(engine, resume: false) }
        let event = CHHapticEvent(eventType: .hapticContinuous,
                                  parameters: [CHHapticEventParameter(parameterID: .hapticIntensity, value: 1),
                                               CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.5)],
                                  relativeTime: 0, duration: 3600)
        do {
            try engine.start()
            player = try engine.makeAdvancedPlayer(with: CHHapticPattern(events: [event], parameters: []))
            return true
        } catch {
            discard()
            retry = .now() + 1
            return false
        }
    }

    private func lost(_ lost: CHHapticEngine?, resume: Bool) {
        queue.async { [weak self] in
            guard let self, !self.closed, let lost, lost === self.engine else { return }
            self.discard()
            if resume, self.current.intensity > 0 { self.play() }
        }
    }

    private func discard() {
        player = nil
        playing = false
        engine = nil
    }

    func shutDown() {
        closed = true
        try? player?.stop(atTime: CHHapticTimeImmediate)
        engine?.stop(completionHandler: nil)
        discard()
    }
}
#endif
