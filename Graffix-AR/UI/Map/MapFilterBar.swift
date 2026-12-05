import SwiftUI

enum RadarCity: String, CaseIterable {
    case tokyo, london, nyc, berlin

    var label: String {
        switch self {
        case .tokyo: "Tokyo"
        case .london: "London"
        case .nyc: "NYC"
        case .berlin: "Berlin"
        }
    }

    func spot(in spots: [SpotF]) -> SpotF? { spots.first { $0.id == "\(rawValue)-wall" } }
    static func city(for spot: SpotF) -> Self? { allCases.first { spot.id == "\($0.rawValue)-wall" } }
}

extension StreetMapFilter {
    var radarLabel: String {
        switch self {
        case .all: "All"
        case .liveDrops: "LIVE DROP"
        case .nightNeon: "Night Neon"
        case .openWalls: "Legal Walls"
        case .mine: "My Pieces"
        }
    }

    var radarKey: String {
        switch self {
        case .all: "all"
        case .liveDrops: "livedrops"
        case .nightNeon: "nightneon"
        case .openWalls: "openwalls"
        case .mine: "mine"
        }
    }

    var spokenLabel: String {
        switch self {
        case .all: "すべての地点"
        case .liveDrops: "開催中のドロップ"
        case .nightNeon: "夜光作品"
        case .openWalls: "許諾確認済みの壁"
        case .mine: "自分の作品"
        }
    }
}

struct MapFilterBar: View {
    @Binding var filter: StreetMapFilter
    let spots: [SpotF]
    let jump: (SpotF) -> Void
    let locate: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                if typeSize.isAccessibilitySize {
                    Button { expanded.toggle() } label: {
                        HStack(spacing: 6) {
                            Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.system(size: 18, weight: .bold))
                            Text("絞り込み").font(.headline)
                        }
                        .frame(minHeight: 44)
                    }
                    .accessibilityLabel("Street Radar の絞り込み・都市")
                    .accessibilityValue(expanded ? "展開中" : filter.spokenLabel)
                    .accessibilityIdentifier("map.filters.expand")
                } else {
                    Label("Street Radar", systemImage: "scope").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                }
                Spacer()
                Button(action: locate) {
                    Image(systemName: "location").font(.system(size: 22)).frame(width: 44, height: 44)
                }
                .foregroundStyle(Color.catalogCyan)
                .accessibilityLabel("現在地の近くを表示")
                .accessibilityIdentifier("map.locate")
            }
            if typeSize.isAccessibilitySize {
                if expanded {
                    ScrollView { controls }
                        .frame(maxHeight: 220)
                }
            } else { controls }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .background(Color.catalogAsphalt, in: .rect(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.catalogSilver) }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 2) {
            MapChipRows {
                ForEach(StreetMapFilter.allCases, id: \.self) { option in
                    Button { filter = option; expanded = false } label: {
                        Text(option.radarLabel).font(.caption.bold()).padding(.horizontal, typeSize.isAccessibilitySize ? 6 : 3)
                            .frame(minWidth: 44, minHeight: 44)
                            .foregroundStyle(filter == option ? Color.catalogAsphalt : .catalogCyan)
                            .background(filter == option ? Color.catalogCyan : .catalogSlate, in: .rect(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(option.spokenLabel)
                    .accessibilityAddTraits(filter == option ? .isSelected : [])
                    .accessibilityIdentifier("map.filter.\(option.radarKey)")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("map.filters")
            MapChipRows {
                ForEach(RadarCity.allCases, id: \.self) { city in
                    if let spot = city.spot(in: spots) {
                        Button { jump(spot); expanded = false } label: {
                            Text(city.label).font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 10).padding(.vertical, 4)
                                .background(Color.catalogSlate, in: .capsule)
                                .foregroundStyle(Color.catalogCyan)
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .accessibilityLabel("\(city.label) の壁へ移動")
                        .accessibilityIdentifier("map.city.\(city.rawValue)")
                    }
                }
            }
        }
    }
}

/// 実際のラベル幅で折り返し、表示倍率が変わっても全項目を同じ順に読めるようにする。
private struct MapChipRows: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? subviews.reduce(0) { $0 + $1.sizeThatFits(.unspecified).width + 4 }
        return CGSize(width: width, height: frames(width: width, subviews: subviews).map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(width: bounds.width, subviews: subviews)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(width: CGFloat, subviews: Subviews) -> [CGRect] {
        var x: CGFloat = 0, y: CGFloat = 0, bottom: CGFloat = 0
        return subviews.map { view in
            let size = view.sizeThatFits(ProposedViewSize(width: min(width, view.sizeThatFits(.unspecified).width), height: nil))
            if x > 0 && x + size.width > width { x = 0; y = bottom + 4 }
            let frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
            x = frame.maxX + 4
            bottom = max(bottom, frame.maxY)
            return frame
        }
    }
}
