import MetalKit
import SwiftUI

struct MetalWallCanvasView: UIViewRepresentable {
    let renderer: PhotorealWallRenderer
    var appearance: WallAppearance
    var wallWindow: WallWindow?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(renderer: PhotorealWallRenderer, appearance: WallAppearance, wallWindow: WallWindow? = nil) {
        self.renderer = renderer
        self.appearance = appearance
        self.wallWindow = wallWindow
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MTKView {
        let view = WallDisplay(frame: .zero, device: renderer.device)
        view.colorPixelFormat = PhotorealWallRenderer.outputFormat
        view.delegate = context.coordinator
        view.isOpaque = true
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        context.coordinator.canvas = self
    }

    private final class WallDisplay: MTKView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let screen = window?.windowScene?.screen { preferredFramesPerSecond = screen.maximumFramesPerSecond }
        }
    }

    @MainActor final class Coordinator: NSObject, MTKViewDelegate {
        var canvas: MetalWallCanvasView
        init(_ canvas: MetalWallCanvasView) { self.canvas = canvas }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            let renderer = canvas.renderer
            guard let drawable = view.currentDrawable, let command = renderer.queue.makeCommandBuffer() else { return }
            var appearance = canvas.appearance
            appearance.reduceMotion = appearance.reduceMotion || canvas.reduceMotion
            do {
                try renderer.encode(into: drawable.texture, on: command, appearance: appearance, wallWindow: canvas.wallWindow)
                command.present(drawable)
                renderer.submit(command)
            } catch {
                return
            }
        }
    }
}
