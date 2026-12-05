import SwiftUI

struct FeedProfileScreen: View {
    let store: StreetAppStore
    let onOpenWorkInStreet: (FeedItemF) -> Void
    let onOpenDropInStreet: (FeedItemF) -> Void
    let onEquipAndSpray: (RewardF) async throws -> Void

    private enum Section: String, CaseIterable { case feed = "Feed", profile = "Profile", locker = "Locker" }
    @State private var section = Section.feed
    @State private var catalog = FeedCatalog()

    var body: some View {
        let editions = catalog.editions
        NavigationStack {
            VStack(spacing: 0) {
                Text("Feed & Profile").font(StreetTheme.display).accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16)
                Picker("表示するコーナー", selection: $section) {
                    ForEach(Section.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .modifier(CatalogSegments())
                .padding(.horizontal, 16)
                .accessibilityIdentifier("feed.section")
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if let error = catalog.error {
                            Label(error, systemImage: "exclamationmark.triangle")
                            CatalogAction { await refresh() } label: { Text("カタログを再読込") }
                                .accessibilityIdentifier("feed.retry")
                        }
                        switch section {
                        case .feed:
                            if catalog.isReady {
                                CultureFeedView(store: store, editions: editions, onOpenWorkInStreet: onOpenWorkInStreet,
                                                onOpenDropInStreet: onOpenDropInStreet, refresh: refresh)
                            } else if catalog.error == nil { ProgressView("フィードを読み込み中") }
                        case .profile:
                            CreatorProfileView(store: store, creatorID: StreetAppStore.localCreatorID,
                                               editions: editions, onLocker: { section = .locker })
                        case .locker:
                            InkCapLockerView(store: store, editions: editions, onOpenWorkInStreet: onOpenDropInStreet,
                                             onEquipAndSpray: onEquipAndSpray)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .id(section)
                .refreshable { await refresh() }
            }
            .background(StreetTheme.asphalt)
            .toolbarVisibility(.hidden, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: ArtistPage.self) { artist in
                ScrollView {
                    CreatorProfileView(store: store, creatorID: artist.id, editions: editions)
                        .padding(16)
                }
                .background(StreetTheme.asphalt)
                .navigationTitle("作者プロフィール")
                .toolbarVisibility(.visible, for: .navigationBar)
                .navigationBarTitleDisplayMode(.inline)
            }
            .navigationDestination(for: StudioPiece.self) { piece in
                PieceDetailStudioView(store: store, piece: piece)
            }
            .task { if !catalog.isReady { await refresh() } }
        }
        .foregroundStyle(StreetTheme.chrome)
        .tint(StreetTheme.cyan)
        .preferredColorScheme(.dark)
    }

    private func refresh() async { await catalog.refresh(from: store) }
}

@MainActor @Observable
final class FeedCatalog {
    private(set) var editions: [ShowcaseEdition] = []
    private(set) var isReady = false
    private(set) var error: String?
    private var request = UUID()

    func refresh(from store: StreetAppStore) async {
        let id = UUID()
        request = id
        do {
            try await store.refresh()
            let result = try await ShowcaseEdition.load(from: store)
            try Task.checkCancellation()
            guard id == request else { return }
            editions = result
            isReady = true
            error = nil
        } catch where id == request && !Task.isCancelled { self.error = "カタログを更新できませんでした。" }
        catch {}
    }
}

struct ArtistPage: Hashable { let id: CreatorId }

struct StudioPiece: Identifiable, Hashable {
    let id: WorkId
    let title: String
    let creatorName: String
}

struct ShowcaseEdition: Identifiable {
    let spot: SpotF
    let drop: WallDropF
    let item: FeedItemF
    let artist: ProfileF

    var id: DropId { drop.id }
    var city: String { CatalogWall.resolve(item.workId, spot: spot).city }

    @MainActor func currentItem(in store: StreetAppStore) -> FeedItemF {
        store.globalFeed.first { $0.workId == item.workId } ?? store.followingFeed.first { $0.workId == item.workId } ?? item
    }

    @MainActor static func load(from store: StreetAppStore) async throws -> [Self] {
        let spots = store.spots.filter { $0.dropId != nil }
        let items = try await store.publishedItems(ids: Set(spots.compactMap(\.workId)))
        var editions: [Self] = []
        for spot in spots {
            try Task.checkCancellation()
            guard let id = spot.dropId, let item = items.first(where: { $0.workId == spot.workId }) else { continue }
            let drop = try await store.drop(id: id)
            let profile = try await store.profile(id: drop.creatorId)
            editions.append(Self(spot: spot, drop: drop, item: item, artist: profile))
        }
        return editions
    }
}

extension View {
    func catalogPanel() -> some View {
        padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(StreetTheme.slate, in: .rect(cornerRadius: 16))
    }
}

struct CatalogSegments: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        Group {
            if typeSize.isAccessibilitySize {
                content.pickerStyle(.menu)
            } else {
                content.pickerStyle(.segmented)
            }
        }
        .frame(minHeight: 44)
    }
}

@MainActor @Observable final class CatalogActionFeedback {
    var failure: String?

    func perform(_ action: @MainActor () async throws -> Void) async {
        do { try await action() }
        catch where !Task.isCancelled {
            failure = error.streetMessage
        } catch {}
    }
}

/// 一回の操作だけを受け付け、退出後の応答を次の画面に持ち越さない。
struct CatalogAction<Content: View>: View {
    let action: @MainActor () async throws -> Void
    @ViewBuilder let label: () -> Content
    @State private var task: Task<Void, Never>?
    @State private var feedback = CatalogActionFeedback()

    var body: some View {
        Button {
            guard task == nil else { return }
            task = Task {
                defer { task = nil }
                await feedback.perform(action)
            }
        } label: { label() }
        .disabled(task != nil)
        .onDisappear { task?.cancel() }
        .streetError(Bindable(feedback).failure)
    }
}

struct RewardSwatch: View {
    let reward: RewardF
    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 9)
                .fill(Color(ink: reward.color))
                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(StreetTheme.chrome) }
                .frame(width: 42, height: 46)
                .shadow(color: Color(ink: reward.color).opacity(0.45), radius: 4)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(reward.title).font(.headline)
                Text("\(reward.finish.label)  ·  \(reward.cap.label)").font(.subheadline)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

enum DiscoveryError: LocalizedError {
    case openLink, walkingRoute
    var errorDescription: String? {
        switch self {
        case .openLink: "リンクを開けませんでした。"
        case .walkingRoute: "マップで徒歩経路を開けませんでした。"
        }
    }
}
