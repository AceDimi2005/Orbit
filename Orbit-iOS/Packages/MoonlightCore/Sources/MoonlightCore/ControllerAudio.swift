import CMoonlight
import Foundation

/// One packet of the DualSense's haptic waveform (control packet 0x5601): up to 5 ms of two channels at 48 kHz.
struct MoonlightHapticsPacket: Equatable {
    var controller: Int
    var sequence: UInt32
    /// Interleaved left/right.
    var samples: [Int16]

    static let headerLength = 12

    init?(_ bytes: UnsafeRawBufferPointer) {
        guard bytes.count >= Self.headerLength, bytes[0] == 1, bytes[1] == 1 else { return nil }
        controller = Int(bytes.little(UInt16.self, at: 2))
        sequence = bytes.little(UInt32.self, at: 4)
        let frames = Int(bytes.little(UInt16.self, at: 8))
        guard controller < 16, (1...240).contains(frames), bytes.little(UInt16.self, at: 10) == 0,
              bytes.count == Self.headerLength + frames * 4 else { return nil }
        samples = bytes.samples(from: Self.headerLength, count: frames * 2)
    }
}

/// One packet of the controller's speaker (control packet 0x5602): 5 ms of stereo at 48 kHz.
struct MoonlightSpeakerPacket: Equatable {
    var controller: Int
    var generation: UInt32
    var sequence: UInt32
    /// The samples do not continue the previous packet's.
    var restarts: Bool
    var owner: UInt64
    /// Interleaved left/right.
    var samples: [Int16]

    static let length = 992

    init?(_ bytes: UnsafeRawBufferPointer) {
        guard bytes.count == Self.length, bytes[0] == 2, bytes[1] == 1, bytes.little(UInt16.self, at: 20) == 240 else { return nil }
        controller = Int(bytes.little(UInt16.self, at: 2))
        generation = bytes.little(UInt32.self, at: 4)
        sequence = bytes.little(UInt32.self, at: 8)
        restarts = bytes.little(UInt16.self, at: 22) & 1 != 0
        owner = bytes.little(UInt64.self, at: 24)
        guard controller < 16, owner != 0 else { return nil }
        samples = bytes.samples(from: 32, count: 480)
    }
}

private extension UnsafeRawBufferPointer {
    func little<T: FixedWidthInteger>(_ type: T.Type, at offset: Int) -> T { T(littleEndian: loadUnaligned(fromByteOffset: offset, as: type)) }

    func samples(from offset: Int, count: Int) -> [Int16] {
        (0..<count).map { little(Int16.self, at: offset + $0 * 2) }
    }
}

/// Brings the DualSense's haptic waveform and speaker sound from the control stream's thread to whatever plays them:
/// the controller's own USB audio device on the Mac, otherwise Core Haptics and the stream's sound.
final class MoonlightControllerAudio: @unchecked Sendable {
    static let sampleRate = 48_000.0

    /// Plays samples on the controller itself (a DualSense on a USB cable).
    protocol Output: AnyObject {
        /// False when the device would not start.
        func playHaptics(_ samples: [Float]) -> Bool
        /// False when the speaker cannot be reached; the sound then goes to the stream's own.
        func playSpeaker(_ samples: [Float], restart: Bool) -> Bool
    }

    private struct Route {
        var owner: UInt64
        var haptics: (MoonlightHapticLevel, MoonlightHapticLevel) -> Void
        var output: Output?
        var speakerVolume: Float = 1
        var envelope = MoonlightHapticEnvelope()
        var hapticSequence: UInt32?
        var generation: UInt32?
        var speakerSequence: UInt32?
    }

    private let lock = NSLock()
    private var routes: [Int: Route] = [:]
    private var speaker: MoonlightStreamSettings.ControllerSpeaker = .device
    /// Plays speaker sound with the stream's own: interleaved stereo, and whether it starts afresh.
    private var stream: (([Float], Bool) -> Void)?

    func configure(speaker: MoonlightStreamSettings.ControllerSpeaker, stream: @escaping ([Float], Bool) -> Void) {
        lock.withLock { self.speaker = speaker; self.stream = stream }
    }

    /// A controller took this slot. `owner` is what the PC was told; speaker data for anyone else is stale.
    func attach(slot: Int, owner: UInt64, haptics: @escaping (MoonlightHapticLevel, MoonlightHapticLevel) -> Void) {
        lock.withLock { routes[slot] = Route(owner: owner, haptics: haptics) }
    }

    func setOutput(_ output: Output?, slot: Int) {
        lock.withLock { routes[slot]?.output = output }
    }

    func detach(slot: Int) {
        lock.withLock { _ = routes.removeValue(forKey: slot) }
    }

    /// Control stream thread: the bytes are only valid during the call.
    func receive(type: UInt16, bytes: UnsafeRawBufferPointer) {
        switch Int32(type) {
        case ORBIT_PACKET_CONTROLLER_HAPTICS: if let packet = MoonlightHapticsPacket(bytes) { receive(packet) }
        case ORBIT_PACKET_CONTROLLER_SPEAKER: if let packet = MoonlightSpeakerPacket(bytes) { receive(packet) }
        default: break
        }
    }

    func receive(_ packet: MoonlightHapticsPacket) {
        lock.lock()
        guard var route = routes[packet.controller], Self.isNewer(packet.sequence, than: route.hapticSequence) else { lock.unlock(); return }
        route.hapticSequence = packet.sequence
        routes[packet.controller] = route
        lock.unlock()
        playHaptics(packet.samples, slot: packet.controller)
    }

    /// Interleaved left/right samples for the controller in `slot`.
    func playHaptics(_ samples: [Int16], slot: Int) {
        lock.lock()
        guard let route = routes[slot] else { lock.unlock(); return }
        let levels = routes[slot]?.envelope.push(samples)
        lock.unlock()
        if let output = route.output, output.playHaptics(Self.floats(samples)) { return }
        if let levels { route.haptics(levels.left, levels.right) }
    }

    func receive(_ packet: MoonlightSpeakerPacket) {
        lock.lock()
        guard speaker != .off, var route = routes[packet.controller], route.owner == packet.owner else { lock.unlock(); return }
        var restart = packet.restarts
        if let generation = route.generation, generation == packet.generation {
            guard Self.isNewer(packet.sequence, than: route.speakerSequence) else { lock.unlock(); return }
        } else {
            guard Self.isNewer(packet.generation, than: route.generation) else { lock.unlock(); return }
            restart = true
        }
        route.generation = packet.generation
        route.speakerSequence = packet.sequence
        routes[packet.controller] = route
        lock.unlock()
        playSpeaker(packet.samples, restart: restart, slot: packet.controller)
    }

    /// Interleaved stereo for the controller in `slot`: its own speaker where that can be reached, else the stream's.
    func playSpeaker(_ samples: [Int16], restart: Bool, slot: Int) {
        lock.lock()
        guard speaker != .off, let route = routes[slot] else { lock.unlock(); return }
        let output = speaker == .controller ? route.output : nil
        let stream = self.stream, volume = route.speakerVolume
        lock.unlock()
        let samples = volume == 1 ? Self.floats(samples) : Self.floats(samples).map { $0 * volume }
        if output?.playSpeaker(samples, restart: restart) != true { stream?(samples, restart) }
    }

    func setSpeakerVolume(_ volume: Float, slot: Int) {
        lock.withLock { routes[slot]?.speakerVolume = volume }
    }

    /// Sequence numbers wrap around.
    static func isNewer(_ value: UInt32, than last: UInt32?) -> Bool {
        guard let last else { return true }
        return Int32(bitPattern: value &- last) > 0
    }

    static func floats(_ samples: [Int16]) -> [Float] { samples.map { Float($0) / 32768 } }

    /// A name the PC has not seen for this slot.
    static func newOwner() -> UInt64 { UInt64.random(in: 1...UInt64.max) }
}
