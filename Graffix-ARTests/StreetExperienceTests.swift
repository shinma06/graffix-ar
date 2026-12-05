#if DEBUG && targetEnvironment(simulator)
import AVFoundation
import CoreGraphics
import ImageIO
import SwiftUI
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
    var completedStrokes = 0
    var surface: StreetWallSurface?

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
        try surface?.present(frame, replacingWith: snapshot)
        if self.frame?.strokeActive == true && !frame.strokeActive { completedStrokes += 1 }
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

    @Test func dragTimestampsKeepTheirIntervalsRegardlessOfTheEventEpoch() {
        let event = Date(timeIntervalSinceReferenceDate: 32), now = ContinuousClock.now
        var clock = StrokeEventClock()
        #expect(clock.time(for: event, received: now) == now)
        let moved = clock.time(for: event.addingTimeInterval(0.075), received: now + .milliseconds(90))
        #expect(abs(now.duration(to: moved).secondsValue - 0.075) < 0.000001)
        #expect(clock.time(for: event.addingTimeInterval(0.3), received: now + .milliseconds(100)) == now + .milliseconds(100))
    }

    @Test func movingTouchDoesNotDepositStationaryPaintDuringDeliveryGaps() {
        let session = VirtualStreetSession(), rect = CGRect(x: 0, y: 0, width: 400, height: 400)
        let start = ContinuousClock.now
        session.aim(at: CGPoint(x: 20, y: 80), in: rect, time: start)
        _ = session.inputs(through: start)
        for (millis, x, gap) in [(10, 30, 60), (70, 90, 90), (160, 180, 90)] {
            let time = start + .milliseconds(millis)
            session.aim(at: CGPoint(x: x, y: 80), in: rect, time: time)
            let delivered = session.inputs(through: time)
            #expect(delivered.count == 1 && delivered.first?.1.spraying == true)
            for offset in stride(from: 16, to: gap, by: 16) {
                #expect(session.inputs(through: time + .milliseconds(offset)).isEmpty)
            }
            #expect(session.inputs(through: time + .milliseconds(gap - 1)).isEmpty)
        }
        let hold = start + .milliseconds(250)
        session.aim(at: CGPoint(x: 180, y: 80), in: rect, time: hold)
        _ = session.inputs(through: hold)
        #expect(session.inputs(through: hold + .milliseconds(16)).first?.1.spraying == true)
        session.releaseAim(time: hold + .milliseconds(32))
        #expect(session.inputs(through: hold + .milliseconds(32)).allSatisfy { !$0.1.spraying })
    }

    @Test func cancelledMovingDragHasNoSpraySamplesForTheNext600Frames() async throws {
        let session = VirtualStreetSession(), rect = CGRect(x: 0, y: 0, width: 400, height: 400)
        var resetObserved = false
        let clock = Binding(get: { StrokeEventClock() }, set: { _ in resetObserved = true })
        func pointer(pressed: Bool) -> some View {
            Color.clear.releaseVirtualAim(whenGestureResets: pressed, session: session, clock: clock)
        }
        let host = UIHostingController(rootView: pointer(pressed: true))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.layoutIfNeeded()
        let start = ContinuousClock.now - .milliseconds(16)
        for (ms, x) in [(0, 100), (16, 140)] {
            let time = start + .milliseconds(ms)
            session.aim(at: CGPoint(x: x, y: 200), in: rect, time: time)
            #expect(session.inputs(through: time).contains { $0.1.spraying })
        }
        // onEnded を発行せず、壁と同じ SwiftUI の onChange に自動リセットの値を渡す。
        host.rootView = pointer(pressed: false)
        try await until { resetObserved }
        let cancelled = ContinuousClock.now
        var spraying = 0
        for frame in 1...600 {
            let samples = session.inputs(through: cancelled + .nanoseconds(frame * 16_666_667))
            spraying += samples.count { $0.1.spraying }
        }
        #expect(spraying == 0)
    }

    @Test func requestClearConfirmationStopsActiveSprayImmediately() {
        let studio = SprayStudio(), rect = CGRect(x: 0, y: 0, width: 400, height: 400)
        studio.press(true)
        #expect(studio.virtual.can.spraying && !studio.clearConfirmation)
        studio.requestClearConfirmation()
        #expect(studio.clearConfirmation && !studio.virtual.can.spraying)

        studio.clearConfirmation = false
        let start = ContinuousClock.now
        studio.press(true)
        studio.virtual.aim(at: CGPoint(x: 180, y: 200), in: rect, time: start)
        #expect(studio.virtual.inputs(through: start).contains { $0.1.spraying })

        studio.requestClearConfirmation()
        #expect(studio.clearConfirmation && !studio.virtual.can.spraying)
        let after = ContinuousClock.now
        let released = studio.virtual.inputs(through: after)
        #expect(!released.isEmpty && released.allSatisfy { !$0.1.spraying })
        for frame in 1...10 {
            let samples = studio.virtual.inputs(through: after + .milliseconds(frame * 16))
            #expect(samples.allSatisfy { !$0.1.spraying })
        }
    }

    @Test func delayedFrameThresholdSkipsAt51msAllowsAt48msAndStopClearsLastFrame() {
        let session = VirtualStreetSession(), rect = CGRect(x: 0, y: 0, width: 400, height: 400)
        let start = ContinuousClock.now
        session.aim(at: CGPoint(x: 200, y: 200), in: rect, time: start)
        #expect(session.inputs(through: start).count == 1)
        #expect(session.lastFrame == start)

        let at48 = start + .milliseconds(48)
        let samples48 = session.inputs(through: at48)
        #expect(samples48.count == 1 && samples48.first?.1.spraying == true)

        let at98 = at48 + .milliseconds(50)
        let samples50 = session.inputs(through: at98)
        #expect(samples50.count == 1 && samples50.first?.1.spraying == true)

        let at149 = at98 + .milliseconds(51)
        #expect(session.inputs(through: at149).isEmpty)

        let at165 = at149 + .milliseconds(16)
        let resumed = session.inputs(through: at165)
        #expect(resumed.count == 1 && resumed.first?.1.spraying == true)
        #expect(session.lastFrame == at165)

        session.stop()
        #expect(session.lastFrame == nil)
    }

    @Test func stationarySprayStartsAt150msAndMovingAgainRestartsTheWait() {
        let session = VirtualStreetSession(), rect = CGRect(x: 0, y: 0, width: 400, height: 400)
        let start = ContinuousClock.now
        session.aim(at: .init(x: 100, y: 200), in: rect, time: start)
        _ = session.inputs(through: start)
        for (ms, x) in [(16, 120), (192, 140)] {
            let moved = start + .milliseconds(ms)
            session.aim(at: .init(x: x, y: 200), in: rect, time: moved)
            #expect(session.inputs(through: moved).count == 1)
            for offset in [32, 64, 96, 128, 149] {
                #expect(session.inputs(through: moved + .milliseconds(offset)).isEmpty)
            }
            for offset in [150, 166] {
                let samples = session.inputs(through: moved + .milliseconds(offset))
                #expect(samples.count == 1 && samples.first?.1.spraying == true)
            }
        }
        let lifted = start + .milliseconds(370)
        session.endAim(at: .init(x: 140, y: 200), in: rect, time: lifted)
        #expect(session.inputs(through: lifted).last?.1.spraying == false)
        for frame in 1...20 {
            #expect(!session.inputs(through: lifted + .milliseconds(frame * 16)).contains { $0.1.spraying })
        }
    }

    @Test func stalledFrameBeforeQueuedDetourPreservesDabsAndDeposition() async throws {
        let rect = CGRect(x: 0, y: 0, width: 400, height: 400)
        func stroke(stalled: Bool) async throws -> [MarkF] {
            let session = VirtualStreetSession(), wall = VirtualWall()
            let engine = await wall.engine
            engine.shakeWithImpulse(impulseBps: 10_000)
            let start = ContinuousClock.now
            var previous = start
            func deliver(at ms: Int) async throws {
                for (time, input) in session.inputs(through: start + .milliseconds(ms)) {
                    let end = max(time, previous)
                    _ = try await wall.tick(input, dt: Float((end - previous).secondsValue),
                                            previousRevision: nil, previousView: nil)
                    previous = end
                }
            }
            for (ms, x) in [(0, 100), (16, 150)] {
                session.aim(at: .init(x: x, y: 200), in: rect, time: start + .milliseconds(ms))
                try await deliver(at: ms)
            }
            if stalled { try await deliver(at: 216) }
            for (ms, x, y) in [(56, 150, 140), (96, 180, 100), (136, 220, 100), (176, 250, 140), (216, 250, 200)] {
                session.aim(at: .init(x: x, y: y), in: rect, time: start + .milliseconds(ms))
                if !stalled { try await deliver(at: ms) }
            }
            session.releaseAim(time: start + .milliseconds(216))
            try await deliver(at: 232)
            return engine.canvasSnapshot().strokes.flatMap(\.marks).filter { $0.kind == .dab }
        }
        let reference = try await stroke(stalled: false)
        let delayed = try await stroke(stalled: true)
        func beforeStall(_ marks: [MarkF]) -> Int {
            marks.filter { abs($0.uM + 0.25) < 0.002 && abs($0.vM) < 0.002 }.reduce(0) { $0 + Int($1.flowBps) }
        }
        let baseline = beforeStall(reference)
        #expect(baseline > 0)
        #expect(beforeStall(delayed) == baseline)
        #expect(reference.count { $0.vM > 0.3 } > 10)
        #expect(delayed == reference)
    }

    @Test func restingAfterMovementBuildsPaintAndDripsAcrossSuccessiveFrames() async throws {
        let session = VirtualStreetSession(), wall = VirtualWall()
        session.can.distanceMm = 100
        let engine = await wall.engine
        engine.shakeWithImpulse(impulseBps: 10_000)
        let rect = CGRect(x: 0, y: 0, width: 400, height: 400)
        let start = ContinuousClock.now, moved = start + .milliseconds(20)
        var previous = start
        func tick(at time: ContinuousClock.Instant) async throws -> Int {
            let inputs = session.inputs(through: time)
            for (instant, input) in inputs {
                _ = try await wall.tick(input, dt: Float((instant - previous).secondsValue),
                                        previousRevision: nil, previousView: nil)
                previous = instant
            }
            return inputs.count
        }
        func film() throws -> (alpha: Int, drips: Int) {
            var alpha = 0
            for patch in try engine.fullPatches().patches {
                for i in stride(from: 3, to: patch.colorRgba.count, by: 4) { alpha += Int(patch.colorRgba[i]) }
            }
            let drips = engine.canvasSnapshot().strokes.flatMap(\.marks).count { $0.kind == .drip }
            return (alpha, drips)
        }
        session.aim(at: CGPoint(x: 160, y: 200), in: rect, time: start)
        _ = try await tick(at: start)
        session.aim(at: CGPoint(x: 200, y: 200), in: rect, time: moved)
        _ = try await tick(at: moved)
        let moving = try film()
        var middle = moving
        for frame in 1...60 {
            let count = try await tick(at: moved + .nanoseconds(frame * 16_666_667))
            #expect(count == (frame >= 9 ? 1 : 0))
            if frame == 30 {
                middle = try film()
                #expect(middle.alpha > moving.alpha && middle.drips > moving.drips)
            }
        }
        let end = try film()
        #expect(end.alpha > middle.alpha && end.drips > middle.drips)
    }

    @Test(arguments: [WallMaterialF.concrete, .brick])
    func realMetalCenterlinesRetainContrastAtCalibratedDistance(_ material: WallMaterialF) async throws {
        let session = VirtualStreetSession()
        #expect(session.can.distanceMm == 200)
        session.can.material = material
        let sink = WallProbe()
        let surface = try StreetWallSurface()
        sink.surface = surface
        let run = Task { try await session.run(surface: sink, sensory: sink) }
        defer { session.stop(); run.cancel() }
        try await until { sink.frame != nil }
        let size = CGSize(width: 402, height: 402)
        let rect = CGRect(origin: .zero, size: size)
        let before = try surface.capture(size: size)
        let bare = try #require(before.dataProvider?.data) as Data
        var row = 0
        // Measured lower bounds for white matte at 200 mm, in RGB8 levels (minimum and median).
        let references: [(SprayCapF, [Int], [Int])] = material == .brick ? [
            (.nyFat, [75, 26, 12], [85, 40, 23]), (.skinny, [38, 10, 7], [60, 18, 15]),
            (.calligraphy, [23, 8, 5], [34, 17, 10]), (.needle, [12, 4, 2], [24, 9, 3])
        ] : [
            (.nyFat, [60, 16, 8], [70, 20, 10]), (.skinny, [23, 6, 4], [30, 8, 5]),
            (.calligraphy, [12, 3, 2], [16, 5, 3]), (.needle, [7, 3, 2], [10, 4, 3])
        ]
        for (cap, minimum, median) in references {
            session.can.cap = cap
            for (index, speed) in [250, 700, 1500].enumerated() {
                session.shake(impulseBps: 10_000)
                let y = 36 + row * 30
                let start = ContinuousClock.now + .milliseconds(20)
                let duration = 280.0 / Double(speed)
                let count = Int(ceil(duration * 120))
                for i in 0...count {
                    let t = Double(i) / Double(count)
                    session.aim(at: CGPoint(x: 60 + 280 * t, y: Double(y)), in: rect, time: start + .seconds(t * duration))
                }
                session.endAim(at: CGPoint(x: 340, y: y), in: rect, time: start + .seconds(duration))
                row += 1
                try await until { sink.completedStrokes == row }
                let image = try surface.capture(size: size)
                let painted = try #require(image.dataProvider?.data) as Data
                let deltas = (65..<335).map { x in
                    let i = y * image.bytesPerRow + x * 4
                    return (0..<3).map { abs(Int(painted[i+$0]) - Int(bare[i+$0])) }.max() ?? 0
                }
                let sorted = deltas.sorted()
                print("Metal RGB8", material, cap, speed, sorted[0], sorted[sorted.count / 2])
                #expect(sorted[0] >= minimum[index], "中心線の最小差 \(cap) \(speed)")
                #expect(sorted[sorted.count / 2] >= median[index], "中心線の中央値 \(cap) \(speed)")
            }
        }
    }

    @Test func rejectedTickKeepsTheLoopAliveAndUndoPublishes() async throws {
        let session = VirtualStreetSession(), sink = WallProbe()
        var errors = 0
        let run = Task { try await session.run(surface: sink, sensory: sink) { _ in errors += 1 } }
        defer { session.stop(); run.cancel() }
        try await until { sink.frame != nil }
        session.can.spraying = true
        try await until { session.canUndo }
        session.can.spraying = false
        session.can.pressurePercent = .nan
        try await until { errors == 1 }
        #expect(session.isRunning)
        try await session.edit(.undo)
        session.can.pressurePercent = 100
        try await until { session.canRedo && sink.frame?.view == nil }
        #expect(errors == 1)
        try await session.edit(.redo)
        try await until { session.canUndo && sink.frame?.view != nil }
    }

    @Test func saveImmediatelyAfterLiftingIncludesTheLastTouch() async throws {
        let id = UUID()
        defer { removeSimulation(id) }
        let store = try await simulation(id)
        let session = VirtualStreetSession(), sink = WallProbe()
        let run = Task { try await session.run(surface: sink, sensory: sink) }
        defer { session.stop(); run.cancel() }
        try await until { sink.frame != nil }
        let rect = CGRect(x: 0, y: 0, width: 400, height: 400)
        let start = ContinuousClock.now
        session.aim(at: .init(x: 80, y: 200), in: rect, time: start)
        session.endAim(at: .init(x: 320, y: 200), in: rect, time: start + .milliseconds(60))
        let saved = try await session.save(title: "終点", to: store)
        let work = try await store.savedWork(id: saved.id)
        #expect(work.info().strokeCount == 1)
        let complete = try work.wallReplayFrame(workId: saved.id, tMs: .max)
        let view = try #require(complete.view)
        #expect(view.minUM < -0.55 && view.minUM + view.widthM > 0.55)
        #expect(sink.completedStrokes == 1)
    }

    @Test func rewardSlotsRestoreTheSameCanAndAStaleSourceCannotStopFeedback() async throws {
        let ink = RewardF(id: 1, kind: .ink, title: "紫", finish: .uvNight, cap: .needle, color: .init(r: 120, g: 20, b: 250, a: 255))
        let cap = RewardF(id: 34, kind: .cap, title: "平筆", finish: .gloss, cap: .calligraphy, color: .init(r: 4, g: 5, b: 6, a: 255))
        let locker = LockerF(collectorId: "local", items: [ink, cap].map { LockerItemF(reward: $0, source: "sample", equipped: true) })
        for order in [[cap, ink], [ink, cap]] {
            let current = SprayStudio()
            for reward in order { try await current.equip(reward) }
            let reopened = SprayStudio()
            try await reopened.restore(from: locker)
            for studio in [current, reopened] {
                #expect(studio.virtual.can.cap == cap.cap && studio.virtual.can.customColor == ink.color && studio.finish == ink.finish)
                #expect(studio.sensory.feedback === studio.camera.model.feedback)
            }
        }
        let audio = FeedbackProbe()
        let shared = SensoryCoordinator(audio: audio, haptics: FeedbackProbe(), events: NotificationCenter())
        var arResets = 0
        shared.activate(for: .ar) { arResets += 1 }
        shared.activate(for: .virtual) {}
        shared.deactivate(for: .ar)
        #expect(arResets == 1 && shared.isRunning && shared.source == .virtual)
        shared.deactivate(for: .virtual)
        #expect(!shared.isRunning)
    }

    @Test func manualStreetSelectionDiscardsPendingReplayAndDrop() {
        var selection = StreetSelection()
        let target = StreetTarget(workId: "berlin-piece", openDropSheet: true, startReplay: true)
        selection.select(target)
        #expect(selection.takeTarget(for: "tokyo-piece") == nil)
        selection.select("london-piece")
        #expect(selection.workId == "london-piece" && selection.pendingTarget == nil)
        selection.select(target.workId)
        #expect(selection.takeTarget(for: target.workId) == nil)
        selection.select(target)
        #expect(selection.takeTarget(for: target.workId) == target)
        #expect(selection.takeTarget(for: target.workId) == nil)
    }

    @Test func streetTargetFindsDropBeyondFirstFeedPage() async throws {
        let id = UUID()
        defer { removeSimulation(id) }
        let directory = URL.applicationSupportDirectory.appending(path: "StreetSimulation").appending(path: id.uuidString)
        let repo = try StreetRepository(store: LocalStreetStore(directory: directory))
        let target = CatalogWall.featuredWork
        let bytes = try repo.showcaseCanvas(workId: target)
        for i in 0..<101 {
            let work = "a-local-\(i)"
            try repo.registerDraft(workId: work, bytes: bytes)
            try repo.publish(workId: work, spotId: nil)
        }
        let store = try await simulation(id)
        #expect(!store.globalFeed.contains { $0.workId == target })
        let nav = StreetNavigation()
        nav.tab = .map
        nav.streetTarget = StreetTarget(workId: target, openDropSheet: true)
        #expect(nav.tab == .street)
        let item = try await store.resolveFeedItem(target)
        let gallery = StreetGallery()
        try await gallery.load(item: item, store: store)
        #expect(gallery.exhibit?.item.workId == target && gallery.exhibit?.drop != nil)
    }

    @Test func wallAlignmentSurvivesRelaunchByWorkAndRetryResetsOnRecovery() async throws {
        let id = UUID()
        defer { removeSimulation(id) }
        let store = try await simulation(id)
        let saved = StreetAlignment(horizontal: 0.125, vertical: -0.25, degrees: 90)
        store.confirm(saved, for: "tokyo-piece")
        let reopened = try await simulation(id)
        #expect(reopened.alignment(for: "tokyo-piece") == saved)
        #expect(reopened.alignment(for: "london-piece") == StreetAlignment())
        let frame = CanvasFrameF(origin: .init(x: 1, y: 2, z: 3), axisU: .init(x: 1, y: 0, z: 0),
                                 axisV: .init(x: 0, y: 1, z: 0), normal: .init(x: 0, y: 0, z: 1))
        let result = saved.apply(to: frame)
        #expect(result.origin == Vec3F(x: 1.125, y: 1.75, z: 3) && result.normal == frame.normal)
        #expect(abs(result.axisU.y - 1) < 0.0001 && abs(result.axisV.x + 1) < 0.0001)
        var retry = ARFrameRetry()
        let firstFailure = retry.failed(at: 1)
        #expect(firstFailure)
        #expect(!retry.allows(1.04) && retry.allows(1.05))
        let secondFailure = retry.failed(at: 1.05)
        #expect(!secondFailure && !retry.allows(1.14))
        retry = ARFrameRetry()
        #expect(retry.allows(1.14))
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
        #expect(can.flareCone == previewFlareCone(cap: .nyFat, distanceMm: 200, tiltMdeg: 25_000))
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
            // 意図的に30 fpsの一枠より遅い取得にし、追いつき処理に新しい映像が届くことを検査する。
            if captures > 0 { try await Task.sleep(for: .milliseconds(80)) }
            captures += 1
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return try #require(UIGraphicsImageRenderer(size: CGSize(width: 540, height: 960), format: format).image { ctx in
                (captures == 2 ? frame : UIColor.systemTeal).setFill()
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
        try await until(timeout: .seconds(60)) { captures >= 3 || recordingError != nil }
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
        let decoder = AVAssetImageGenerator(asset: asset)
        decoder.requestedTimeToleranceBefore = .zero
        decoder.requestedTimeToleranceAfter = .zero
        let decoded = try await decoder.image(at: .zero).image
        #expect(decoded.width == 1080 && decoded.height == 1920)
        let end = CMTimeSubtract(try await asset.load(.duration), CMTime(value: 1, timescale: 30))
        let final = try await decoder.image(at: end).image
        let firstColor = try pixel(decoded, at: CGPoint(x: 540, y: 960))
        let lastColor = try pixel(final, at: CGPoint(x: 540, y: 960))
        #expect(firstColor[0] > firstColor[2] && lastColor[2] > lastColor[0])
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
