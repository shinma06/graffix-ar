import AVFAudio
import CoreHaptics

@MainActor
final class SprayHapticEngine: CanFeedbackOutput {
    private let supported: Bool
    private var engine: CHHapticEngine?
    private var buzz: CHHapticAdvancedPatternPlayer?
    private var clack: CHHapticPatternPlayer?
    private var running = false
    private var enabled = false
    private var generation: UInt64 = 0

    init(supported: Bool = CHHapticEngine.capabilitiesForHardware().supportsHaptics) {
        self.supported = supported
    }

    func start() {
        enabled = true
        guard supported, !running else { return }
        do {
            if engine == nil {
                let driver = try CHHapticEngine()
                driver.playsHapticsOnly = true
                let token = generation
                driver.stoppedHandler = { [weak self] _ in
                    Task { @MainActor in self?.lostPlayers(generation: token) }
                }
                driver.resetHandler = { [weak self] in
                    Task { @MainActor in
                        guard let self, self.generation == token, self.enabled else { return }
                        self.lostPlayers(generation: token)
                        self.start()
                    }
                }
                engine = driver
            }
            try engine?.start()
            running = true
        } catch { running = false }
    }

    private func lostPlayers(generation: UInt64) {
        guard self.generation == generation else { return }
        running = false
        buzz = nil
        clack = nil
    }

    func play(_ cue: CanFeedbackFrame) {
        guard supported, enabled else { return }
        let audio = cue.audio
        guard running || audio.hapticBps > 0 || audio.rattleBps > 0 else { return }
        if !running { start() }
        guard running, let engine else { return }
        let now = mach_absolute_time()
        let when = engine.currentTime + (cue.hostTime > now ? AVAudioTime.seconds(forHostTime: cue.hostTime - now) : 0)
        do {
            if audio.rattleBps > 0 {
                try transient(level: Float(audio.rattleBps) / 10_000, at: when, engine: engine)
            }
            if audio.hapticBps == 0 || audio.hissBps == 0 {
                try buzz?.stop(atTime: when)
                buzz = nil
                return
            }
            let parameters = Self.continuousParameters(for: cue)
            if let buzz {
                try buzz.sendParameters(parameters, atTime: when)
            } else {
                let event = CHHapticEvent(eventType: .hapticContinuous, parameters: [
                    .init(parameterID: .hapticIntensity, value: 1), .init(parameterID: .hapticSharpness, value: 0)
                ], relativeTime: 0, duration: 1)
                let pattern = try CHHapticPattern(events: [event], parameters: parameters)
                let player = try engine.makeAdvancedPlayer(with: pattern)
                player.loopEnabled = true
                try player.start(atTime: when)
                buzz = player
            }
        } catch {
            try? buzz?.stop(atTime: CHHapticTimeImmediate)
            buzz = nil
            running = false
        }
    }

    static func continuousParameters(for cue: CanFeedbackFrame) -> [CHHapticDynamicParameter] {
        [
            .init(parameterID: .hapticIntensityControl, value: Float(cue.audio.hapticBps) / 10_000, relativeTime: 0),
            .init(parameterID: .hapticSharpnessControl, value: cue.sharpness, relativeTime: 0)
        ]
    }

    func click() {
        guard enabled, supported else { return }
        if !running { start() }
        if let engine { try? transient(level: 0.8, at: CHHapticTimeImmediate, engine: engine) }
    }

    private func transient(level: Float, at time: TimeInterval, engine: CHHapticEngine) throws {
        let event = CHHapticEvent(eventType: .hapticTransient, parameters: [
            .init(parameterID: .hapticIntensity, value: level), .init(parameterID: .hapticSharpness, value: 0.94)
        ], relativeTime: 0)
        let player = try engine.makePlayer(with: CHHapticPattern(events: [event], parameters: []))
        try player.start(atTime: time)
        clack = player
    }

    func stop() {
        enabled = false
        generation &+= 1
        try? buzz?.stop(atTime: CHHapticTimeImmediate)
        try? clack?.stop(atTime: CHHapticTimeImmediate)
        buzz = nil
        clack = nil
        engine?.stop(completionHandler: nil)
        engine = nil
        running = false
    }

    isolated deinit { stop() }
}
