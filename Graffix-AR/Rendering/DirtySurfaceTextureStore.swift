import Metal

enum WallRenderError: Error {
    case invalidSurface, capacityReached, staleSnapshot, metalUnavailable
}

/// One sparse 64 × 64 tile, stored as a pair of 16 KiB RGBA8 textures.
struct PaintTile {
    struct Key: Hashable {
        let layer: LayerId
        let x: Int
        let y: Int
    }

    static let side = 64
    static let planeBytes = side * side * 4

    private static let zeros = Data(count: planeBytes)
    let colorTexture: MTLTexture
    let auxTexture: MTLTexture

    private static func descriptor() -> MTLTextureDescriptor {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: Self.side, height: Self.side, mipmapped: false)
        desc.storageMode = .shared
        desc.usage = .shaderRead
        // Keep this frequently CPU-written surface in its exact uncompressed layout.
        // GPU-optimized metadata can double the allocation of a 64-pixel texture.
        desc.allowGPUOptimizedContents = false
        return desc
    }

    static func allocationBytes(on device: MTLDevice) -> Int {
        let size = max(planeBytes, device.heapTextureSizeAndAlign(descriptor: descriptor()).size)
        let page = Int(getpagesize())
        return ((size + page - 1) / page) * page * 2
    }

    init(device: MTLDevice) throws {
        let desc = Self.descriptor()
        guard let color = device.makeTexture(descriptor: desc), let aux = device.makeTexture(descriptor: desc)
        else { throw WallRenderError.metalUnavailable }
        colorTexture = color
        auxTexture = aux
    }

    /// 実際に replace する矩形の両面を数える。行末のストライド余白は転送しない。
    func write(region: MTLRegion, color: UnsafeRawPointer, aux: UnsafeRawPointer, bytesPerRow: Int) -> Int {
        colorTexture.replace(region: region, mipmapLevel: 0, withBytes: color, bytesPerRow: bytesPerRow)
        auxTexture.replace(region: region, mipmapLevel: 0, withBytes: aux, bytesPerRow: bytesPerRow)
        return region.size.width * region.size.height * 8
    }

    func clear() -> Int {
        let region = MTLRegionMake2D(0, 0, Self.side, Self.side)
        return Self.zeros.withUnsafeBytes { bytes in
            write(region: region, color: bytes.baseAddress!, aux: bytes.baseAddress!, bytesPerRow: Self.side * 4)
        }
    }
}

@MainActor
final class DirtySurfaceTextureStore {
    private let device: MTLDevice
    private let tileLimit: Int
    private let tileBytes: Int
    private var tiles = [PaintTile.Key: PaintTile]()
    // One bit per pixel allows a partial undo to free the last occupied pixel of a tile.
    private var coverage = [PaintTile.Key: [UInt64]]()
    private var reader: MTLCommandBuffer?
    private var needsSnapshot = true

    private(set) var currentView: WallViewF?
    private(set) var lastRevision: UInt64 = 0
    private(set) var uploadedBytes: UInt64 = 0
    private(set) var layers = [LayerF]()
    private(set) var visibleTiles = [(key: PaintTile.Key, tile: PaintTile, plasma: Bool)]()
    var residentBytes: Int { tiles.count * tileBytes }

    init(device: MTLDevice, byteLimit: Int = 32 << 20) {
        self.device = device
        tileBytes = PaintTile.allocationBytes(on: device)
        tileLimit = max(0, min(byteLimit, 32 << 20)) / tileBytes
    }

    /// Renderers use a single ordered command queue. replace(region:) is a CPU write,
    /// so wait for the last GPU reader before modifying a published allocation.
    func didSubmitRead(_ buffer: MTLCommandBuffer) {
        reader = buffer
    }

    func invalidate() { needsSnapshot = true }

    func apply(_ frame: FrameOutputF, fullResync: () throws -> CanvasSurfaceF) throws {
        try apply(CanvasSurfaceF(revision: frame.revision, view: frame.view, layers: frame.layers,
                                 patches: frame.patches), baseRevision: frame.baseRevision,
                  resetSurface: frame.resetSurface, fullResync: fullResync)
    }

    func apply(_ frame: CanvasSurfaceF, baseRevision: UInt64, resetSurface: Bool = false,
               fullResync: () throws -> CanvasSurfaceF) throws {
        guard frame.revision >= lastRevision else { return }
        if !needsSnapshot, !resetSurface, baseRevision <= lastRevision, frame.view == currentView {
            if frame.revision == lastRevision { return }
            do {
                try commit(frame, rebuilding: false)
                return
            } catch {
                // A malformed delta or a failed allocation may be repairable from the publisher.
            }
        }
        needsSnapshot = true
        let snapshot = try fullResync()
        guard snapshot.revision >= frame.revision else { throw WallRenderError.staleSnapshot }
        try replace(with: snapshot)
    }

    /// Also the explicit reconnect/replay entry point. A new session may start at revision zero.
    func replace(with snapshot: CanvasSurfaceF) throws {
        needsSnapshot = true
        try commit(snapshot, rebuilding: true)
        needsSnapshot = false
    }

    private struct Upload {
        var key: PaintTile.Key
        var region: MTLRegion
        var byteOffset: Int
        var patch: DirtyPatchF

        static func split(_ patch: DirtyPatchF) -> [Upload] {
            var uploads = [Upload]()
            // Rust emits tile-local rectangles. A contiguous full-plane upload is also valid.
            let side = PaintTile.side
            let right = Int(patch.x + patch.width), bottom = Int(patch.y + patch.height)
            var y = Int(patch.y)
            while y < bottom {
                let height = min(side - y % side, bottom - y)
                var x = Int(patch.x)
                while x < right {
                    let width = min(side - x % side, right - x)
                    let key = PaintTile.Key(layer: patch.layerId, x: x / side, y: y / side)
                    let offset = ((y - Int(patch.y)) * Int(patch.width) + x - Int(patch.x)) * 4
                    uploads.append(Upload(key: key, region: MTLRegionMake2D(x % side, y % side, width, height),
                                          byteOffset: offset, patch: patch))
                    x += width
                }
                y += height
            }
            return uploads
        }

        func updateCoverage(_ mask: inout [UInt64]) throws {
            let origin = region.origin, size = region.size
            try patch.colorRgba.withUnsafeBytes { (color: UnsafeRawBufferPointer) in
                try patch.surfaceRgba.withUnsafeBytes { (aux: UnsafeRawBufferPointer) in
                    for row in 0..<size.height {
                        var bits = mask[origin.y + row]
                        var i = byteOffset + row * Int(patch.width) * 4
                        for col in 0..<size.width {
                            let alpha = color[i + 3]
                            guard color[i] <= alpha, color[i + 1] <= alpha, color[i + 2] <= alpha,
                                  alpha > 0 || (aux[i] | aux[i + 1] | aux[i + 2] | aux[i + 3]) == 0 else {
                                throw WallRenderError.invalidSurface
                            }
                            let bit = UInt64(1) << (origin.x + col)
                            bits = alpha > 0 ? bits | bit : bits & ~bit
                            i += 4
                        }
                        mask[origin.y + row] = bits
                    }
                }
            }
        }

        func write(to tile: PaintTile) -> Int {
            patch.colorRgba.withUnsafeBytes { color in
                patch.surfaceRgba.withUnsafeBytes { aux in
                    tile.write(region: region, color: color.baseAddress!.advanced(by: byteOffset),
                               aux: aux.baseAddress!.advanced(by: byteOffset), bytesPerRow: Int(patch.width) * 4)
                }
            }
        }
    }

    private func commit(_ surface: CanvasSurfaceF, rebuilding: Bool) throws {
        let ids = Set(surface.layers.map(\.id))
        guard ids.count == surface.layers.count, ids.count <= 32,
              ids.allSatisfy({ (1...255).contains($0) }) else { throw WallRenderError.invalidSurface }
        if let view = surface.view {
            let vectors = [view.frame.origin, view.frame.axisU, view.frame.axisV, view.frame.normal]
            guard vectors.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }),
                  (1...2048).contains(view.widthPx), (1...2048).contains(view.heightPx),
                  view.widthM.isFinite, view.heightM.isFinite, view.widthM > 0, view.heightM > 0,
                  view.minUM.isFinite, view.minVM.isFinite else { throw WallRenderError.invalidSurface }
        } else if !surface.patches.isEmpty {
            throw WallRenderError.invalidSurface
        }

        var masks = rebuilding ? [:] : coverage.filter { ids.contains($0.key.layer) }
        var uploads = [Upload]()
        for patch in surface.patches {
            guard let view = surface.view, patch.revision == surface.revision, ids.contains(patch.layerId),
                  patch.width > 0, patch.height > 0,
                  UInt64(patch.x) + UInt64(patch.width) <= view.widthPx,
                  UInt64(patch.y) + UInt64(patch.height) <= view.heightPx else { throw WallRenderError.invalidSurface }
            let size = Int(patch.width) * Int(patch.height) * 4
            guard patch.colorRgba.count == size, patch.surfaceRgba.count == size else {
                throw WallRenderError.invalidSurface
            }

            for upload in Upload.split(patch) {
                var mask = masks.removeValue(forKey: upload.key) ?? Array(repeating: 0, count: PaintTile.side)
                try upload.updateCoverage(&mask)
                if mask.contains(where: { $0 != 0 }) { masks[upload.key] = mask }
                uploads.append(upload)
            }
        }
        guard masks.count <= tileLimit else { throw WallRenderError.capacityReached }

        // Complete every fallible allocation before writing either plane. Reuse retired pairs
        // even during a full snapshot so a full 2048-square canvas never requires a second 32 MiB.
        var next = tiles.filter { masks[$0.key] != nil }
        var recycled = tiles.compactMap { masks[$0.key] == nil ? $0.value : nil }
        if !recycled.isEmpty || !uploads.isEmpty {
            reader?.waitUntilCompleted()
            reader = nil
        }
        var clear = rebuilding ? Array(next.values) : []
        for key in masks.keys where next[key] == nil {
            let tile = try recycled.popLast() ?? PaintTile(device: device)
            next[key] = tile
            clear.append(tile)
        }
        for tile in clear { uploadedBytes += UInt64(tile.clear()) }
        for upload in uploads {
            if let tile = next[upload.key] { uploadedBytes += UInt64(upload.write(to: tile)) }
        }
        visibleTiles = surface.layers.filter(\.visible).flatMap { layer in
            next.compactMap { key, tile in
                key.layer == layer.id ? (key, tile, layer.finish == .plasma) : nil
            }
        }
        coverage = masks
        tiles = next
        layers = surface.layers
        currentView = surface.view
        lastRevision = surface.revision
    }
}
