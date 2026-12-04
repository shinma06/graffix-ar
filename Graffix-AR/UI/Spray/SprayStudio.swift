import SwiftUI

/// タブを離れても両方の原稿を保ち、表示中の入力元だけを駆動する。
@MainActor @Observable
final class SprayStudio {
    let virtual = VirtualStreetSession()
    let sensory = StreetSensoryOutput()
    let camera = StreetCamera()
    private(set) var surface: StreetWallSurface?
    private(set) var reward: RewardF?
    var light: SceneLightingF = .day {
        didSet { virtual.can.lighting = light.preset }
    }
    var error: String?
    var audio = true {
        didSet { sensory.feedback.audioEnabled = audio; camera.model.feedback.audioEnabled = audio }
    }
    var haptics = true {
        didSet { sensory.feedback.hapticsEnabled = haptics; camera.model.feedback.hapticsEnabled = haptics }
    }

    var layers: [LayerF] { camera.isLive ? camera.model.layers : virtual.layers }
    var selected: LayerId? { camera.isLive ? camera.model.selectedLayerID : virtual.selectedLayerId }
    var finish: FinishF { layers.first { $0.id == selected }?.finish ?? .matte }
    var canUndo: Bool { camera.isLive ? camera.model.canUndo : virtual.canUndo }
    var canRedo: Bool { camera.isLive ? camera.model.canRedo : virtual.canRedo }

    func run() async {
        do {
            if camera.isLive {
                try syncCameraCan()
                camera.model.startShakeDetection()
            } else {
                if surface == nil { surface = try StreetWallSurface() }
                if let surface { try await virtual.run(surface: surface, sensory: sensory) }
            }
        } catch where Task.isCancelled {}
        catch { self.error = error.streetMessage }
    }

    func stop() {
        virtual.stop()
        camera.model.spraying = false
        camera.model.stopShakeDetection()
    }

    func shake() {
        if camera.isLive { camera.model.engine.shake() } else { virtual.shake() }
    }

    func press(_ pressed: Bool) {
        if camera.isLive { camera.model.spraying = pressed && camera.model.trackingWall }
        else { virtual.can.spraying = pressed }
    }

    func edit(_ action: VirtualLayerEdit) async throws {
        press(false)
        if camera.isLive { try camera.model.engine.applyLayerEdit(action) }
        else { try await virtual.edit(action) }
    }

    func perform(_ action: VirtualLayerEdit) async {
        do { try await edit(action) } catch { self.error = error.streetMessage }
    }

    func choose(_ cap: SprayCapF) {
        virtual.can.cap = cap
        if camera.isLive { camera.model.engine.setCap(cap: cap) }
    }

    func choose(_ color: SprayColorF) {
        virtual.can.color = color
        if camera.isLive { camera.model.engine.setColor(color: color) }
    }

    func choose(_ mode: SprayModeF) {
        virtual.can.mode = mode
        if camera.isLive { camera.model.engine.setMode(mode: mode) }
    }

    func pressure(_ percent: Double) {
        virtual.can.pressurePercent = percent
        camera.model.sprayInput.setPressure(UInt16(percent * 100))
    }

    func equip(_ reward: RewardF) async throws {
        try await virtual.equip(reward)
        self.reward = reward
        if camera.isLive {
            try camera.model.engine.applyLayerEdit(.finish(reward.finish))
            try syncCameraCan()
        }
    }

    private func syncCameraCan() throws {
        let can = virtual.can, engine = camera.model.engine
        engine.setCap(cap: can.cap)
        engine.setMode(mode: can.mode)
        if let color = can.customColor { try engine.setSprayColorRgb(color: color) }
        else { engine.setColor(color: can.color) }
        camera.model.sprayInput.setPressure(UInt16(can.pressurePercent * 100))
    }

    func save(title: String, store: StreetAppStore) async throws -> LocalWorkRecord {
        press(false)
        if camera.isLive {
            let engine = camera.model.engine
            try engine.setTitle(title: title)
            return try store.saveDraft(bytes: engine.serializeCanvas(), title: title)
        }
        return try await virtual.save(title: title, to: store)
    }
}
