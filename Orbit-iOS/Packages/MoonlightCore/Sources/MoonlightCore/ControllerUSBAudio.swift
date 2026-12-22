#if os(macOS)
import CoreAudio
import Foundation
import IOKit.hid

/// A DualSense on a USB cable is also a sound device with four channels at 48 kHz: 1 and 2 are its speaker and
/// headphone jack, 3 and 4 its two haptic actuators. Playing the PC's samples there gives the real thing.
final class MoonlightControllerUSBAudio: MoonlightControllerAudio.Output {
    let device: AudioDeviceID
    private let haptics = MoonlightAudioRing()
    private let speaker = MoonlightAudioRing()
    private let queue = DispatchQueue(label: "com.dimitrie.orbit.controller-usb-audio", qos: .userInteractive)
    private let lock = NSLock()
    private enum State { case idle, starting, running, failed, stopped }
    private var state = State.idle
    private enum Speaker { case unknown, asking, open, closed }
    private var speakerState = Speaker.unknown
    private var procedure: AudioDeviceIOProcID?

    init(device: AudioDeviceID) {
        self.device = device
        haptics.configure(channels: 2, capacityFrames: 1920, prerollFrames: 480)
        speaker.configure(channels: 2, capacityFrames: 3840, prerollFrames: 960)
    }

    func playHaptics(_ samples: [Float]) -> Bool {
        start()
        guard lock.withLock({ state != .failed && state != .stopped }) else { return false }
        haptics.write(samples, frames: samples.count / 2)
        return true
    }

    func playSpeaker(_ samples: [Float], restart: Bool) -> Bool {
        start()
        lock.lock()
        if speakerState == .unknown {
            speakerState = .asking
            queue.async { [self] in
                let opened = DualSenseSpeakerSwitch.set(on: true)
                lock.withLock { speakerState = opened ? .open : .closed }
            }
        }
        let ready = speakerState == .open && state == .running
        lock.unlock()
        guard ready else { return false }
        if restart { speaker.clear() }
        speaker.write(samples, frames: samples.count / 2)
        return true
    }

    private func start() {
        lock.lock()
        guard state == .idle else { lock.unlock(); return }
        state = .starting
        lock.unlock()
        queue.async { [self] in
            let started = open()
            lock.lock()
            let stopped = state == .stopped
            if !stopped { state = started ? .running : .failed }
            lock.unlock()
            if stopped { close() }
        }
    }

    private func open() -> Bool {
        var rate = Float64(MoonlightControllerAudio.sampleRate)
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float64>.size), &rate)
        let haptics = self.haptics, speaker = self.speaker
        let status = AudioDeviceCreateIOProcIDWithBlock(&procedure, device, nil) { _, _, _, output, _ in
            Self.fill(UnsafeMutableAudioBufferListPointer(output), speaker: speaker, haptics: haptics)
        }
        guard status == noErr, let procedure else { return false }
        guard AudioDeviceStart(device, procedure) == noErr else { close(); return false }
        return true
    }

    /// Channels 1 and 2 are the speaker, 3 and 4 the actuators, however the device splits them into streams.
    static func fill(_ buffers: UnsafeMutableAudioBufferListPointer, speaker: MoonlightAudioRing, haptics: MoonlightAudioRing) {
        var first = 0
        for buffer in buffers {
            let channels = Int(buffer.mNumberChannels)
            defer { first += channels }
            guard channels > 0, let data = buffer.mData else { continue }
            memset(data, 0, Int(buffer.mDataByteSize))
            let samples = data.assumingMemoryBound(to: Float.self)
            let frames = Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * channels)
            for (start, ring) in [(0, speaker), (2, haptics)] where start >= first && start + 2 <= first + channels {
                ring.read(frames: frames, interleaved: samples + (start - first), stride: channels)
            }
        }
    }

    private func close() {
        guard let procedure else { return }
        AudioDeviceStop(device, procedure)
        AudioDeviceDestroyIOProcID(device, procedure)
        self.procedure = nil
    }

    func stop() {
        lock.lock()
        let wasRunning = state == .running
        state = .stopped
        let speakerWasOpen = speakerState == .open
        speakerState = .closed
        lock.unlock()
        guard wasRunning || speakerWasOpen else { return }
        queue.async { [self] in
            if wasRunning { close() }
            if speakerWasOpen { _ = DualSenseSpeakerSwitch.set(on: false) }
        }
    }

    // MARK: Finding it

    /// The DualSense sound devices connected by USB right now, in a stable order.
    static func connected() -> [AudioDeviceID] {
        let devices: [AudioDeviceID] = values(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal)
        return devices.filter { id in
            let transport: [UInt32] = values(id, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal)
            guard transport.first == kAudioDeviceTransportTypeUSB, outputChannels(id) >= 4 else { return false }
            return isDualSense(model: text(id, kAudioDevicePropertyModelUID), name: text(id, kAudioObjectPropertyName))
        }.sorted()
    }

    /// Sony's USB identifiers as Core Audio writes them in a model UID ("…:054C:0CE6"), or the product's name.
    static func isDualSense(model: String?, name: String?) -> Bool {
        let model = model?.uppercased() ?? ""
        if model.contains("054C:0CE6") || model.contains("054C:0DF2") { return true }
        return name?.localizedCaseInsensitiveContains("DualSense") == true
    }

    private static func values<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> [T] {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        let count = Int(size) / MemoryLayout<T>.stride
        return Array(unsafeUninitializedCapacity: count) { buffer, filled in
            let status = AudioObjectGetPropertyData(object, &address, 0, nil, &size, buffer.baseAddress!)
            filled = status == noErr ? Int(size) / MemoryLayout<T>.stride : 0
        }
    }

    private static func text(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    private static func outputChannels(_ device: AudioDeviceID) -> Int {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration, mScope: kAudioObjectPropertyScopeOutput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, raw) == noErr else { return 0 }
        return UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self)).reduce(0) { $0 + Int($1.mNumberChannels) }
    }
}

/// Sends the sound on channels 1 and 2 to the DualSense's own speaker (or back to its headphone jack, where it goes
/// by default). The controller takes that only as an output report on its USB HID interface, which a sandboxed app
/// may open with `com.apple.security.device.usb`. Fields as in Linux's hid-playstation driver.
enum DualSenseSpeakerSwitch {
    static func report(on: Bool) -> [UInt8] {
        var report = [UInt8](repeating: 0, count: 63)
        report[0] = 0x02          // report ID
        report[1] = 0x80          // the audio path is set
        guard on else { return report }   // path 0: left and right to the headphone jack
        report[1] |= 0x20         // so is the speaker's volume
        report[2] = 0x80          // and its preamp
        report[6] = 0x64          // full volume
        report[8] = 0x30          // path 3: the right channel to the speaker, the jack muted
        report[38] = 0x02         // +6 dB
        return report
    }

    static func set(on: Bool) -> Bool {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let models = [0x0CE6, 0x0DF2].map { product in
            [kIOHIDVendorIDKey: 0x054C, kIOHIDProductIDKey: product, kIOHIDTransportKey: kIOHIDTransportUSBValue] as [String: Any]
        }
        IOHIDManagerSetDeviceMatchingMultiple(manager, models as CFArray)
        guard let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else { return false }
        let report = report(on: on)
        var sent = false
        for device in devices where IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess {
            if IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(report[0]), report, report.count) == kIOReturnSuccess { sent = true }
            IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        return sent
    }
}
#endif
