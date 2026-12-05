import SwiftUI

struct SprayScreen: View {
    let store: StreetAppStore
    @Bindable var studio: SprayStudio
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var panel: Panel?
    @State private var clearConfirmation = false
    @State private var title = ""
    @State private var saved: LocalWorkRecord?
    @State private var saving = false
    @State private var triggerRelease: Task<Void, Never>?
    @GestureState private var triggerPressed = false
    private enum Panel: String, Identifiable { case can, controls, layers, save; var id: Self { self } }
    private struct Connection: Equatable { let active, live: Bool }

    var body: some View {
        GeometryReader { viewport in
            ScrollView {
                VStack(spacing: 0) {
                    StreetSectionHeader(title: "Spray", caption: "Graffix AR") {
                        HStack(spacing: 4) {
                            history
                            StreetIcon(title: "作品を保存", symbol: "square.and.arrow.down", id: "spray.save", tint: StreetTheme.cyan, filled: true) {
                                title = LocalWorkStore.defaultTitle()
                                panel = .save
                            }
                        }
                    }.padding(.horizontal, 16).padding(.vertical, 8)
                    CameraPermissionNote(camera: studio.camera)
                    StudioWall(studio: studio) { panel = .controls }
                        .frame(width: min(viewport.size.width - (typeSize.isAccessibilitySize ? 32 : 0),
                                          viewport.size.height * (typeSize.isAccessibilitySize ? 0.5 : 0.7)))
                        .frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 9) {
                        HStack {
                            Button { panel = .can } label: {
                                HStack(spacing: 8) {
                                    CanSample(color: currentColor)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(studio.virtual.can.cap.studioName).font(.headline.bold())
                                        Text(studio.virtual.can.customColor == nil ? studio.finish.label : studio.reward?.title ?? studio.finish.label)
                                            .font(StreetTheme.telemetry).foregroundStyle(StreetTheme.chrome)
                                    }
                                    Image(systemName: "slider.horizontal.3")
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityLabel("缶・仕上げ・インクを選択").accessibilityIdentifier("spray.capWheel")
                            Spacer()
                            StreetIcon(title: "レイヤー", symbol: "square.3.layers.3d", id: "spray.layers.list", tint: StreetTheme.violet) { panel = .layers }
                            StreetIcon(title: "壁をクリア", symbol: "eraser", id: "spray.clear") {
                                studio.press(false)
                                clearConfirmation = true
                            }
                        }
                        CanCapWheel(studio: studio, detail: false)
                    }.padding(12).background(StreetTheme.inset)
                    if let saved {
                        Label("「\(saved.title)」を作品に保存しました", systemImage: "checkmark.circle.fill")
                            .font(.subheadline).foregroundStyle(StreetTheme.emerald)
                            .padding(8).accessibilityIdentifier("spray.saved")
                    }
                    if typeSize.isAccessibilitySize { bottomControls }
                }
            }.scrollIndicators(.hidden)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { if !typeSize.isAccessibilitySize { bottomControls } }
        .foregroundStyle(StreetTheme.chrome).background(StreetTheme.background)
        .task(id: Connection(active: phase == .active, live: studio.camera.isLive)) {
            guard phase == .active else { studio.stop(); return }
            await studio.run()
        }
        .onChange(of: studio.camera.model.lockedWallID) {
            if studio.camera.isLive { studio.applyPendingCameraFinish() }
        }
        .onChange(of: panel) { studio.press(false) }
        .onDisappear { triggerRelease?.cancel(); studio.stop() }
        .accessibilityHidden(panel != nil)
        .sheet(item: $panel) { panel in
            switch panel {
            case .can: tools
            case .controls: controls
            case .layers: LayerStackDrawer(studio: studio).presentationDetents([.large])
            case .save: saveSheet
            }
        }
        .confirmationDialog("壁の塗膜をクリアしますか？", isPresented: $clearConfirmation) {
            Button("クリア", role: .destructive) { Task { await studio.perform(.clear) } }
            Button("キャンセル", role: .cancel) {}
        }
        .streetError($studio.error)
    }

    private var currentColor: Color {
        if let custom = studio.virtual.can.customColor { return Color(ink: custom) }
        return supportedSprayColors().first { $0.id == studio.virtual.can.color }.map { Color(ink: $0.rgba) } ?? StreetTheme.chrome
    }

    private var history: some View {
        HStack(spacing: 3) {
            StreetIcon(title: "取り消す", symbol: "arrow.uturn.backward", id: "spray.undo") { Task { await studio.perform(.undo) } }
                .disabled(!studio.canUndo)
            StreetIcon(title: "やり直す", symbol: "arrow.uturn.forward", id: "spray.redo") { Task { await studio.perform(.redo) } }
                .disabled(!studio.canRedo)
        }
    }

    private var bottomControls: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout())
        return layout {
            ShakeRing(studio: studio)
            Spacer()
            Text(studio.camera.isLive ? "壁の中央へ" : "壁をなぞって描く")
                .font(.caption).foregroundStyle(StreetTheme.chrome)
            Spacer()
            SprayCanGlyph().fill(StreetTheme.asphalt)
                .frame(width: 32, height: 32)
                .frame(minWidth: 66, minHeight: 46).background(StreetTheme.cyan, in: Capsule()).contentShape(Capsule())
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($triggerPressed) { _, pressed, _ in pressed = true }
                    .onChanged { _ in studio.press(true) }
                    .onEnded { _ in studio.press(false) })
                .onChange(of: triggerPressed) { _, pressed in if !pressed { studio.press(false) } }
                .accessibilityElement().accessibilityLabel("噴射").accessibilityAddTraits(.isButton)
                .accessibilityAction {
                    triggerRelease?.cancel()
                    studio.press(true)
                    triggerRelease = Task {
                        try? await Task.sleep(for: .milliseconds(250))
                        if !Task.isCancelled { studio.press(false) }
                    }
                }.accessibilityIdentifier("spray.trigger")
        }.padding(.horizontal, 16).padding(.vertical, 6).background(StreetTheme.background)
    }

    private var tools: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                sheetHeading("Can & Cap", caption: "缶の装備", id: "spray.tools.close")
                CanCapWheel(studio: studio, detail: true)
                if let reward = studio.reward, studio.virtual.can.customColor == reward.color {
                    Label(reward.title, systemImage: "checkmark.seal.fill").foregroundStyle(StreetTheme.magenta)
                }
            }.padding(20)
        }
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        .presentationBackground(StreetTheme.inset)
    }

    private var controls: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                sheetHeading("Flare", caption: "噴射の調整", id: "spray.controls.close")
                if !studio.camera.isLive {
                    FlareDiagram(session: studio.virtual)
                    HStack(spacing: 4) {
                        ForEach(supportedWallMaterials(), id: \.self) { material in
                            Button(material.label) { studio.virtual.can.material = material }
                                .buttonStyle(StreetControlStyle(tint: StreetTheme.cyan, filled: studio.virtual.can.material == material))
                                .accessibilityAddTraits(studio.virtual.can.material == material ? .isSelected : [])
                                .accessibilityIdentifier("virtual.material." + material.key)
                        }
                    }
                    slider("距離", value: .init(get: { Double(studio.virtual.can.distanceMm) }, set: { studio.virtual.can.distanceMm = Int($0) }),
                           range: 100...600, unit: "mm", id: "virtual.distance")
                    slider("フレアの傾き", value: Bindable(studio.virtual).can.tiltDegrees,
                           range: -60...60, unit: "°", id: "virtual.tilt")
                }
                slider("バルブ圧", value: .init(get: { studio.virtual.can.pressurePercent }, set: studio.pressure),
                       range: 0...100, unit: "%", id: studio.camera.isLive ? "spray.pressure" : "virtual.pressure")
                HStack {
                    ForEach([SprayModeF.real, .casual], id: \.self) { mode in
                        Button(mode == .real ? "リアル" : "補助つき") { studio.choose(mode) }
                            .buttonStyle(StreetControlStyle(tint: StreetTheme.cyan, filled: studio.virtual.can.mode == mode))
                            .accessibilityAddTraits(studio.virtual.can.mode == mode ? .isSelected : [])
                            .accessibilityIdentifier("spray.mode." + String(describing: mode))
                    }
                }
                Toggle("スプレー音", isOn: $studio.audio).accessibilityIdentifier("spray.audio")
                Toggle("触覚", isOn: $studio.haptics).accessibilityIdentifier("spray.haptics")
            }.padding(20)
        }
        .presentationDetents([.large]).presentationDragIndicator(.visible).presentationBackground(StreetTheme.inset)
    }

    private func slider(_ label: String, value: Binding<Double>, range: ClosedRange<Double>, unit: String, id: String) -> some View {
        VStack(spacing: 2) {
            HStack {
                Text(label).font(.headline)
                Spacer()
                Text("\(Int(value.wrappedValue)) \(unit)").font(StreetTheme.telemetry)
            }
            Slider(value: value, in: range, step: 1).frame(minHeight: 44)
                .accessibilityLabel(label).accessibilityValue("\(Int(value.wrappedValue)) \(unit)").accessibilityIdentifier(id)
        }
    }

    private func sheetHeading(_ title: String, caption: String, id: String) -> some View {
        StreetSectionHeader(title: title, caption: caption) {
            StreetIcon(title: "閉じる", symbol: "xmark", id: id) { panel = nil }
        }
    }

    private var saveSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            sheetHeading("作品を保存", caption: "GFXC", id: "spray.save.close")
            TextField("作品名", text: $title).textFieldStyle(.roundedBorder).accessibilityIdentifier("spray.save.title")
            Button("原稿を保存") {
                saving = true
                Task {
                    defer { saving = false }
                    do {
                        saved = try await studio.save(title: title.trimmingCharacters(in: .whitespacesAndNewlines), store: store)
                        panel = nil
                    } catch { panel = nil; studio.error = error.streetMessage }
                }
            }.buttonStyle(StreetControlStyle(tint: StreetTheme.cyan, filled: true))
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("spray.save.confirm")
        }.padding(20).disabled(saving).interactiveDismissDisabled(saving)
            .presentationDetents([.medium]).presentationBackground(StreetTheme.inset)
    }
}
