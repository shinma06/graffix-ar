import ARKit
import Metal
import XCTest
import UIKit
@testable import Graffix_AR

@MainActor
final class PhotorealWallRendererTests: XCTestCase {
    private struct Pixels {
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

    private func renderer() throws -> PhotorealWallRenderer {
        try PhotorealWallRenderer(device: WallFixture.device())
    }

    private func draw(_ renderer: PhotorealWallRenderer, _ lighting: LightingMixF,
                      _ style: WallMaterialF = .concrete, canvasMs: UInt32 = 0,
                      reduceMotion: Bool = false) throws -> Pixels {
        try Pixels(renderer.renderOffscreen(size: CGSize(width: 64, height: 64), wallStyle: style,
                                            lighting: lighting, canvasMs: canvasMs, reduceMotion: reduceMotion))
    }

    private func record(_ message: String) {
        print("GPU \(message)")
        let receipt = XCTAttachment(string: message)
        receipt.name = "Wall Renderer sRGB8"
        receipt.lifetime = .keepAlways
        add(receipt)
    }

    func testUVHidesTopLayerAtDayAndRevealsThroughDuskAndNight() throws {
        let renderer = try renderer()
        let base = WallFixture.patch(10, 10, 42, 42, color: [70, 15, 7, 255])
        let tag = WallFixture.patch(20, 18, 24, 28, color: [78, 6, 156, 255], aux: [0, 0, 255, 255], layer: 2)
        try renderer.surface.replace(with: WallFixture.frame(1, [base]))
        let scaled = CGSize(width: 131, height: 89)
        func zoomedDay() throws -> Pixels {
            try Pixels(renderer.renderOffscreen(size: scaled, wallStyle: .concrete, lighting: WallFixture.day))
        }
        let baseDayZoom = try zoomedDay()
        let baseDay = try draw(renderer, WallFixture.day)
        let baseDusk = try draw(renderer, WallFixture.dusk)
        let baseNight = try draw(renderer, WallFixture.night)
        try renderer.surface.replace(with: WallFixture.frame(1, [base, tag], layers: [WallFixture.base, WallFixture.uvLayer]))
        let day = try draw(renderer, WallFixture.day)
        let dusk = try draw(renderer, WallFixture.dusk)
        let night = try draw(renderer, WallFixture.night)
        let dayRGB = day.rgb(32, 32), duskRGB = dusk.rgb(32, 32), nightRGB = night.rgb(32, 32)
        XCTAssertEqual(day.bytes, baseDay.bytes)
        XCTAssertEqual(try zoomedDay().bytes, baseDayZoom.bytes)
        let duskGain = duskRGB.z - baseDusk.rgb(32, 32).z
        let nightGain = nightRGB.z - baseNight.rgb(32, 32).z
        XCTAssertGreaterThan(duskGain, 20)
        XCTAssertGreaterThan(nightGain, duskGain + 25)
        record("UV Day \(dayRGB), Dusk \(duskRGB), Night \(nightRGB). Blue contribution above undercoat 0, \(duskGain), \(nightGain).")
    }

    func testNormalizedNightHaloReachesBareWallAndAnOpaqueUpperLayerBlocksIt() throws {
        let renderer = try renderer()
        let coat = WallFixture.patch(29, 18, 6, 28, color: [20, 180, 90, 255], aux: [0, 0, 255, 0])
        try renderer.surface.replace(with: WallFixture.frame(1, []))
        let bare = try draw(renderer, WallFixture.night)
        let bareDay = try draw(renderer, WallFixture.day)
        try renderer.surface.replace(with: WallFixture.frame(1, [coat]))
        let lit = try draw(renderer, WallFixture.night)
        let daylight = try draw(renderer, WallFixture.day)
        let before = bare.rgb(35, 32), after = lit.rgb(35, 32)
        XCTAssertEqual(daylight.rgb(35, 32), bareDay.rgb(35, 32))
        XCTAssertGreaterThan(after.y, before.y + 10)
        XCTAssertGreaterThan(after.y - before.y, after.x - before.x)
        XCTAssertEqual(lit.rgb(40, 32), bare.rgb(40, 32))
        let cover = WallFixture.patch(29, 18, 6, 28, layer: 2)
        let matte = LayerF(id: 2, role: .fill, finish: .matte, visible: true)
        try renderer.surface.replace(with: WallFixture.frame(1, [coat, cover], layers: [WallFixture.base, matte]))
        let blocked = try draw(renderer, WallFixture.night)
        XCTAssertEqual(blocked.rgb(35, 32), before)
        record("Bare wall \(before), adjacent night halo \(after), covered emitter \(blocked.rgb(35, 32)).")
    }

    func testWetAndChromeHighlightsAndDryingDelta() throws {
        let renderer = try renderer()
        func matte(_ rev: UInt64, _ aux: [UInt8]) -> CanvasSurfaceF {
            WallFixture.frame(rev, [WallFixture.patch(0, 0, 64, 64, color: [28, 28, 28, 255], aux: aux, rev: rev)])
        }
        try renderer.surface.replace(with: matte(3, [255, 0, 0, 0]))
        let wet = try draw(renderer, WallFixture.day).rgb(31, 30)
        try renderer.surface.apply(matte(4, [0, 0, 0, 0])) { XCTFail("drying should be incremental"); return matte(4, [0, 0, 0, 0]) }
        let dry = try draw(renderer, WallFixture.day).rgb(31, 30)
        try renderer.surface.apply(matte(5, [0, 255, 0, 0])) { XCTFail("chrome should be incremental"); return matte(5, [0, 0, 0, 0]) }
        let chrome = try draw(renderer, WallFixture.day).rgb(31, 30)
        XCTAssertGreaterThan(wet.y, dry.y + 5)
        XCTAssertGreaterThan(chrome.y, wet.y + 5)
        record("Dry \(dry), wet \(wet), Chrome \(chrome).")
    }

    func testThreeSubstratesRemainVisibleThroughOpaquePigmentUnderAllLights() throws {
        let renderer = try renderer()
        let stripe = WallFixture.patch(20, 5, 23, 54, color: [56, 57, 60, 255])
        try renderer.surface.replace(with: WallFixture.frame(1, [stripe]))
        for (name, mix) in [("Day", WallFixture.day), ("Dusk", WallFixture.dusk), ("Night", WallFixture.night)] {
            var previous: Pixels?
            for style in [WallMaterialF.concrete, .brick, .metalShutter] {
                let frame = try draw(renderer, mix, style)
                let bare = (4..<59).map { frame.rgb(8, $0).y }
                let paint = (7..<56).map { frame.rgb(30, $0).y }
                XCTAssertGreaterThan(bare.max()! - bare.min()!, 5)
                XCTAssertGreaterThan(paint.max()! - paint.min()!, 2)
                if let previous {
                    let difference = (7..<56).reduce(0) { $0 + abs(previous.rgb(30, $1).y - frame.rgb(30, $1).y) }
                    XCTAssertGreaterThan(difference, 55)
                }
                let attachment = XCTAttachment(image: UIImage(cgImage: frame.image))
                attachment.name = "\(style)-\(name)"
                attachment.lifetime = .keepAlways
                add(attachment)
                previous = frame
            }
        }
    }

    func testPeopleOcclusionChoosesDepthThenSilhouetteAndPreservesAvailableSceneDepth() {
        let depth: ARConfiguration.FrameSemantics = [.sceneDepth, .personSegmentationWithDepth]
        let capable = ARWallRealityBridge.selectOcclusion(keeping: .sceneDepth) { $0 == depth }
        XCTAssertEqual(capable.0, .withDepth)
        XCTAssertEqual(capable.1, depth)
        let silhouette = ARWallRealityBridge.selectOcclusion(keeping: []) { $0 == .personSegmentation }
        XCTAssertEqual(silhouette.0, .silhouette)
        XCTAssertEqual(silhouette.1, .personSegmentation)
        let unsupported = ARWallRealityBridge.selectOcclusion(keeping: .sceneDepth) { _ in false }
        XCTAssertEqual(unsupported.0, .unavailable)
        XCTAssertEqual(unsupported.1, .sceneDepth)
        #if targetEnvironment(simulator)
        let config = ARWorldTrackingConfiguration()
        XCTAssertEqual(ARWallRealityBridge.configurePeopleOcclusion(config), .unavailable)
        XCTAssertTrue(config.frameSemantics.isEmpty)
        #endif
    }

    func testTwoDabsStayAtTheirExactWallWindowPixelsWhenTheCoreViewExpands() throws {
        let renderer = try renderer(), engine = Engine()
        let window = WallWindow(minU: 0, maxU: 2, minV: 0, maxV: 2)
        let output = CGSize(width: 256, height: 256)
        func capture() throws -> Pixels {
            try Pixels(renderer.renderOffscreen(size: output, wallStyle: .concrete, lighting: WallFixture.day, wallWindow: window))
        }
        let bare = try capture()
        var input = WallFixture.input(u: 0.25, v: 0.25)
        input.planeUpserts = [.init(id: 1, center: .init(x: 0, y: 0, z: 0), normal: .init(x: 0, y: 0, z: 1),
                                    axisU: .init(x: 1, y: 0, z: 0), halfExtentU: 2, halfExtentV: 2)]
        _ = try engine.tick(input: input)
        XCTAssertNotNil(engine.lockWall(id: 1))
        try engine.setSprayColorRgb(color: .init(r: 255, g: 0, b: 0, a: 255))
        engine.shakeWithImpulse(impulseBps: 10_000)
        func dab(_ u: Float, _ v: Float) throws -> WallViewF {
            input = WallFixture.input(u: u, v: v)
            input.spraying = true
            let frame = try engine.tick(input: input)
            XCTAssertGreaterThan(frame.dabsAdded, 0)
            try renderer.surface.apply(frame, fullResync: engine.fullPatches)
            return try XCTUnwrap(frame.view)
        }
        func changed(_ image: Pixels, xs: Range<Int>, ys: Range<Int>) -> Set<Int> {
            var mask: Set<Int> = []
            for y in ys {
                for x in xs where image.rgb(x, y) != bare.rgb(x, y) { mask.insert(y * 256 + x) }
            }
            return mask
        }
        let firstView = try dab(0.25, 0.25), first = try capture()
        let firstDab = changed(first, xs: 0..<256, ys: 0..<256)
        XCTAssertTrue(firstDab.contains(224 * 256 + 32))
        input.spraying = false
        _ = try engine.tick(input: input)
        let expandedView = try dab(1.75, 1.75), expanded = try capture()
        XCTAssertGreaterThan(expandedView.widthM, firstView.widthM)
        XCTAssertGreaterThan(expandedView.heightM, firstView.heightM)
        XCTAssertEqual(changed(expanded, xs: 0..<128, ys: 128..<256), firstDab)
        XCTAssertTrue(changed(expanded, xs: 128..<256, ys: 0..<128).contains(32 * 256 + 224))
    }

    func testAlternatingDisplayAndCaptureSizesReuseAllIntermediateTextures() throws {
        let renderer = try renderer()
        func textures(_ width: Int, _ height: Int) throws -> [MTLTexture] {
            let targets = try renderer.targets(width: width, height: height)
            return [targets.wall, targets.paint, targets.emission, targets.blur]
        }
        let display = try textures(64, 64), capture = try textures(48, 96)
        XCTAssertFalse(display[0] === capture[0])
        for _ in 0..<3 {
            _ = try draw(renderer, WallFixture.day)
            XCTAssertTrue(try zip(textures(64, 64), display).allSatisfy { $0 === $1 })
            _ = try renderer.renderOffscreen(size: CGSize(width: 48, height: 96), wallStyle: .brick, lighting: WallFixture.night)
            XCTAssertTrue(try zip(textures(48, 96), capture).allSatisfy { $0 === $1 })
        }
    }

    func testCoreStrokeDryUndoRedoMatchFullSnapshotPixels() throws {
        let live = try renderer(), reference = try renderer(), engine = Engine()
        let zero = Vec3F(x: 0, y: 0, z: 0)
        let wall = PlaneObservationF(id: 1, center: .init(x: 0, y: 0, z: 0.2), normal: .init(x: 0, y: 0, z: -1),
                                     axisU: .init(x: 1, y: 0, z: 0), halfExtentU: 1, halfExtentV: 1)
        var input = FrameInputF(cameraPosition: zero, rayOrigin: zero, rayDir: .init(x: 0, y: 0, z: 1),
                                planeUpserts: [wall], planeRemovals: [], lidarCenterDepthM: nil, tracking: .normal,
                                spraying: false, dtSeconds: 0, pressureBps: 10_000, tiltMdeg: 0, material: .concrete,
                                cap: .nyFat, finish: .matte, layerId: 1, ambientLux: 1000, sunElevationMdeg: 6000)
        func tick() throws -> FrameOutputF {
            let frame = try engine.tick(input: input)
            try live.surface.apply(frame, fullResync: engine.fullPatches)
            try reference.surface.replace(with: engine.fullPatches())
            XCTAssertEqual(try draw(live, frame.lighting).bytes, try draw(reference, frame.lighting).bytes)
            return frame
        }
        XCTAssertEqual(try tick().aimedWallId, 1)
        XCTAssertEqual(engine.lockAimed(), 1)
        input.planeUpserts = []
        input.spraying = true
        engine.shakeWithImpulse(impulseBps: 10_000)
        let wet = try tick()
        XCTAssertGreaterThan(wet.dabsAdded, 0)
        XCTAssertEqual(wet.frameId, wet.audio.frameId)
        XCTAssertEqual(wet.audio.rattleBps, 10_000)
        let fresh = try engine.fullPatches()
        input.spraying = false
        input.dtSeconds = 0.1
        let dry = try tick()
        let drier = try engine.fullPatches()
        XCTAssertGreaterThan(dry.revision, wet.revision)
        XCTAssertEqual(fresh.patches.map(\.colorRgba), drier.patches.map(\.colorRgba))
        XCTAssertNotEqual(fresh.patches.map(\.surfaceRgba), drier.patches.map(\.surfaceRgba))
        XCTAssertTrue(try engine.undo())
        _ = try tick()
        XCTAssertEqual(live.surface.residentBytes, 0)
        XCTAssertTrue(try engine.redo())
        _ = try tick()
        XCTAssertGreaterThan(live.surface.residentBytes, 0)
    }

    func testPlasmaClockAndReduceMotionUseSameCompositor() throws {
        let renderer = try renderer()
        let layer = LayerF(id: 1, role: .fill, finish: .plasma, visible: true)
        let patch = WallFixture.patch(22, 22, 16, 16, color: [45, 75, 70, 255], aux: [0, 32, 255, 0])
        try renderer.surface.replace(with: WallFixture.frame(1, [patch], layers: [layer]))
        let peak = try draw(renderer, WallFixture.night)
        let trough = try draw(renderer, WallFixture.night, canvasMs: 1000)
        let still = try draw(renderer, WallFixture.night, canvasMs: 1000, reduceMotion: true)
        XCTAssertGreaterThan(peak.rgb(30, 30).y, trough.rgb(30, 30).y + 4)
        XCTAssertEqual(peak.bytes, still.bytes)
    }
}
