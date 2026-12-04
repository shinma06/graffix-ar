import Foundation
import Observation

typealias WallReplayAdvance = @Sendable (UInt32) throws -> (frame: WallReplayFrameF, replacesSurface: Bool)

private actor WallReplayDecoder {
    private let snapshot: @Sendable (UInt32) throws -> WallReplayFrameF
    private let advance: WallReplayAdvance

    init(work: SavedWork, id: WorkId, advanceTo: WallReplayAdvance?) {
        snapshot = { try work.wallReplayFrame(workId: id, tMs: $0) }
        if let advanceTo {
            advance = advanceTo
        } else {
            let player = work.wallReplayPlayer(workId: id)
            advance = {
                let frame = try player.advanceTo(timeMs: $0)
                return (frame, frame.resetSurface)
            }
        }
    }

    func frame(at time: UInt32, needsSnapshot: Bool) throws -> (frame: WallReplayFrameF, replacesSurface: Bool) {
        try Task.checkCancellation()
        let update = try advance(time)
        if update.replacesSurface || !needsSnapshot { return update }
        // advance でカーソルを揃えてから全面を取得。次の差分はこの時刻を基準にできる。
        return (try snapshot(time), true)
    }
}

/// 編集用の Spray Engine と独立した再生時計。デコード中のシークは最新の要求にまとめる。
@MainActor
@Observable
final class WallReplayController {
    enum Speed: UInt32, CaseIterable { case normal = 1, double = 2, quadruple = 4 }

    private(set) var positionMs: UInt32 = 0
    private(set) var durationMs: UInt32 = 0
    private(set) var isPlaying = false
    private(set) var speed = Speed.normal
    private(set) var error: (any Error)?
    var material: WallMaterialF = .concrete { didSet { invalidate() } }
    var lighting: StreetLightingPreset = .day { didSet { invalidate() } }

    private let decoder: WallReplayDecoder
    @ObservationIgnored private weak var surface: (any WallSurfaceSink)?
    @ObservationIgnored private var renderTask: Task<Void, Never>?
    @ObservationIgnored private var activity: StreetActivityObserver?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var needsSnapshot = true
    @ObservationIgnored private var originMs: UInt32 = 0
    @ObservationIgnored private var started = ContinuousClock.now

    init(workId: WorkId, work: SavedWork, surface: any WallSurfaceSink, advanceTo: WallReplayAdvance? = nil) {
        self.surface = surface
        decoder = WallReplayDecoder(work: work, id: workId, advanceTo: advanceTo)
        activity = StreetActivityObserver { [weak self] in self?.pause() }
        invalidate()
    }

    convenience init(workId: WorkId, bytes: Data, surface: any WallSurfaceSink) throws {
        try self.init(workId: workId, work: SavedWork(bytes: bytes), surface: surface)
    }

    func play() {
        guard !isPlaying else { return }
        if durationMs > 0 && originMs >= durationMs { originMs = 0 }
        started = .now
        isPlaying = true
        invalidate()
    }

    func pause() {
        guard isPlaying else { return }
        seek(toMs: playbackTime())
        isPlaying = false
    }

    func togglePlayPause() {
        if isPlaying { pause() } else { play() }
    }

    func setSpeed(_ value: Speed) {
        let time = playbackTime()
        speed = value
        seek(toMs: time)
    }

    func seek(toMs time: UInt32) {
        originMs = time
        started = .now
        invalidate()
    }

    func restart() {
        isPlaying = true
        seek(toMs: 0)
    }

    func close() {
        isPlaying = false
        generation = UUID()
        surface = nil
        activity = nil
        renderTask?.cancel()
        renderTask = nil
    }

    private func playbackTime() -> UInt32 {
        guard isPlaying else { return originMs }
        let elapsed = started.duration(to: .now).secondsValue
        let ms = Double(originMs) + max(0, elapsed) * 1000 * Double(speed.rawValue)
        return UInt32(min(ms, Double(UInt32.max)))
    }

    private func invalidate() {
        generation = UUID()
        guard renderTask == nil, surface != nil else { return }
        error = nil
        renderTask = Task { [weak self, decoder] in
            while !Task.isCancelled {
                guard let id = self?.generation, let time = self?.playbackTime() else { return }
                let start = ContinuousClock.now
                do {
                    let (frame, replacesSurface) = try await decoder.frame(at: time, needsSnapshot: self?.needsSnapshot ?? true)
                    guard !Task.isCancelled else { return }
                    guard let self, let surface = self.surface else { break }
                    guard self.generation == id else { self.needsSnapshot = true; continue }
                    do {
                        try surface.present(frame, replacesSurface: replacesSurface, material: self.material, lighting: self.lighting.mix)
                    } catch where !replacesSurface {
                        self.needsSnapshot = true
                        continue
                    }
                    self.needsSnapshot = false
                    self.positionMs = frame.tMs
                    self.durationMs = frame.durationMs
                    if frame.complete { self.isPlaying = false }
                    guard self.isPlaying else {
                        self.originMs = frame.tMs
                        break
                    }
                } catch {
                    self?.needsSnapshot = true
                    guard self?.generation == id else { continue }
                    self?.error = error
                    self?.isPlaying = false
                    break
                }
                try? await ContinuousClock().sleep(until: start + .milliseconds(16))
            }
            self?.renderTask = nil
        }
    }
}
