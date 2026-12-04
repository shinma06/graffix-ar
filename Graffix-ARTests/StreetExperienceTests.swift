#if DEBUG && targetEnvironment(simulator)
import AVFoundation
import CoreGraphics
import ImageIO
import Synchronization
import Testing
import UIKit
@testable import Graffix_AR

@MainActor
private final class WallProbe: WallSurfaceSink, SensoryOutputSink {
    var frame: FrameOutputF?
    var audio: AudioSensoryF?
    var replay: WallReplayFrameF?
    var replacements = 0
    var rejectNextDelta = false
    var stops = 0

    func present(_ frame: FrameOutputF, replacingWith snapshot: CanvasSurfaceF?) throws {
        if snapshot == nil, rejectNextDelta {
            rejectNextDelta = false
            throw CoreError.Conflict
        }
        if let snapshot {
            #expect(snapshot.revision == frame.revision)
            #expect(snapshot.layers == frame.layers)
            replacements += 1
        }
        for patch in snapshot?.patches ?? frame.patches {
            #expect(patch.colorRgba.count == Int(patch.width) * Int(patch.height) * 4)
            #expect(patch.colorRgba.count == patch.surfaceRgba.count)
        }
        self.frame = frame
    }
    func present(_ replay: WallReplayFrameF, replacesSurface: Bool, material: WallMaterialF, lighting: LightingMixF) throws {
        if rejectNextDelta && !replacesSurface {
            rejectNextDelta = false
            throw CoreError.Conflict
        }
        if replacesSurface { replacements += 1 }
        self.replay = replay
    }
    func start(onImpulse: @escaping (UInt16) -> Void, onReset: @escaping () -> Void) {}
    func play(_ audio: AudioSensoryF, sharpness: Float) {
        #expect(audio.frameId == frame?.frameId)
        #expect(sharpness == frame?.spray.density)
        self.audio = audio
    }
    func stop() { stops += 1 }
}

@Suite(.serialized)
@MainActor
struct StreetExperienceTests {
    private enum Failure: Error { case timedOut }

    private final class FeedbackProbe: CanFeedbackOutput {
        var frames: [CanFeedbackFrame] = []
        func start() {}
        func play(_ cue: CanFeedbackFrame) { frames.append(cue) }
        func stop() {}
    }

    private func until(timeout: Duration = .seconds(15), _ condition: () -> Bool) async throws {
        let end = ContinuousClock.now + timeout
        while !condition() {
            guard ContinuousClock.now < end else { throw Failure.timedOut }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private func simulation(_ id: UUID) async throws -> StreetAppStore {
        try await StreetAppStore.openSimulation(name: id)
    }

    private func removeSimulation(_ id: UUID) {
        try? FileManager.default.removeItem(at: URL.applicationSupportDirectory.appending(path: "StreetSimulation").appending(path: id.uuidString))
        UserDefaults.standard.removePersistentDomain(forName: "Graffix.StreetSimulation." + id.uuidString)
    }

    private func pixel(_ image: CGImage, at point: CGPoint) throws -> [UInt8] {
        var rgb = [UInt8](repeating: 0, count: 4)
        try rgb.withUnsafeMutableBytes { bytes in
            let context = try #require(CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                                 bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                 bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.draw(image, in: CGRect(x: -point.x, y: -point.y, width: CGFloat(image.width), height: CGFloat(image.height)))
        }
        return Array(rgb.prefix(3))
    }

    @Test func paintResyncAndReplaySavedWall() async throws {
        let id = UUID()
        defer { removeSimulation(id) }
        let store = try await simulation(id)
        let session = VirtualStreetSession()
        let sink = WallProbe()
        let run = Task { try await session.run(surface: sink, sensory: sink) }
        defer { session.stop(); run.cancel() }
        try await until { sink.frame?.lockedWallId != nil }
        for material in supportedWallMaterials() {
            session.can.material = material
            for preset in [StreetLightingPreset.day, .dusk, .night] {
                let prior = sink.frame?.frameId
                session.can.lighting = preset
                try await until { sink.frame?.frameId != prior && sink.frame?.lighting == preset.mix }
            }
        }
        session.can.lighting = StreetLightingPreset.night.withAmbientLux(219)
        session.can.distanceMm = 120
        session.can.pressurePercent = 86
        session.can.tiltDegrees = 57
        session.can.cap = .calligraphy
        try await session.edit(.finish(.uvNight))
        session.can.aim(at: CGPoint(x: 75, y: 25), in: CGRect(x: 0, y: 0, width: 100, height: 100))
        session.shake(impulseBps: 10_000)
        session.can.spraying = true
        try await until { sink.frame?.strokeActive == true && sink.frame?.view != nil }
        #expect(sink.frame?.lighting == computeLightingState(ambientLux: 219, sunElevationMdeg: -6000))
        #expect(sink.frame?.sprayUv == Vec2F(x: 0.5, y: 0.5))
        session.can.spraying = false
        let layer = try #require(session.selectedLayerId)
        #expect(layer == sink.frame?.selectedLayerId)
        #expect(session.flareCone == sink.frame?.flareCone)
        try await session.edit(.move(layer, 0))
        try await session.edit(.visible(layer, false))
        try await session.edit(.undo)
        try await session.edit(.redo)
        try await session.edit(.visible(layer, true))
        let count = sink.replacements
        sink.rejectNextDelta = true
        try await until { !sink.rejectNextDelta && sink.replacements > count }
        let draft = try await session.save(title: "試し描き", to: store)
        session.stop()
        try await run.value
        let work = try await store.savedWork(id: draft.id)
        #expect(work.info().strokeCount > 0)
        let replay = WallReplayController(workId: draft.id, work: work, surface: sink)
        defer { replay.close() }
        try await until { sink.replay != nil }
        replay.seek(toMs: .max)
        try await until { sink.replay?.complete == true }
        let last = try #require(sink.replay)
        let complete = try work.wallReplayFrame(workId: draft.id, tMs: .max)
        #expect(last.view == complete.view && last.layers == complete.layers && last.canvasMs == complete.canvasMs)
        replay.seek(toMs: 0)
        try await until { sink.replay?.tMs == 0 }
        #expect(sink.replay == (try work.wallReplayFrame(workId: draft.id, tMs: 0)))
        replay.setSpeed(.quadruple)
        replay.restart()
        try await until { !replay.isPlaying && sink.replay?.complete == true }
        try await store.publish(draft, at: nil)
        #expect(try await store.profile(id: "local").works.contains(draft.id))
        try await store.unpublish(draft.id)
        #expect(try await !store.profile(id: "local").works.contains(draft.id))
        #expect(try await store.savedWork(id: draft.id).info().strokeCount > 0)
        try await store.exportTimelapse(workId: draft.id, scene: SceneConfigF(lighting: .night, material: .brick, wallColor: nil), speed: 4)
        try await until(timeout: .seconds(90)) { !store.timelapse.isExporting }
        let video = try #require(store.timelapse.exported)
        defer { try? video.discard() }
        let asset = AVURLAsset(url: video.url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        #expect(try await track.load(.naturalSize) == CGSize(width: 1920, height: 1080))
    }

    @Test func dropTransactionsCacheAndRelaunch() async throws {
        let id = UUID()
        defer { removeSimulation(id) }
        let store = try await simulation(id)
        #expect(store.globalFeed.count == 4)
        let allPractice = store.spots.allSatisfy { $0.practiceOnly }
        #expect(allPractice)
        let spot = try #require(store.spots.first { $0.id == "tokyo-wall" })
        let drop = try #require(spot.dropId), work = try #require(spot.workId)
        #expect(try await store.claimDrop(dropId: drop).decision == .tooFar)
        let otherLocation = LocationDropAdapter.simulation()
        var entries: [DropId] = []
        otherLocation.onEntry = { id, _ in entries.append(id) }
        otherLocation.setSubscription(true)
        otherLocation.replaceRegions([DropRegion(dropId: drop, center: spot.position, radiusM: 50)])
        try otherLocation.teleport(to: spot)
        otherLocation.setSubscription(false)
        try otherLocation.teleport(to: spot)
        #expect(entries == [drop])
        #expect(try await store.claimDrop(dropId: drop, location: otherLocation.observation).decision == .tooFar)
        try await store.teleport(to: spot.id)
        try await store.selectSpot(spot.id)
        #expect(store.selectedSpot?.drop?.id == drop)
        #expect(store.spots.first?.id == spot.id)
        let first = try await store.nearbyPieces()
        let disk = LocalStreetStore(directory: URL.applicationSupportDirectory.appending(path: "StreetSimulation").appending(path: id.uuidString))
        let revision = try disk.read().revision
        for _ in 0..<5 { _ = try await store.nearbyPieces() }
        #expect(try disk.read().revision == revision)
        #expect(first.first?.dropStatus == .eligible)
        let receipt = try await store.claimDrop(dropId: drop)
        #expect(receipt.unlocked)
        #expect(try await store.claimDrop(dropId: drop) == receipt)
        #expect(try await store.nearbyPieces().first?.dropStatus == .alreadyClaimed)
        store.setFollowing(spot.creatorId, enabled: true)
        #expect(store.followingFeed.first?.reactedHeart == false)
        #expect(try await store.react(workId: work, kind: .heart).hearts == 1)
        #expect(store.globalFeed.first { $0.workId == work }?.heartCount == 1)
        #expect(store.followingFeed.first?.reactedHeart == true)
        #expect(try await store.react(workId: work, kind: .heart).alreadySet)
        #expect(try await store.react(workId: work, kind: .fire).fires == 1)
        #expect(store.followingFeed.first?.fireCount == 1 && store.followingFeed.first?.reactedFire == true)
        #expect(store.followingFeed.map(\.workId) == [work])
        _ = try await store.equip(try #require(receipt.rewardId))
        let reopened = try await simulation(id)
        #expect(reopened.locker.items.count == 1)
        #expect(reopened.locker.items.first?.equipped == true)
        #expect(try await reopened.claimDrop(dropId: drop) == receipt)
        #expect(reopened.followingFeed == store.followingFeed)
        #expect(try await !reopened.openMusicLink(dropId: drop))
    }

    @Test func nearbyAndFeaturedSampleTheClockOncePerBatch() async throws {
        let id = UUID()
        defer { removeSimulation(id) }
        let reads = Mutex(0)
        let start = UInt64(Date.now.timeIntervalSince1970 * 1000) + 1000
        let store = try await StreetAppStore.openSimulation(name: id, nowMs: {
            reads.withLock { $0 += 1; return start + UInt64($0) }
        })
        let before = reads.withLock { $0 }
        #expect(try await store.nearbyPieces().count > 1)
        #expect(reads.withLock { $0 } == before + 1)
        #expect(try await store.featuredPieces().count > 1)
        #expect(reads.withLock { $0 } == before + 2)
    }

    @Test func productionSinksPreserveRewardInkReplayPixelsAndLiveReconnect() async throws {
        let id = UUID()
        defer { removeSimulation(id) }
        let store = try await simulation(id)
        let surface = try StreetWallSurface(renderer: PhotorealWallRenderer(device: WallFixture.device()))
        let can = VirtualStreetSession(), motion = CanMotionSensor()
        let audio = FeedbackProbe(), haptics = FeedbackProbe()
        let feedback = SensoryCoordinator(audio: audio, haptics: haptics, deadline: { 1234 })
        let output = StreetSensoryOutput(feedback: feedback, motion: motion)
        let rect = CGRect(x: 0, y: 0, width: 100, height: 100)
        can.can.tiltDegrees = 25
        #expect(can.flareCone == previewFlareCone(cap: .nyFat, distanceMm: 300, tiltMdeg: 25_000))
        let green = ColorF(r: 0, g: 255, b: 0, a: 255)
        try await can.equip(RewardF(id: 1, kind: .ink, title: "緑", finish: .gloss, cap: .skinny, color: green))
        #expect(can.can.cap == .skinny && can.layers.first { $0.id == can.selectedLayerId }?.finish == .gloss)
        let run = Task { try await can.run(surface: surface, sensory: output) }
        defer { can.stop(); run.cancel() }
        try await until { feedback.isRunning }
        can.can.aim(at: .init(x: 25, y: 75), in: rect)
        can.can.spraying = true
        motion.onImpulse?(8700)
        try await until { !surface.renderer.surface.visibleTiles.isEmpty && audio.frames.contains { $0.audio.rattleBps == 8700 } }
        #expect(audio.frames == haptics.frames)
        let greenView = surface.renderer.surface.currentView
        can.can.spraying = false
        let stoppedAt = audio.frames.count
        try await until { audio.frames.count > stoppedAt }
        can.can.color = .white
        can.can.aim(at: .init(x: 75, y: 25), in: rect)
        can.can.spraying = true
        try await until { surface.renderer.surface.currentView != greenView }
        can.stop()
        try await run.value
        #expect(motion.onImpulse == nil && !feedback.isRunning)
        let draft = try await can.save(title: "再接続", to: store)
        let work = try await store.savedWork(id: draft.id)
        let full = try work.wallReplayFrame(workId: draft.id, tMs: .max)
        var sawGreen = false, sawWhite = false
        for patch in full.patches {
            let rgba = patch.colorRgba
            for i in stride(from: 0, to: rgba.count, by: 4) where rgba[i + 3] > 0 {
                sawGreen = sawGreen || (rgba[i] == 0 && rgba[i + 1] > 0 && rgba[i + 2] == 0)
                sawWhite = sawWhite || (rgba[i] > 0 && rgba[i] == rgba[i + 1] && rgba[i] == rgba[i + 2])
            }
        }
        #expect(sawGreen && sawWhite)
        let replay = WallReplayController(workId: draft.id, work: work, surface: surface)
        defer { replay.close() }
        try await until { replay.durationMs > 0 }
        replay.seek(toMs: .max)
        try await until { replay.positionMs == full.tMs }
        #expect(surface.renderer.surface.lastRevision > 0)
        let reference = try StreetWallSurface(renderer: PhotorealWallRenderer(device: WallFixture.device()))
        try reference.present(full, replacesSurface: true, material: .concrete, lighting: StreetLightingPreset.day.mix)
        let size = CGSize(width: 128, height: 128)
        let actual = try #require(surface.capture(size: size).dataProvider?.data) as Data
        let expected = try #require(reference.capture(size: size).dataProvider?.data) as Data
        #expect(actual == expected)
        replay.close()
        let empty = VirtualStreetSession()
        let reconnect = Task { try await empty.run(surface: surface, sensory: output) }
        defer { empty.stop(); reconnect.cancel() }
        try await until { feedback.isRunning && surface.renderer.surface.currentView == nil }
        #expect(surface.renderer.surface.visibleTiles.isEmpty && surface.renderer.surface.lastRevision == 0)
    }

    @Test func replayResynchronizesRejectedIncrementalFrames() async throws {
        let id = UUID()
        defer { removeSimulation(id) }
        let store = try await simulation(id)
        let entry = try #require(store.globalFeed.first)
        let work = try await store.savedWork(id: entry.workId)
        let sink = WallProbe()
        let replay = WallReplayController(workId: entry.workId, work: work, surface: sink) { time in
            (try work.wallReplayFrame(workId: entry.workId, tMs: time), false)
        }
        defer { replay.close() }
        try await until { sink.replay != nil }
        let previous = sink.replacements
        sink.rejectNextDelta = true
        replay.play()
        try await until { !sink.rejectNextDelta && sink.replacements > previous }
        replay.pause()
        replay.seek(toMs: 0)
        try await until { sink.replay?.tMs == 0 }
        #expect(sink.replay == (try work.wallReplayFrame(workId: entry.workId, tMs: 0)))
    }

    @Test func photoAndReelUseTheCompositedFrame() async throws {
        var captures = 0
        let frame = UIColor.systemOrange
        let source = StreetCaptureService {
            captures += 1
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return try #require(UIGraphicsImageRenderer(size: CGSize(width: 540, height: 960), format: format).image { ctx in
                (captures.isMultiple(of: 2) ? frame : UIColor.systemTeal).setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 540, height: 960))
            }.cgImage)
        }
        let credit = StreetCaptureCredit(creator: "@atelier", track: "試作音源")
        let photo = try await source.photo(credit: credit)
        defer { try? photo.discard() }
        let jpeg = try #require(CGImageSourceCreateWithURL(photo.url as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(jpeg, 0, nil))
        #expect(image.width == 540 && image.height == 960)
        #expect(try CreditWatermarkRenderer.photo(image, credit: nil) === image)
        let badgePixel = try pixel(image, at: CGPoint(x: 19, y: 24))
        let wallPixel = try pixel(image, at: CGPoint(x: 19, y: 940))
        #expect(badgePixel.max()! < 80)
        #expect(wallPixel.max()! > 100)
        Attachment.record(Array(try Data(contentsOf: photo.url)), named: "street-credit.jpg")

        var recordingError: (any Error)?
        let recording = Task {
            do { return try await source.recordReel(credit: credit) }
            catch { recordingError = error; throw error }
        }
        defer { recording.cancel() }
        try await until { captures >= 5 || recordingError != nil }
        if let recordingError { throw recordingError }
        source.reel.stop()
        let reel = try await recording.value
        defer { try? reel.discard() }
        let asset = AVURLAsset(url: reel.url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try #require(tracks.first)
        #expect(try await track.load(.naturalSize) == CGSize(width: 1080, height: 1920))
        let rate = try await track.load(.nominalFrameRate)
        #expect(rate == 30)
        let duration = try await asset.load(.duration).seconds
        #expect(duration > 0 && duration <= 30)
        let decoded = try await AVAssetImageGenerator(asset: asset).image(at: .zero).image
        #expect(decoded.width == 1080 && decoded.height == 1920)
        Attachment.record(Array(try Data(contentsOf: reel.url)), named: "street-reel.mp4")
        #expect(try await asset.loadTracks(withMediaType: .audio).isEmpty)
        let cancelled = Task { try await source.recordReel() }
        try await until { source.reel.isRecording }
        source.reel.cancel()
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        #expect(!source.reel.isRecording)
        try reel.discard()
        #expect(!FileManager.default.fileExists(atPath: reel.url.path))
        #expect(FileManager.default.fileExists(atPath: photo.url.path))
    }

    @Test func previewCreditsPreserveOriginalReelAndItsEncoding() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = try #require(UIGraphicsImageRenderer(size: CGSize(width: 54, height: 96), format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 54, height: 96))
        }.cgImage)
        var frames = 0
        let source = StreetCaptureService { frames += 1; return image }
        let recording = Task { try await source.recordReel() }
        defer { recording.cancel() }
        try await until { frames >= 3 }
        source.reel.stop()
        let raw = try await recording.value
        defer { try? raw.discard() }
        let bare = try await StreetCaptureService.credit(raw: raw, with: nil)
        #expect(bare.id == raw.id)
        let rendered = try await StreetCaptureService.credit(raw: raw, with: .init(creator: "作者", track: "曲名", includesTrack: false))
        defer { try? rendered.discard() }
        let asset = AVURLAsset(url: rendered.url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let description = try #require(try await track.load(.formatDescriptions).first)
        #expect(CMFormatDescriptionGetMediaSubType(description) == kCMVideoCodecType_H264)
        #expect(try await track.load(.naturalSize) == CGSize(width: 1080, height: 1920))
        #expect(try await track.load(.nominalFrameRate) == 30)
        let before = try await AVAssetImageGenerator(asset: AVURLAsset(url: raw.url)).image(at: .zero).image
        let after = try await AVAssetImageGenerator(asset: asset).image(at: .zero).image
        let mark = CGPoint(x: 38, y: 48)
        #expect(try pixel(before, at: mark).min()! > 200)
        #expect(try pixel(after, at: mark).max()! < 80)
    }

    @Test func reelStopsAtThirtySeconds() async throws {
        let image = try #require(UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32)).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        }.cgImage)
        let service = StreetCaptureService { image }
        let file = try await service.recordReel()
        defer { try? file.discard() }
        #expect(!service.reel.isRecording)
        #expect(try await AVURLAsset(url: file.url).load(.duration).seconds == 30)
    }
}
#endif
