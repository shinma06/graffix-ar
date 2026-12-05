import SwiftUI

/// フレームごとに変わる appearance を読むのはこのビューだけ。入力座標は親の正方形に属する。
struct StreetWallCanvasLeaf: View {
    let surface: StreetWallSurface

    var body: some View {
        surface.canvas.accessibilityHidden(true)
    }
}
