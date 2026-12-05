import Foundation

// 表示文言はシェルの責務。コアは安定 ID と値だけを返す。

extension BrushPresetF {
    /// 書き方（カジュアル）の表示名。
    var label: String {
        switch self {
        case .broad: "太ブラシ"
        case .finePen: "細ペン"
        case .marker: "マーカー"
        case .soft: "ふんわり"
        }
    }
}

extension SprayCapF {
    /// ノズル（リアル）の表示名。
    var label: String {
        switch self {
        case .nyFat: "NY Fat"
        case .astroFat: "Astro Fat"
        case .calligraphy: "カリグラフィー"
        case .skinny: "スキニー"
        case .needle: "ニードル"
        }
    }
}

extension SprayColorF {
    /// スプレー色の表示名。
    var label: String {
        switch self {
        case .white: "ホワイト"
        case .black: "ブラック"
        case .silver: "シルバー"
        case .red: "レッド"
        case .orange: "オレンジ"
        case .yellow: "イエロー"
        case .green: "グリーン"
        case .teal: "ティール"
        case .blue: "ブルー"
        case .purple: "パープル"
        case .pink: "ピンク"
        case .brown: "ブラウン"
        }
    }
}

extension SceneLightingF {
    var label: String {
        switch self {
        case .day: "昼（晴れ）"
        case .dusk: "夕方"
        case .night: "夜（街灯）"
        }
    }
}

extension WallMaterialF {
    var label: String {
        switch self {
        case .concrete: "コンクリート"
        case .metalShutter: "シャッター"
        case .brick: "レンガ"
        }
    }
}

extension WallColorF {
    var label: String {
        switch self {
        case .white: "ホワイト"
        case .gray: "グレー"
        case .black: "ブラック"
        case .beige: "ベージュ"
        case .navy: "ネイビー"
        case .mint: "ミント"
        }
    }
}

/// Street、地図、作品プレビューが共用する展示場所の表記と壁素材。
struct CatalogWall: Identifiable {
    let id: String
    let city: String
    let material: WallMaterialF

    static let tokyo = Self(id: "tokyo", city: "Tokyo", material: .metalShutter)
    static let berlin = Self(id: "berlin", city: "Berlin", material: .concrete)
    static let showcase = [tokyo, Self(id: "london", city: "London", material: .brick),
                           Self(id: "nyc", city: "NYC", material: .concrete), berlin]
    static var featuredWork: WorkId { tokyo.workID }
    private var workID: WorkId { id + "-piece" }
    private var spotID: SpotId { id + "-wall" }

    func spot(in spots: [SpotF]) -> SpotF? { spots.first { $0.id == spotID } }

    static func resolve(_ work: WorkId, spot: SpotF? = nil) -> Self {
        showcase.first { $0.workID == work || $0.spotID == spot?.id }
            ?? Self(id: work, city: spot?.title ?? "作品", material: .concrete)
    }
}

extension ClaimDecisionF {
    var label: String {
        switch self {
        case .eligible: "現地を確認しました"
        case .alreadyClaimed: "Locker に獲得済み"
        case .tooFar: "獲得には現地の位置情報が必要です"
        case .upcoming: "開催予定"
        case .ended: "開催終了"
        case .invalidDrop: "獲得情報を取得できません"
        }
    }
    var live: Bool { self == .eligible || self == .tooFar }
}

extension VerifiedLinkF {
    var service: (key: String, name: String) {
        switch kind {
        case 1: ("instagram", "Instagram")
        case 2: ("tiktok", "TikTok")
        case 3: ("x", "X")
        case 4: ("youtube", "YouTube")
        case 17: ("applemusic", "Apple Music")
        case 18: ("spotify", "Spotify")
        case 19: ("soundcloud", "SoundCloud")
        default: ("service\(kind)", "外部リンク")
        }
    }
}

extension FinishF {
    var label: String {
        switch self {
        case .matte: "マット"
        case .chrome: "クローム"
        case .gloss: "グロス"
        case .neonLuminous: "夜光ネオン"
        case .uvNight: "夜限定 UV"
        case .plasma: "プラズマ"
        }
    }
    var symbol: String {
        switch self {
        case .matte: "circle.fill"
        case .chrome: "circle.lefthalf.filled"
        case .gloss: "drop.fill"
        case .neonLuminous: "sun.max.fill"
        case .uvNight: "moon.stars.fill"
        case .plasma: "waveform"
        }
    }
}

extension RoleF {
    var label: String {
        switch self { case .base: "下地"; case .fill: "塗り"; case .outline: "輪郭"
        case .highlight: "ハイライト"; case .tag: "タグ"; case .accent: "アクセント" }
    }
}
