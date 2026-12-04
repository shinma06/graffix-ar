import Foundation

/// 仮想センサーから渡す値。光の混合係数は Graffix Core が決める。
struct StreetLightingPreset: Equatable, Sendable {
    static let day = Self(ambientLux: 1000, sunElevationMdeg: 6000)
    static let dusk = Self(ambientLux: 500, sunElevationMdeg: 0)
    static let night = Self(ambientLux: 0, sunElevationMdeg: -6000)

    let ambientLux: UInt32
    let sunElevationMdeg: Int32

    init(ambientLux: UInt32, sunElevationMdeg: Int32) {
        self.ambientLux = min(ambientLux, 2000)
        self.sunElevationMdeg = sunElevationMdeg
    }

    func withAmbientLux(_ lux: UInt32) -> Self {
        Self(ambientLux: lux, sunElevationMdeg: sunElevationMdeg)
    }

    var mix: LightingMixF {
        computeLightingState(ambientLux: ambientLux, sunElevationMdeg: sunElevationMdeg)
    }
}
