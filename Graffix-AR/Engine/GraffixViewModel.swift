import Foundation
import SwiftUI
import UIKit
import os

/// UI-facing state. `Engine` (the UniFFI object) is shared with the AR
/// coordinator, which calls `tick` on the AR session queue; everything on
/// this class runs on the main actor.
@Observable
@MainActor
final class GraffixViewModel {
    let engine: Engine
    /// Supported spray colors / 書き方 presets (casual) / ノズル caps (real),
    /// straight from the core. Labels live in `CoreLabels.swift`.
    let sprayColors: [SprayColorValueF]
    let presets: [BrushPresetF]
    let caps: [SprayCapF]

    // Input to the engine, set by the spray button and read on the AR queue.
    let sprayInput = SprayInput()

    // Core-driven haptics and the 缶振り gesture detector.
    private let haptics: SprayHapticEngine
    let feedback: SensoryCoordinator
    private let motion = CanMotionSensor()

    // Renderer is attached once the ARView exists.
    private(set) var renderer: WallCanvasRenderer?

    // MARK: - UI state

    private(set) var aimedWallID: UInt64?
    private(set) var lockedWallID: UInt64?
    private(set) var wallCount: UInt32 = 0
    private(set) var distanceM: Float?
    private(set) var distanceReliability: Float = 0
    private(set) var lidarFused = false
    private(set) var strokeActive = false
    private(set) var canUndo = false
    private(set) var canRedo = false
    /// Can-shake level 0..1 reported by the core (real mode's かすれ meter).
    private(set) var shakeLevel: Float = 0
    private(set) var flare: FlareConeF?
    private(set) var projectedFlare: [CGPoint] = []
    private(set) var tiltDegrees = 0
    private(set) var trackingWall = false
    private(set) var layers: [LayerF] = []
    private(set) var selectedLayerID: LayerId?

    var sprayMode: SprayModeF = .casual {
        didSet {
            engine.setMode(mode: sprayMode)
            haptics.click()
        }
    }

    var preset: BrushPresetF = .broad {
        didSet {
            engine.setPreset(preset: preset)
            haptics.click()
        }
    }

    var cap: SprayCapF = .nyFat {
        didSet {
            engine.setCap(cap: cap)
            // キャップ交換のクリック感。
            haptics.click()
        }
    }

    var color: SprayColorF = .white {
        didSet { engine.setColor(color: color) }
    }

    var spraying = false {
        didSet { sprayInput.set(spraying) }
    }

    init(engine: Engine) {
        let haptics = SprayHapticEngine()
        self.haptics = haptics
        feedback = SensoryCoordinator(haptics: haptics)
        self.engine = engine
        sprayColors = supportedSprayColors()
        presets = supportedBrushPresets()
        caps = supportedSprayCaps()
        engine.setColor(color: color)
        engine.setMode(mode: sprayMode)
        engine.setPreset(preset: preset)
        engine.setCap(cap: cap)
        motion.onImpulse = { [weak self] impulse in
            guard let self, feedback.source == .ar, feedback.isRunning else { return }
            engine.shakeWithImpulse(impulseBps: impulse)
        }
    }

    func attach(renderer: WallCanvasRenderer) {
        self.renderer = renderer
    }

    func updatePose(tracking: TrackingStateF, tilt: Int32) {
        let lostWall = trackingWall && tracking != .normal
        trackingWall = tracking == .normal
        tiltDegrees = Int(tilt / 1000)
        if lostWall {
            spraying = false
            unlock()
        }
    }

    // MARK: - Status text

    var statusText: String {
        if lockedWallID != nil {
            return strokeActive ? "描画中…" : "壁にロック中 — スプレーを押して描く"
        }
        if aimedWallID != nil {
            return "壁を検出 — 「ロック」で描画面を決定"
        }
        return wallCount > 0 ? "壁にレティクルを合わせてください" : "壁を探しています…"
    }

    var distanceText: String? {
        guard let d = distanceM else { return nil }
        return String(format: "距離 %.1fm", d)
    }

    var canLock: Bool { aimedWallID != nil && lockedWallID == nil }
    var isLocked: Bool { lockedWallID != nil }

    // MARK: - Frame application (called on main actor from the coordinator)

    func apply(frameOutput out: FrameOutputF, inputGeneration: UInt64? = nil) {
        aimedWallID = out.aimedWallId
        lockedWallID = out.lockedWallId
        distanceM = out.distanceM
        distanceReliability = out.distanceReliability
        lidarFused = out.distanceLidarFused
        strokeActive = out.strokeActive
        shakeLevel = out.spray.shakeLevel
        flare = out.flareCone
        layers = out.layers
        selectedLayerID = out.selectedLayerId
        wallCount = engine.wallCount()
        canUndo = engine.canUndo()
        canRedo = engine.canRedo()
        if feedback.source == .ar, inputGeneration == nil || inputGeneration == sprayInput.snapshot.generation {
            feedback.apply(out.audio, sharpness: out.spray.density)
        }
        renderer?.update(out, engine: engine)
        projectedFlare = renderer?.projectedFlare(out) ?? []
    }

    private func renderCanvas() {
        renderer?.requestCanvasRender(engine: engine)
    }

    // MARK: - User actions

    func lockAimed() {
        _ = engine.lockAimed()
    }

    func unlock() {
        resetARFeedback()
        engine.unlock()
    }

    func undo() {
        _ = try? engine.undo()
        renderCanvas()
        canUndo = engine.canUndo()
        canRedo = engine.canRedo()
    }

    func redo() {
        _ = try? engine.redo()
        renderCanvas()
        canUndo = engine.canUndo()
        canRedo = engine.canRedo()
    }

    func clearCanvas() {
        try? engine.clear()
        renderCanvas()
        canUndo = engine.canUndo()
        canRedo = engine.canRedo()
    }

    /// ARView のスナップショット（作品撮影→共有用）。
    func takeSnapshot() async -> UIImage? {
        await renderer?.snapshot()
    }

    // MARK: - 缶を振る (shake detection)

    func resetARFeedback() {
        if feedback.source == .ar { feedback.reset() }
    }

    func startShakeDetection() {
        feedback.activate(for: .ar) { [weak self] in
            self?.sprayInput.invalidate()
            self?.spraying = false
            self?.engine.stopSensory()
        }
        motion.start()
    }

    func stopShakeDetection() {
        motion.stop()
        feedback.deactivate(for: .ar)
    }

}

/// Spray-button state shared between the main actor (UI) and the AR delegate
/// queue (`Engine::tick` input). `Engine` is `Sendable`; this is the only UI
/// bit that crosses threads.
final class SprayInput: Sendable {
    struct Snapshot: Sendable {
        var pressed = false
        var pressureBps: UInt16 = 10_000
        var generation: UInt64 = 0
    }
    private let state = OSAllocatedUnfairLock(initialState: Snapshot())

    func set(_ value: Bool) {
        state.withLock { $0.pressed = value }
    }

    func invalidate() {
        state.withLock {
            $0.pressed = false
            $0.generation &+= 1
        }
    }

    var snapshot: Snapshot { state.withLock { $0 } }
    func setPressure(_ bps: UInt16) { state.withLock { $0.pressureBps = bps } }
    var value: Bool { snapshot.pressed }
}
