import SwiftUI

struct LockerReward: Identifiable {
    let reward: RewardF
    let source: DropId
    let edition: ShowcaseEdition?
    let owned: LockerItemF?

    var id: RewardId { reward.id }

    static func rows(editions: [ShowcaseEdition], locker: LockerF) -> [Self] {
        var rows = locker.items.map { item in
            Self(reward: item.reward, source: item.source, edition: editions.first { $0.id == item.source }, owned: item)
        }
        for edition in editions where !rows.contains(where: { $0.id == edition.drop.reward.id }) {
            rows.append(Self(reward: edition.drop.reward, source: edition.id, edition: edition, owned: nil))
        }
        return rows
    }

    @MainActor func equip(in store: StreetAppStore, onEquipAndSpray: (RewardF) async throws -> Void) async throws {
        guard let unlocked = store.locker.items.first(where: { $0.reward.id == id }) else { throw CoreError.NotEntitled }
        try Task.checkCancellation()
        try await onEquipAndSpray(unlocked.reward)
        // Spray が装填して画面を切り替えた後でも、成功した装備を記録する。
        _ = try await store.equip(id)
    }

    var usage: String {
        if reward.kind == .cap {
            switch reward.cap {
            case .skinny, .needle: return "細い線で輪郭や文字の仕上げに。"
            case .calligraphy: return "向きを変えながら、太さの違う文字線に。"
            case .nyFat, .astroFat: return "広い面の塗りや、太い文字線に。"
            }
        }
        switch reward.finish {
        case .neonLuminous, .uvNight: return "夜の壁で文字の輪郭や光るアクセントに。"
        case .chrome, .gloss: return "光を拾うハイライトや文字の縁に。"
        case .plasma: return "鮮やかな差し色で文字やモチーフを強調。"
        case .matte: return "落ち着いた色面や背景の塗りに。"
        }
    }
}

struct InkCapLockerView: View {
    let store: StreetAppStore
    let editions: [ShowcaseEdition]
    let onOpenWorkInStreet: (FeedItemF) -> Void
    let onEquipAndSpray: (RewardF) async throws -> Void
    @State private var equipping = false

    var body: some View {
        let rewards = LockerReward.rows(editions: editions, locker: store.locker)
        LazyVStack(alignment: .leading, spacing: 14) {
            Text("Ink & Cap Locker").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text("\(store.locker.items.count) / \(rewards.count) 獲得").font(.headline.monospacedDigit())
                .foregroundStyle(Color.catalogCyan)
            ForEach(rewards) { row in
                VStack(alignment: .leading, spacing: 12) {
                    let equipped = row.owned?.equipped == true
                    let status = equipped ? "装備中" : row.owned == nil ? "未獲得" : "獲得済み"
                    let symbol = equipped ? "checkmark.circle.fill" : row.owned == nil ? "lock" : "lock.open"
                    Label("\(row.reward.kind == .ink ? "限定インク" : "シグネチャーキャップ")  ·  \(status)",
                          systemImage: symbol)
                        .font(.subheadline.bold())
                        .foregroundStyle(row.owned == nil ? Color.catalogSilver : .catalogEmerald)
                    RewardSwatch(reward: row.reward)
                    Text(row.usage).font(.subheadline)
                    if let edition = row.edition {
                        Button { onOpenWorkInStreet(edition.currentItem(in: store)) } label: {
                            Label("\(edition.city)  ·  \(edition.item.title)", systemImage: "mappin.and.ellipse")
                                .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                        }
                        .accessibilityLabel("獲得元の DROP を Street で見る、\(edition.spot.title)")
                        .accessibilityIdentifier("locker.source")
                    } else {
                        Text(row.source).accessibilityIdentifier("locker.source")
                    }
                    if row.owned != nil {
                        CatalogAction {
                            guard !equipping else { return }
                            equipping = true
                            defer { equipping = false }
                            try await row.equip(in: store, onEquipAndSpray: onEquipAndSpray)
                        } label: {
                            Label("装備して Spray", systemImage: "paintbrush.pointed.fill").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(CatalogButtonStyle(filled: true))
                        .disabled(equipping)
                        .accessibilityIdentifier("locker.equip")
                    }
                }
                .catalogPanel()
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("locker.reward.\(row.id)")
            }
        }
    }
}
