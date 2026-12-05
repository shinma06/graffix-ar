import SwiftUI

struct StreetSelection {
    private(set) var workId: WorkId?
    var pendingTarget: StreetTarget?

    mutating func select(_ id: WorkId) {
        workId = id
        pendingTarget = nil
    }

    mutating func select(_ target: StreetTarget) {
        workId = target.workId
        pendingTarget = target
    }

    mutating func takeTarget(for loaded: WorkId?) -> StreetTarget? {
        guard let target = pendingTarget, target.workId == loaded else { return nil }
        pendingTarget = nil
        return target
    }
}

struct StreetScreen: View {
    let store: StreetAppStore
    @Bindable var navigation: StreetNavigation
    let camera: StreetCamera
    let openInSpray: (StreetWallStyle, RewardF?) async throws -> Void
    @Environment(\.scenePhase) private var phase
    @State private var gallery = StreetGallery()
    @State private var shutter = StreetShutter()
    @State private var selection = StreetSelection()
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var sheet: Panel?
    @State private var alignment = StreetAlignment()
    @State private var autoLight = true
    @State private var message: String?
    private enum Panel: Int, Identifiable { case pieces, drop, music, alignment; var id: Self { self } }

    private var item: FeedItemF? {
        let feed = store.globalFeed
        return feed.first { $0.workId == selection.workId } ?? feed.first { $0.workId == CatalogWall.featuredWork } ?? feed.first
    }

    var body: some View {
        ZStack {
            StreetTheme.background.ignoresSafeArea()
            if camera.isLive {
                StreetCameraCanvas(camera: camera, artwork: gallery.surface, viewingArtwork: true, alignment: alignment, usesEnvironmentLight: autoLight)
                    .ignoresSafeArea().accessibilityIdentifier("street.camera")
            }
            GeometryReader { viewport in
                ScrollView {
                    VStack(spacing: 0) {
                        header.padding(.horizontal, 18).padding(.vertical, 8).background(StreetTheme.background)
                        CameraPermissionNote(camera: camera)
                        wall.frame(width: min(viewport.size.width - (typeSize.isAccessibilitySize ? 32 : 0),
                                          viewport.size.height * (typeSize.isAccessibilitySize ? 0.5 : 0.7)))
                            .frame(maxWidth: .infinity)
                        if let exhibit = gallery.exhibit, let item {
                            metadata(exhibit, item: item)
                        }
                        if typeSize.isAccessibilitySize { captureBar }
                    }
                }.scrollIndicators(.hidden)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { if !typeSize.isAccessibilitySize { captureBar } }
        .foregroundStyle(StreetTheme.chrome)
        .task(id: item?.workId) {
            guard let item else { return }
            do {
                try await gallery.load(item: item, store: store)
                while !Task.isCancelled {
                    try await Task.sleep(for: .seconds(60))
                    try await gallery.refresh(store: store)
                }
            } catch where !Task.isCancelled { message = error.streetMessage }
            catch {}
        }
        .task(id: phase) {
            if phase == .active { await camera.authorize() }
            else { shutter.cancel(); gallery.replay?.pause() }
        }
        .task(id: navigation.streetTarget) {
            guard let target = navigation.streetTarget else { return }
            do {
                _ = try await store.resolveFeedItem(target.workId)
                try Task.checkCancellation()
                guard navigation.streetTarget == target else { return }
                sheet = nil
                selection.select(target)
                alignment = store.alignment(for: target.workId)
                presentTarget()
            } catch where !Task.isCancelled { message = error.streetMessage }
            catch {}
            if navigation.streetTarget == target { navigation.streetTarget = nil }
        }
        .onChange(of: gallery.exhibit?.item.workId) { presentTarget() }
        .onDisappear { selection.pendingTarget = nil; shutter.cancel(); gallery.closeReplay() }
        .onChange(of: item?.workId, initial: true) { _, id in
            shutter.cancel()
            alignment = id.map(store.alignment(for:)) ?? StreetAlignment()
        }
        .onChange(of: camera.isLive) { shutter.cancel() }
        .onChange(of: camera.model.trackingWall) { _, tracked in
            if camera.isLive && !tracked { shutter.cancel(); gallery.replay?.pause() }
        }
        .onChange(of: gallery.replay?.error?.localizedDescription) { _, error in if let error { message = error } }
        .onChange(of: shutter.message) { _, error in
            if let error { message = error; shutter.message = nil }
        }
        .sheet(item: $sheet) { panel in panelView(panel).preferredColorScheme(.dark) }
        .sheet(item: $shutter.preview) { take in
            StreetCapturePreview(raw: take.raw, creator: take.creator, track: take.track, occlusion: take.occlusion)
        }
        .streetError($message)
    }

    private func presentTarget() {
        guard let target = selection.takeTarget(for: gallery.exhibit?.item.workId) else { return }
        if target.openDropSheet, gallery.exhibit?.drop != nil { sheet = .drop }
        if target.startReplay {
            do { try gallery.startReplay() } catch { message = error.streetMessage }
        }
    }

    private var header: some View {
        StreetSectionHeader(title: "Street", caption: "Graffix AR") {
            Button { sheet = .pieces } label: {
                HStack(spacing: 6) {
                    Image(systemName: "globe.asia.australia.fill")
                    Text(item.map { CatalogWall.resolve($0.workId, spot: gallery.piece?.spot).city } ?? "作品").font(StreetTheme.telemetry)
                    Image(systemName: "chevron.down").font(.caption2.bold())
                }
            }.buttonStyle(StreetControlStyle()).accessibilityLabel("展示する作品を選択")
                .accessibilityValue(item?.workId ?? "")
                .accessibilityIdentifier("street.pieces")
        }
    }

    private var wall: some View {
        ZStack {
            if !camera.isLive {
                if let surface = gallery.surface {
                    StreetWallCanvasLeaf(surface: surface)
                } else { StreetTheme.slate.overlay { ProgressView() } }
            }
            if gallery.replay == nil {
                Color.clear.contentShape(Rectangle()).onTapGesture {
                    do { try gallery.startReplay() } catch { message = error.streetMessage }
                }.accessibilityHidden(true)
            }
            ViewfinderCorners().stroke(StreetTheme.chalk.opacity(0.74), lineWidth: 1.5)
                .padding(12).allowsHitTesting(false).accessibilityHidden(true)
            VStack {
                ViewThatFits(in: .horizontal) {
                    HStack { WallModeButton(camera: camera, prefix: "street"); Spacer(); lighting }
                    VStack(alignment: .leading) { WallModeButton(camera: camera, prefix: "street"); lighting }
                }
                Spacer()
                if let replay = gallery.replay {
                    StreetReplayControls(replay: replay, close: gallery.closeReplay)
                } else {
                    HStack {
                        if camera.isLive {
                            CameraLockControl(camera: camera, align: { sheet = .alignment })
                        } else {
                            Label(gallery.style.material.label, systemImage: "square.3.layers.3d")
                                .font(StreetTheme.telemetry).padding(8).background(StreetTheme.asphalt, in: Capsule())
                        }
                        Spacer()
                        Button {
                            do { try gallery.startReplay() } catch { message = error.streetMessage }
                        } label: { Label("壁で再生", systemImage: "play.fill") }
                            .buttonStyle(StreetControlStyle(tint: StreetTheme.chrome, filled: true))
                            .disabled(gallery.exhibit == nil)
                            .accessibilityIdentifier("street.replay.start")
                    }
                }
            }.padding(20)
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("street.wall")
    }

    private var lighting: some View {
        VStack(alignment: .trailing, spacing: 4) {
            StreetLightBar(selection: Binding(get: { gallery.style.light }, set: { gallery.style.light = $0; autoLight = false }),
                           showsPreset: !camera.isLive || !autoLight)
            if camera.isLive {
                Button("環境光") { autoLight = true }
                    .buttonStyle(StreetControlStyle(tint: StreetTheme.amber, filled: autoLight))
                    .accessibilityIdentifier("street.light.auto")
            }
        }
    }

    private func metadata(_ exhibit: StreetExhibit, item: FeedItemF) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack { title(exhibit); Spacer(); reactions(item) }
                VStack(alignment: .leading) { title(exhibit); reactions(item) }
            }
            HStack {
                Text(exhibit.profile.name).font(.headline)
                Text("@\(exhibit.profile.id)").font(StreetTheme.telemetry).foregroundStyle(StreetTheme.chrome.opacity(0.85))
            }.accessibilityElement(children: .combine).accessibilityIdentifier("street.creator")
            if let drop = exhibit.drop {
                ViewThatFits(in: .horizontal) {
                    HStack { music(drop); Spacer(); claim }
                    VStack(alignment: .leading) { music(drop); claim }
                }
                DropCountdown(store: store, drop: drop, decision: gallery.piece?.windowStatus)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StreetTheme.inset)
    }

    private func title(_ exhibit: StreetExhibit) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let fresh = gallery.piece?.freshness {
                Label("鮮度 \(Double(fresh.opacityBps) / 100, specifier: "%.0f")%", systemImage: "waveform.path.ecg")
                    .font(StreetTheme.telemetry).foregroundStyle(StreetTheme.cyan)
                    .accessibilityIdentifier("street.freshness")
            }
            Text(exhibit.item.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
        }
    }

    private func music(_ drop: WallDropF) -> some View {
        Button { sheet = .music } label: {
            Label(drop.trackTitle, systemImage: "opticaldisc")
        }.buttonStyle(StreetControlStyle(tint: StreetTheme.violet))
            .accessibilityIdentifier("street.musicLink")
    }

    private var claim: some View {
        Button { sheet = .drop } label: {
            Label(gallery.piece?.windowStatus?.live == true ? "LIVE DROP" : "WALL DROP", systemImage: "shippingbox.fill")
                .font(StreetTheme.telemetry)
        }.buttonStyle(StreetControlStyle(tint: StreetTheme.magenta)).accessibilityIdentifier("street.claimDrop")
    }

    private func reactions(_ item: FeedItemF) -> some View {
        HStack(spacing: 5) {
            reaction(.heart, count: item.heartCount, selected: item.reactedHeart)
            reaction(.fire, count: item.fireCount, selected: item.reactedFire)
        }
    }

    private func reaction(_ kind: ReactionKind, count: UInt32, selected: Bool) -> some View {
        let heart = kind == .heart
        return Button {
            guard let id = item?.workId else { return }
            Task {
                do { _ = try await store.react(workId: id, kind: kind); try await gallery.refresh(store: store) }
                catch { message = error.streetMessage }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: heart ? "heart.fill" : "flame.fill")
                Text(count, format: .number).monospacedDigit()
            }
        }.buttonStyle(StreetControlStyle(tint: heart ? StreetTheme.magenta : StreetTheme.amber, filled: selected))
            .accessibilityLabel(heart ? "ハート" : "炎").accessibilityValue(String(count))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier(heart ? "street.heart" : "street.fire")
    }

    private var captureBar: some View {
        let recording = shutter.service?.reel.isRecording == true
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            HStack(spacing: 0) {
                mode(.photo, symbol: "camera.fill", label: "写真")
                mode(.reel, symbol: "video.fill", label: "リール")
            }.background(StreetTheme.slate, in: Capsule())
            Spacer()
            Button { capture() } label: {
                ZStack {
                    Circle().strokeBorder(StreetTheme.chrome, lineWidth: 2)
                    if recording { RoundedRectangle(cornerRadius: 5).fill(StreetTheme.magenta).padding(15) }
                    else { Circle().fill(shutter.mode == .reel ? StreetTheme.magenta : StreetTheme.chrome).padding(5) }
                }.frame(width: 52, height: 52)
            }
            .accessibilityLabel(recording ? "録画を停止" : shutter.mode == .photo ? "写真を撮影" : "録画を開始（最大30秒）")
            .accessibilityIdentifier(recording ? "capture.stop" : "capture.start")
            .disabled(gallery.exhibit == nil || shutter.busy && !recording)
            Spacer()
            Button {
                Task {
                    do { try await openInSpray(gallery.style, nil) } catch { message = error.streetMessage }
                }
            } label: { HStack(spacing: 2) { SprayCanGlyph().frame(width: 24, height: 24); Text("Spray") } }
                .buttonStyle(StreetControlStyle(tint: StreetTheme.cyan, filled: true))
                .accessibilityLabel("この壁で描く").accessibilityIdentifier("street.can")
        }
        .padding(.horizontal, 18).padding(.vertical, 5)
        .background(StreetTheme.background)
        .overlay(alignment: .top) { Rectangle().fill(StreetTheme.hairline).frame(height: 0.5) }
    }

    private func mode(_ mode: StreetShutter.Mode, symbol: String, label: String) -> some View {
        Button { shutter.mode = mode } label: { Image(systemName: symbol).padding(8).frame(minWidth: 44, minHeight: 44) }
            .foregroundStyle(shutter.mode == mode ? StreetTheme.asphalt : StreetTheme.chrome)
            .background(shutter.mode == mode ? StreetTheme.chrome : .clear, in: Circle())
            .disabled(shutter.busy).accessibilityLabel(label)
            .accessibilityAddTraits(shutter.mode == mode ? .isSelected : [])
            .accessibilityIdentifier(mode == .photo ? "capture.photo" : "capture.reel")
    }

    private func capture() {
        if shutter.service?.reel.isRecording == true { shutter.service?.reel.stop(); return }
        guard let exhibit = gallery.exhibit else { return }
        let service: StreetCaptureService
        if camera.isLive, let renderer = camera.model.renderer {
            service = StreetCaptureService(renderer: renderer)
        } else if let surface = gallery.surface {
            service = StreetCaptureService(surface: surface, size: CGSize(width: 1080, height: 1080))
        } else { return }
        shutter.release(service: service, creator: exhibit.profile.name, track: exhibit.drop?.trackTitle,
                        occlusion: camera.isLive ? camera.occlusion : "仮想壁")
    }

    @ViewBuilder private func panelView(_ panel: Panel) -> some View {
        switch panel {
        case .pieces:
            NavigationStack {
                List(store.globalFeed, id: \.workId) { candidate in
                    Button {
                        navigation.streetTarget = nil
                        selection.select(candidate.workId)
                        sheet = nil
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(CatalogWall.resolve(candidate.workId).city).font(StreetTheme.telemetry).foregroundStyle(StreetTheme.cyan)
                                Text(candidate.title).font(.headline)
                            }
                            Spacer()
                            if candidate.workId == item?.workId { Image(systemName: "checkmark") }
                        }.frame(minHeight: 44)
                    }.accessibilityIdentifier("street.piece." + candidate.workId)
                }.navigationTitle("壁の作品").presentationDetents([.medium, .large])
            }
        case .drop:
            if let exhibit = gallery.exhibit, let drop = exhibit.drop {
                StreetDropSheet(store: store, exhibit: exhibit, drop: drop, gallery: gallery) { reward in
                    try await openInSpray(gallery.style, reward)
                }.presentationDetents([.medium, .large])
            }
        case .music:
            if let drop = gallery.exhibit?.drop {
                VStack(alignment: .leading, spacing: 15) {
                    Image(systemName: "opticaldisc").font(.largeTitle).foregroundStyle(StreetTheme.violet)
                    Text(drop.trackTitle).font(.title.bold())
                    Text(drop.musicCreator).font(.headline)
                    if let link = drop.musicLink {
                        Button("確認済みの曲を \(link.service.name) で開く") {
                            Task {
                                do {
                                    guard try await store.openMusicLink(dropId: drop.id) else { throw URLError(.cannotLoadFromNetwork) }
                                    sheet = nil
                                } catch { sheet = nil; message = error.streetMessage }
                            }
                        }.buttonStyle(StreetControlStyle(tint: StreetTheme.violet, filled: true)).accessibilityIdentifier("street.music.open")
                    } else {
                        Text("ショーケースのオリジナル曲。外部配信リンクは未登録です。").font(.body)
                    }
                }.padding(24).presentationDetents([.medium]).presentationDragIndicator(.visible)
            }
        case .alignment:
            VStack(alignment: .leading) {
                Text("壁に合わせる").font(.title2.bold())
                Text("左右"); Slider(value: $alignment.horizontal, in: -1...1)
                    .accessibilityLabel("左右").accessibilityIdentifier("street.align.horizontal")
                Text("上下"); Slider(value: $alignment.vertical, in: -1...1)
                    .accessibilityLabel("上下").accessibilityIdentifier("street.align.vertical")
                Text("回転"); Slider(value: $alignment.degrees, in: -180...180)
                    .accessibilityLabel("回転").accessibilityIdentifier("street.align.rotation")
                Button("位置を確定") {
                    if let id = item?.workId { store.confirm(alignment, for: id) }
                    sheet = nil
                }.buttonStyle(StreetControlStyle(tint: StreetTheme.cyan))
                    .accessibilityIdentifier("street.align.apply")
                Button("別の面を選ぶ") {
                    camera.model.unlock(); alignment = StreetAlignment(); sheet = nil
                }.buttonStyle(StreetControlStyle()).accessibilityIdentifier("street.align.reset")
            }.padding().presentationDetents([.medium])
        }
    }


}

private struct CameraLockControl: View {
    let camera: StreetCamera
    let align: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("手動で壁に合わせる").font(StreetTheme.telemetry).padding(5)
                .background(StreetTheme.asphalt, in: Capsule()).accessibilityIdentifier("street.anchorTier")
            if camera.model.isLocked {
                Button("位置合わせ", action: align).buttonStyle(StreetControlStyle()).accessibilityIdentifier("street.align")
            } else {
                Button(camera.model.canLock ? "壁を確定" : "壁を探す") { camera.model.lockAimed() }
                    .buttonStyle(StreetControlStyle(tint: StreetTheme.amber)).disabled(!camera.model.canLock)
                    .accessibilityIdentifier("street.confirm")
            }
        }
    }
}
