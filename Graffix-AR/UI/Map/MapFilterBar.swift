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
        case .mine: "Mine"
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

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label("Street Radar", systemImage: "scope")
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: locate) {
                    Image(systemName: "location").frame(width: 44, height: 44)
                }
                .foregroundStyle(Color.catalogCyan)
                .accessibilityLabel("現在地の近くを表示")
                .accessibilityIdentifier("map.locate")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(StreetMapFilter.allCases, id: \.self) { option in
                        Button(option.radarLabel) { filter = option }
                            .buttonStyle(CatalogButtonStyle(filled: filter == option))
                            .accessibilityLabel(option.spokenLabel)
                            .accessibilityAddTraits(filter == option ? .isSelected : [])
                            .accessibilityIdentifier("map.filter.\(option.radarKey)")
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("map.filters")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Image(systemName: "globe").foregroundStyle(Color.catalogSilver).accessibilityHidden(true)
                    ForEach(RadarCity.allCases, id: \.self) { city in
                        if let spot = city.spot(in: spots) {
                            Button { jump(spot) } label: {
                                Text(city.label)
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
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
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .background(Color.catalogAsphalt, in: .rect(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.catalogSilver) }
    }
}
