import SwiftUI

struct CreatorProfileView: View {
    let store: StreetAppStore
    let creatorID: CreatorId
    let editions: [ShowcaseEdition]
    var onLocker: (() -> Void)?
    @State private var profile: ProfileF?
    @State private var published: [FeedItemF] = []
    @State private var failed = false
    @State private var retry = 0
    @Environment(\.dynamicTypeSize) private var typeSize

    private var mine: Bool { creatorID == StreetAppStore.localCreatorID }
    private var creatorDrops: [ShowcaseEdition] { editions.filter { $0.artist.id == creatorID } }

    private struct Request: Equatable {
        let id: CreatorId
        let feedRevision: UInt64
        let retry: Int
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let profile, profile.id == creatorID {
                VStack(alignment: .leading, spacing: 10) {
                    Label(profile.name, systemImage: "person.crop.circle.fill")
                        .font(.title2.bold()).accessibilityIdentifier("profile.name")
                    Text("@\(profile.id)").font(.headline).foregroundStyle(StreetTheme.violet)
                    if !mine {
                        let following = store.followed.contains(creatorID)
                        Button { store.setFollowing(creatorID, enabled: !following) } label: {
                            Label(following ? "フォロー中" : "フォローする", systemImage: following ? "checkmark" : "plus")
                        }
                        .buttonStyle(StreetControlStyle(tint: StreetTheme.cyan, filled: following))
                        .accessibilityValue(following ? "フォロー中" : "未フォロー")
                        .accessibilityIdentifier("profile.follow")
                    }
                    Divider()
                    let layout = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                        : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
                    layout {
                        stat("公開作品", profile.works.count.formatted())
                        let reactions = published.reduce(UInt64(0)) { $0 + UInt64($1.heartCount) + UInt64($1.fireCount) }
                        stat("受けた反応", reactions.formatted())
                        let collected = mine ? store.locker.items.count : store.locker.items.filter { item in
                            creatorDrops.contains { $0.id == item.source }
                        }.count
                        stat(mine ? "獲得 DROP" : "この作者から獲得", collected.formatted())
                    }
                }
                .catalogPanel()
                links(profile)
                if let onLocker {
                    Button(action: onLocker) {
                        Label("Ink & Cap Locker を開く", systemImage: "shippingbox")
                    }
                    .buttonStyle(StreetControlStyle(tint: StreetTheme.magenta))
                    .accessibilityIdentifier("profile.locker")
                }
                let drafts = mine ? store.works.works : []
                let draftIDs = Set(drafts.map(\.id))
                let pieces = drafts.map { StudioPiece(id: $0.id, title: $0.title, creatorName: profile.name) }
                    + published.filter { !draftIDs.contains($0.workId) }.map {
                        StudioPiece(id: $0.workId, title: $0.title, creatorName: profile.name)
                    }
                Text(mine ? "保存した作品" : "公開作品").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                if pieces.isEmpty {
                    ContentUnavailableView(mine ? "保存した作品はありません" : "公開作品はありません",
                                           systemImage: "photo.stack")
                }
                gallery(pieces, drafts: draftIDs, published: Set(profile.works))
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("profile.works")
                if mine && !editions.isEmpty {
                    Text("街のショーケース").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    gallery(editions.map { StudioPiece(id: $0.item.workId, title: $0.item.title, creatorName: $0.artist.name) },
                            drafts: [], published: [])
                }
            } else if !failed {
                ProgressView("プロフィールを読み込み中")
            }
            if failed {
                Text("プロフィールを読み込めませんでした。")
                Button("再読込") { retry += 1 }.accessibilityIdentifier("profile.retry")
            }
        }
        .task(id: Request(id: creatorID, feedRevision: store.feedContentRevision, retry: retry)) {
            do {
                let current = try await store.profile(id: creatorID)
                let items = try await store.publishedItems(ids: Set(current.works))
                try Task.checkCancellation()
                profile = current
                published = items
                failed = false
            } catch where !Task.isCancelled { failed = true }
            catch {}
        }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title2.bold().monospacedDigit()).foregroundStyle(StreetTheme.cyan)
            Text(title).font(.subheadline)
        }
        .accessibilityElement(children: .combine)
    }

    private func links(_ profile: ProfileF) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            let tracks = creatorDrops.filter { $0.drop.musicLink != nil }
            Label(profile.verifiedLinks.isEmpty && tracks.isEmpty ? "確認済みリンクは未登録" : "確認済みリンク",
                  systemImage: "link")
                .font(.headline)
                .accessibilityIdentifier("profile.verified")
            ForEach(profile.verifiedLinks, id: \.kind) { link in
                linkButton(link, title: link.service.name)
            }
            ForEach(tracks) { edition in
                if let link = edition.drop.musicLink {
                    linkButton(link, title: "\(edition.drop.trackTitle)  ·  \(link.service.name)", dropID: edition.id)
                }
            }
        }
    }

    private func linkButton(_ link: VerifiedLinkF, title: String, dropID: DropId? = nil) -> some View {
        CatalogAction {
            let opened: Bool
            if let dropID {
                opened = try await store.openMusicLink(dropId: dropID)
            } else {
                opened = try await store.openProfileLink(creatorId: creatorID, kind: link.kind)
            }
            guard opened else { throw DiscoveryError.openLink }
        } label: {
            Label(title, systemImage: "arrow.up.right.square")
        }
        .buttonStyle(StreetControlStyle(tint: StreetTheme.violet))
        .accessibilityIdentifier("profile.link.\(link.service.key)")
    }

    private func gallery(_ pieces: [StudioPiece], drafts: Set<WorkId>, published: Set<WorkId>) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10),
                                 count: typeSize.isAccessibilitySize ? 1 : 2), alignment: .leading, spacing: 10) {
            ForEach(pieces) { piece in
                VStack(alignment: .leading, spacing: 4) {
                    NavigationLink(value: piece) {
                        VStack(alignment: .leading, spacing: 6) {
                            ArtworkThumbnail(store: store, workID: piece.id)
                            Text(piece.title).font(.headline)
                            if drafts.contains(piece.id) {
                                Label(published.contains(piece.id) ? "公開中" : "自分のみ",
                                      systemImage: published.contains(piece.id) ? "globe" : "lock")
                                    .font(.caption)
                            }
                        }
                        .catalogPanel()
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(drafts.contains(piece.id) && !published.contains(piece.id)
                                             ? "worksList.row.\(piece.id)" : "profile.work.\(piece.id)")
                    if drafts.contains(piece.id) {
                        DeleteWorkButton(store: store, piece: piece, identifier: "profile.delete." + piece.id)
                    }
                }
            }
        }
    }
}
