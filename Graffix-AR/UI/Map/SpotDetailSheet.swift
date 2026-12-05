import SwiftUI

struct SpotDetailSheet: View {
    let store: StreetAppStore
    let pin: RadarPin
    let snapshot: StreetRadarSnapshot
    let onOpenSpotInStreet: (SpotF) -> Void
    let onOpenDropInStreet: (DropF) -> Void
    @State private var notice: String?
    @State private var subscribing = false
    @State private var retry = 0
    @State private var selectedID: SpotId?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.dismiss) private var dismiss

    private var spot: SpotF { pin.members.first { $0.id == selectedID } ?? pin.spot }
    private struct Request: Equatable { let spotID: SpotId; let retry: Int }

    var body: some View {
        let detail = store.selectedSpot.flatMap { $0.spot.id == spot.id ? $0 : nil }
        let piece = snapshot.piece(at: spot)
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        if spot.practiceOnly {
                            Label("ショーケースの練習地点", systemImage: "map")
                                .font(.subheadline.bold()).foregroundStyle(Color.catalogAmber)
                        }
                        Text(spot.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    }
                    Spacer()
                    Button { dismiss() } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }
                        .accessibilityLabel("地点シートを閉じる")
                        .accessibilityIdentifier("map.spot.close")
                }
                if pin.members.count > 1 {
                    Picker("この地点の作品", selection: Binding(get: { spot.id }, set: { selectedID = $0 })) {
                        ForEach(pin.members, id: \.id) { Text($0.title).tag($0.id) }
                    }
                    .pickerStyle(.menu)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("map.spot.works")
                }
                Button { onOpenSpotInStreet(spot) } label: {
                    Label("Street で覗く", systemImage: "viewfinder").frame(maxWidth: .infinity)
                }
                .buttonStyle(CatalogButtonStyle(filled: true))
                .accessibilityIdentifier("map.spot.openStreet")
                let actions = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                                                           : AnyLayout(HStackLayout(spacing: 6))
                actions {
                    if let drop = detail?.drop {
                        Button { onOpenDropInStreet(drop) } label: {
                            Label(piece?.dropStatus == .alreadyClaimed ? "獲得済み DROP を見る" : "Street で DROP を確認",
                                  systemImage: "shippingbox")
                        }
                        .buttonStyle(CatalogButtonStyle(accent: .catalogMagenta))
                        .accessibilityIdentifier("map.spot.openDrop")
                    }
                    CatalogAction {
                        guard store.openWalkingRoute(to: spot) else { throw DiscoveryError.walkingRoute }
                    } label: { Label("徒歩案内", systemImage: "figure.walk") }
                    .buttonStyle(CatalogButtonStyle())
                    .accessibilityLabel("マップで徒歩案内")
                    .accessibilityIdentifier("map.spot.walk")
                }
                HStack {
                    Label("展示中 \(snapshot.activeCount(at: spot)) 作品", systemImage: "photo.stack")
                    if let piece { WallFreshnessBadge(freshness: piece.freshness) }
                }
                .font(.subheadline.monospacedDigit())

                if let detail {
                    Text("\(detail.creator.name)  @\(detail.creator.id)").font(.headline)
                    if let drop = detail.drop {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("\(drop.trackTitle)  /  \(drop.musicCreator)", systemImage: "record.circle")
                                .font(.headline)
                            DropWindowLabel(drop: drop, piece: piece)
                                .accessibilityIdentifier("map.spot.window")
                            Divider()
                            RewardSwatch(reward: drop.reward)
                                .accessibilityIdentifier("map.spot.reward")
                        }
                        .catalogPanel()
                    }
                } else if notice == nil {
                    ProgressView("地点を読み込み中")
                }

                Toggle(isOn: Binding(get: { store.location.subscribed }, set: setAlerts)) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("近くの DROP を通知").font(.headline)
                        Text("購読中に端末内で照合します。").font(.subheadline)
                    }
                }
                .disabled(subscribing)
                .tint(Color.catalogEmerald)
                .catalogPanel()
                .accessibilityIdentifier(store.location.subscribed ? "map.unsubscribe" : "map.subscribe")
                #if DEBUG && targetEnvironment(simulator)
                if store.isSimulation {
                    CatalogAction {
                        try await store.teleport(to: spot.id)
                        try Task.checkCancellation()
                        notice = "シミュレータの現在地をこの壁に移しました。"
                    } label: {
                        Label("ここへテレポート", systemImage: "location.viewfinder")
                    }
                    .buttonStyle(CatalogButtonStyle(accent: .catalogViolet))
                    .accessibilityIdentifier("map.spot.teleport")
                }
                #endif
                if let notice { Text(notice).font(.subheadline).foregroundStyle(Color.catalogAmber) }
                if store.selectedSpot?.spot.id != spot.id && notice != nil {
                    Button("地点を再読込") { retry += 1 }.accessibilityIdentifier("map.spot.retry")
                }
            }
            .padding(20)
        }
        .background(Color.catalogAsphalt)
        .foregroundStyle(Color.catalogSilver)
        .tint(Color.catalogCyan)
        .preferredColorScheme(.dark)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("map.spot.detail")
        .task(id: Request(spotID: spot.id, retry: retry)) {
            notice = nil
            do { try await store.selectSpot(spot.id) }
            catch where !Task.isCancelled { notice = "地点を読み込めませんでした。" }
            catch {}
        }
    }

    private func setAlerts(_ enabled: Bool) {
        guard !subscribing else { return }
        subscribing = true
        Task {
            defer { subscribing = false }
            do {
                try await store.setProximityAlerts(enabled)
                if enabled && !store.location.subscribed {
                    notice = "通知はオフです。利用するには設定で通知を許可してください。"
                } else if enabled && (store.location.authorization == .denied || store.location.authorization == .restricted) {
                    notice = "近接通知には位置情報の許可が必要です。"
                } else { notice = nil }
            } catch { notice = "通知設定を更新できませんでした。" }
        }
    }
}

struct WallFreshnessBadge: View {
    let freshness: WallFreshnessF
    var body: some View {
        Label("鮮度 \(Double(freshness.opacityBps) / 10_000, format: .percent.precision(.fractionLength(0)))",
              systemImage: "waveform.path.ecg")
            .font(.caption.bold().monospacedDigit())
            .foregroundStyle(Color.catalogCyan)
            .padding(6)
            .background(Color.catalogAsphalt, in: .capsule)
    }
}

struct DropWindowLabel: View {
    let drop: WallDropF
    let piece: StreetPiece?

    var body: some View {
        let start = Date(timeIntervalSince1970: Double(drop.startMs) / 1000)
        let end = Date(timeIntervalSince1970: Double(drop.endMs) / 1000)
        VStack(alignment: .leading, spacing: 4) {
            if let status = piece?.windowStatus {
                Label(status.liveWindow ? "LIVE DROP" : status.catalogLabel,
                      systemImage: status.liveWindow ? "bolt.fill" : "calendar")
                    .font(.subheadline.bold()).foregroundStyle(Color.catalogMagenta)
            }
            Text("\(start.formatted(date: .abbreviated, time: .shortened)) – \(end.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption.monospacedDigit())
            if let piece, piece.windowStatus?.liveWindow == true {
                let reference = Date(timeIntervalSince1970: Double(piece.observedAtMs) / 1000)
                Text("終了 \(RelativeDateTimeFormatter().localizedString(for: end, relativeTo: reference))")
                    .font(.subheadline.monospacedDigit())
            }
        }
        .accessibilityElement(children: .combine)
    }
}
