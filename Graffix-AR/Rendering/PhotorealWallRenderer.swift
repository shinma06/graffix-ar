import CoreGraphics
import Metal
import simd

/// 表示する壁ローカル座標の範囲（m）。上端は +v、右端は +u。
struct WallWindow: Equatable, Sendable {
    let minU, maxU, minV, maxV: Float

    static let virtual = WallWindow(minU: -1, maxU: 1, minV: -1, maxV: 1)

    fileprivate var bounds: SIMD4<Float> { SIMD4(minU, maxV, maxU - minU, maxV - minV) }
}

/// View-independent inputs for Virtual Street Wall, AR and frame capture.
struct WallAppearance {
    var wallStyle: WallMaterialF
    var lighting: LightingMixF
    var canvasMs: UInt32 = 0
    var opacityBps: UInt16 = 10_000
    var reduceMotion = false
    var viewingDirection = SIMD3<Float>(0, 0, 1)
}

/// Field order and alignment match WallUniforms in WallSurfaceShader.metal.
private struct WallUniforms {
    var wallWindow: SIMD4<Float>
    var paintBounds: SIMD4<Float>
    var mix: SIMD4<Float>
    var eyeAndKelvin: SIMD4<Float>
    var mode: SIMD4<UInt32>
    var cameraFromUV: simd_float4x4
    var calibration: SIMD4<Float>
}

@MainActor
final class PhotorealWallRenderer {
    let device: MTLDevice
    let surface: DirtySurfaceTextureStore
    let queue: MTLCommandQueue
    static let outputFormat: MTLPixelFormat = .bgra8Unorm_srgb

    private let backdrop, pigment, horizontal, composite: MTLRenderPipelineState
    // 表示と撮影で頻繁に交互使用する2サイズだけを保持する。
    private var recentTargets: [Targets] = []
    private var readback: MTLTexture?

    init(device: MTLDevice) throws {
        self.device = device
        surface = DirtySurfaceTextureStore(device: device)
        guard let queue = device.makeCommandQueue(),
              let url = Bundle.main.url(forResource: "WallSurfaceShader", withExtension: "metal")
        else { throw WallRenderError.metalUnavailable }
        self.queue = queue
        let library = try device.makeLibrary(source: String(contentsOf: url, encoding: .utf8), options: nil)
        func pipeline(_ function: String, formats: [MTLPixelFormat], over: Bool = false) throws -> MTLRenderPipelineState {
            let desc = MTLRenderPipelineDescriptor()
            desc.label = function
            desc.vertexFunction = library.makeFunction(name: function == "wallPigment" ? "wallTileQuad" : "wallQuad")
            desc.fragmentFunction = library.makeFunction(name: function)
            for (index, format) in formats.enumerated() {
                let target = desc.colorAttachments[index]!
                target.pixelFormat = format
                if over {
                    target.isBlendingEnabled = true
                    target.sourceRGBBlendFactor = .one
                    target.sourceAlphaBlendFactor = .one
                    target.destinationRGBBlendFactor = .oneMinusSourceAlpha
                    target.destinationAlphaBlendFactor = .oneMinusSourceAlpha
                }
            }
            return try device.makeRenderPipelineState(descriptor: desc)
        }
        backdrop = try pipeline("wallBackdrop", formats: [.rgba16Float])
        pigment = try pipeline("wallPigment", formats: [.rgba16Float, .rgba16Float], over: true)
        horizontal = try pipeline("horizontalHalo", formats: [.rgba16Float])
        composite = try pipeline("wallComposite", formats: [Self.outputFormat])
    }

    func targets(width: Int, height: Int) throws -> Targets {
        if let index = recentTargets.firstIndex(where: { $0.wall.width == width && $0.wall.height == height }) {
            if index != recentTargets.endIndex - 1 { recentTargets.swapAt(index, recentTargets.endIndex - 1) }
            return recentTargets[recentTargets.endIndex - 1]
        }
        if recentTargets.count == 2 { recentTargets.removeFirst() }
        let result = try Targets(device: device, width: width, height: height)
        recentTargets.append(result)
        return result
    }

    struct Targets {
        let wall, paint, emission, blur: MTLTexture

        init(device: MTLDevice, width: Int, height: Int) throws {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width,
                                                                height: height, mipmapped: false)
            desc.usage = [.renderTarget, .shaderRead]
            desc.storageMode = .private
            func texture() throws -> MTLTexture {
                guard let texture = device.makeTexture(descriptor: desc) else { throw WallRenderError.metalUnavailable }
                return texture
            }
            wall = try texture()
            paint = try texture()
            emission = try texture()
            blur = try texture()
        }
    }

    /// The caller supplies Metal's drawable, a RealityKit replacement texture, or an offscreen target.
    /// All three paths execute the same linear-light render passes and sRGB output conversion.
    func encode(into output: MTLTexture, on command: MTLCommandBuffer, appearance: WallAppearance,
                wallWindow: WallWindow? = nil, camera: WallCameraSample? = nil, live: Bool = false) throws {
        let view = surface.currentView
        let paintBounds = SIMD4(view?.minUM ?? 0, (view?.minVM ?? 0) + (view?.heightM ?? 1),
                                view?.widthM ?? 1, view?.heightM ?? 1)
        let bounds = wallWindow?.bounds ?? paintBounds
        guard bounds.x.isFinite, bounds.y.isFinite, bounds.z.isFinite, bounds.w.isFinite,
              bounds.z > 0, bounds.w > 0 else { throw WallRenderError.invalidSurface }
        let targets = try targets(width: output.width, height: output.height)
        let style: UInt32 = switch appearance.wallStyle {
        case .concrete: 0
        case .brick: 1
        case .metalShutter: 2
        }
        let mix = appearance.lighting
        let eye = camera?.eye ?? appearance.viewingDirection
        var uniforms = WallUniforms(
            wallWindow: bounds, paintBounds: paintBounds,
            mix: SIMD4(Float(mix.ambientBps), Float(mix.bloomBps), Float(mix.uvBps), Float(appearance.opacityBps)) / 10_000,
            eyeAndKelvin: SIMD4(simd_length_squared(eye) > 0 ? eye : SIMD3(0, 0, 1), camera?.kelvin ?? 6500),
            mode: SIMD4(style, camera != nil ? 1 : (live ? 2 : 0), appearance.canvasMs, appearance.reduceMotion ? 1 : 0),
            cameraFromUV: camera?.cameraFromUV ?? matrix_identity_float4x4, calibration: camera?.calibration ?? .zero)

        func pass(_ pipeline: MTLRenderPipelineState, _ attachments: [MTLTexture],
                  clear: Bool = false) throws -> MTLRenderCommandEncoder {
            let desc = MTLRenderPassDescriptor()
            for (index, texture) in attachments.enumerated() {
                let target = desc.colorAttachments[index]!
                target.texture = texture
                target.loadAction = clear ? .clear : .dontCare
                target.clearColor = MTLClearColorMake(0, 0, 0, 0)
                target.storeAction = .store
            }
            guard let encoder = command.makeRenderCommandEncoder(descriptor: desc) else {
                throw WallRenderError.metalUnavailable
            }
            encoder.label = pipeline.label
            encoder.setRenderPipelineState(pipeline)
            return encoder
        }
        func quad(_ encoder: MTLRenderCommandEncoder, rect: SIMD4<Float> = SIMD4(0, 0, 1, 1)) {
            var rect = rect
            encoder.setVertexBytes(&rect, length: MemoryLayout.size(ofValue: rect), index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        func bindUniforms(_ encoder: MTLRenderCommandEncoder) {
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<WallUniforms>.stride, index: 0)
        }

        let wall = try pass(backdrop, [targets.wall])
        bindUniforms(wall)
        wall.setFragmentTexture(camera?.luma ?? targets.paint, index: 0)
        wall.setFragmentTexture(camera?.chroma ?? targets.paint, index: 1)
        quad(wall)
        wall.endEncoding()

        let paint = try pass(pigment, [targets.paint, targets.emission], clear: true)
        bindUniforms(paint)
        paint.setVertexBytes(&uniforms, length: MemoryLayout<WallUniforms>.stride, index: 1)
        paint.setFragmentTexture(targets.wall, index: 0)
        if let view {
            let size = SIMD2(Float(view.widthPx), Float(view.heightPx))
            let extent = Float(PaintTile.side) / size
            for (key, tile, plasma) in surface.visibleTiles {
                let origin = SIMD2(Float(key.x), Float(key.y)) * extent
                var animated: UInt32 = plasma ? 1 : 0
                paint.setFragmentBytes(&animated, length: MemoryLayout<UInt32>.size, index: 1)
                paint.setFragmentTexture(tile.colorTexture, index: 1)
                paint.setFragmentTexture(tile.auxTexture, index: 2)
                quad(paint, rect: SIMD4(origin.x, origin.y, extent.x, extent.y))
            }
        }
        paint.endEncoding()

        if mix.bloomBps > 0 {
            let blur = try pass(horizontal, [targets.blur])
            blur.setFragmentTexture(targets.emission, index: 0)
            quad(blur)
            blur.endEncoding()
        }
        let final = try pass(composite, [output])
        bindUniforms(final)
        final.setFragmentTextures([targets.wall, targets.paint, targets.emission, targets.blur], range: 0..<4)
        quad(final)
        final.endEncoding()
        camera?.retainPlanes(until: command)
    }

    /// Submits on the same queue used by encode; the surface tracks the GPU/CPU ownership boundary.
    func submit(_ command: MTLCommandBuffer) {
        command.commit()
        surface.didSubmitRead(command)
    }

    func renderOffscreen(size: CGSize, wallStyle: WallMaterialF, lighting: LightingMixF,
                         canvasMs: UInt32 = 0, reduceMotion: Bool = false, wallWindow: WallWindow? = nil) throws -> CGImage {
        try renderOffscreen(size: size, appearance: .init(wallStyle: wallStyle, lighting: lighting,
                                                         canvasMs: canvasMs, reduceMotion: reduceMotion), wallWindow: wallWindow)
    }

    func renderOffscreen(size: CGSize, appearance: WallAppearance, wallWindow: WallWindow?) throws -> CGImage {
        guard (1...4096).contains(size.width), (1...4096).contains(size.height) else {
            throw WallRenderError.invalidSurface
        }
        let w = Int(size.width), h = Int(size.height)
        if readback?.width != w || readback?.height != h {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.outputFormat,
                                                                width: w, height: h, mipmapped: false)
            desc.storageMode = .shared
            desc.usage = .renderTarget
            readback = device.makeTexture(descriptor: desc)
        }
        guard let texture = readback, let command = queue.makeCommandBuffer()
        else { throw WallRenderError.metalUnavailable }
        try encode(into: texture, on: command, appearance: appearance, wallWindow: wallWindow)
        submit(command)
        command.waitUntilCompleted()
        if let error = command.error { throw error }
        var data = Data(count: w * h * 4)
        data.withUnsafeMutableBytes { bytes in
            texture.getBytes(bytes.baseAddress!, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        }
        guard let provider = CGDataProvider(data: data as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                                  space: space, bitmapInfo: [.byteOrder32Little, .init(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)],
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { throw WallRenderError.metalUnavailable }
        return image
    }
}
