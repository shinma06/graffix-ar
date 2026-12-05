#if DEBUG && targetEnvironment(simulator)
import AVFoundation
import Synchronization
import Testing
import UIKit
@testable import Graffix_AR

private final class FailingStreetStore: StreetStore {
    enum Fault: Equatable { case write, readFrom(revision: UInt64) }
    let disk: LocalStreetStore
    let fault = Mutex<Fault?>(nil)

    init(name: UUID) {
        disk = LocalStreetStore(directory: URL.applicationSupportDirectory.appending(path: "StreetSimulation")
            .appending(path: name.uuidString))
    }

    func read() throws -> StreetStoreSnapshotF {
        let snapshot = try disk.read()
        if case let .readFrom(revision) = fault.withLock({ $0 }), snapshot.revision >= revision { throw CoreError.Conflict }
        return snapshot
    }

    func compareExchange(expectedRevision: UInt64, data: Data) throws -> Bool {
        if fault.withLock({ $0 == .write }) { throw CoreError.Conflict }
        return try disk.compareExchange(expectedRevision: expectedRevision, data: data)
    }
}

@Suite(.serialized) @MainActor
struct MapFeedViewTests {
    private func withStore(links: [CatalogLinkF] = [], nowMs: (@Sendable () -> UInt64)? = nil,
                           _ body: (StreetAppStore, StreetRepository, UUID) async throws -> Void) async throws {
        let id = UUID()
        let directory = URL.applicationSupportDirectory.appending(path: "StreetSimulation").appending(path: id.uuidString)
        defer {
            try? FileManager.default.removeItem(at: directory)
            UserDefaults.standard.removePersistentDomain(forName: "Graffix.StreetSimulation." + id.uuidString)
        }
        let store = try await StreetAppStore.openSimulation(name: id, nowMs: nowMs, links: links)
        let repository = try StreetRepository(store: LocalStreetStore(directory: directory))
        try await body(store, repository, id)
    }

    @Test func radarFiltersShareTheRepositoryOrderAndRespectPracticeWalls() async throws {
        try await withStore { store, repository, _ in
            let cities = try CatalogWall.showcase.map { try #require($0.spot(in: store.spots)) }
            #expect(Set(cities.map(\.id)).count == 4)
            let tokyo = try #require(CatalogWall.tokyo.spot(in: store.spots))
            let bytes = try repository.showcaseCanvas(workId: #require(tokyo.workId))
            let draft = try store.saveDraft(bytes: bytes, title: "テスト作品")
            try await store.publish(draft, at: tokyo.id)
            try await store.teleport(to: tokyo.id)

            let radar = try await StreetRadarSnapshot.read(from: store)
            #expect(radar.spots(.all, in: store.spots) == store.spots)
            #expect(radar.spots(.liveDrops, in: store.spots) == store.spots.filter { $0.dropId != nil })
            #expect(radar.spots(.nightNeon, in: store.spots).map(\.id) == ["berlin-wall"])
            var practice = tokyo
            practice.kind = .legalWall
            var permitted = practice
            permitted.id = "permitted"
            permitted.practiceOnly = false
            #expect(radar.spots(.openWalls, in: store.spots + [practice, permitted]) == [permitted])
            #expect(radar.spots(.mine, in: store.spots).map(\.workId) == [draft.id])
            #expect(radar.activeCount(at: tokyo) == 2)
            let pins = RadarPin.group(radar.spots(.all, in: store.spots))
            #expect(pins.count == cities.count)
            let shared = try #require(pins.first { $0.spot == tokyo })
            #expect(Set(shared.members.compactMap(\.workId)) == [try #require(tokyo.workId), draft.id])
            for member in shared.members {
                try await store.selectSpot(member.id)
                #expect(store.selectedSpot?.spot == member)
            }
            try await store.unpublish(draft.id)
            #expect(radar.spots(.mine, in: store.spots).isEmpty)
            #expect(try await PieceStudio.load(draft.id, from: store).info.strokeCount > 0)
        }
    }

    @Test func claimedRewardKeepsItsLiveBeaconUntilTheWindowEnds() async throws {
        try await withStore { store, _, id in
            let spot = try #require(CatalogWall.berlin.spot(in: store.spots))
            let drop = try await store.drop(id: #require(spot.dropId))
            try await store.teleport(to: spot.id)
            #expect(try await store.claimDrop(dropId: drop.id).unlocked)
            let active = try await StreetRadarSnapshot.read(from: store)
            #expect(active.piece(at: spot)?.dropStatus == .alreadyClaimed)
            #expect(active.spots(.liveDrops, in: store.spots).contains(spot))

            let later = try await StreetAppStore.openSimulation(name: id, nowMs: { drop.endMs })
            let ended = try await StreetRadarSnapshot.read(from: later)
            #expect(ended.spots(.liveDrops, in: later.spots).isEmpty)
            #expect(ended.piece(at: spot)?.windowStatus == .ended)
            #expect(ended.piece(at: spot)?.dropStatus == .alreadyClaimed)
            #expect(ended.spots(.nightNeon, in: later.spots) == [spot])
            #expect(ended.piece(at: spot)?.freshness.opacityBps == 0)
            #expect(ended.activeCount(at: spot) == 0)
            #expect(ClaimDecisionF.upcoming.label == "開催予定")
            #expect(ClaimDecisionF.ended.label == "開催終了")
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
            let artist = try #require(editions.first { $0.city == "Berlin" }).item
            #expect(!store.globalFeed.contains { $0.workId == artist.workId })
            store.setFollowing(artist.creatorId, enabled: true)
            #expect(!store.followingIsComplete)
            try await store.loadFollowingFeed()
            #expect(store.followingIsComplete && store.followingFeed == [artist])
            _ = try await store.react(workId: artist.workId, kind: .heart)
            #expect(store.followingFeed.first?.heartCount == 1 && store.followingFeed.first?.reactedHeart == true)
            store.setFollowing(artist.creatorId, enabled: false)
            #expect(store.followingFeed.isEmpty)
            #expect(store.globalFeed.count == 100)
        }
    }

    @Test func hundredFeedCardsAndTheirFeaturedDropsAdvanceDiskRevisionAtMostOnce() async throws {
        let clock = Mutex<UInt64>(2_000_000_000_000)
        try await withStore(nowMs: { clock.withLock { $0 += 1; return $0 } }) { store, repository, id in
            let bytes = try repository.showcaseCanvas(workId: "tokyo-piece")
            for index in 0..<100 {
                let work = "a-feed-\(index)"
                try repository.registerDraft(workId: work, bytes: bytes)
                try repository.publish(workId: work, spotId: nil)
            }
            try await store.refresh()
            let items = store.globalFeed
            #expect(items.count == 100)
            let editions = try await ShowcaseEdition.load(from: store)
            let disk = LocalStreetStore(directory: URL.applicationSupportDirectory.appending(path: "StreetSimulation").appending(path: id.uuidString))
            let before = try disk.read().revision
            let time = clock.withLock { $0 }
            let snapshot = try await FeedWallSnapshot.read(from: store, items: items, editions: editions)
            #expect(Set(snapshot.keys) == Set((items + editions.map(\.item)).map(\.workId)))
            #expect(snapshot.count == 104 && snapshot.values.allSatisfy { $0.observedAtMs == time + 1 })
            #expect(clock.withLock { $0 } == time + 1)
            let writes = try disk.read().revision - before
            #expect(writes == 1)
        }
    }

    @Test func thumbnailsShareTheDecodedImageForConcurrentAndRepeatedReads() async throws {
        try await withStore { store, repository, _ in
            let draft = try store.saveDraft(bytes: repository.showcaseCanvas(workId: "london-piece"), title: "原稿")
            for (id, material) in [(draft.id, WallMaterialF.concrete), ("tokyo-piece", .metalShutter), ("london-piece", .brick)] {
                async let first = store.thumbnail(id: id)
                async let second = store.thumbnail(id: id)
                let (a, b) = try await (first, second)
                #expect(a === b)
                #expect(try await store.thumbnail(id: id) === a)
                let work = try await store.savedWork(id: id)
                let expected = try work.renderScene(scene: .init(lighting: .dusk, material: material, wallColor: nil),
                                                    framing: .fitWork, width: 480, height: 270)
                #expect(a.cgImage?.width == 480 && a.cgImage?.height == 270)
                #expect(a.pngData() == UIImage(raster: expected)?.pngData())
            }
        }
    }

    @Test func deletingWorkClearsTheLocalFilesAndAllCatalogViewsAfterReopening() async throws {
        try await withStore { store, repository, name in
            let bytes = try repository.showcaseCanvas(workId: "tokyo-piece")
            let draft = try store.saveDraft(bytes: bytes, title: "削除する原稿")
            let keep = try store.saveDraft(bytes: bytes, title: "残す原稿")
            try await store.publish(draft, at: "tokyo-wall")
            _ = try await store.react(workId: draft.id, kind: .heart)
            _ = try await store.thumbnail(id: draft.id)
            _ = try await store.piece(workId: draft.id)
            try await store.selectSpot(draft.id)
            #expect(try await store.profile(id: "local").works == [draft.id])
            #expect(store.globalFeed.contains { $0.workId == draft.id })
            #expect(store.mapSpots(.mine).map(\.workId) == [draft.id])

            try await store.deleteWork(id: draft.id)
            let reopened = try await StreetAppStore.openSimulation(name: name)
            for reader in [store, reopened] {
                #expect(reader.works.works.map(\.id) == [keep.id])
                #expect(try await reader.profile(id: "local").works.isEmpty)
                #expect(reader.mapSpots(.mine).isEmpty && reader.selectedSpot == nil)
                #expect(!reader.globalFeed.contains { $0.workId == draft.id })
                await #expect(throws: CoreError.InvalidInput) { try await reader.thumbnail(id: draft.id) }
                await #expect(throws: CoreError.InvalidInput) { try await reader.piece(workId: draft.id) }
                await #expect(throws: CoreError.InvalidInput) { try await reader.deleteWork(id: "tokyo-piece") }
            }
            let directory = URL.applicationSupportDirectory.appending(path: "StreetSimulation")
                .appending(path: name.uuidString).appending(path: "works")
            let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            #expect(!files.contains { $0.hasPrefix(draft.id) })
        }
    }

    enum InterruptedAfter: CaseIterable { case marker, unpublish, files, unregister }

    @Test(arguments: InterruptedAfter.allCases)
    func interruptedLocalDeletionResumesBeforeDisplayingTheCatalog(_ point: InterruptedAfter) async throws {
        try await withStore { store, repository, name in
            let draft = try store.saveDraft(bytes: repository.showcaseCanvas(workId: "tokyo-piece"), title: "中断")
            try await store.publish(draft, at: "tokyo-wall")
            let key = "street.alignment." + draft.id
            let defaults = try #require(UserDefaults(suiteName: "Graffix.StreetSimulation." + name.uuidString))
            store.confirm(StreetAlignment(horizontal: 0.2, vertical: -0.1, degrees: 30), for: draft.id)
            #expect(defaults.array(forKey: key) != nil)
            @MainActor func interrupt() async throws {
                try store.works.beginDeletion(draft)
                if point == .marker { return }
                try await store.unpublish(draft.id)
                if point == .unpublish { return }
                try store.works.deleteFiles(for: draft.id)
                if point == .files { return }
                try repository.deleteDraft(workId: draft.id)
            }
            try await interrupt()
            #expect(store.works.pendingDeletions == [draft.id])
            let reopened = try await StreetAppStore.openSimulation(name: name)
            #expect(reopened.works.pendingDeletions.isEmpty && reopened.works.works.isEmpty)
            #expect(defaults.object(forKey: key) == nil)
            let dir = URL.applicationSupportDirectory.appending(path: "StreetSimulation")
                .appending(path: name.uuidString).appending(path: "works")
            #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
            #expect(reopened.mapSpots(.mine).isEmpty)
            #expect(!reopened.globalFeed.contains { $0.workId == draft.id })
            #expect(throws: CoreError.InvalidInput) { try repository.publish(workId: draft.id, spotId: nil) }
        }
    }

    @Test(arguments: [true, false])
    func failedDeletionKeepsMarkerExplainsRetryAndOpensTheRestOfTheCatalog(published: Bool) async throws {
        try await withStore { store, repository, name in
            let bytes = try repository.showcaseCanvas(workId: "tokyo-piece")
            let draft = try store.saveDraft(bytes: bytes, title: "後で削除")
            if published {
                try await store.publish(draft, at: "tokyo-wall")
            } else {
                try repository.registerDraft(workId: draft.id, bytes: bytes)
            }
            let storage = FailingStreetStore(name: name)
            let writer = try await StreetAppStore.openSimulation(name: name, storage: storage)
            storage.fault.withLock { $0 = .write }
            do {
                try await writer.deleteWork(id: draft.id)
                Issue.record("書込失敗で削除が完了扱いになりました")
            } catch {
                #expect(error.streetMessage == "削除を完了できませんでした。次回の起動時に再開します")
            }
            let retry = try await StreetAppStore.openSimulation(name: name, storage: storage)
            #expect(retry.works.pendingDeletions == [draft.id])
            #expect(retry.globalFeed.contains { $0.workId == "tokyo-piece" })
            #expect(retry.spots.contains { $0.id == "tokyo-wall" })
            storage.fault.withLock { $0 = nil }
            let recovered = try await StreetAppStore.openSimulation(name: name, storage: storage)
            #expect(recovered.works.pendingDeletions.isEmpty && recovered.works.works.isEmpty)
            #expect(!recovered.globalFeed.contains { $0.workId == draft.id })
            #expect(throws: CoreError.InvalidInput) { try repository.publish(workId: draft.id, spotId: nil) }
        }
    }

    @Test func failedFeedRefreshAfterUnregisteringCannotLeaveADeletedProfileRow() async throws {
        try await withStore { store, repository, name in
            let bytes = try repository.showcaseCanvas(workId: "tokyo-piece")
            let draft = try store.saveDraft(bytes: bytes, title: "登録済みの原稿")
            try repository.registerDraft(workId: draft.id, bytes: bytes)
            let storage = FailingStreetStore(name: name)
            let writer = try await StreetAppStore.openSimulation(name: name, storage: storage)
            let afterDeletion = try storage.read().revision + 1
            storage.fault.withLock { $0 = .readFrom(revision: afterDeletion) }
            await #expect(throws: CoreError.Conflict) { try await writer.deleteWork(id: draft.id) }
            #expect(try storage.disk.read().revision == afterDeletion)
            #expect(writer.works.works.isEmpty && writer.works.pendingDeletions.isEmpty)
            #expect(throws: CoreError.InvalidInput) { try repository.publish(workId: draft.id, spotId: nil) }
        }
    }

    @Test(arguments: [false, true])
    func corruptDeletionMarkerRecoversWorkIDFromOriginalFilename(legacy: Bool) async throws {
        try await withStore { store, repository, name in
            let dir = URL.applicationSupportDirectory.appending(path: "StreetSimulation")
                .appending(path: name.uuidString).appending(path: "works")
            let bytes = try repository.showcaseCanvas(workId: "tokyo-piece")
            let keep = try store.saveDraft(bytes: bytes, title: "保持")
            let stem = legacy ? "installed.drawing" : UUID().uuidString.lowercased()
            let original = dir.appendingPathComponent(stem)
            let meta = LocalWorkRecord(id: stem, title: "削除", createdAt: 1, canonical: !legacy)
            try JSONEncoder().encode(meta).write(to: original.appendingPathExtension("json"))
            try bytes.write(to: original.appendingPathExtension("gfxc"))
            store.works.reload()
            let draft = try #require(store.works.works.first { $0.id != keep.id })
            if legacy { #expect(draft.id != stem) }
            try repository.registerDraft(workId: draft.id, bytes: bytes)
            try repository.publish(workId: draft.id, spotId: "tokyo-wall")
            let imports = dir.appending(path: "imports")
            if legacy {
                try FileManager.default.createDirectory(at: imports, withIntermediateDirectories: true)
                for ext in ["gfxc", "json"] {
                    try Data([1]).write(to: imports.appendingPathComponent(draft.id).appendingPathExtension(ext))
                }
            }
            try store.works.beginDeletion(draft)
            try Data([0xFF]).write(to: original.appendingPathExtension("deleting"))
            let reopened = try await StreetAppStore.openSimulation(name: name)
            #expect(reopened.works.pendingDeletions.isEmpty && reopened.works.works.map(\.id) == [keep.id])
            #expect(try reopened.works.canvas(for: keep).bytes == bytes)
            for ext in ["deleting", "json", "gfxc"] {
                #expect(!FileManager.default.fileExists(atPath: original.appendingPathExtension(ext).path))
            }
            if legacy { #expect(try FileManager.default.contentsOfDirectory(atPath: imports.path).isEmpty) }
            #expect(!reopened.globalFeed.contains { $0.workId == draft.id })
            #expect(throws: CoreError.InvalidInput) { try repository.publish(workId: draft.id, spotId: nil) }
        }
    }

    @Test func catalogRetryKeepsTheErrorUntilTheStoreActuallyRefreshes() async throws {
        try await withStore { store, repository, id in
            let catalog = FeedCatalog()
            await catalog.refresh(from: store)
            #expect(catalog.editions.count == 4 && catalog.error == nil)
            let bytes = try repository.showcaseCanvas(workId: "tokyo-piece")
            try repository.registerDraft(workId: "a-new-work", bytes: bytes)
            try repository.publish(workId: "a-new-work", spotId: nil)
            let file = URL.applicationSupportDirectory.appending(path: "StreetSimulation").appending(path: id.uuidString)
                .appending(path: "street.json")
            let valid = try Data(contentsOf: file)
            try Data("broken".utf8).write(to: file, options: .atomic)
            for _ in 0..<2 {
                await catalog.refresh(from: store)
                #expect(catalog.error != nil && !store.globalFeed.contains { $0.workId == "a-new-work" })
            }
            try valid.write(to: file, options: .atomic)
            await catalog.refresh(from: store)
            #expect(catalog.error == nil && store.globalFeed.contains { $0.workId == "a-new-work" })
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
            let full = VirtualStreetSession()
            while full.layers.count < 32 { try await full.edit(.add(.fill, .matte)) }
            let spray = VirtualStreetSession()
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
                let beforeFailure = store.locker
                let feedback = CatalogActionFeedback()
                await feedback.perform {
                    try await unlocked.equip(in: store) { reward in
                        #expect(reward == edition.drop.reward)
                        try await full.equip(reward)
                    }
                }
                #expect(feedback.failure == CoreError.CapacityReached.streetMessage)
                try await store.refresh()
                #expect(store.locker == beforeFailure && loaded.count == before)
                try await unlocked.equip(in: store) { reward in
                    try await spray.equip(reward)
                    loaded.append(reward)
                }
                #expect(loaded.count == before + 1 && loaded.last == edition.drop.reward)
                #expect(spray.can.customColor == row.reward.color && spray.can.cap == row.reward.cap)
                #expect(spray.layers.first { $0.id == spray.selectedLayerId }?.finish == row.reward.finish)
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
            await studio.updatePreview()
            let completed = try #require(studio.image?.pngData())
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
            let early = try studio.work.replay().renderFrame(tMs: 120, scene: studio.scene, framing: .fitWork, width: 800, height: 600)
            let frame = try #require(studio.image?.pngData())
            #expect(frame != completed && frame == UIImage(raster: early)?.pngData())
            studio.seek(to: -5)
            try #require(studio.position == 0)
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
            #expect(plan == studio.work.timelapseExportPlan(request: defaultTimelapseExportRequest(speed: 8)))
            #expect(plan.holdFrameCount == 45 && plan.videoDurationMs <= 60_000)
            let duration = try await asset.load(.duration)
            #expect(abs(duration.seconds - Double(plan.totalFrameCount) / Double(plan.fps)) < 0.001)
            let finalTime = CMTime(value: Int64(plan.totalFrameCount - 1), timescale: Int32(plan.fps))
            let original = try await checkMovieFrame(asset, time: finalTime, studio: studio)
            studio.scene = .init(lighting: .dusk, material: .metalShutter, wallColor: .navy)
            studio.export()
            #expect(!FileManager.default.fileExists(atPath: file.url.path))
            try await waitForWriter(studio)
            let next = try #require(studio.exporter.exported)
            defer { try? next.discard() }
            #expect(next.url != file.url)
            let changed = try await checkMovieFrame(AVURLAsset(url: next.url), time: finalTime, studio: studio)
            #expect(averageDifference(original, changed) > 15)
        }
    }

    private func checkMovieFrame(_ asset: AVURLAsset, time: CMTime, studio: PieceStudio) async throws -> [UInt8] {
        let decoder = AVAssetImageGenerator(asset: asset)
        decoder.requestedTimeToleranceBefore = .zero
        decoder.requestedTimeToleranceAfter = .zero
        let frame = try await decoder.image(at: time).image
        #expect(frame.width == 1920 && frame.height == 1080)
        let job = studio.work.timelapseExport(request: defaultTimelapseExportRequest(speed: Float(studio.speed)), scene: studio.scene)
        let reference = try job.renderFrame(index: studio.exportPlan.totalFrameCount - 1)
        let expected = try pixels(#require(UIImage(raster: reference)?.cgImage))
        let actual = try pixels(frame)
        // H.264 は非可逆なので、同じ sRGB の各領域の平均色で比較する。
        #expect(averageDifference(expected, actual) < 12)
        return actual
    }

    private func pixels(_ image: CGImage) throws -> [UInt8] {
        let width = 32, height = 18
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        try rgba.withUnsafeMutableBytes { buffer in
            let context = try #require(CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                                 bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                 bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return rgba.enumerated().compactMap { $0.offset % 4 == 3 ? nil : $0.element }
    }

    private func averageDifference(_ lhs: [UInt8], _ rhs: [UInt8]) -> Double {
        Double(zip(lhs, rhs).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }) / Double(lhs.count)
    }

    private func waitForWriter(_ studio: PieceStudio) async throws {
        var lastProgress = studio.exporter.progress
        var lastAdvance = ContinuousClock.now
        while studio.exporter.isExporting {
            if studio.exporter.progress != lastProgress {
                lastProgress = studio.exporter.progress
                lastAdvance = .now
            }
            try #require(lastAdvance.duration(to: .now) < .seconds(90), "MP4 書き出しの進捗が止まりました。\(lastProgress)")
            try await Task.sleep(for: .milliseconds(40))
        }
    }
}
#endif
