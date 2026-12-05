import SwiftUI

enum StreetTheme {
    static let background = Color(rgb: 0x0A0B0E)
    static let inset = Color(rgb: 0x14171D)
    static let elevated = Color(rgb: 0x1C2029)
    static let asphalt = Color(rgb: 0x101319)
    static let slate = Color(rgb: 0x242A34)
    static let steel = Color(rgb: 0x8E8E93)
    static let chrome = Color(rgb: 0xE1E6EC)
    static let chalk = Color(rgb: 0xFFFFFF)
    static let shadow = Color(rgb: 0x000000)
    static let wallMaterialTint = UIColor(chalk)
    static let cyan = Color(rgb: 0x51EEFC)
    static let violet = Color(rgb: 0xBE9CFF)
    static let amber = Color(rgb: 0xFFCB65)
    static let magenta = Color(rgb: 0xFF82C2)
    static let emerald = Color(rgb: 0x63EAAF)
    static let creditBrand = cyan.resolve(in: .init()).cgColor
    static let creditBackground = asphalt.opacity(0.94).resolve(in: .init()).cgColor
    static let creditText = CGColor(gray: 0.96, alpha: 1)
    static let reelMatte = CGColor(gray: 0, alpha: 1)
    static let hairline = chrome.opacity(0.44)
    static let display = Font.system(.largeTitle, design: .default, weight: .black).width(.condensed).italic()
    static let telemetry = Font.system(.caption, design: .monospaced, weight: .semibold)
}

extension Color {
    fileprivate init(rgb: UInt32) {
        self.init(.sRGB, red: Double((rgb >> 16) & 255) / 255,
                  green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255, opacity: 1)
    }

    init(ink: ColorF) {
        self.init(.sRGB, red: Double(ink.r) / 255, green: Double(ink.g) / 255,
                  blue: Double(ink.b) / 255, opacity: Double(ink.a) / 255)
    }
}

struct StreetControlStyle: ButtonStyle {
    var tint = StreetTheme.chrome
    var filled = false
    @Environment(\.isEnabled) private var enabled

    init(tint: Color = StreetTheme.chrome, filled: Bool = false) {
        self.tint = tint
        self.filled = filled
    }
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 12)
            .frame(minWidth: 44, minHeight: 44)
            .foregroundStyle(filled ? StreetTheme.asphalt : tint)
            .background(filled ? tint : StreetTheme.asphalt, in: Capsule())
            .overlay { Capsule().strokeBorder(filled ? tint : StreetTheme.hairline, lineWidth: 1) }
            .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.55)
            .contentShape(Capsule())
    }
}

struct StreetIcon: View {
    let title: String
    let symbol: String
    let id: String
    var tint = StreetTheme.chrome
    var filled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(StreetControlStyle(tint: tint, filled: filled))
            .accessibilityLabel(title)
            .accessibilityIdentifier(id)
    }
}

/// 各目盛を独立した44 ptの選択操作として公開する。
struct StreetLightBar: View {
    @Binding var selection: SceneLightingF
    var showsPreset = true

    var body: some View {
        HStack(spacing: 2) {
            ForEach([SceneLightingF.day, .dusk, .night], id: \.self) { light in
                let chosen = showsPreset && selection == light
                Button { selection = light } label: {
                    Image(systemName: light.symbol)
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        .foregroundStyle(chosen ? StreetTheme.asphalt : StreetTheme.chrome)
                        .background(chosen ? light.tint : .clear, in: Capsule())
                }
                .accessibilityLabel(light.label)
                .accessibilityAddTraits(chosen ? .isSelected : [])
                .accessibilityIdentifier("virtual.light." + light.key)
            }
        }
        .buttonStyle(.plain)
        .padding(2)
        .background(StreetTheme.asphalt, in: Capsule())
        .overlay { Capsule().strokeBorder(StreetTheme.hairline) }
        .fixedSize()
    }
}

extension SceneLightingF {
    var key: String { String(describing: self).lowercased() }
    var preset: StreetLightingPreset {
        switch self { case .day: .day; case .dusk: .dusk; case .night: .night }
    }
    var symbol: String {
        switch self { case .day: "sun.max.fill"; case .dusk: "sun.horizon.fill"; case .night: "moon.stars.fill" }
    }
    var tint: Color {
        switch self { case .day: StreetTheme.chrome; case .dusk: StreetTheme.amber; case .night: StreetTheme.violet }
    }
}

extension WallMaterialF {
    var key: String { String(describing: self).lowercased() }
}

struct StreetWallStyle: Equatable {
    var material: WallMaterialF = .concrete
    var light: SceneLightingF = .day
}

struct StreetSectionHeader<Trailing: View>: View {
    let title: String
    let caption: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack { heading; Spacer(); trailing }
            VStack(alignment: .leading, spacing: 8) { heading; trailing }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(caption).font(StreetTheme.telemetry).foregroundStyle(StreetTheme.cyan)
            Text(title).font(StreetTheme.display).accessibilityAddTraits(.isHeader)
        }
    }
}

struct ViewfinderCorners: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for (x, dx) in [(rect.minX, 1.0), (rect.maxX, -1.0)] {
            for (y, dy) in [(rect.minY, 1.0), (rect.maxY, -1.0)] {
                path.move(to: CGPoint(x: x + dx * 15, y: y))
                path.addLine(to: CGPoint(x: x, y: y))
                path.addLine(to: CGPoint(x: x, y: y + dy * 15))
            }
        }
        return path
    }
}

extension View {
    func streetError(_ message: Binding<String?>) -> some View {
        alert("操作を完了できませんでした", isPresented: Binding(
            get: { message.wrappedValue != nil },
            set: { if !$0 { message.wrappedValue = nil } }
        )) { Button("閉じる") { message.wrappedValue = nil } } message: {
            Text(message.wrappedValue ?? "")
        }
    }
}

extension Error {
    var streetMessage: String {
        guard let failure = self as? CoreError else {
            if self is WallRenderError { return "壁面を描画できませんでした。画面を開き直してください。" }
            return localizedDescription
        }
        switch failure {
        case .NoWallLocked: return "壁を選んで固定するか、仮想壁に切り替えてください。"
        case .UnsupportedSchema, .CorruptData: return "作品を読み込めません。保存済みの原稿を確認してください。"
        case .InvalidInput: return "この操作を適用できません。層と道具の選択を確認してください。"
        case .InvalidCoordinate: return "位置を確認できませんでした。"
        case .CapacityReached: return "描画の上限に達しました。層を整理するか、一筆取り消してください。"
        case .Conflict: return "作品の状態が変わりました。もう一度操作してください。"
        case .NotEntitled: return "この道具は未獲得です。WALL DROP の開催情報を確認してください。"
        }
    }
}

struct DropCountdown: View {
    let store: StreetAppStore
    let drop: WallDropF
    let decision: ClaimDecisionF?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { _ in
            let end = Date(timeIntervalSince1970: Double(drop.endMs) / 1000)
            let start = Date(timeIntervalSince1970: Double(drop.startMs) / 1000)
            let now = Date(timeIntervalSince1970: Double(store.nowMs()) / 1000)
            VStack(alignment: .leading, spacing: 3) {
                Label(decision?.live == true ? "LIVE DROP" : decision?.label ?? "開催状況を確認中",
                      systemImage: decision?.live == true ? "bolt.fill" : "calendar")
                    .font(.subheadline.bold()).foregroundStyle(StreetTheme.magenta)
                Text(start.formatted(date: .abbreviated, time: .shortened) + " – " + end.formatted(date: .abbreviated, time: .shortened))
                if decision?.live == true && now < end {
                    Text("残り " + Duration.seconds(end.timeIntervalSince(now)).formatted(.units(
                        allowed: [.days, .hours, .minutes], width: .abbreviated, maximumUnitCount: 2)))
                }
            }
            .font(StreetTheme.telemetry)
            .accessibilityElement(children: .combine)
        }
    }
}
