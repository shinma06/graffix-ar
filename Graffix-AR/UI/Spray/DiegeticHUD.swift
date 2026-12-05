import SwiftUI

/// Rust が返す三つの半径を壁の表示単位へ写し、着弾点を境に二つの半楕円をつなぐ。
struct FlareReticle: View {
    let studio: SprayStudio
    let point: CGPoint
    let wallSide: CGFloat

    var body: some View {
        let cone = studio.camera.isLive ? studio.camera.model.flare : studio.virtual.flareCone
        let projection = studio.camera.isLive ? studio.camera.model.projectedFlare : []
        Canvas { context, _ in
            let scale = wallSide / (CGFloat(WallWindow.virtual.maxU - WallWindow.virtual.minU) * 1000)
            if let cone {
                let rx = CGFloat(cone.sideMm) * scale
                let top = CGFloat(cone.upMm) * scale, bottom = CGFloat(cone.downMm) * scale
                var outline: Path
                if studio.camera.isLive {
                    outline = Path()
                    outline.addLines(projection)
                } else {
                    outline = Self.outline(at: point, radius: rx, up: top, down: bottom)
                }
                outline.closeSubpath()
                context.stroke(outline, with: .color(StreetTheme.shadow.opacity(0.75)), lineWidth: 3)
                context.stroke(outline, with: .color(StreetTheme.cyan), lineWidth: 1.3)
            }
            var cross = Path()
            cross.move(to: CGPoint(x: point.x - 4, y: point.y))
            cross.addLine(to: CGPoint(x: point.x + 4, y: point.y))
            cross.move(to: CGPoint(x: point.x, y: point.y - 4))
            cross.addLine(to: CGPoint(x: point.x, y: point.y + 4))
            context.stroke(cross, with: .color(StreetTheme.chalk), lineWidth: 1)
        }
        .accessibilityElement().accessibilityLabel("フレアの半径")
        .accessibilityValue(cone.map { "横 \($0.sideMm)、上 \($0.upMm)、下 \($0.downMm) mm" } ?? "壁を検出中")
        .accessibilityIdentifier("spray.flareReticle")
        .allowsHitTesting(false)
    }

    static func outline(at center: CGPoint, radius: CGFloat, up: CGFloat, down: CGFloat) -> Path {
        var path = Path()
        let origin = CGAffineTransform(translationX: center.x, y: center.y)
        path.addArc(center: .zero, radius: 1, startAngle: .degrees(-180), endAngle: .zero, clockwise: false,
                    transform: origin.scaledBy(x: radius, y: up))
        path.addArc(center: .zero, radius: 1, startAngle: .zero, endAngle: .degrees(180), clockwise: false,
                    transform: origin.scaledBy(x: radius, y: down))
        path.closeSubpath()
        return path
    }
}

struct FlareDiagram: View {
    let session: VirtualStreetSession

    var body: some View {
        if let cone = session.flareCone {
            HStack(spacing: 12) {
                Canvas { context, size in
                    let radius = CGFloat(cone.sideMm), up = CGFloat(cone.upMm), down = CGFloat(cone.downMm)
                    let scale = min(size.width / max(2 * radius, 1), size.height / max(up + down, 1))
                    let center = CGPoint(x: size.width / 2, y: size.height / 2 + (up - down) * scale / 2)
                    let outline = FlareReticle.outline(at: center, radius: radius * scale, up: up * scale, down: down * scale)
                    context.fill(outline, with: .color(StreetTheme.cyan.opacity(0.18)))
                    context.stroke(outline, with: .color(StreetTheme.cyan), lineWidth: 1.5)
                    context.fill(Path(ellipseIn: CGRect(x: center.x - 2, y: center.y - 2, width: 4, height: 4)), with: .color(StreetTheme.chalk))
                }.frame(width: 68, height: 65).padding(4)
                VStack(alignment: .leading, spacing: 5) {
                    Text("着弾点からの広がり").font(.subheadline.bold())
                    Text("横 \(cone.sideMm) · 上 \(cone.upMm) · 下 \(cone.downMm) mm").font(StreetTheme.telemetry)
                }
                Spacer()
            }.padding(10).background(StreetTheme.elevated, in: RoundedRectangle(cornerRadius: 13))
        }
    }
}

struct DiegeticHUD: View {
    let studio: SprayStudio
    let configure: () -> Void
    var body: some View {
        let camera = studio.camera
        let distance = camera.isLive ? camera.model.distanceM.map { Int(($0 * 1000).rounded()) } : studio.virtual.can.distanceMm
        let tilt = camera.isLive ? camera.model.tiltDegrees : Int(studio.virtual.can.tiltDegrees)
        HStack(spacing: 6) {
            Button(action: configure) {
                HStack(spacing: 7) {
                    Image(systemName: "scope")
                    if let distance {
                        Text("\(Double(distance) / 10, specifier: "%.0f") cm")
                            .accessibilityIdentifier("spray.distance")
                    } else { Text("距離未取得").accessibilityIdentifier("spray.distance") }
                    Text("·")
                    Text(String(format: "%+d°", tilt)).accessibilityIdentifier("spray.tilt")
                }.font(StreetTheme.telemetry)
            }.buttonStyle(StreetControlStyle(tint: StreetTheme.cyan))
                .accessibilityLabel("距離とフレアを調整").accessibilityIdentifier("spray.adjust")
            if let distance, previewFullFlowDrips(distanceMm: UInt32(clamping: distance)) > 0 {
                Label("全圧で液だれ", systemImage: "drop.triangle.fill")
                    .font(StreetTheme.telemetry).foregroundStyle(StreetTheme.amber)
                    .padding(7).background(StreetTheme.asphalt, in: Capsule())
            }
        }
    }
}

struct ShakeRing: View {
    let studio: SprayStudio
    var body: some View {
        let percent = studio.camera.isLive ? Int((studio.camera.model.shakeLevel * 100).rounded()) : studio.virtual.shakePercent
        Button(action: studio.shake) {
            HStack(spacing: 8) {
                ZStack {
                    Circle().stroke(StreetTheme.chrome.opacity(0.4), lineWidth: 3)
                    Circle().trim(from: 0, to: CGFloat(percent) / 100).stroke(StreetTheme.amber, style: .init(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: "arrow.up.and.down").font(.caption.bold())
                }.frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text("缶を振る").font(.caption.bold())
                    Text("\(percent)%").font(StreetTheme.telemetry).foregroundStyle(StreetTheme.amber)
                        .accessibilityIdentifier("spray.shakeRing")
                }
            }
        }.buttonStyle(StreetControlStyle()).accessibilityLabel("缶を振る").accessibilityValue("\(percent)%")
            .accessibilityIdentifier("spray.shake")
    }
}

extension View {
    func releaseVirtualAim(whenGestureResets pressed: Bool, session: VirtualStreetSession,
                           clock: Binding<StrokeEventClock>) -> some View {
        onChange(of: pressed) { _, pressed in
            if !pressed {
                session.releaseAim()
                clock.wrappedValue = StrokeEventClock()
            }
        }
    }
}

struct StudioWall: View {
    let studio: SprayStudio
    let configure: () -> Void
    @State private var aim: CGPoint?
    @State private var eventClock = StrokeEventClock()
    @GestureState private var gesturePressed = false
    @State private var accessibleSpray: Task<Void, Never>?

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let rect = CGRect(x: 0, y: 0, width: side, height: side)
            let center = CGPoint(x: rect.midX, y: rect.midY)
            ZStack {
                if studio.camera.isLive {
                    StreetCameraCanvas(camera: studio.camera)
                } else if let surface = studio.surface {
                    StreetWallCanvasLeaf(surface: surface)
                } else {
                    StreetTheme.slate.overlay { ProgressView() }
                }
                if !studio.camera.isLive {
                    Color.clear.contentShape(Rectangle())
                        .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                            .updating($gesturePressed) { _, pressed, _ in pressed = true }
                            .onChanged { value in
                                aim = value.location
                                studio.virtual.aim(at: value.location, in: rect, time: eventClock.time(for: value.time))
                            }
                            .onEnded { value in
                                studio.virtual.endAim(at: value.location, in: rect, time: eventClock.time(for: value.time))
                                eventClock = StrokeEventClock()
                            })
                        .releaseVirtualAim(whenGestureResets: gesturePressed, session: studio.virtual, clock: $eventClock)
                        .accessibilityElement().accessibilityLabel("仮想壁。指でなぞって描く")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction {
                            accessibleSpray?.cancel()
                            studio.virtual.aim(at: aim ?? center, in: rect)
                            accessibleSpray = Task {
                                try? await Task.sleep(for: .milliseconds(250))
                                if !Task.isCancelled { studio.press(false) }
                            }
                        }.accessibilityIdentifier("virtual.pointer")
                }
                FlareReticle(studio: studio, point: studio.camera.isLive ? center : (aim ?? center), wallSide: side)
                ViewfinderCorners().stroke(StreetTheme.chalk.opacity(0.7)).padding(10).allowsHitTesting(false).accessibilityHidden(true)
                VStack {
                    HStack {
                        WallModeButton(camera: studio.camera, prefix: "spray")
                        Spacer()
                        if !studio.camera.isLive { StreetLightBar(selection: Bindable(studio).light) }
                    }
                    Spacer()
                    HStack {
                        DiegeticHUD(studio: studio, configure: configure)
                        Spacer()
                        if studio.camera.isLive {
                            Button(studio.camera.model.isLocked ? "解除" : "壁を固定") {
                                if studio.camera.model.isLocked { studio.camera.model.unlock() }
                                else { studio.camera.model.lockAimed() }
                            }.buttonStyle(StreetControlStyle(tint: StreetTheme.amber))
                                .accessibilityIdentifier("spray.lock")
                        }
                    }
                }.padding(16)
            }
            .frame(width: rect.width, height: rect.height)
            .clipped()
            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .aspectRatio(1, contentMode: .fit)
        .onDisappear { eventClock = StrokeEventClock(); accessibleSpray?.cancel(); studio.press(false) }
    }
}
