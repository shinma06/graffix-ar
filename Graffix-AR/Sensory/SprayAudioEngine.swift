import AVFAudio
import Darwin
import Synchronization

/// Audio-thread state. Smooth the filter and level over 1/120 s, including the final release.
struct CanSynthesizer {
    private let sampleRate: Float
    private let rampLength: Int
    private var noiseState: UInt32 = 0x532A83F1
    private(set) var gain: Float = 0
    private var target: Float = 0
    private var coefficient: Float = 0.22
    private var nextCoefficient: Float = 0.22
    private var gainStep: Float = 0
    private var frequencyStep: Float = 0
    private var rampRemaining = 0
    private var low: Float = 0
    private var band: Float = 0
    private var shelfLow: Float = 0
    private var ring = SIMD3<Float>.zero
    private var previous = SIMD3<Float>.zero
    private var resonance = SIMD3<Float>.zero
    private let damping: SIMD3<Float>
    private var tail = 0

    init(sampleRate: Double) {
        self.sampleRate = Float(sampleRate)
        rampLength = max(1, Int((sampleRate / 120).rounded()))
        let rate = Float(sampleRate)
        damping = SIMD3(exp(-24 / rate), exp(-48 / rate), exp(-82 / rate))
    }

    mutating func setHiss(level: Float, pitchHz: UInt16) {
        let next = min(1, max(0, level))
        let frequency = min(sampleRate * 0.14, max(80, Float(pitchHz)))
        let filter = pitchHz == 0 ? nextCoefficient : 2 * sin(.pi * frequency / sampleRate)
        guard next != target || filter != nextCoefficient else { return }
        target = next
        nextCoefficient = filter
        gainStep = (target - gain) / Float(rampLength)
        frequencyStep = (filter - coefficient) / Float(rampLength)
        rampRemaining = rampLength
    }

    mutating func triggerRattle(intensity: Float) {
        let strength = min(1, max(0, intensity))
        guard strength > 0 else { return }
        // Three damped inharmonic modes: the hollow body and two steel contact partials.
        let variation = 1 + noise() * 0.025
        let frequencies = SIMD3<Float>(713, 2381, 4147) * variation
        let amplitudes = SIMD3<Float>(0.36, 0.28, 0.17) * strength
        for mode in 0..<3 {
            let phase = 2 * Float.pi * min(sampleRate * 0.42, frequencies[mode]) / sampleRate
            resonance[mode] = 2 * damping[mode] * cos(phase)
            ring[mode] += amplitudes[mode] * sin(phase)
        }
        tail = Int(sampleRate * 0.5)
    }

    private mutating func noise() -> Float {
        noiseState ^= noiseState << 13
        noiseState ^= noiseState >> 17
        noiseState ^= noiseState << 5
        return Float(Int32(bitPattern: noiseState)) / 2_147_483_648
    }

    mutating func nextSample() -> Float {
        if rampRemaining > 0 {
            gain += gainStep
            coefficient += frequencyStep
            rampRemaining -= 1
            if rampRemaining == 0 {
                gain = target
                coefficient = nextCoefficient
            }
        }
        var sample: Float = 0
        if gain > 0 {
            let white = noise()
            // Resonant state-variable bandpass and a parallel high shelf for the aerosol air.
            low += coefficient * band
            band += coefficient * (white - low - 0.78 * band)
            shelfLow += 0.35 * (white - shelfLow)
            sample = gain * (0.24 * band + 0.09 * (white - shelfLow))
        } else {
            low = 0
            band = 0
            shelfLow = 0
        }
        if tail > 0 {
            sample += ring.sum()
            let next = resonance * ring - damping * damping * previous
            previous = ring
            ring = next
            tail -= 1
            if tail == 0 {
                ring = .zero
                previous = .zero
            }
        }
        return sample / (1 + abs(sample))
    }
}

/// Single producer (audio control queue), single consumer (audio render thread). The callback takes
/// no locks and allocates no buffers. Release/acquire publishes complete, timestamped frames.
final class CanAudioSource: @unchecked Sendable {
    struct Command {
        var hostTime: UInt64 = 0
        var hiss: Float?
        var pitchHz: UInt16 = 0
        var collision: Float = 0
    }

    private let releasing = Atomic<Bool>(false)
    private let released = Atomic<Bool>(false)
    private let releaseSamples: Int
    private var releaseRemaining: Int
    private let capacity = 64
    private let slots: UnsafeMutablePointer<Command>
    private let head = Atomic<Int>(0)
    private let tail = Atomic<Int>(0)
    private var synth: CanSynthesizer
    private let samplesPerHostTick: Double

    init(sampleRate: Double) {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        samplesPerHostTick = sampleRate * Double(timebase.numer) / Double(timebase.denom) / 1_000_000_000
        releaseSamples = max(1, Int((sampleRate / 120).rounded()))
        releaseRemaining = releaseSamples
        synth = CanSynthesizer(sampleRate: sampleRate)
        slots = .allocate(capacity: capacity)
        slots.initialize(repeating: Command(), count: capacity)
    }

    deinit {
        slots.deinitialize(count: capacity)
        slots.deallocate()
    }

    func enqueue(_ cmd: Command) -> Bool {
        let index = head.load(ordering: .relaxed)
        let next = (index + 1) % capacity
        guard next != tail.load(ordering: .acquiring) else { return false }
        slots[index] = cmd
        head.store(next, ordering: .releasing)
        return true
    }

    func requestRelease() {
        releasing.store(true, ordering: .releasing)
    }

    /// Called only by the control queue. A lost route may never call render again.
    func finishPlayback() {
        requestRelease()
        let deadline = ContinuousClock.now + .milliseconds(30)
        while !released.load(ordering: .acquiring), ContinuousClock.now < deadline {
            Thread.sleep(forTimeInterval: 0.001)
        }
    }

    func render(hostTime: UInt64, samples: UnsafeMutableBufferPointer<Float>) {
        if releasing.load(ordering: .acquiring) {
            let fading = min(samples.count, releaseRemaining)
            for i in 0..<fading {
                samples[i] = synth.nextSample() * Float(releaseRemaining) / Float(releaseSamples)
                releaseRemaining -= 1
            }
            for i in fading..<samples.count { samples[i] = 0 }
            if fading > 0 && releaseRemaining == 0 { released.store(true, ordering: .releasing) }
            return
        }
        var index = tail.load(ordering: .relaxed)
        let end = head.load(ordering: .acquiring)
        var cursor = 0
        while index != end {
            let command = slots[index]
            let ticks = command.hostTime > hostTime ? command.hostTime - hostTime : 0
            let offset = Int(min(Double(samples.count), (Double(ticks) * samplesPerHostTick).rounded()))
            guard offset < samples.count else { break }
            while cursor < offset {
                samples[cursor] = synth.nextSample()
                cursor += 1
            }
            if let hiss = command.hiss { synth.setHiss(level: hiss, pitchHz: command.pitchHz) }
            synth.triggerRattle(intensity: command.collision)
            index = (index + 1) % capacity
        }
        tail.store(index, ordering: .releasing)
        while cursor < samples.count {
            samples[cursor] = synth.nextSample()
            cursor += 1
        }
    }

    func makeNode(format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { [self] _, timestamp, count, list in
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            guard let buffer = buffers.first, let data = buffer.mData,
                  buffer.mDataByteSize >= count * 4 else { return kAudio_ParamError }
            let mono = UnsafeMutableBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: Int(count))
            render(hostTime: timestamp.pointee.mHostTime, samples: mono)
            return noErr
        }
    }
}

@MainActor
final class SprayAudioEngine: CanFeedbackOutput {
    /// AVAudioSession / RemoteIO setup can block during route negotiation. All graph control
    /// (including teardown) is serialized away from both the UI and the realtime render callback.
    private let queue = DispatchQueue(label: "GraffixAR.can-audio", qos: .userInteractive)
    private let playback = Playback()
    private var lastHiss: UInt16 = 0
    private var lastPitch: UInt16 = 0
    private var enabled = false

    func start() {
        enabled = true
        #if !targetEnvironment(simulator)
        queue.async { [playback] in playback.prepare() }
        #endif
    }

    func play(_ cue: CanFeedbackFrame) {
        #if !targetEnvironment(simulator)
        guard enabled else { return }
        let audio = cue.audio
        guard lastHiss != audio.hissBps || lastPitch != audio.pitchHz || audio.rattleBps > 0 else { return }
        lastHiss = audio.hissBps
        lastPitch = audio.pitchHz
        let cmd = CanAudioSource.Command(hostTime: cue.hostTime, hiss: Float(audio.hissBps) / 10_000,
                                         pitchHz: audio.pitchHz, collision: Float(audio.rattleBps) / 10_000)
        queue.async { [playback] in playback.submit(cmd) }
        #endif
    }

    func stop() {
        guard enabled else { return }
        enabled = false
        lastHiss = 0
        lastPitch = 0
        queue.async { [playback] in playback.stop() }
    }

    isolated deinit { stop() }

    /// Accessed only on queue. Audio-less routes stay silent until the next route change.
    private final class Playback: @unchecked Sendable {
        private var engine: AVAudioEngine?
        private var source: CanAudioSource?
        private var sessionActive = false
        private var attempted = false

        func prepare() {
            guard !attempted else { return }
            attempted = true
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.ambient, mode: .default)
                guard !session.currentRoute.outputs.isEmpty else { return }
                try session.setActive(true)
                sessionActive = true
                let rate = session.sampleRate
                guard rate.isFinite, rate > 0, session.outputNumberOfChannels > 0,
                      let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)
                else { shutdown(); return }
                let graph = AVAudioEngine()
                let source = CanAudioSource(sampleRate: rate)
                let node = source.makeNode(format: format)
                graph.attach(node)
                try graph.connectNode(node, to: graph.mainMixerNode, format: format)
                try graph.start()
                self.source = source
                engine = graph
            } catch { shutdown() }
        }

        func submit(_ cmd: CanAudioSource.Command) {
            prepare()
            guard let source, !source.enqueue(cmd) else { return }
            // An output which stalled for an entire queue must not replay old impulses or miss release.
            stop()
            prepare()
            _ = self.source?.enqueue(cmd)
        }

        func stop() {
            shutdown()
            attempted = false
        }

        private func shutdown() {
            if engine?.isRunning == true { source?.finishPlayback() }
            engine?.stop()
            engine = nil
            source = nil
            if sessionActive {
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                sessionActive = false
            }
        }
    }
}
