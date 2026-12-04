import ARKit
import CoreGraphics
import RealityKit
import UIKit

/// Owns AR presentation and camera-inclusive snapshots of the occluded wall.
@MainActor
final class WallCanvasRenderer {
    private weak var arView: ARView?
    private let wall: ARWallRealityBridge?
    private var highlightEntity: ModelEntity?
    private var highlightSizeKey: (Int, Int) = (-1, -1)
    private var highlightLocked = false

    init(arView: ARView) {
        self.arView = arView
        wall = ARWallRealityBridge(arView: arView)
    }

    /// 撮影: カメラ映像込みの ARView スナップショット。
    func snapshot() async -> UIImage? {
        guard let arView else { return nil }
        return await withCheckedContinuation { cont in
            arView.snapshot(saveToHDR: false) { image in
                cont.resume(returning: image)
            }
        }
    }

    func update(_ frame: FrameOutputF, engine: Engine) {
        wall?.update(frame, engine: engine)
    }

    func requestCanvasRender(engine: Engine) {
        wall?.refresh(engine: engine)
    }

    // MARK: - Aim/lock highlight

    func updateHighlight(plane: PlaneRenderInfo?, locked: Bool) {
        guard let arView, let plane, !(locked && wall?.showsPaint == true) else {
            highlightEntity?.parent?.removeFromParent()
            highlightEntity = nil
            return
        }
        let entity: ModelEntity
        if let existing = highlightEntity {
            entity = existing
        } else {
            entity = ModelEntity()
            let anchorEntity = AnchorEntity(world: matrix_identity_float4x4)
            anchorEntity.addChild(entity)
            arView.scene.addAnchor(anchorEntity)
            highlightEntity = entity
        }
        let color: UIColor = locked ? .systemGreen.withAlphaComponent(0.18)
                                    : .systemCyan.withAlphaComponent(0.15)
        // Rebuild the mesh only when the detected extent actually changes.
        let sizeKey = (Int(plane.extentWidth * 100), Int(plane.extentHeight * 100))
        if sizeKey != highlightSizeKey || entity.model == nil {
            entity.model = .init(
                mesh: .generatePlane(width: plane.extentWidth,
                                     depth: plane.extentHeight),
                materials: [UnlitMaterial(color: color)]
            )
            highlightSizeKey = sizeKey
        } else if locked != highlightLocked {
            entity.model?.materials = [UnlitMaterial(color: color)]
        }
        highlightLocked = locked
        // Extent rect: centered at anchor center, yawed by rotationOnYAxis
        // in plane-local space, then the anchor's world transform.
        let theta = plane.rotationOnYAxis
        var local = matrix_identity_float4x4
        local.columns.0 = SIMD4<Float>(cos(theta), 0, -sin(theta), 0)
        local.columns.2 = SIMD4<Float>(sin(theta), 0, cos(theta), 0)
        local.columns.3 = SIMD4<Float>(plane.center, 1)
        entity.setTransformMatrix(plane.transform * local, relativeTo: nil)
    }
}
