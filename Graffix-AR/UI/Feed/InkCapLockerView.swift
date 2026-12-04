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

    @MainActor func equip(in store: StreetAppStore, onEquipAndSpray: (RewardF) -> Void) async throws {
        let equipped = try await store.equip(id)
        try Task.checkCancellation()
        onEquipAndSpray(equipped)
    }
}

struct InkCapLockerView: View {
    let store: StreetAppStore
    let editions: [ShowcaseEdition]
    let onOpenWorkInStreet: (FeedItemF) -> Void
    let onEquipAndSpray: (RewardF) -> Void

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
                        CatalogAction { try await row.equip(in: store, onEquipAndSpray: onEquipAndSpray) } label: {
                            Label("装備して Spray", systemImage: "paintbrush.pointed.fill").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(CatalogButtonStyle(filled: true))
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
