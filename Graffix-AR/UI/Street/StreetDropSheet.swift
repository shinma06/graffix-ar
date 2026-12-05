import SwiftUI

struct StreetDropSheet: View {
    let store: StreetAppStore
    let exhibit: StreetExhibit
    let drop: WallDropF
    let gallery: StreetGallery
    let onEquip: (RewardF) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var receipt: ClaimReceiptF?
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                StreetSectionHeader(title: "WALL DROP", caption: exhibit.profile.name) {
                    StreetIcon(title: "閉じる", symbol: "xmark", id: "street.drop.close") { dismiss() }
                }
                Label(exhibit.item.title, systemImage: "mappin.and.ellipse").font(.headline)
                if let spot = gallery.piece?.spot {
                    Text(spot.title + (spot.practiceOnly ? "  ·  練習用" : "")).font(.subheadline)
                }
                DropCountdown(store: store, drop: drop, decision: gallery.piece?.windowStatus)
                HStack(spacing: 14) {
                    Image(systemName: drop.reward.kind == .ink ? "drop.fill" : "paintbrush.pointed.fill")
                        .font(.title).foregroundStyle(Color(ink: drop.reward.color))
                        .frame(width: 60, height: 60).background(StreetTheme.asphalt, in: Circle())
                    VStack(alignment: .leading) {
                        Text(drop.reward.title).font(.title2.bold())
                        Text(drop.reward.finish.label + "  ·  " + drop.reward.cap.label).font(StreetTheme.telemetry)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding().background(StreetTheme.slate, in: RoundedRectangle(cornerRadius: 16))
                if receipt?.unlocked == true {
                    Label("「" + drop.reward.title + "」を Locker に追加しました", systemImage: "sparkles")
                        .font(.headline).foregroundStyle(StreetTheme.magenta)
                        .padding().background(StreetTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
                        .accessibilityIdentifier("street.claimStatus")
                } else {
                    Text((receipt?.decision ?? gallery.piece?.dropStatus)?.label ?? "開催状況を確認中")
                        .font(.headline).accessibilityIdentifier("street.claimStatus")
                }
                if receipt?.rewardId != nil || gallery.piece?.dropStatus == .alreadyClaimed {
                    Button { run {
                        try await store.equip(drop.reward.id, loading: onEquip)
                        dismiss()
                    } } label: { Label("装備して Spray", systemImage: "paintbrush.pointed.fill") }
                        .buttonStyle(StreetControlStyle(tint: StreetTheme.cyan, filled: true))
                        .accessibilityIdentifier("locker.equip")
                } else {
                    #if DEBUG && targetEnvironment(simulator)
                    Button { run {
                        try await store.teleport(to: drop.spotId)
                        receipt = nil
                        try await gallery.refresh(store: store)
                    } } label: { Label("現地へ移動（Simulator）", systemImage: "location.fill") }
                        .buttonStyle(StreetControlStyle(tint: StreetTheme.amber))
                        .accessibilityIdentifier("street.drop.teleport")
                    #else
                    Button("現在地を取得") { store.location.requestLocation() }
                        .buttonStyle(StreetControlStyle()).accessibilityIdentifier("street.drop.location")
                    #endif
                    Button { run {
                        let result = try await store.claimDrop(dropId: drop.id)
                        receipt = result
                        try await gallery.refresh(store: store)
                    } } label: { Label("DROP を獲得", systemImage: "shippingbox.fill") }
                        .buttonStyle(StreetControlStyle(tint: StreetTheme.magenta, filled: true))
                        .accessibilityIdentifier("street.drop.claim")
                }
            }.padding(22).disabled(busy)
        }
        .presentationDragIndicator(.visible)
        .presentationBackground(StreetTheme.inset)
        .sensoryFeedback(.success, trigger: receipt?.unlocked == true)
        .streetError($message)
    }

    private func run(_ action: @escaping () async throws -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await action() } catch { message = error.streetMessage }
        }
    }
}
