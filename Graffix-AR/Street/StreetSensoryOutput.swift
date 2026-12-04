/// 物理センサーの振りを同じセッションへ返し、描画に使ったフレームの密度を触覚へ渡す。
@MainActor
final class StreetSensoryOutput: SensoryOutputSink {
    let feedback: SensoryCoordinator
    private let motion: CanMotionSensor

    init(feedback: SensoryCoordinator = SensoryCoordinator(), motion: CanMotionSensor = CanMotionSensor()) {
        self.feedback = feedback
        self.motion = motion
    }

    func start(onImpulse: @escaping (UInt16) -> Void, onReset: @escaping () -> Void) {
        feedback.onReset = onReset
        motion.onImpulse = { [weak feedback] impulse in
            if feedback?.isRunning == true { onImpulse(impulse) }
        }
        feedback.activate()
        motion.start()
    }

    func play(_ audio: AudioSensoryF, sharpness: Float) {
        feedback.apply(audio, sharpness: sharpness)
    }

    func stop() {
        motion.stop()
        motion.onImpulse = nil
        feedback.onReset = nil
        feedback.deactivate()
    }
}
