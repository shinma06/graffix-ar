import SwiftUI

public struct FeedProfileScreen: View {
    let store: StreetAppStore
    let onOpenWorkInStreet: (FeedItemF) -> Void
    let onEquipAndSpray: (RewardF) async throws -> Void

    private enum Section: String, CaseIterable { case feed = "Feed", profile = "Profile", locker = "Locker" }
    @State private var section = Section.feed
    @State private var catalog = FeedCatalog()

    public init(store: StreetAppStore, onOpenWorkInStreet: @escaping (FeedItemF) -> Void,
                onEquipAndSpray: @escaping (RewardF) async throws -> Void) {
        self.store = store
        self.onOpenWorkInStreet = onOpenWorkInStreet
        self.onEquipAndSpray = onEquipAndSpray
    }

    public var body: some View {
        let editions = catalog.editions
        NavigationStack {
            VStack(spacing: 0) {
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
                                                refresh: refresh)
                            } else if catalog.error == nil { ProgressView("フィードを読み込み中") }
                        case .profile:
                            CreatorProfileView(store: store, creatorID: StreetAppStore.localCreatorID,
                                               editions: editions, onLocker: { section = .locker })
                        case .locker:
                            InkCapLockerView(store: store, editions: editions, onOpenWorkInStreet: onOpenWorkInStreet,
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
            .background(Color.catalogAsphalt)
            .navigationTitle("Feed & Profile")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: ArtistPage.self) { artist in
                ScrollView {
                    CreatorProfileView(store: store, creatorID: artist.id, editions: editions)
                        .padding(16)
                }
                .background(Color.catalogAsphalt)
                .navigationTitle("作者プロフィール")
                .navigationBarTitleDisplayMode(.inline)
            }
            .navigationDestination(for: StudioPiece.self) { piece in
                PieceDetailStudioView(store: store, piece: piece)
            }
            .task { if !catalog.isReady { await refresh() } }
        }
        .foregroundStyle(Color.catalogSilver)
        .tint(Color.catalogCyan)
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
    var city: String { RadarCity.city(for: spot)?.label ?? spot.title }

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

private enum StreetPalette: UInt32 {
    case asphalt = 0x101319, slate = 0x242A34, silver = 0xE1E6EC, cyan = 0x51EEFC
    case violet = 0xBE9CFF, amber = 0xFFCB65, magenta = 0xFF82C2, emerald = 0x63EAAF

    var color: Color {
        Color(.sRGB, red: Double(rawValue >> 16) / 255, green: Double((rawValue >> 8) & 255) / 255,
              blue: Double(rawValue & 255) / 255, opacity: 1)
    }
}

extension Color {
    static let catalogAsphalt = StreetPalette.asphalt.color
    static let catalogSlate = StreetPalette.slate.color
    static let catalogSilver = StreetPalette.silver.color
    static let catalogCyan = StreetPalette.cyan.color
    static let catalogViolet = StreetPalette.violet.color
    static let catalogAmber = StreetPalette.amber.color
    static let catalogMagenta = StreetPalette.magenta.color
    static let catalogEmerald = StreetPalette.emerald.color

    init(ink: ColorF) {
        self.init(.sRGB, red: Double(ink.r) / 255, green: Double(ink.g) / 255,
                  blue: Double(ink.b) / 255, opacity: Double(ink.a) / 255)
    }
}

extension View {
    func catalogPanel() -> some View {
        padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.catalogSlate, in: .rect(cornerRadius: 16))
    }
}

struct CatalogButtonStyle: ButtonStyle {
    var accent: Color = .catalogCyan
    var filled = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.bold())
            .padding(.horizontal, 12)
            .frame(minWidth: 44, minHeight: 44)
            .foregroundStyle(filled ? Color.catalogAsphalt : accent)
            .background(filled ? accent : Color.catalogAsphalt, in: .rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(filled ? accent : .catalogSilver) }
            .opacity(enabled ? (configuration.isPressed ? 0.78 : 1) : 0.55)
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
            failure = (error as? CoreError) == .CapacityReached ? "容量の上限に達しました。" : error.localizedDescription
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
        .alert("操作を完了できませんでした", isPresented: Binding(
            get: { feedback.failure != nil }, set: { if !$0 { feedback.failure = nil } }
        )) { Button("閉じる", role: .cancel) {} } message: { Text(feedback.failure ?? "") }
    }
}

struct RewardSwatch: View {
    let reward: RewardF
    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 9)
                .fill(Color(ink: reward.color))
                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Color.catalogSilver) }
                .frame(width: 42, height: 46)
                .shadow(color: Color(ink: reward.color).opacity(0.45), radius: 4)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(reward.title).font(.headline)
                Text("\(reward.finish.catalogName)  ·  \(reward.cap.label)").font(.subheadline)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private extension FinishF {
    var catalogName: String {
        switch self {
        case .matte: "Matte"
        case .chrome: "Chrome"
        case .gloss: "Gloss"
        case .neonLuminous: "Neon"
        case .uvNight: "UV"
        case .plasma: "Plasma"
        }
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
