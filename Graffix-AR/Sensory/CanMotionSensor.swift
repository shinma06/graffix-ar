import CoreMotion

@MainActor
final class CanMotionSensor {
    private let motion = CMMotionManager()
    private var generation: UInt64 = 0
    private var lastImpact = -Double.infinity
    var onImpulse: ((UInt16) -> Void)?

    // Accelerometer calibration in g. Gravity and ordinary hand movement fall below the gate.
    static func impulse(for a: CMAcceleration) -> UInt16 {
        let g = hypot(hypot(a.x, a.y), a.z)
        guard g.isFinite, g > 1.9 else { return 0 }
        return UInt16((min(1, (g - 1.9) / 2.1) * 10_000).rounded())
    }

    func start() {
        guard motion.isAccelerometerAvailable, !motion.isAccelerometerActive else { return }
        let token = generation
        motion.accelerometerUpdateInterval = 1 / 120
        motion.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
            guard let data else { return }
            let a = data.acceleration, time = data.timestamp
            MainActor.assumeIsolated {
                guard let self, self.generation == token, time - self.lastImpact >= 0.12 else { return }
                let impulse = Self.impulse(for: a)
                if impulse > 0 {
                    self.lastImpact = time
                    self.onImpulse?(impulse)
                }
            }
        }
    }

    func stop() {
        generation &+= 1
        motion.stopAccelerometerUpdates()
        lastImpact = -.infinity
    }

    isolated deinit { motion.stopAccelerometerUpdates() }
}
