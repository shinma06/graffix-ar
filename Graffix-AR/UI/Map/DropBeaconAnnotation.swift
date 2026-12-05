import CoreLocation
import SwiftUI

extension SpotF {
    var radarCoordinate: CLLocationCoordinate2D { .init(latitude: position.lat, longitude: position.lon) }

    func radarAppearance(window: ClaimDecisionF?) -> (label: String, symbol: String, tint: Color) {
        switch kind {
        case .liveDrop:
            if window?.live == true { return ("LIVE DROP", "bolt.fill", StreetTheme.magenta) }
            return (window?.label ?? "WALL DROP", "calendar", StreetTheme.chrome)
        case .nightNeon:
            return (window?.live == true ? "Night Neon・LIVE DROP" : "Night Neon", "moon.stars.fill", StreetTheme.violet)
        case .legalWall:
            return practiceOnly ? ("練習用の壁", "square.grid.3x3", StreetTheme.chrome)
                                : ("許諾確認済みの壁", "checkmark.shield.fill", StreetTheme.emerald)
        case .myPieces: return ("自分の作品", "paintbrush.pointed.fill", StreetTheme.amber)
        }
    }
}

struct DropBeaconAnnotation: View {
    let spot: SpotF
    let window: ClaimDecisionF?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let appearance = spot.radarAppearance(window: window)
        ZStack {
            if window?.live == true {
                let ring = Circle().strokeBorder(.linearGradient(colors: [StreetTheme.magenta, StreetTheme.cyan],
                                                                 startPoint: .topLeading, endPoint: .bottomTrailing),
                                                 lineWidth: 2)
                if reduceMotion {
                    ring
                } else {
                    ring.phaseAnimator([false, true]) { view, expanded in
                        view.scaleEffect(expanded ? 1 : 0.80).opacity(expanded ? 0.58 : 1)
                    } animation: { _ in .easeInOut(duration: 1.5) }
                }
            }
            Circle().fill(StreetTheme.asphalt).frame(width: 36, height: 36)
                .overlay { Circle().strokeBorder(appearance.tint, lineWidth: 2) }
                .shadow(color: appearance.tint.opacity(0.55), radius: 4)
            Image(systemName: appearance.symbol).font(.headline).foregroundStyle(appearance.tint)
        }
        .frame(width: 50, height: 50)
        .contentShape(.rect)
        .accessibilityHidden(true)
    }
}
