#if DEBUG && targetEnvironment(simulator)
import AVFoundation
import Testing
import UIKit
@testable import Graffix_AR

@Suite(.serialized) @MainActor
struct MapFeedViewTests {
    private func withStore(links: [CatalogLinkF] = [],
                           _ body: (StreetAppStore, StreetRepository, UUID) async throws -> Void) async throws {
        let id = UUID()
        let directory = URL.applicationSupportDirectory.appending(path: "StreetSimulation").appending(path: id.uuidString)
        defer {
            try? FileManager.default.removeItem(at: directory)
            UserDefaults.standard.removePersistentDomain(forName: "Graffix.StreetSimulation." + id.uuidString)
        }
        let store = try await StreetAppStore.openSimulation(name: id, links: links)
        let repository = try StreetRepository(store: LocalStreetStore(directory: directory))
        try await body(store, repository, id)
    }

    @Test func radarFiltersShareTheRepositoryOrderAndRespectPracticeWalls() async throws {
        try await withStore { store, repository, _ in
            let cities = try RadarCity.allCases.map { try #require($0.spot(in: store.spots)) }
            #expect(Set(cities.map(\.id)).count == 4)
            let tokyo = try #require(RadarCity.tokyo.spot(in: store.spots))
            let bytes = try repository.showcaseCanvas(workId: #require(tokyo.workId))
            let draft = try store.saveDraft(bytes: bytes, title: "テスト作品")
            try await store.publish(draft, at: tokyo.id)
            try await store.teleport(to: tokyo.id)

            let radar = try await StreetRadarSnapshot.read(from: store)
            #expect(radar.spots(.all, in: store) == store.spots)
            #expect(radar.spots(.liveDrops, in: store) == store.spots.filter { $0.dropId != nil })
            #expect(radar.spots(.nightNeon, in: store).map(\.id) == ["berlin-wall"])
            #expect(radar.spots(.openWalls, in: store).isEmpty)
            #expect(radar.spots(.mine, in: store).map(\.workId) == [draft.id])
            #expect(radar.activeCount(at: tokyo) == 2)
            try await store.unpublish(draft.id)
            #expect(radar.spots(.mine, in: store).isEmpty)
            #expect(try await PieceStudio.load(draft.id, from: store).info.strokeCount > 0)
        }
    }

    @Test func claimedRewardKeepsItsLiveBeaconUntilTheWindowEnds() async throws {
        try await withStore { store, _, id in
            let spot = try #require(RadarCity.berlin.spot(in: store.spots))
            let drop = try await store.drop(id: #require(spot.dropId))
            try await store.teleport(to: spot.id)
            #expect(try await store.claimDrop(dropId: drop.id).unlocked)
            let active = try await StreetRadarSnapshot.read(from: store)
            #expect(active.piece(at: spot)?.dropStatus == .alreadyClaimed)
            #expect(active.spots(.liveDrops, in: store).contains(spot))

            let later = try await StreetAppStore.openSimulation(name: id, nowMs: { drop.endMs })
            let ended = try await StreetRadarSnapshot.read(from: later)
            #expect(ended.spots(.liveDrops, in: later).isEmpty)
            #expect(ended.piece(at: spot)?.windowStatus == .ended)
            #expect(ended.piece(at: spot)?.dropStatus == .alreadyClaimed)
            #expect(ended.spots(.nightNeon, in: later) == [spot])
        }
    }

    @Test func feedReactionsUpdateBothScopesFromTheCollectorsSummary() async throws {
        try await withStore { store, repository, _ in
            let editions = try await ShowcaseEdition.load(from: store)
            let edition = try #require(editions.first { $0.city == "London" })
            let item = edition.item
            #expect(store.followingFeed.isEmpty)
            store.setFollowing(item.creatorId, enabled: true)
            _ = try await store.react(workId: item.workId, kind: .heart)
            #expect(try await store.react(workId: item.workId, kind: .heart).alreadySet)
            _ = try await store.react(workId: item.workId, kind: .fire)
            let summary = try repository.reactionSummary(workId: item.workId, collectorId: store.locker.collectorId)
            let updated = try #require(store.globalFeed.first { $0.workId == item.workId })
            #expect(updated.heartCount == summary.heartCount && updated.fireCount == summary.fireCount)
            #expect(updated.reactedHeart && updated.reactedFire && updated.heartCount == 1 && updated.fireCount == 1)
            #expect(store.followingFeed == [updated])
            let profile = try await store.profile(id: item.creatorId)
            #expect(try await store.publishedItems(ids: Set(profile.works)) == [updated])
            store.setFollowing(item.creatorId, enabled: false)
            #expect(store.followingFeed.isEmpty)
        }
    }

    @Test func featuredDropsAndArtistGalleryRemainAvailableBeyondTheFirstFeedPage() async throws {
        try await withStore { store, repository, _ in
            let bytes = try repository.showcaseCanvas(workId: "tokyo-piece")
            for index in 0..<101 {
                let id = "a-gallery-\(index)"
                try repository.registerDraft(workId: id, bytes: bytes)
                try repository.publish(workId: id, spotId: nil)
            }
            try await store.refresh()
            #expect(store.globalFeed.count == 100 && store.nextPage != nil)
            let editions = try await ShowcaseEdition.load(from: store)
            #expect(Set(editions.map(\.city)) == ["Tokyo", "London", "NYC", "Berlin"])
            let own = try await store.profile(id: StreetAppStore.localCreatorID)
            #expect(try await store.publishedItems(ids: Set(own.works)).map(\.workId) == own.works)
            #expect(store.globalFeed.count == 100)
        }
    }

    @Test func verifiedMusicAndArtistLinksHandExactlyOneDestinationToTheOS() async throws {
        let artist = CatalogLinkF(creatorId: "tokyo-studio", dropId: nil, kind: 1, key: Data("Mio.Test".utf8),
                                  verificationRecord: "作者リンクのテスト記録")
        let track = CatalogLinkF(creatorId: "tokyo-studio", dropId: "tokyo-session", kind: 18,
                                 key: Data("abcdefghijklmnopqrstuv".utf8), verificationRecord: "楽曲リンクのテスト記録")
        try await withStore(links: [artist, track]) { store, _, _ in
            let editions = try await ShowcaseEdition.load(from: store)
            let edition = try #require(editions.first { $0.drop.id == track.dropId })
            let profileLink = try #require(edition.artist.verifiedLinks.first)
            let musicLink = try #require(edition.drop.musicLink)
            var opened: [URL] = []
            #expect(try await store.openProfileLink(creatorId: edition.artist.id, kind: profileLink.kind) {
                opened.append($0); return true
            })
            #expect(try await store.openMusicLink(dropId: edition.id) { opened.append($0); return true })
            #expect(try await !store.openProfileLink(creatorId: edition.artist.id, kind: 3) { opened.append($0); return true })
            let expected = try [artist, track].map { try externalUrl(kind: $0.kind, key: $0.key) }
            #expect(opened.map(\.absoluteString) == expected)
            #expect(expected == [profileLink.url, musicLink.url])
            #expect(try await !store.openMusicLink(dropId: edition.id) { _ in false })
        }
    }

    @Test func lockerHandsTheExactUnlockedInkAndCapToSpray() async throws {
        try await withStore { store, _, _ in
            let editions = try await ShowcaseEdition.load(from: store)
            let initial = LockerReward.rows(editions: editions, locker: store.locker)
            #expect(initial.count == 4 && initial.allSatisfy { $0.owned == nil })
            var loaded: [RewardF] = []
            for city in ["Tokyo", "Berlin"] {
                let row = try #require(initial.first { $0.edition?.city == city })
                let edition = try #require(row.edition)
                await #expect(throws: CoreError.NotEntitled) {
                    try await row.equip(in: store) { loaded.append($0) }
                }
                let before = loaded.count
                try await store.teleport(to: edition.spot.id)
                #expect(try await store.claimDrop(dropId: row.source).rewardId == row.id)
                let rewards = LockerReward.rows(editions: editions, locker: store.locker)
                let unlocked = try #require(rewards.first { $0.id == row.id })
                #expect(unlocked.owned != nil && unlocked.owned?.equipped == false)
                try await unlocked.equip(in: store) { loaded.append($0) }
                #expect(loaded.count == before + 1 && loaded.last == edition.drop.reward)
                #expect(store.locker.items.first { $0.reward.id == row.id }?.equipped == true)
            }
            #expect(loaded.map(\.kind) == [.ink, .cap])
            #expect(loaded.map(\.color) == [ColorF(r: 69, g: 245, b: 227, a: 255), ColorF(r: 194, g: 113, b: 252, a: 255)])
        }
    }

    @Test func sceneRendersAllMaterialsAndLightingsAndTheViewingBounds() async throws {
        try await withStore { store, _, _ in
            let studio = try await PieceStudio.load("berlin-piece", from: store)
            #expect(studio.mode == .scene)
            let range = sceneViewingRange()
            var previews = Set<Data>()
            studio.distance = range.minDistanceM
            for light in supportedSceneLightings() {
                for material in supportedWallMaterials() {
                    studio.scene = .init(lighting: light, material: material, wallColor: nil)
                    await studio.updatePreview()
                    previews.insert(try #require(studio.image?.pngData()))
                }
            }
            #expect(previews.count == 9)
            let near = studio.viewWidthM
            studio.scene.wallColor = .black
            studio.distance = range.maxDistanceM
            await studio.updatePreview()
            let expected = try studio.work.renderScene(scene: studio.scene, framing: .viewingDistance(meters: 30),
                                                       width: 800, height: 600)
            #expect(near > 0 && studio.viewWidthM == expected.viewWidthM && near < studio.viewWidthM)
            #expect(studio.image?.pngData() == UIImage(raster: expected)?.pngData())
        }
    }

    @Test func playPauseSpeedAndBackwardSeekUseTheSameReplay() async throws {
        try await withStore { store, _, _ in
            let studio = try await PieceStudio.load("tokyo-piece", from: store)
            studio.mode = .timelapse
            #expect(studio.position == studio.duration && !studio.playing)
            for speed: Double in [1, 2, 4, 8] {
                studio.seek(to: studio.duration)
                studio.speed = speed
                studio.togglePlayback()
                #expect(studio.position == 0 && studio.playing)
                studio.advance(by: .milliseconds(50))
                #expect(studio.position == 50 * speed)
                studio.togglePlayback()
                #expect(!studio.playing)
            }
            studio.togglePlayback()
            studio.seek(to: 120)
            #expect(!studio.playing)
            await studio.updatePreview()
            #expect(studio.progress == studio.work.timelapseProgress(tMs: 120))
            studio.seek(to: -5)
            await studio.updatePreview()
            #expect(studio.position == 0 && studio.progress == studio.work.timelapseProgress(tMs: 0))
            studio.togglePlayback()
            studio.advance(by: .seconds(300))
            #expect(!studio.playing && studio.position == studio.duration)
            studio.togglePlayback()
            studio.mode = .scene
            #expect(!studio.playing)
        }
    }

    @Test func localStudioRetainsTheSavedTimingProvenance() async throws {
        try await withStore { store, repository, id in
            let bytes = try repository.showcaseCanvas(workId: "tokyo-piece")
            var draft = try store.saveDraft(bytes: bytes, title: "描いた順の記録")
            #expect(try await PieceStudio.load(draft.id, from: store).info.hasRecordedTiming)
            draft.reconstructedTiming = true
            let record = URL.applicationSupportDirectory.appending(path: "StreetSimulation").appending(path: id.uuidString)
                .appending(path: "works").appending(path: draft.id).appendingPathExtension("json")
            try JSONEncoder().encode(draft).write(to: record, options: .atomic)
            store.works.reload()
            let studio = try await PieceStudio.load(draft.id, from: store)
            #expect(!studio.info.hasRecordedTiming)
            studio.mode = .timelapse
            await studio.updatePreview()
            #expect(studio.progress?.completedStrokes == studio.info.strokeCount)
        }
    }

    @Test func studioCancelsThenExportsAShareableSilent1080pMovie() async throws {
        try await withStore { store, _, _ in
            let studio = try await PieceStudio.load("tokyo-piece", from: store)
            studio.mode = .timelapse
            studio.speed = 8
            studio.export()
            #expect(studio.exporter.isExporting)
            studio.stop()
            try await waitForWriter(studio)
            #expect(studio.exporter.exported == nil)
            studio.export()
            try await waitForWriter(studio)
            let file = try #require(studio.exporter.exported)
            defer { try? file.discard() }
            let asset = AVURLAsset(url: file.url)
            let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
            #expect(file.url.pathExtension == "mp4" && studio.exporter.progress == 1)
            #expect(try await track.load(.naturalSize) == CGSize(width: 1920, height: 1080))
            #expect(try await track.load(.nominalFrameRate) == 30)
            #expect(try await asset.loadTracks(withMediaType: .audio).isEmpty)
            let plan = studio.exportPlan
            #expect(plan.holdFrameCount == 45 && plan.videoDurationMs <= 60_000)
            let duration = try await asset.load(.duration)
            #expect(abs(duration.seconds - Double(plan.totalFrameCount) / Double(plan.fps)) < 0.001)
            let finalTime = CMTime(value: Int64(plan.totalFrameCount - 1), timescale: Int32(plan.fps))
            let frame = try await AVAssetImageGenerator(asset: asset).image(at: finalTime).image
            #expect(frame.width == 1920 && frame.height == 1080)
        }
    }

    private func waitForWriter(_ studio: PieceStudio) async throws {
        let deadline = ContinuousClock.now + .seconds(90)
        while studio.exporter.isExporting {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(40))
        }
    }
}
#endif
