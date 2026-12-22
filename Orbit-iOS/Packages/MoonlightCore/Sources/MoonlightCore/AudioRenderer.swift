import AVFoundation
import Copus
import Foundation
import os

/// Decodes Opus multistream audio from the host and plays it through AVAudioEngine.
/// The library calls `initialize`/`decodeAndPlay`/`cleanup` on its audio thread.
final class MoonlightAudioRenderer {
    private var decoder: OpaquePointer?
    private var engine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?
    private var channelCount = 2
    private var samplesPerFrame = 240
    private var decodeBuffer: [Float] = []
    private let ring = MoonlightAudioRing()
    /// What the game plays through the controller's speaker, mixed into the stream's own sound.
    private let speakerRing = MoonlightAudioRing()
    private var speakerNode: AVAudioSourceNode?

    func initialize(_ configuration: OPUS_MULTISTREAM_CONFIGURATION) -> Int32 {
        cleanup()
        channelCount = max(1, Int(configuration.channelCount))
        samplesPerFrame = max(1, Int(configuration.samplesPerFrame))
        let sampleRate = Double(configuration.sampleRate)
        var mapping = configuration.mapping
        var error: Int32 = 0
        decoder = withUnsafeBytes(of: &mapping) { raw in
            opus_multistream_decoder_create(configuration.sampleRate, configuration.channelCount, configuration.streams,
                                            configuration.coupledStreams, raw.baseAddress!.assumingMemoryBound(to: UInt8.self), &error)
        }
        guard decoder != nil, error == 0 else { decoder = nil; return -1 }
        decodeBuffer = [Float](repeating: 0, count: samplesPerFrame * channelCount * 2)
        ring.configure(channels: channelCount, capacityFrames: Int(sampleRate / 5))

        #if os(iOS) || os(tvOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? session.setPreferredIOBufferDuration(0.005)
        try? session.setActive(true)
        #endif

        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: AVAudioChannelCount(channelCount)) else {
            cleanup(); return -1
        }
        let ring = self.ring
        let node = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            ring.read(frames: Int(frameCount), into: UnsafeMutableAudioBufferListPointer(audioBufferList))
            return noErr
        }
        let engine = AVAudioEngine()
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        if let speakerFormat = AVAudioFormat(standardFormatWithSampleRate: MoonlightControllerAudio.sampleRate, channels: 2) {
            let speakerRing = self.speakerRing
            speakerRing.configure(channels: 2, capacityFrames: 3840, prerollFrames: 960)
            let speaker = AVAudioSourceNode(format: speakerFormat) { _, _, frameCount, audioBufferList -> OSStatus in
                speakerRing.read(frames: Int(frameCount), into: UnsafeMutableAudioBufferListPointer(audioBufferList))
                return noErr
            }
            engine.attach(speaker)
            engine.connect(speaker, to: engine.mainMixerNode, format: speakerFormat)
            speakerNode = speaker
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            cleanup()
            return -1
        }
        self.engine = engine
        sourceNode = node
        return 0
    }

    func start() {
        if let engine, !engine.isRunning { try? engine.start() }
    }

    func stop() {
        engine?.pause()
    }

    func cleanup() {
        if let engine {
            engine.stop()
            if let sourceNode { engine.detach(sourceNode) }
            if let speakerNode { engine.detach(speakerNode) }
        }
        engine = nil
        sourceNode = nil
        speakerNode = nil
        speakerRing.clear()
        if let decoder { opus_multistream_decoder_destroy(decoder) }
        decoder = nil
        ring.clear()
        #if os(iOS) || os(tvOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    func decodeAndPlay(_ data: UnsafeMutablePointer<CChar>?, length: Int32) {
        guard let decoder, let data, length > 0 else { return }
        // Drop audio when the library's queue falls behind rather than growing latency.
        if LiGetPendingAudioDuration() > 30 { return }
        let bytes = UnsafeRawPointer(data).assumingMemoryBound(to: UInt8.self)
        let decoded = decodeBuffer.withUnsafeMutableBufferPointer { buffer in
            opus_multistream_decode_float(decoder, bytes, length, buffer.baseAddress!, Int32(samplesPerFrame), 0)
        }
        guard decoded > 0 else { return }
        ring.write(decodeBuffer, frames: Int(decoded))
    }

    /// Stereo samples for the controller's speaker, played here. Called on the control stream's thread.
    func playControllerSpeaker(_ samples: [Float], restart: Bool) {
        if restart { speakerRing.clear() }
        speakerRing.write(samples, frames: samples.count / 2)
    }
}

/// Interleaved float ring buffer shared between the decode thread and the audio render callback.
final class MoonlightAudioRing {
    private var storage: [Float] = []
    private var channels = 2
    private var capacityFrames = 0
    private var readIndex = 0
    private var writeIndex = 0
    private var availableFrames = 0
    /// Frames to collect before playing starts, and again after running dry: samples that arrive in small packets
    /// over the network would crackle otherwise.
    private var prerollFrames = 0
    private var filling = false
    private let lock = OSAllocatedUnfairLock()

    func configure(channels: Int, capacityFrames: Int, prerollFrames: Int = 0) {
        lock.withLock {
            self.prerollFrames = prerollFrames
            filling = prerollFrames > 0
            self.channels = max(1, channels)
            self.capacityFrames = max(256, capacityFrames)
            storage = [Float](repeating: 0, count: self.capacityFrames * self.channels)
            readIndex = 0; writeIndex = 0; availableFrames = 0
        }
    }

    func clear() {
        lock.withLock { readIndex = 0; writeIndex = 0; availableFrames = 0; filling = prerollFrames > 0 }
    }

    func write(_ samples: [Float], frames: Int) {
        lock.withLock {
            guard capacityFrames > 0 else { return }
            var frames = min(frames, capacityFrames)
            // Make room by dropping the oldest audio when the ring is full.
            let overflow = availableFrames + frames - capacityFrames
            if overflow > 0 {
                readIndex = (readIndex + overflow) % capacityFrames
                availableFrames -= overflow
            }
            var source = 0
            while frames > 0 {
                let chunk = min(frames, capacityFrames - writeIndex)
                for frame in 0..<chunk {
                    for channel in 0..<channels {
                        storage[(writeIndex + frame) * channels + channel] = samples[(source + frame) * channels + channel]
                    }
                }
                writeIndex = (writeIndex + chunk) % capacityFrames
                source += chunk
                frames -= chunk
                availableFrames += chunk
            }
        }
    }

    /// Frames that may be played now. Called with the lock held.
    private func playable(_ frames: Int) -> Int {
        if filling, availableFrames >= max(prerollFrames, 1) { filling = false }
        guard !filling else { return 0 }
        if availableFrames < frames { filling = prerollFrames > 0 }
        return min(frames, availableFrames)
    }

    private func consume(_ frames: Int) {
        if capacityFrames > 0 { readIndex = (readIndex + frames) % capacityFrames }
        availableFrames -= frames
    }

    /// Fills this ring's channels of an interleaved buffer that has `stride` channels; missing data becomes silence.
    func read(frames: Int, interleaved output: UnsafeMutablePointer<Float>, stride: Int) {
        lock.withLockUnchecked {
            let ready = playable(frames)
            for frame in 0..<frames {
                for channel in 0..<channels {
                    output[frame * stride + channel] = frame < ready ? storage[((readIndex + frame) % capacityFrames) * channels + channel] : 0
                }
            }
            consume(ready)
        }
    }

    /// Fills a deinterleaved buffer list; missing data becomes silence.
    func read(frames: Int, into buffers: UnsafeMutableAudioBufferListPointer) {
        lock.withLock {
            let ready = playable(frames)
            let channelBuffers = buffers.count
            for channel in 0..<channelBuffers {
                guard let data = buffers[channel].mData else { continue }
                let output = data.assumingMemoryBound(to: Float.self)
                for frame in 0..<frames {
                    if frame < ready, channel < channels {
                        output[frame] = storage[((readIndex + frame) % capacityFrames) * channels + channel]
                    } else {
                        output[frame] = 0
                    }
                }
            }
            consume(ready)
        }
    }
}
