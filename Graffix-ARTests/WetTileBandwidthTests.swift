import Metal
import XCTest
@testable import Graffix_AR

@MainActor
final class WetTileBandwidthTests: XCTestCase {
    private func patchBytes(_ frame: FrameOutputF) -> UInt64 {
        frame.patches.reduce(0) { $0 + UInt64($1.colorRgba.count + $1.surfaceRgba.count) }
    }

    private func wetPixels(in store: DirtySurfaceTextureStore) -> Int {
        var aux = [UInt8](repeating: 0, count: PaintTile.planeBytes)
        var count = 0
        for entry in store.visibleTiles {
            entry.tile.auxTexture.getBytes(&aux, bytesPerRow: 64 * 4, from: MTLRegionMake2D(0, 0, 64, 64), mipmapLevel: 0)
            for i in stride(from: 0, to: aux.count, by: 4) where aux[i] > 0 { count += 1 }
        }
        return count
    }

    func testContinuousStrokeUploadsOnlyChangedRectanglesAndNewTileClears() throws {
        let store = DirtySurfaceTextureStore(device: try WallFixture.device()), engine = Engine()
        var input = WallFixture.input()
        input.planeUpserts = [.init(id: 1, center: .init(x: 0, y: 0, z: 0), normal: .init(x: 0, y: 0, z: 1),
                                    axisU: .init(x: 1, y: 0, z: 0), halfExtentU: 1, halfExtentV: 1)]
        _ = try engine.tick(input: input)
        XCTAssertEqual(engine.lockWall(id: 1), 1)
        engine.shakeWithImpulse(impulseBps: 10_000)
        // 対角の2点で表示範囲を確定する。初期の全面同期は噴射中の計測より先に済ませる。
        for edge: Float in [-0.8, 0.8] {
            input = WallFixture.input(u: edge, v: edge)
            input.spraying = true
            XCTAssertGreaterThan(try engine.tick(input: input).dabsAdded, 0)
            input.spraying = false
            _ = try engine.tick(input: input)
        }
        try store.replace(with: engine.fullPatches())
        let view = try XCTUnwrap(store.currentView)
        let fullBytes = UInt64(view.widthPx) * UInt64(view.heightPx) * 8
        var peak: UInt64 = 0, totalDabs: UInt32 = 0
        for frameIndex in 0..<60 {
            input = WallFixture.input(u: -0.6 + Float(frameIndex) * 0.02, v: 0.125)
            input.cap = .nyFat
            input.dtSeconds = 1.0 / 60
            input.spraying = true
            let frame = try engine.tick(input: input)
            let before = store.uploadedBytes, tiles = store.visibleTiles.count
            try store.apply(frame) {
                XCTFail("安定した表示範囲の連続噴射が全面同期を要求しました")
                return try engine.fullPatches()
            }
            let bytes = store.uploadedBytes - before
            let newTiles = store.visibleTiles.count - tiles
            XCTAssertGreaterThanOrEqual(newTiles, 0)
            XCTAssertEqual(bytes, patchBytes(frame) + UInt64(max(0, newTiles) * 64 * 64 * 8))
            XCTAssertLessThanOrEqual(bytes, fullBytes / 8, "局所ストローク frame \(frameIndex)")
            peak = max(peak, bytes)
            totalDabs += frame.dabsAdded
        }
        XCTAssertGreaterThanOrEqual(totalDabs, 60)
        XCTAssertGreaterThan(peak, 0)
        print("Wall Renderer 連続噴射 60 frames 最大 \(peak) B、全面 \(fullBytes) B")
    }

    func testSaturatedDryingStaysWithinFourMiBAtTenHzAndThenUploadsNothing() throws {
        let store = DirtySurfaceTextureStore(device: try WallFixture.device()), engine = Engine()
        // 半径2 m・flow 350 bps の単一 dab。128対を超えるタイルが同時に湿り、R=8 から乾く。
        let file = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "wet-wall", withExtension: "gfxc"))
        try engine.loadCanvas(bytes: Data(contentsOf: file))
        var input = WallFixture.input()
        let setup = try engine.tick(input: input)
        try store.apply(setup, fullResync: engine.fullPatches)
        XCTAssertGreaterThan(store.visibleTiles.count, 128)
        XCTAssertGreaterThan(patchBytes(setup), 4 << 20)
        XCTAssertGreaterThan(wetPixels(in: store), 0, "初期同期で湿り画素が GPU へ転送される")
        input.dtSeconds = 0.02
        var previousBurst = setup.canvasMs
        var bursts = [UInt64](), lastFrame = setup.canvasMs
        for _ in 0..<50 {
            let frame = try engine.tick(input: input)
            let before = store.uploadedBytes
            try store.apply(frame) {
                XCTFail("乾燥だけで全面同期を要求しました")
                return try engine.fullPatches()
            }
            let bytes = store.uploadedBytes - before
            XCTAssertEqual(bytes, patchBytes(frame))
            XCTAssertLessThanOrEqual(bytes, 4 << 20, "\(frame.canvasMs) ms")
            if bytes > 0 {
                XCTAssertGreaterThanOrEqual(frame.canvasMs - previousBurst, 100)
                XCTAssertLessThanOrEqual(frame.patches.count, 128)
                previousBurst = frame.canvasMs
                bursts.append(bytes)
            }
            lastFrame = frame.canvasMs
        }
        XCTAssertGreaterThan(bursts.reduce(0, +), 4 << 20)
        XCTAssertGreaterThanOrEqual(lastFrame - previousBurst, 500, "乾燥完了後500 msの転送は0 B")
        // 公開済み全タイルの GPU テクスチャから最終の湿りを読み戻す。
        XCTAssertEqual(wetPixels(in: store), 0, "乾燥完了後は全タイルの湿り画素が 0")
        print("Wall Renderer 乾燥 \(store.visibleTiles.count) タイル、転送 \(bursts) B、最終転送 \(previousBurst) ms、観測終了 \(lastFrame) ms")
    }
}
