import ARKit
import AVFoundation
import RealityKit
import SwiftUI

/// 利用者が選んだ壁座標への表示変換。原稿の座標・ストロークは変更しない。
struct StreetAlignment: Equatable {
    var horizontal = 0.0
    var vertical = 0.0
    var degrees = 0.0

    func apply(to frame: CanvasFrameF) -> CanvasFrameF {
        func vector(_ p: Vec3F) -> SIMD3<Float> { SIMD3(p.x, p.y, p.z) }
        func record(_ p: SIMD3<Float>) -> Vec3F { .init(x: p.x, y: p.y, z: p.z) }
        let u = vector(frame.axisU), v = vector(frame.axisV)
        let angle = Float(degrees) * .pi / 180
        return CanvasFrameF(origin: record(vector(frame.origin) + Float(horizontal) * u + Float(vertical) * v),
                            axisU: record(cos(angle) * u + sin(angle) * v),
                            axisV: record(-sin(angle) * u + cos(angle) * v), normal: frame.normal)
    }
}

@MainActor @Observable
final class StreetCamera {
    static var supported: Bool {
        #if targetEnvironment(simulator)
        false
        #else
        ARWorldTrackingConfiguration.isSupported
        #endif
    }

    var wantsCamera = StreetCamera.supported
    private(set) var permission = AVCaptureDevice.authorizationStatus(for: .video)
    var isLive: Bool { Self.supported && wantsCamera && permission == .authorized }
    let model = GraffixViewModel(engine: Engine())
    @ObservationIgnored private var arView: ARView?
    @ObservationIgnored private var delegate: ARSessionCoordinator?
    @ObservationIgnored private var configuration: ARConfiguration?

    var occlusion: String { arView?.accessibilityValue ?? "仮想壁" }

    func authorize() async {
        guard wantsCamera, Self.supported else { return }
        var status = AVCaptureDevice.authorizationStatus(for: .video)
        if status == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .video)
            status = AVCaptureDevice.authorizationStatus(for: .video)
        }
        permission = status
    }

    func mount(in host: UIView) {
        guard isLive else { return }
        let view: ARView
        if let arView {
            view = arView
            if let configuration { view.session.run(configuration) }
        } else {
            view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
            let coordinator = ARSessionCoordinator(engine: model.engine, sprayInput: model.sprayInput)
            configuration = coordinator.attach(arView: view, viewModel: model)
            delegate = coordinator
            arView = view
        }
        view.frame = host.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.addSubview(view)
    }

    func unmount(from host: UIView) {
        guard let arView, arView.superview === host else { return }
        model.spraying = false
        model.sprayInput.invalidate()
        model.engine.stopSensory()
        model.stopShakeDetection()
        arView.session.pause()
        arView.removeFromSuperview()
    }
}

struct StreetCameraCanvas: UIViewRepresentable {
    let camera: StreetCamera
    var artwork: StreetWallSurface?
    var viewingArtwork = false
    var alignment = StreetAlignment()
    var usesEnvironmentLight = true

    private final class CameraHost: UIView {
        let camera: StreetCamera
        var artwork: StreetWallSurface?
        var viewingArtwork = false
        var alignment = StreetAlignment()
        var environmentLight = true
        init(_ camera: StreetCamera) { self.camera = camera; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { camera.unmount(from: self) }
            else { camera.mount(in: self); updateArtwork() }
        }
        func updateArtwork() {
            guard window != nil, let renderer = camera.model.renderer else { return }
            renderer.alignment = alignment
            renderer.usesEnvironmentLight = environmentLight
            renderer.show(artwork, viewingArtwork: viewingArtwork)
        }
    }

    func makeCoordinator() -> StreetCamera { camera }
    func makeUIView(context: Context) -> UIView {
        CameraHost(camera)
    }
    func updateUIView(_ host: UIView, context: Context) {
        guard let host = host as? CameraHost else { return }
        host.artwork = artwork
        host.viewingArtwork = viewingArtwork
        host.alignment = alignment
        host.environmentLight = usesEnvironmentLight
        host.updateArtwork()
    }
    static func dismantleUIView(_ host: UIView, coordinator: StreetCamera) { coordinator.unmount(from: host) }
}

struct WallModeButton: View {
    let camera: StreetCamera
    let prefix: String
    var body: some View {
        if StreetCamera.supported {
            Button {
                camera.wantsCamera = !camera.isLive
                if camera.wantsCamera { Task { await camera.authorize() } }
            } label: {
                Label(camera.isLive ? "仮想壁へ" : "AR 壁へ", systemImage: camera.isLive ? "square.grid.3x3" : "viewfinder")
            }
            .buttonStyle(StreetControlStyle())
            .accessibilityIdentifier(camera.isLive ? prefix + ".virtualWall" : "virtual.exit")
        } else {
            Label("仮想壁", systemImage: "square.grid.3x3")
                .font(StreetTheme.telemetry).padding(.horizontal, 12).padding(.vertical, 8)
                .background(StreetTheme.asphalt, in: Capsule())
                .accessibilityIdentifier(prefix + ".virtualWall")
        }
    }
}

struct CameraPermissionNote: View {
    let camera: StreetCamera
    @Environment(\.openURL) private var openURL
    var body: some View {
        if camera.wantsCamera && (camera.permission == .denied || camera.permission == .restricted) {
            HStack {
                Text("カメラが許可されていないため、仮想壁を表示しています。")
                    .font(.footnote).foregroundStyle(StreetTheme.amber)
                Button("設定を開く") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }.buttonStyle(StreetControlStyle()).accessibilityIdentifier("street.permission")
            }.padding(.horizontal, 12)
        }
    }
}
