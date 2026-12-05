import SwiftUI

enum FeedWallSnapshot {
    @MainActor static func read(from store: StreetAppStore, items: [FeedItemF], editions: [ShowcaseEdition]) async throws
        -> [WorkId: StreetPiece] {
        var ids = Set(items.map(\.workId))
        let featured = editions.map(\.item).filter { ids.insert($0.workId).inserted }
        let works = items + featured
        let pieces = try await store.featuredPieces(limit: works.count, includingFaded: true, items: works)
        return Dictionary(uniqueKeysWithValues: pieces.map { ($0.workId, $0) })
    }
}

struct CultureFeedView: View {
    let store: StreetAppStore
    let editions: [ShowcaseEdition]
    let onOpenWorkInStreet: (FeedItemF) -> Void
    let onOpenDropInStreet: (FeedItemF) -> Void
    let refresh: () async -> Void
    @State private var following = false
    @State private var walls: [WorkId: StreetPiece] = [:]
    @State private var readFailed = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var phase

    private struct Request: Equatable {
        let heroIDs: [WorkId]
        let revision: UInt64
        let followers: Set<CreatorId>?
        let position: GeoPointF?
        let locker: LockerF
        let active: Bool
    }

    var body: some View {
        let items = following ? store.followingFeed : store.globalFeed
        LazyVStack(alignment: .leading, spacing: 16) {
            let available = editions.filter {
                let status = walls[$0.item.workId]?.windowStatus
                return status?.live == true || status == .upcoming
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
                        .font(.caption)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("端末内のカタログ。オフラインで閲覧できます")
                        .accessibilityIdentifier("feed.offline")
                }
                Spacer()
                CatalogAction { await refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(StreetControlStyle(tint: StreetTheme.cyan))
                    .accessibilityLabel("フィードを更新")
                    .accessibilityIdentifier("feed.refresh")
            }
            Picker("表示する作品", selection: $following) {
                Text("グローバル").tag(false)
                Text("フォロー中").tag(true)
            }
            .modifier(CatalogSegments())
            .accessibilityIdentifier("feed.scope")
            if readFailed {
                Label("フィードを読み込めませんでした。「フィードを更新」で再試行できます。", systemImage: "exclamationmark.triangle")
            } else if following && !store.followingIsComplete {
                ProgressView("フォロー中の作品を読み込み中")
            } else if items.isEmpty {
                ContentUnavailableView(following ? "フォロー中の作品はありません" : "公開作品はありません",
                                       systemImage: "photo.stack",
                                       description: following ? Text("作者のプロフィールからフォローできます。") : nil)
            }
            ForEach(items, id: \.workId) { item in
                FeedWorkCard(store: store, item: item, edition: editions.first { $0.item.workId == item.workId },
                             wall: walls[item.workId], onOpenWorkInStreet: onOpenWorkInStreet)
            }
            if !following && store.nextPage != nil {
                CatalogAction { try await store.loadMoreFeed() } label: {
                    Label("続きを読み込む", systemImage: "chevron.down")
                }
                .buttonStyle(StreetControlStyle(tint: StreetTheme.cyan))
                .accessibilityIdentifier("feed.more")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("feed.list")
        .task(id: Request(heroIDs: editions.map(\.item.workId), revision: store.feedContentRevision,
                          followers: following ? store.followed : nil, position: store.location.fix?.position,
                          locker: store.locker, active: phase == .active)) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                do {
                    if following { try await store.loadFollowingFeed() }
                    let items = following ? store.followingFeed : store.globalFeed
                    let next = try await FeedWallSnapshot.read(from: store, items: items, editions: editions)
                    try Task.checkCancellation()
                    walls = next
                    readFailed = false
                } catch where !Task.isCancelled { readFailed = true }
                catch { return }
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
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
                        .background(StreetTheme.asphalt, in: .capsule)
                        .padding(8)
                }
            VStack(alignment: .leading, spacing: 4) {
                Text(edition.item.title).font(.title2.bold())
                Text("\(edition.artist.name) × \(edition.drop.musicCreator)").font(.headline)
                Label(edition.drop.trackTitle, systemImage: "record.circle").font(.subheadline)
            }
            DropCountdown(store: store, drop: edition.drop, decision: walls[edition.item.workId]?.windowStatus)
            RewardSwatch(reward: edition.drop.reward)
            Button {
                onOpenDropInStreet(edition.currentItem(in: store))
            } label: {
                Label("Street で DROP を見る", systemImage: "viewfinder").frame(maxWidth: .infinity)
            }
            .buttonStyle(StreetControlStyle(tint: StreetTheme.magenta, filled: true))
            .accessibilityIdentifier("feed.drop")
        }
        .catalogPanel()
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(StreetTheme.magenta, lineWidth: 1) }
    }
}

private struct FeedWorkCard: View {
    let store: StreetAppStore
    let item: FeedItemF
    let edition: ShowcaseEdition?
    let wall: StreetPiece?
    let onOpenWorkInStreet: (FeedItemF) -> Void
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
                    .buttonStyle(StreetControlStyle(tint: StreetTheme.violet))
                    .accessibilityIdentifier("feed.musicLink")
                } else {
                    Label("\(drop.trackTitle)  ·  \(drop.musicCreator)", systemImage: "record.circle")
                        .font(.subheadline).foregroundStyle(StreetTheme.violet)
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
                .buttonStyle(StreetControlStyle(tint: StreetTheme.cyan))
                .accessibilityIdentifier("feed.replay")
            }
        }
        .catalogPanel()
    }

    private func reaction(_ kind: ReactionKind, active: Bool, count: UInt32) -> some View {
        let heart = kind == .heart
        let icon = heart ? "heart" : "flame"
        let label = heart ? "ハート" : "炎"
        return CatalogAction {
            _ = try await store.react(workId: item.workId, kind: kind)
        } label: {
            Label(count.formatted(), systemImage: active ? "\(icon).fill" : icon).monospacedDigit()
        }
        .buttonStyle(StreetControlStyle(tint: heart ? StreetTheme.magenta : StreetTheme.amber, filled: active))
        .disabled(active)
        .accessibilityLabel("\(label) \(count) 件")
        .accessibilityValue(active ? "反応済み" : "未反応")
        .accessibilityIdentifier("feed.\(heart ? "heart" : "fire").\(item.workId)")
    }
}

struct ArtworkThumbnail: View {
    let store: StreetAppStore
    let workID: WorkId
    @State private var loaded: (id: WorkId, image: UIImage)?
    @State private var failedID: WorkId?

    var body: some View {
        StreetTheme.asphalt
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                if let loaded, loaded.id == workID {
                    Image(uiImage: loaded.image).resizable().scaledToFit()
                } else if failedID == workID {
                    Image(systemName: "photo.badge.exclamationmark")
                } else { ProgressView() }
            }
            .clipShape(.rect(cornerRadius: 10))
            .accessibilityHidden(true)
            .task(id: workID) {
                guard loaded?.id != workID else { return }
                do {
                    let image = try await store.thumbnail(id: workID)
                    try Task.checkCancellation()
                    loaded = (workID, image)
                    failedID = nil
                } catch where !Task.isCancelled { failedID = workID }
                catch {}
            }
    }
}
