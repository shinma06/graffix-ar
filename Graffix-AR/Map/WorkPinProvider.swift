import Foundation

/// 他人の作品ピンの供給元。
/// マップはこのプロトコルを通じて作品インデックスを読む。
protocol WorkPinProvider: Sendable {
    /// `center` 周辺の他人の作品ピン。`center == nil` は位置未取得を意味し、
    /// その場合の挙動（全件・空等）は実装側の自由。
    func workPins(near center: GeoPointF?) async -> [MapSpotF]
}

/// Street と同じローカルカタログを既存の地図へ渡す。
struct CatalogWorkPinProvider: WorkPinProvider {
    private let repository = StreetRepository(store: LocalStreetStore())

    func workPins(near center: GeoPointF?) async -> [MapSpotF] {
        let spots = (try? repository.spots(filter: [.liveDrop, .nightNeon], center: center)) ?? []
        return spots.map { spot in
            let profile = try? repository.profile(id: spot.creatorId)
            return MapSpotF(
                id: spot.id, kind: .workOther, position: spot.position, title: spot.title,
                subtitle: spot.practiceOnly ? "ショーケース・練習用の壁" : nil,
                authorLink: profile?.verifiedLinks.first
            )
        }
    }
}
