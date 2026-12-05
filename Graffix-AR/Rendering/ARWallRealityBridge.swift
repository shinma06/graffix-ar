import ARKit
import CoreVideo
import RealityKit
import simd
import os

/// The pixel buffer and both Core Video texture views must live through the last GPU read.
private final class CameraPlanes: @unchecked Sendable {
    let image: CVPixelBuffer
    let y, cbcr: CVMetalTexture

    init(image: CVPixelBuffer, y: CVMetalTexture, cbcr: CVMetalTexture) {
        self.image = image
        self.y = y
        self.cbcr = cbcr
    }
}

struct WallCameraSample {
    private let planes: CameraPlanes
    let luma, chroma: MTLTexture
    let cameraFromUV: simd_float4x4
    let calibration: SIMD4<Float>
    let eye: SIMD3<Float>
    let kelvin: Float

    init?(frame: ARFrame, view: WallViewF, cache: CVMetalTextureCache) {
        let image = frame.capturedImage
        guard CVPixelBufferGetPlaneCount(image) == 2 else { return nil }
        func plane(_ index: Int, _ format: MTLPixelFormat) -> CVMetalTexture? {
            var result: CVMetalTexture?
            let status = CVMetalTextureCacheCreateTextureFromImage(
                nil, cache, image, nil, format, CVPixelBufferGetWidthOfPlane(image, index),
                CVPixelBufferGetHeightOfPlane(image, index), index, &result)
            return status == kCVReturnSuccess ? result : nil
        }
        guard let y = plane(0, .r8Unorm), let cbcr = plane(1, .rg8Unorm),
              let luma = CVMetalTextureGetTexture(y), let chroma = CVMetalTextureGetTexture(cbcr) else { return nil }
        self.planes = CameraPlanes(image: image, y: y, cbcr: cbcr)
        self.luma = luma
        self.chroma = chroma
        let basis = view.frame
        let u = basis.axisU.simd, v = basis.axisV.simd
        let origin = basis.origin.simd + view.minUM * u + (view.minVM + view.heightM) * v
        let worldFromUV = simd_float4x4(columns: (SIMD4(u * view.widthM, 0), SIMD4(-v * view.heightM, 0),
                                                  SIMD4(basis.normal.simd, 0), SIMD4(origin, 1)))
        cameraFromUV = frame.camera.transform.inverse * worldFromUV
        let k = frame.camera.intrinsics
        let w = Float(frame.camera.imageResolution.width), h = Float(frame.camera.imageResolution.height)
        calibration = SIMD4(k.columns.0.x / w, k.columns.1.y / h, k.columns.2.x / w, k.columns.2.y / h)
        let center = worldFromUV * SIMD4<Float>(0.5, 0.5, 0, 1)
        let delta = frame.camera.transform.columns.3 - center
        let direction = SIMD3(delta.x, delta.y, delta.z)
        eye = SIMD3(simd_dot(direction, u), simd_dot(direction, v), max(0.001, simd_dot(direction, basis.normal.simd)))
        kelvin = frame.lightEstimate.map { Float($0.ambientColorTemperature) } ?? 6500
    }

    func retainPlanes(until command: MTLCommandBuffer) {
        command.addCompletedHandler { [planes] _ in withExtendedLifetime(planes) {} }
    }
}

private extension Vec3F {
    var simd: SIMD3<Float> { SIMD3(x, y, z) }
}

@MainActor
final class ARWallRealityBridge {
    enum PeopleOcclusion {
        case withDepth, silhouette, unavailable
    }

    static func configurePeopleOcclusion(_ config: ARWorldTrackingConfiguration) -> PeopleOcclusion {
        #if targetEnvironment(simulator)
        return .unavailable
        #else
        let (mode, semantics) = selectOcclusion(keeping: config.frameSemantics,
                                                supports: ARWorldTrackingConfiguration.supportsFrameSemantics)
        config.frameSemantics = semantics
        return mode
        #endif
    }

    static func selectOcclusion(keeping requested: ARConfiguration.FrameSemantics,
                                supports: (ARConfiguration.FrameSemantics) -> Bool)
        -> (PeopleOcclusion, ARConfiguration.FrameSemantics) {
        let sceneDepth: ARConfiguration.FrameSemantics = [.sceneDepth, .smoothedSceneDepth]
        for (semantics, mode): (ARConfiguration.FrameSemantics, PeopleOcclusion) in [
            (.personSegmentationWithDepth, .withDepth), (.personSegmentation, .silhouette)
        ] {
            // Keep LiDAR when the combination is supported. On other hardware prefer
            // foreground-aware person depth, then silhouette, preserving unrelated semantics.
            for base in [requested, requested.subtracting(sceneDepth)] {
                let combined = base.union(semantics)
                if supports(combined) {
                    return (mode, combined)
                }
            }
        }
        return (.unavailable, requested)
    }

    private weak var arView: ARView?
    private let renderer: PhotorealWallRenderer
    private var cache: CVMetalTextureCache?
    private let anchor = AnchorEntity(world: matrix_identity_float4x4)
    private var lastFrameID: UInt64?
    private var placement: WallViewF?
    private var output: LowLevelTexture?
    private var inFlight: MTLCommandBuffer?
    private var appearance = WallAppearance(wallStyle: .concrete,
                                             lighting: computeLightingState(ambientLux: 500, sunElevationMdeg: 0))
    private let log = Logger(subsystem: "GraffixAR", category: "Wall Renderer")

    init?(arView: ARView, using supplied: PhotorealWallRenderer? = nil) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let renderer = supplied ?? (try? PhotorealWallRenderer(device: device)) else {
            return nil
        }
        self.arView = arView
        self.renderer = renderer
        CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
    }

    var showsPaint: Bool { !renderer.surface.visibleTiles.isEmpty }

    func hide() {
        anchor.removeFromParent()
        placement = nil
        output = nil
    }

    func displayArtwork(_ surface: StreetWallSurface, on frame: CanvasFrameF, light: LightingMixF?) {
        appearance = surface.appearance
        if let light { appearance.lighting = light }
        do { try present(on: frame) }
        catch { log.error("作品を壁に表示できませんでした: \(error.localizedDescription)") }
    }

    func update(_ frame: FrameOutputF, engine: Engine) {
        guard arView?.window != nil, UIApplication.shared.applicationState == .active,
              lastFrameID.map({ frame.frameId > $0 }) ?? true else {
            renderer.surface.invalidate()
            return
        }
        lastFrameID = frame.frameId
        do {
            try renderer.surface.apply(frame, fullResync: engine.fullPatches)
            appearance.wallStyle = frame.material
            appearance.lighting = frame.lighting
            appearance.canvasMs = frame.canvasMs
            try present()
        } catch {
            log.error("壁の差分を反映できませんでした: \(error.localizedDescription)")
        }
    }

    func refresh(engine: Engine) {
        do {
            try renderer.surface.replace(with: engine.fullPatches())
            try present()
        } catch {
            log.error("壁を再取得できませんでした: \(error.localizedDescription)")
        }
    }

    private func present(on frame: CanvasFrameF? = nil) throws {
        guard let arView, var view = renderer.surface.currentView else {
            hide()
            return
        }
        if let frame { view.frame = frame }
        if view != placement {
            let texture = try LowLevelTexture(descriptor: .init(pixelFormat: PhotorealWallRenderer.outputFormat,
                                                                width: Int(view.widthPx), height: Int(view.heightPx),
                                                                textureUsage: [.renderTarget, .shaderRead]))
            var material = UnlitMaterial(applyPostProcessToneMap: false)
            material.color = .init(tint: StreetTheme.wallMaterialTint, texture: .init(try TextureResource(from: texture)))
            material.blending = .transparent(opacity: 1.0)
            let entity = ModelEntity(mesh: .generatePlane(width: view.widthM, depth: view.heightM), materials: [material])
            let basis = view.frame, u = basis.axisU.simd, v = basis.axisV.simd, n = basis.normal.simd
            let center = basis.origin.simd + u * (view.minUM + view.widthM / 2) + v * (view.minVM + view.heightM / 2)
            entity.transform = Transform(matrix: simd_float4x4(columns: (SIMD4(u, 0), SIMD4(n, 0),
                                                                         SIMD4(-v, 0), SIMD4(center, 1))))
            anchor.children.removeAll()
            anchor.addChild(entity)
            if anchor.scene == nil { arView.scene.addAnchor(anchor) }
            output = texture
            placement = view
        } else if let inFlight, inFlight.status.rawValue < MTLCommandBufferStatus.completed.rawValue {
            return
        }
        guard let output, let command = renderer.queue.makeCommandBuffer() else { throw WallRenderError.metalUnavailable }
        let camera = arView.session.currentFrame.flatMap { frame in
            cache.flatMap { WallCameraSample(frame: frame, view: view, cache: $0) }
        }
        appearance.reduceMotion = UIAccessibility.isReduceMotionEnabled
        try renderer.encode(into: output.replace(using: command), on: command, appearance: appearance,
                            camera: camera, live: true)
        renderer.submit(command)
        inFlight = command
    }
}
