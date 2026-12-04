import Metal
import Observation
import UIKit

/// 仮想壁・壁上再生・撮影は同じタイルと表示範囲を参照する。
@MainActor
@Observable
final class StreetWallSurface: WallSurfaceSink {
    let renderer: PhotorealWallRenderer
    let wallWindow: WallWindow?
    private(set) var appearance = WallAppearance(wallStyle: .concrete, lighting: StreetLightingPreset.day.mix)
    @ObservationIgnored private var replayWork: WorkId?

    init(renderer: PhotorealWallRenderer, wallWindow: WallWindow? = .virtual) {
        self.renderer = renderer
        self.wallWindow = wallWindow
    }

    convenience init(wallWindow: WallWindow? = .virtual) throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw WallRenderError.metalUnavailable }
        try self.init(renderer: PhotorealWallRenderer(device: device), wallWindow: wallWindow)
    }

    func setEnvironment(material: WallMaterialF, light: StreetLightingPreset, opacity: UInt16) {
        appearance.wallStyle = material
        appearance.lighting = light.mix
        appearance.opacityBps = opacity
    }

    var canvas: MetalWallCanvasView {
        MetalWallCanvasView(renderer: renderer, appearance: appearance, wallWindow: wallWindow)
    }

    func capture(size: CGSize) throws -> CGImage {
        var style = appearance
        style.reduceMotion = style.reduceMotion || UIAccessibility.isReduceMotionEnabled
        return try renderer.renderOffscreen(size: size, appearance: style, wallWindow: wallWindow)
    }

    func present(_ frame: FrameOutputF, replacingWith snapshot: CanvasSurfaceF?) throws {
        if let snapshot {
            try renderer.surface.replace(with: snapshot)
        } else {
            guard replayWork == nil else { throw WallRenderError.staleSnapshot }
            try renderer.surface.apply(frame) { throw WallRenderError.staleSnapshot }
        }
        replayWork = nil
        appearance.wallStyle = frame.material
        appearance.lighting = frame.lighting
        appearance.canvasMs = frame.canvasMs
    }

    func present(_ replay: WallReplayFrameF, replacesSurface: Bool, material: WallMaterialF, lighting: LightingMixF) throws {
        let store = renderer.surface
        let reset = replacesSurface || replay.resetSurface
        guard reset || replayWork == replay.workId else { throw WallRenderError.staleSnapshot }
        if reset || !replay.patches.isEmpty || replay.layers != store.layers || replay.view != store.currentView {
            // 再生器が返した順に世代を付与する。新しい再生・後方シークは独立した全面から始まる。
            let base = store.lastRevision
            guard reset || base < UInt64.max else { throw WallRenderError.staleSnapshot }
            let revision = reset ? 0 : base + 1
            let patches = replay.patches.map { patch in
                var stamped = patch
                stamped.revision = revision
                return stamped
            }
            let surface = CanvasSurfaceF(revision: revision, view: replay.view, layers: replay.layers, patches: patches)
            if reset {
                try store.replace(with: surface)
            } else {
                try store.apply(surface, baseRevision: base) { throw WallRenderError.staleSnapshot }
            }
        }
        replayWork = replay.workId
        appearance.wallStyle = material
        appearance.lighting = lighting
        appearance.canvasMs = replay.canvasMs
    }
}

extension StreetCaptureService {
    convenience init(surface: StreetWallSurface, size: CGSize) {
        self.init { try surface.capture(size: size) }
    }
}
