import SwiftUI

struct CultureFeedView: View {
    let store: StreetAppStore
    let editions: [ShowcaseEdition]
    let onOpenWorkInStreet: (FeedItemF) -> Void
    let refresh: () async -> Void
    @State private var following = false
    @State private var featured: [DropId: StreetPiece] = [:]
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var phase

    private struct Request: Equatable {
        let ids: [DropId]
        let locker: LockerF
        let active: Bool
    }

    var body: some View {
        let items = following ? store.followingFeed : store.globalFeed
        LazyVStack(alignment: .leading, spacing: 16) {
            let available = editions.filter {
                let status = featured[$0.id]?.windowStatus
                return status?.liveWindow == true || status == .upcoming
            }
            if !available.isEmpty {
                Text("WALL DROP").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                if typeSize.isAccessibilitySize {
                    ForEach(available) { hero($0) }
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 10) {
                            ForEach(available) { edition in
                                hero(edition)
                                    .containerRelativeFrame(.horizontal) { width, _ in width - 26 }
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.viewAligned)
                }
            }
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("ストリートフィード").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Label("端末内のカタログ", systemImage: "internaldrive")
                        .font(.caption).accessibilityIdentifier("feed.offline")
                }
                Spacer()
                CatalogAction { await refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(CatalogButtonStyle())
                    .accessibilityLabel("フィードを更新")
                    .accessibilityIdentifier("feed.refresh")
            }
            Picker("表示する作品", selection: $following) {
                Text("グローバル").tag(false)
                Text("フォロー中").tag(true)
            }
            .modifier(CatalogSegments())
            .accessibilityIdentifier("feed.scope")
            if items.isEmpty {
                ContentUnavailableView(following ? "フォロー中の作品はありません" : "公開作品はありません",
                                       systemImage: "photo.stack",
                                       description: following ? Text("作者のプロフィールからフォローできます。") : nil)
            }
            ForEach(items, id: \.workId) { item in
                FeedWorkCard(store: store, item: item, edition: editions.first { $0.item.workId == item.workId },
                             onOpenWorkInStreet: onOpenWorkInStreet)
            }
            if store.nextPage != nil {
                CatalogAction { try await store.loadMoreFeed() } label: {
                    Label("続きを読み込む", systemImage: "chevron.down")
                }
                .buttonStyle(CatalogButtonStyle())
                .accessibilityIdentifier("feed.more")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("feed.list")
        .task(id: Request(ids: editions.map(\.id), locker: store.locker, active: phase == .active)) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                var states: [DropId: StreetPiece] = [:]
                for edition in editions {
                    guard !Task.isCancelled else { return }
                    states[edition.id] = try? await store.piece(workId: edition.item.workId)
                }
                guard !Task.isCancelled else { return }
                featured = states
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    private func hero(_ edition: ShowcaseEdition) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ArtworkThumbnail(store: store, workID: edition.item.workId)
                .overlay(alignment: .topLeading) {
                    Label(edition.city, systemImage: "mappin")
                        .font(.caption.bold())
                        .padding(8)
                        .background(Color.catalogAsphalt, in: .capsule)
                        .padding(8)
                }
            VStack(alignment: .leading, spacing: 4) {
                Text(edition.item.title).font(.title2.bold())
                Text("\(edition.artist.name) × \(edition.drop.musicCreator)").font(.headline)
                Label(edition.drop.trackTitle, systemImage: "record.circle").font(.subheadline)
            }
            DropWindowLabel(drop: edition.drop, piece: featured[edition.id])
            RewardSwatch(reward: edition.drop.reward)
            Button {
                onOpenWorkInStreet(edition.currentItem(in: store))
            } label: {
                Label("Street で DROP を見る", systemImage: "viewfinder").frame(maxWidth: .infinity)
            }
            .buttonStyle(CatalogButtonStyle(accent: .catalogMagenta, filled: true))
            .accessibilityIdentifier("feed.drop")
        }
        .catalogPanel()
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.catalogMagenta, lineWidth: 1) }
    }
}

private struct FeedWorkCard: View {
    let store: StreetAppStore
    let item: FeedItemF
    let edition: ShowcaseEdition?
    let onOpenWorkInStreet: (FeedItemF) -> Void
    @State private var wall: StreetPiece?
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize

    private var name: String {
        edition?.artist.name ?? (item.creatorId == StreetAppStore.localCreatorID ? "自分" : item.creatorId)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            NavigationLink(value: StudioPiece(id: item.workId, title: item.title, creatorName: name)) {
                VStack(alignment: .leading, spacing: 10) {
                    ArtworkThumbnail(store: store, workID: item.workId)
                        .overlay(alignment: .bottomTrailing) {
                            if let wall {
                                WallFreshnessBadge(freshness: wall.freshness).padding(6)
                            }
                        }
                    HStack {
                        Text(item.title).font(.title2.bold())
                        Spacer()
                        Image(systemName: "chevron.right")
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("feed.item.\(item.workId)")
            NavigationLink(value: ArtistPage(id: item.creatorId)) {
                Label("\(name)  @\(item.creatorId)", systemImage: "person.crop.circle")
                    .font(.headline).frame(minHeight: 44)
            }
            .accessibilityIdentifier("feed.profile")
            if let drop = edition?.drop {
                if let link = drop.musicLink {
                    CatalogAction {
                        guard try await store.openMusicLink(dropId: drop.id) else { throw DiscoveryError.openLink }
                    } label: {
                        Label("\(drop.trackTitle)  ·  \(link.service.name)", systemImage: "record.circle.fill")
                    }
                    .buttonStyle(CatalogButtonStyle(accent: .catalogViolet))
                    .accessibilityIdentifier("feed.musicLink")
                } else {
                    Label("\(drop.trackTitle)  ·  \(drop.musicCreator)", systemImage: "record.circle")
                        .font(.subheadline).foregroundStyle(Color.catalogViolet)
                }
            }
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                                      : AnyLayout(HStackLayout(spacing: 8))
            layout {
                reaction(.heart, active: item.reactedHeart, count: item.heartCount)
                reaction(.fire, active: item.reactedFire, count: item.fireCount)
                Button { onOpenWorkInStreet(item) } label: {
                    Label("壁上で再生", systemImage: "play.fill")
                }
                .buttonStyle(CatalogButtonStyle())
                .accessibilityIdentifier("feed.replay")
            }
        }
        .catalogPanel()
        .task(id: ReadRequest(item: item, active: phase == .active)) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                let value = try? await store.piece(workId: item.workId)
                guard !Task.isCancelled else { return }
                wall = value
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private struct ReadRequest: Equatable { let item: FeedItemF; let active: Bool }

    private func reaction(_ kind: ReactionKind, active: Bool, count: UInt32) -> some View {
        let heart = kind == .heart
        let icon = heart ? "heart" : "flame"
        let label = heart ? "ハート" : "炎"
        return CatalogAction {
            _ = try await store.react(workId: item.workId, kind: kind)
        } label: {
            Label(count.formatted(), systemImage: active ? "\(icon).fill" : icon).monospacedDigit()
        }
        .buttonStyle(CatalogButtonStyle(accent: heart ? .catalogMagenta : .catalogAmber, filled: active))
        .disabled(active)
        .accessibilityLabel("\(label) \(count) 件")
        .accessibilityValue(active ? "反応済み" : "未反応")
        .accessibilityIdentifier("feed.\(heart ? "heart" : "fire").\(item.workId)")
    }
}

struct ArtworkThumbnail: View {
    let store: StreetAppStore
    let workID: WorkId
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Color.catalogAsphalt
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                } else if failed {
                    Image(systemName: "photo.badge.exclamationmark")
                } else { ProgressView() }
            }
            .clipShape(.rect(cornerRadius: 10))
            .accessibilityHidden(true)
            .task(id: workID) {
                image = nil
                failed = false
                do {
                    let work = try await store.savedWork(id: workID)
                    let raster = try await Self.thumbnail(work)
                    try Task.checkCancellation()
                    image = UIImage(raster: raster)
                    failed = image == nil
                } catch where !Task.isCancelled { failed = true }
                catch {}
            }
    }

    @concurrent private static func thumbnail(_ work: SavedWork) async throws -> RasterImageF {
        try Task.checkCancellation()
        return try work.renderScene(scene: .init(lighting: .dusk, material: .concrete, wallColor: nil),
                                    framing: .fitWork, width: 480, height: 270)
    }
}
