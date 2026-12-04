import CoreLocation
import SwiftUI

extension ClaimDecisionF {
    var liveWindow: Bool { self == .eligible || self == .tooFar }

    var catalogLabel: String {
        switch self {
        case .eligible: "現地で獲得可能"
        case .tooFar: "開催中"
        case .upcoming: "開催予定"
        case .ended: "開催終了"
        case .alreadyClaimed: "獲得済み"
        case .invalidDrop: "利用できません"
        }
    }
}

extension SpotF {
    var radarCoordinate: CLLocationCoordinate2D { .init(latitude: position.lat, longitude: position.lon) }

    func radarAppearance(window: ClaimDecisionF?) -> (label: String, symbol: String, tint: Color) {
        switch kind {
        case .liveDrop:
            if window?.liveWindow == true { return ("LIVE DROP", "bolt.fill", .catalogMagenta) }
            return (window?.catalogLabel ?? "WALL DROP", "calendar", .catalogSilver)
        case .nightNeon:
            return (window?.liveWindow == true ? "Night Neon・LIVE DROP" : "Night Neon", "moon.stars.fill", .catalogViolet)
        case .legalWall:
            return practiceOnly ? ("練習用の壁", "square.grid.3x3", .catalogSilver)
                                : ("許諾確認済みの壁", "checkmark.shield.fill", .catalogEmerald)
        case .myPieces: return ("自分の作品", "paintbrush.pointed.fill", .catalogAmber)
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
            if window?.liveWindow == true {
                let ring = Circle().strokeBorder(.linearGradient(colors: [.catalogMagenta, .catalogCyan],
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
            Circle().fill(Color.catalogAsphalt).frame(width: 36, height: 36)
                .overlay { Circle().strokeBorder(appearance.tint, lineWidth: 2) }
                .shadow(color: appearance.tint.opacity(0.55), radius: 4)
            Image(systemName: appearance.symbol).font(.headline).foregroundStyle(appearance.tint)
        }
        .frame(width: 50, height: 50)
        .contentShape(.rect)
        .accessibilityHidden(true)
    }
}
