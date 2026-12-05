import Metal
import XCTest
@testable import Graffix_AR

extension DirtySurfaceTextureStore {
    /// Synthetic single-revision steps used by the tile-validation fixtures.
    func apply(_ frame: CanvasSurfaceF, fullResync: () throws -> CanvasSurfaceF) throws {
        try apply(frame, baseRevision: frame.revision == 0 ? 0 : frame.revision - 1, fullResync: fullResync)
    }
}

enum WallFixture {
    struct Pixels {
        let image: CGImage
        let bytes: Data

        init(_ image: CGImage) throws {
            self.image = image
            self.bytes = try XCTUnwrap(image.dataProvider?.data) as Data
        }

        func rgb(_ x: Int, _ y: Int) -> SIMD3<Int> {
            let i = y * image.bytesPerRow + x * 4
            return SIMD3(Int(bytes[i + 2]), Int(bytes[i + 1]), Int(bytes[i]))
        }
    }

    static let base = LayerF(id: 1, role: .base, finish: .matte, visible: true)
    static let uvLayer = LayerF(id: 2, role: .tag, finish: .uvNight, visible: true)
    static let day = computeLightingState(ambientLux: 1000, sunElevationMdeg: 6000)
    static let dusk = computeLightingState(ambientLux: 500, sunElevationMdeg: 0)
    static let night = computeLightingState(ambientLux: 0, sunElevationMdeg: -6000)

    static func input(u: Float = 0, v: Float = 0) -> FrameInputF {
        let origin = Vec3F(x: u, y: v, z: 0.2)
        return FrameInputF(cameraPosition: origin, rayOrigin: origin, rayDir: .init(x: 0, y: 0, z: -1),
                           planeUpserts: [], planeRemovals: [], lidarCenterDepthM: nil, tracking: .normal,
                           spraying: false, dtSeconds: 0, pressureBps: 10_000, tiltMdeg: 0, material: .concrete,
                           cap: .skinny, finish: .matte, layerId: 1, ambientLux: 1000, sunElevationMdeg: 6000)
    }

    static func view(_ w: UInt32 = 64, _ h: UInt32 = 64) -> WallViewF {
        let basis = CanvasFrameF(origin: .init(x: 0, y: 0, z: 0), axisU: .init(x: 1, y: 0, z: 0),
                                 axisV: .init(x: 0, y: 1, z: 0), normal: .init(x: 0, y: 0, z: 1))
        return WallViewF(frame: basis, minUM: 0, minVM: 0, widthM: 1, heightM: 1, widthPx: w, heightPx: h)
    }

    static func patch(_ x: UInt32, _ y: UInt32, _ w: UInt32 = 1, _ h: UInt32 = 1,
                      color: [UInt8] = [32, 12, 9, 255], aux: [UInt8] = [0, 0, 0, 0],
                      layer: LayerId = 1, rev: UInt64 = 1) -> DirtyPatchF {
        func bytes(_ pixel: [UInt8]) -> Data {
            Data(Array(repeating: pixel, count: Int(w * h)).joined())
        }
        return DirtyPatchF(layerId: layer, revision: rev, x: x, y: y, width: w, height: h,
                           colorRgba: bytes(color), surfaceRgba: bytes(aux))
    }

    static func frame(_ rev: UInt64, _ patches: [DirtyPatchF], view: WallViewF? = view(),
                      layers: [LayerF] = [base]) -> CanvasSurfaceF {
        CanvasSurfaceF(revision: rev, view: view, layers: layers, patches: patches)
    }

    static func device() throws -> MTLDevice {
        try XCTUnwrap(MTLCreateSystemDefaultDevice(), "Metal is required to verify the shipping Wall Renderer.")
    }
}
