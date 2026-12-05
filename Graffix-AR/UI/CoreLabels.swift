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
struct CatalogWall {
    let city: String
    let material: WallMaterialF

    static let featuredWork: WorkId = "tokyo-piece"
    private static let showcase: [(WorkId, SpotId, CatalogWall)] = [
        (featuredWork, "tokyo-wall", Self(city: "TOKYO", material: .metalShutter)),
        ("london-piece", "london-wall", Self(city: "LONDON", material: .brick)),
        ("nyc-piece", "nyc-wall", Self(city: "NYC", material: .concrete)),
        ("berlin-piece", "berlin-wall", Self(city: "BERLIN", material: .concrete))
    ]

    static func resolve(_ work: WorkId, spot: SpotF? = nil) -> Self {
        showcase.first { $0.0 == work || $0.1 == spot?.id }?.2
            ?? Self(city: spot?.title ?? "作品", material: .concrete)
    }
}
