import Metal
import XCTest
@testable import Graffix_AR

@MainActor
final class DirtySurfaceTextureStoreTests: XCTestCase {
    private func read(_ store: DirtySurfaceTextureStore, x: Int, y: Int, aux: Bool = false) -> [UInt8] {
        guard let pair = store.visibleTiles.first(where: { $0.key.x == x / 64 && $0.key.y == y / 64 }) else {
            return [0, 0, 0, 0]
        }
        let texture = aux ? pair.tile.auxTexture : pair.tile.colorTexture
        var pixel = [UInt8](repeating: 0, count: 4)
        texture.getBytes(&pixel, bytesPerRow: 4, from: MTLRegionMake2D(x % 64, y % 64, 1, 1), mipmapLevel: 0)
        return pixel
    }

    func testIncrementalUploadPreservesBothPlanesAndOtherPixelsAcrossTileEdge() throws {
        let store = try DirtySurfaceTextureStore(device: WallFixture.device())
        let view = WallFixture.view(128, 64)
        let initial = WallFixture.frame(1, [WallFixture.patch(63, 1, 2, 2, aux: [44, 99, 77, 10])], view: view)
        try store.replace(with: initial)
        let update = WallFixture.patch(64, 2, color: [91, 81, 75, 128], aux: [9, 8, 7, 6], rev: 2)
        let frame = WallFixture.frame(2, [update], view: view)
        try store.apply(frame) { XCTFail("unexpected snapshot"); return frame }
        XCTAssertEqual(read(store, x: 63, y: 1), [32, 12, 9, 255])
        XCTAssertEqual(read(store, x: 64, y: 1, aux: true), [44, 99, 77, 10])
        XCTAssertEqual(read(store, x: 64, y: 2), [91, 81, 75, 128])
        XCTAssertEqual(read(store, x: 64, y: 2, aux: true), [9, 8, 7, 6])
        XCTAssertEqual(read(store, x: 63, y: 3), [0, 0, 0, 0])
    }

    func testMissingFourthRevisionErasesStalePixelsAndOlderDeliveryIsIgnored() throws {
        let store = try DirtySurfaceTextureStore(device: WallFixture.device())
        try store.replace(with: WallFixture.frame(3, [WallFixture.patch(3, 4, aux: [3, 4, 5, 6], rev: 3)]))
        let fifth = WallFixture.frame(5, [WallFixture.patch(1, 2, rev: 5)])
        var calls = 0
        try store.apply(fifth) { calls += 1; return fifth }
        try store.apply(WallFixture.frame(4, [], view: nil)) { XCTFail("stale"); return fifth }
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(store.lastRevision, 5)
        XCTAssertEqual(read(store, x: 3, y: 4), [0, 0, 0, 0])
        XCTAssertEqual(read(store, x: 3, y: 4, aux: true), [0, 0, 0, 0])
        XCTAssertEqual(read(store, x: 1, y: 2), [32, 12, 9, 255])
    }

    func testInitialEmptyResizeAndEmptyUnchangedFrames() throws {
        let store = try DirtySurfaceTextureStore(device: WallFixture.device())
        let initial = WallFixture.frame(0, [], view: nil)
        var calls = 0
        try store.apply(initial) { calls += 1; return initial }
        let resized = WallFixture.frame(1, [WallFixture.patch(74, 1)], view: WallFixture.view(127, 43))
        try store.apply(resized) { calls += 1; return resized }
        try store.apply(WallFixture.frame(1, [], view: resized.view)) { XCTFail("idle transfer"); return resized }
        let clear = WallFixture.frame(2, [], view: nil)
        try store.apply(clear) { calls += 1; return clear }
        XCTAssertEqual(calls, 3)
        XCTAssertNil(store.currentView)
        XCTAssertEqual(store.residentBytes, 0)
    }

    func testBaseRevisionGapOnIdleFrameRecoversBothPlanesAndAcceptsCoalescedEdits() throws {
        let store = try DirtySurfaceTextureStore(device: WallFixture.device())
        try store.replace(with: WallFixture.frame(3, []))
        var frame = try Engine().tick(input: WallFixture.input())
        frame.layers = [WallFixture.base]
        frame.view = WallFixture.view()
        frame.baseRevision = 4
        frame.revision = 4
        frame.patches = []
        frame.resetSurface = false
        let missed = WallFixture.patch(7, 9, aux: [41, 23, 11, 0], rev: 4)
        var snapshots = 0
        try store.apply(frame) { snapshots += 1; return WallFixture.frame(4, [missed]) }
        XCTAssertEqual(snapshots, 1)
        XCTAssertEqual(read(store, x: 7, y: 9), [32, 12, 9, 255])
        XCTAssertEqual(read(store, x: 7, y: 9, aux: true), [41, 23, 11, 0])

        frame.revision = 7
        frame.patches = [WallFixture.patch(11, 12, rev: 7)]
        try store.apply(frame) { XCTFail("A covering delta includes the intervening edits"); throw WallRenderError.staleSnapshot }
        XCTAssertEqual(store.lastRevision, 7)
        XCTAssertEqual(read(store, x: 11, y: 12), [32, 12, 9, 255])
        frame.baseRevision = 7
        frame.resetSurface = true
        frame.patches = []
        try store.apply(frame) { snapshots += 1; return WallFixture.frame(7, []) }
        XCTAssertEqual(read(store, x: 7, y: 9), [0, 0, 0, 0])
        frame.resetSurface = false
        store.invalidate()
        try store.apply(frame) { snapshots += 1; return WallFixture.frame(7, []) }
        XCTAssertEqual(snapshots, 3)
    }

    func testInvalidDeltaAndFailedSnapshotLeavePublishedPairUntouchedAndRetry() throws {
        let store = try DirtySurfaceTextureStore(device: WallFixture.device())
        try store.replace(with: WallFixture.frame(2, [WallFixture.patch(2, 2, rev: 2)]))
        var bad = WallFixture.patch(1, 1, rev: 3)
        bad.surfaceRgba.removeLast()
        let first = WallFixture.patch(2, 2, color: [7, 7, 7, 7], rev: 3)
        let invalid = WallFixture.frame(3, [first, bad])
        var resyncs = 0
        XCTAssertThrowsError(try store.apply(invalid) { resyncs += 1; return invalid })
        XCTAssertEqual(store.lastRevision, 2)
        XCTAssertEqual(read(store, x: 2, y: 2), [32, 12, 9, 255])
        // The core has already advanced beyond the discarded frame while fullPatches took its lock.
        let latest = WallFixture.frame(4, [WallFixture.patch(9, 9, rev: 4)])
        try store.apply(invalid) { resyncs += 1; return latest }
        XCTAssertEqual(resyncs, 2)
        XCTAssertEqual(store.lastRevision, 4)
        XCTAssertEqual(read(store, x: 2, y: 2), [0, 0, 0, 0])
    }

    func testSparseBudgetAndReuseAfterPartialErase() throws {
        let store = try DirtySurfaceTextureStore(device: WallFixture.device(), byteLimit: 32 << 10)
        let view = WallFixture.view(2048, 2048)
        try store.replace(with: WallFixture.frame(1, [WallFixture.patch(2, 2)], view: view))
        let extra = WallFixture.patch(2000, 2000, rev: 2)
        let full = WallFixture.frame(2, [extra, WallFixture.patch(2, 2, rev: 2)], view: view)
        XCTAssertThrowsError(try store.apply(WallFixture.frame(2, [extra], view: view)) { full })
        XCTAssertEqual(store.residentBytes, 32 << 10)
        XCTAssertEqual(store.lastRevision, 1)
        let erase = WallFixture.patch(2, 2, color: [0, 0, 0, 0], rev: 2)
        let swapped = WallFixture.frame(2, [extra, erase], view: view)
        try store.apply(swapped) { swapped }
        XCTAssertEqual(read(store, x: 2000, y: 2000), [32, 12, 9, 255])
        XCTAssertEqual(read(store, x: 2, y: 2), [0, 0, 0, 0])
        XCTAssertEqual(store.residentBytes, 32 << 10)
    }

    func testAllResidentPlanesFit32MiBAndRejectAnAdditionalLayerTile() throws {
        let store = try DirtySurfaceTextureStore(device: WallFixture.device())
        let view = WallFixture.view(2048, 2048)
        let tile = WallFixture.patch(0, 0, 64, 64)
        let full = (0..<1024).map { index in
            var patch = tile
            patch.x = UInt32(index % 32 * 64)
            patch.y = UInt32(index / 32 * 64)
            return patch
        }
        try store.replace(with: WallFixture.frame(1, full, view: view))
        XCTAssertEqual(store.visibleTiles.count, 1024)
        XCTAssertEqual(store.residentBytes, 32 << 20)
        let actualBytes = store.visibleTiles.reduce(0) {
            $0 + $1.tile.colorTexture.allocatedSize + $1.tile.auxTexture.allocatedSize
        }
        XCTAssertLessThanOrEqual(actualBytes, 32 << 20)
        let extra = WallFixture.patch(0, 0, layer: 2, rev: 2)
        let delta = WallFixture.frame(2, [extra], view: view, layers: [WallFixture.base, WallFixture.uvLayer])
        XCTAssertThrowsError(try store.apply(delta) {
            var snapshot = delta
            snapshot.patches += full.map { var p = $0; p.revision = 2; return p }
            return snapshot
        })
        XCTAssertEqual(store.lastRevision, 1)
        XCTAssertEqual(store.residentBytes, 32 << 20)
    }

    func testRejectsOversizedViewsAndInvalidBoundsWithoutAllocating() throws {
        let store = try DirtySurfaceTextureStore(device: WallFixture.device())
        XCTAssertThrowsError(try store.replace(with: WallFixture.frame(1, [], view: WallFixture.view(2049, 1))))
        XCTAssertThrowsError(try store.replace(with: WallFixture.frame(1, [WallFixture.patch(.max, 0)])))
        XCTAssertEqual(store.residentBytes, 0)
        try store.replace(with: WallFixture.frame(.max, []))
        try store.apply(WallFixture.frame(.max, [])) { XCTFail("overflow or redundant sync"); return WallFixture.frame(0, []) }
    }
}
