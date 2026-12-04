import CoreGraphics
import Foundation
import Observation

/// Wall Renderer は一世代の全層・両面を一括適用する。失敗時は throw で全面同期を要求する。
@MainActor
protocol WallSurfaceSink: AnyObject {
    /// snapshot があれば壁全体を置換する。毎フレームの調光・時刻は frame から読む。
    func present(_ frame: FrameOutputF, replacingWith snapshot: CanvasSurfaceF?) throws
    /// replacesSurface の世代では前の画素をすべて消してから再構築する。
    func present(_ replay: WallReplayFrameF, replacesSurface: Bool, material: WallMaterialF, lighting: LightingMixF) throws
}

@MainActor
protocol SensoryOutputSink: AnyObject {
    func start(onImpulse: @escaping (UInt16) -> Void, onReset: @escaping () -> Void)
    func play(_ audio: AudioSensoryF, sharpness: Float)
    func stop()
}

private enum VirtualInk: Equatable, Sendable {
    case palette(SprayColorF), custom(ColorF)
}

struct VirtualCanInput: Sendable {
    var material: WallMaterialF = .concrete
    var lighting = StreetLightingPreset.day
    var distanceMm = 300
    var tiltDegrees = 0.0
    var pressurePercent = 100.0
    var cap: SprayCapF = .nyFat
    var color: SprayColorF = .white { didSet { customColor = nil } }
    var customColor: ColorF?
    fileprivate var ink: VirtualInk { customColor.map(VirtualInk.custom) ?? .palette(color) }
    var mode: SprayModeF = .real
    var spraying = false
    fileprivate var u: Float = 0
    fileprivate var v: Float = 0
    fileprivate var distance: UInt32 { UInt32(min(max(distanceMm, 100), 600)) }
    fileprivate var tilt: Int32 { Int32((min(max(tiltDegrees, -60), 60) * 1000).rounded()) }

    /// 画面上で表示した壁の矩形（余白を除く）を、幅 2 m・高さ 2 m の垂直面へ写す。
    mutating func aim(at point: CGPoint, in wallRect: CGRect) {
        guard wallRect.width > 0, wallRect.height > 0,
              point.x.isFinite, point.y.isFinite, wallRect.contains(point) else {
            spraying = false
            return
        }
        let wall = WallWindow.virtual
        u = wall.minU + Float((point.x - wallRect.minX) / wallRect.width) * (wall.maxU - wall.minU)
        v = wall.maxV - Float((point.y - wallRect.minY) / wallRect.height) * (wall.maxV - wall.minV)
    }
}

enum VirtualLayerEdit: Sendable {
    case add(RoleF, FinishF), select(LayerId), finish(FinishF), remove(LayerId)
    case visible(LayerId, Bool), move(LayerId, UInt8)
    case undo, redo, clear
}

extension Engine {
    func applyLayerEdit(_ operation: VirtualLayerEdit) throws {
        switch operation {
        case let .add(role, finish):
            _ = try addLayer(role: role, finish: finish)
        case let .select(id):
            try selectLayer(id: id)
        case let .finish(finish):
            let layers = layers()
            let selected = selectedLayer()
            if let layer = layers.first(where: { $0.id == selected && $0.finish == finish })
                ?? layers.last(where: { $0.finish == finish }) {
                try selectLayer(id: layer.id)
            } else {
                _ = try addLayer(role: .accent, finish: finish)
            }
        case let .remove(id): try removeLayer(id: id)
        case let .visible(id, visible): try setLayerVisible(id: id, visible: visible)
        case let .move(id, index): try moveLayer(id: id, index: index)
        case .undo: _ = try undo()
        case .redo: _ = try redo()
        case .clear: try clear()
        }
    }
}

/// 入力、層選択、tick、保存を同じ直列 executor で扱う。
private actor VirtualWall {
    let engine = Engine()
    private var locked = false
    private var appliedInk: VirtualInk?
    private var layers: [LayerF]

    init() {
        layers = engine.layers()
    }

    func edit(_ operation: VirtualLayerEdit, can: VirtualCanInput) throws -> (layers: [LayerF], selected: LayerId?) {
        if !locked { try lock(using: frameInput(can, dt: 0)) }
        try engine.applyLayerEdit(operation)
        layers = engine.layers()
        return (layers, engine.selectedLayer())
    }

    private func frameInput(_ can: VirtualCanInput, dt: Float) throws -> FrameInputF {
        guard can.pressurePercent.isFinite, can.tiltDegrees.isFinite else { throw CoreError.InvalidInput }
        let position = Vec3F(x: can.u, y: can.v, z: Float(can.distance) / 1000)
        let selected = engine.selectedLayer()
        let layer = layers.first { $0.id == selected }
        return FrameInputF(
            cameraPosition: position, rayOrigin: position, rayDir: Vec3F(x: 0, y: 0, z: -1),
            planeUpserts: [], planeRemovals: [], lidarCenterDepthM: nil, tracking: .normal,
            spraying: can.spraying && layer != nil, dtSeconds: dt,
            pressureBps: UInt16((min(max(can.pressurePercent, 0), 100) * 100).rounded()),
            tiltMdeg: can.tilt,
            material: can.material, cap: can.cap, finish: layer?.finish ?? .matte, layerId: layer?.id ?? 1,
            ambientLux: can.lighting.ambientLux, sunElevationMdeg: can.lighting.sunElevationMdeg)
    }

    private func lock(using input: FrameInputF) throws {
        var setup = input
        setup.spraying = false
        setup.dtSeconds = 0
        setup.planeUpserts = [PlaneObservationF(
            id: 1, center: Vec3F(x: 0, y: 0, z: 0), normal: Vec3F(x: 0, y: 0, z: 1),
            axisU: Vec3F(x: 1, y: 0, z: 0), halfExtentU: 1, halfExtentV: 1)]
        _ = try engine.tick(input: setup)
        guard engine.lockWall(id: 1) != nil else { throw CoreError.NoWallLocked }
        locked = true
    }

    func tick(_ can: VirtualCanInput, dt: Float, previousRevision: UInt64?, previousView: WallViewF?) throws
        -> (FrameOutputF, CanvasSurfaceF?) {
        let input = try frameInput(can, dt: dt)
        if !locked { try lock(using: input) }
        if engine.mode() != can.mode { engine.setMode(mode: can.mode) }
        if appliedInk != can.ink {
            switch can.ink {
            case let .palette(color): engine.setColor(color: color)
            case let .custom(color): try engine.setSprayColorRgb(color: color)
            }
            appliedInk = can.ink
        }
        let frame = try engine.tick(input: input)
        if let previousRevision, !frame.resetSurface, frame.baseRevision <= previousRevision,
           previousRevision <= frame.revision, frame.view == previousView {
            return (frame, nil)
        }
        return (frame, try engine.fullPatches())
    }

    func canvas(title: String) throws -> Data {
        try engine.setTitle(title: title)
        return try engine.serializeCanvas()
    }
}

@MainActor
@Observable
final class VirtualStreetSession {
    var can = VirtualCanInput() {
        didSet { if !isRunning { updatePreview() } }
    }
    private(set) var layers: [LayerF]
    private(set) var selectedLayerId: LayerId?
    var selectedLayer: LayerId? { selectedLayerId }
    private(set) var flareCone: FlareConeF?
    private(set) var isRunning = false
    private(set) var shakePercent = 0
    private(set) var canUndo = false
    private(set) var canRedo = false

    private let wall: VirtualWall
    @ObservationIgnored private var connection: UUID?
    @ObservationIgnored private var pointer: (point: CGPoint, rect: CGRect)?
    @ObservationIgnored private weak var output: (any SensoryOutputSink)?

    init() {
        let wall = VirtualWall()
        self.wall = wall
        layers = wall.engine.layers()
        selectedLayerId = wall.engine.selectedLayer()
        updatePreview()
    }

    private func updatePreview() {
        flareCone = can.tiltDegrees.isFinite
            ? previewFlareCone(cap: can.cap, distanceMm: can.distance, tiltMdeg: can.tilt)
            : nil
    }

    func shake() { wall.engine.shake() }

    func aim(at point: CGPoint, in rect: CGRect) {
        pointer = (point, rect)
        let inside = rect.contains(point)
        if can.spraying != inside { can.spraying = inside }
    }

    func shake(impulseBps: UInt16) {
        wall.engine.shakeWithImpulse(impulseBps: impulseBps)
    }

    func edit(_ operation: VirtualLayerEdit) async throws {
        let state = try await wall.edit(operation, can: can)
        layers = state.layers
        selectedLayerId = state.selected
    }

    func equip(_ reward: RewardF) async throws {
        can.spraying = false
        try await edit(.finish(reward.finish))
        can.cap = reward.cap
        can.customColor = reward.color
    }

    /// 画面の .task から実行する。処理が遅れた場合は追いつき用の tick を積まない。
    func run(surface: any WallSurfaceSink, sensory: any SensoryOutputSink = StreetSensoryOutput()) async throws {
        stop()
        let id = UUID()
        connection = id
        output = sensory
        isRunning = true
        let activity = StreetActivityObserver { [weak self] in self?.stop() }
        defer { withExtendedLifetime(activity) {} }
        defer { if connection == id { stop() } }
        let clock = ContinuousClock()
        var previous = clock.now
        var revision: UInt64?
        var view: WallViewF?
        var startSensory = true
        while connection == id {
            try Task.checkCancellation()
            let start = clock.now
            var input = can
            if let pointer { input.aim(at: pointer.point, in: pointer.rect) }
            let (frame, snapshot) = try await wall.tick(
                input, dt: Float(previous.duration(to: start).secondsValue),
                previousRevision: revision, previousView: view)
            guard connection == id else { return }
            try Task.checkCancellation()
            do {
                try surface.present(frame, replacingWith: snapshot)
                revision = frame.revision
                view = frame.view
                if flareCone != frame.flareCone { flareCone = frame.flareCone }
                if selectedLayerId != frame.selectedLayerId { selectedLayerId = frame.selectedLayerId }
                if layers != frame.layers { layers = frame.layers }
                let charge = Int((frame.spray.shakeLevel * 100).rounded())
                if charge != shakePercent { shakePercent = charge }
                let undo = wall.engine.canUndo(), redo = wall.engine.canRedo()
                if canUndo != undo { canUndo = undo }
                if canRedo != redo { canRedo = redo }
                if startSensory {
                    sensory.start(onImpulse: { [weak self] in self?.shake(impulseBps: $0) }, onReset: { [weak self] in
                        self?.can.spraying = false
                        self?.wall.engine.stopSensory()
                    })
                    startSensory = false
                }
                sensory.play(frame.audio, sharpness: frame.spray.density)
            } catch {
                // 拒否された差分を破棄し、次の tick と不可分な全面同期を取得する。
                sensory.stop()
                startSensory = true
                if snapshot != nil { throw error }
                revision = nil
            }
            previous = start
            try await clock.sleep(until: start + .nanoseconds(16_666_667))
        }
    }

    func stop() {
        connection = nil
        isRunning = false
        can.spraying = false
        wall.engine.stopSensory()
        output?.stop()
        output = nil
    }

    @discardableResult
    func save(title: String, to store: StreetAppStore) async throws -> LocalWorkRecord {
        let bytes = try await wall.canvas(title: title)
        return try store.saveDraft(bytes: bytes, title: title)
    }
}

extension Duration {
    var secondsValue: Double {
        let parts = components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }
}
