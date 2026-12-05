import AVFAudio
import UIKit

struct CanFeedbackFrame: Equatable {
    let audio: AudioSensoryF
    let sharpness: Float
    let hostTime: UInt64
}

@MainActor
protocol CanFeedbackOutput: AnyObject {
    func start()
    func play(_ cue: CanFeedbackFrame)
    func stop()
}

private extension CanFeedbackOutput {
    func reset() { stop(); start() }
}

/// Both adapters receive the same core frame and mach clock deadline. The lead allows
/// the audio callback to place an onset inside its buffer while Core Haptics schedules it.
@MainActor
final class SensoryCoordinator {
    private let audio, haptics: any CanFeedbackOutput
    private let deadline: () -> UInt64
    private let events: NotificationCenter
    private var observers = [NSObjectProtocol]()
    private var sessionObservers = [NotificationCenter.ObservationToken]()
    enum Source { case ar, virtual }
    private(set) var source: Source?
    private var visible = false
    private var foreground = true
    private var interrupted = false
    private var lastFrame: UInt64?
    private(set) var isRunning = false
    var audioEnabled = true { didSet { if oldValue != audioEnabled { updateOutput(audio, enabled: audioEnabled) } } }
    var hapticsEnabled = true { didSet { if oldValue != hapticsEnabled { updateOutput(haptics, enabled: hapticsEnabled) } } }
    var onReset: (() -> Void)?

    init(audio: any CanFeedbackOutput = SprayAudioEngine(), haptics: any CanFeedbackOutput = SprayHapticEngine(),
         events: NotificationCenter = .default,
         deadline: @escaping () -> UInt64 = { mach_absolute_time() + AVAudioTime.hostTime(forSeconds: 1 / 120) }) {
        self.audio = audio
        self.haptics = haptics
        self.events = events
        self.deadline = deadline
        observe(UIApplication.willResignActiveNotification) { owner, _ in
            owner.foreground = false
            owner.suspend()
        }
        observe(UIApplication.didBecomeActiveNotification) { owner, _ in
            owner.foreground = true
            owner.interrupted = false
            owner.resumeIfAvailable()
        }
        let session = AVAudioSession.sharedInstance()
        sessionObservers.append(events.addObserver(of: session, for: .didBecomeInactive) { [weak self] message in
            guard let self, case .systemInterruption = message.deactivationResult else { return }
            interruptionBegan()
        })
        sessionObservers.append(events.addObserver(of: session, for: .resumptionRecommendation) { [weak self] message in
            guard let self else { return }
            interruptionEnded(shouldResume: message.recommendation == .shouldResume)
        })
        observe(AVAudioSession.routeChangeNotification) { owner, raw in
            guard let raw,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: raw),
                  [.oldDeviceUnavailable, .newDeviceAvailable, .routeConfigurationChange, .noSuitableRouteForCategory]
                    .contains(reason) else { return }
            owner.suspend()
            owner.resumeIfAvailable()
        }
        observe(AVAudioSession.mediaServicesWereResetNotification) { owner, _ in
            owner.suspend()
            owner.resumeIfAvailable()
        }
    }

    private func observe(_ name: Notification.Name, _ action: @escaping @MainActor (SensoryCoordinator, UInt?) -> Void) {
        observers.append(events.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
            let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            MainActor.assumeIsolated { if let self { action(self, reason) } }
        })
    }

    func activate(for source: Source, onReset: @escaping () -> Void) {
        if self.source != source { deactivate() }
        self.source = source
        self.onReset = onReset
        activate()
    }

    func deactivate(for source: Source) {
        guard self.source == source else { return }
        deactivate()
        self.source = nil
        onReset = nil
    }

    func activate() {
        if !visible { lastFrame = nil }
        visible = true
        interrupted = false
        resumeIfAvailable()
    }

    func interruptionBegan() {
        interrupted = true
        suspend()
    }

    func interruptionEnded(shouldResume: Bool) {
        interrupted = false
        guard shouldResume else { return }
        if isRunning && audioEnabled { audio.reset() } else { resumeIfAvailable() }
    }

    func deactivate() {
        visible = false
        suspend()
    }

    func reset() {
        suspend()
        resumeIfAvailable()
    }

    func apply(_ audioFrame: AudioSensoryF, sharpness: Float) {
        guard isRunning, lastFrame.map({ audioFrame.frameId > $0 }) ?? true else { return }
        lastFrame = audioFrame.frameId
        let cue = CanFeedbackFrame(audio: audioFrame, sharpness: sharpness, hostTime: deadline())
        if audioEnabled { audio.play(cue) }
        if hapticsEnabled { haptics.play(cue) }
    }

    private func resumeIfAvailable() {
        guard visible, foreground, !interrupted, !isRunning else { return }
        isRunning = true
        if audioEnabled { audio.start() }
        if hapticsEnabled { haptics.start() }
    }

    private func suspend() {
        guard isRunning else { return }
        isRunning = false
        audio.stop()
        haptics.stop()
        onReset?()
    }

    private func updateOutput(_ output: any CanFeedbackOutput, enabled: Bool) {
        if isRunning && enabled { output.start() } else { output.stop() }
    }

    isolated deinit {
        for observer in observers { events.removeObserver(observer) }
        audio.stop()
        haptics.stop()
    }
}
