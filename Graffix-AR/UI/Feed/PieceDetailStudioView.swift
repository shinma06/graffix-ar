import SwiftUI

/// 状態変更と画面の時計は MainActor、画素・シーク・動画計画は Graffix Core が担当する。
@MainActor @Observable
final class PieceStudio {
    enum Mode { case scene, timelapse }
    enum Preview: Equatable {
        case scene(SceneConfigF, Float)
        case paused(SceneConfigF, UInt32)
        case playing(SceneConfigF)
    }

    let work: SavedWork
    let info: SavedWorkInfoF
    let exporter = TimelapseExportModel()
    private let renderer: StudioRenderer
    var mode = Mode.scene {
        didSet { if mode != oldValue { stop() } }
    }
    var scene = SceneConfigF(lighting: .day, material: .concrete, wallColor: nil)
    var distance = sceneViewingRange().defaultDistanceM
    private(set) var exportPlan: TimelapseExportPlanF
    var speed: Double = 2 {
        didSet {
            if speed != oldValue { exportPlan = work.timelapseExportPlan(request: defaultTimelapseExportRequest(speed: Float(speed))) }
        }
    }
    var includeCredit = true
    private(set) var playing = false
    private(set) var position: Double
    private(set) var image: UIImage?
    private(set) var renderedMs: UInt32 = 0
    private(set) var progress: TimelapseProgressF?
    private(set) var viewWidthM: Float = 0
    private(set) var renderError: String?
    var duration: Double { Double(info.timelapseDurationMs) }

    init(work: SavedWork, info: SavedWorkInfoF) {
        self.work = work
        self.info = info
        renderer = StudioRenderer(work: work)
        position = Double(info.timelapseDurationMs)
        exportPlan = work.timelapseExportPlan(request: defaultTimelapseExportRequest(speed: 2))
    }

    static func load(_ id: WorkId, from store: StreetAppStore) async throws -> PieceStudio {
        if let draft = store.works.works.first(where: { $0.id == id }) {
            let stored = try await store.works.decodedCanvas(for: draft)
            var info = stored.work.info()
            info.hasRecordedTiming = stored.recorded
            return PieceStudio(work: stored.work, info: info)
        }
        let work = try await store.savedWork(id: id)
        return PieceStudio(work: work, info: work.info())
    }

    var preview: Preview {
        switch mode {
        case .scene: .scene(scene, distance)
        case .timelapse: playing ? .playing(scene) : .paused(scene, UInt32(position))
        }
    }

    func togglePlayback() {
        guard mode == .timelapse, info.strokeCount > 0 else { return }
        if !playing && position >= duration { position = 0 }
        playing.toggle()
    }

    func seek(to ms: Double) {
        guard ms.isFinite else { return }
        playing = false
        position = min(max(0, ms), duration)
    }

    func advance(by elapsed: Duration) {
        guard playing else { return }
        position = min(duration, position + max(0, elapsed.secondsValue) * 1000 * speed)
        if position == duration { playing = false }
    }

    func updatePreview() async {
        let request = preview
        do {
            var clock = ContinuousClock.now
            repeat {
                let timestamp = UInt32(position)
                let result = try await renderer.frame(request, at: timestamp)
                try Task.checkCancellation()
                guard preview == request else { return }
                image = UIImage(raster: result.raster)
                viewWidthM = result.raster.viewWidthM
                renderedMs = timestamp
                progress = result.progress
                renderError = nil
                guard playing else { return }
                try await Task.sleep(for: .milliseconds(16))
                guard preview == request else { return }
                let now = ContinuousClock.now
                advance(by: now - clock)
                clock = now
            } while playing
        } catch where !Task.isCancelled && preview == request {
            image = nil
            playing = false
            renderError = "作品のプレビューを描画できませんでした。"
        } catch {}
    }

    func export() {
        guard info.strokeCount > 0 else { return }
        playing = false
        let request = defaultTimelapseExportRequest(speed: Float(speed))
        exporter.start(work.timelapseExport(request: request, scene: scene))
    }

    func stop() {
        playing = false
        exporter.cancel()
    }
}

private actor StudioRenderer {
    let work: SavedWork
    let replay: TimelapseReplay

    init(work: SavedWork) {
        self.work = work
        replay = work.replay()
    }

    func frame(_ request: PieceStudio.Preview, at ms: UInt32) throws -> (raster: RasterImageF, progress: TimelapseProgressF?) {
        try Task.checkCancellation()
        switch request {
        case let .scene(scene, distance):
            return (try work.renderScene(scene: scene, framing: .viewingDistance(meters: distance),
                                         width: 800, height: 600), nil)
        case let .playing(scene), let .paused(scene, _):
            return (try replay.renderFrame(tMs: ms, scene: scene, framing: .fitWork, width: 800, height: 600),
                    work.timelapseProgress(tMs: ms))
        }
    }
}

struct PieceDetailStudioView: View {
    let store: StreetAppStore
    let piece: StudioPiece
    @Environment(\.dismiss) private var dismiss
    @State private var studio: PieceStudio?
    @State private var failed = false
    @State private var retry = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(piece.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text(piece.creatorName).font(.headline).foregroundStyle(StreetTheme.violet)
                if let studio {
                    StudioControls(studio: studio, piece: piece)
                    if let draft = store.works.works.first(where: { $0.id == piece.id }) {
                        DraftPublication(store: store, draft: draft)
                    }
                } else if failed {
                    ContentUnavailableView("作品を開けませんでした", systemImage: "exclamationmark.triangle")
                    Button("再読込") { retry += 1 }.accessibilityIdentifier("workDetail.retry")
                } else {
                    ProgressView("作品を読み込み中")
                }
                if store.works.works.contains(where: { $0.id == piece.id }) {
                    DeleteWorkButton(store: store, piece: piece, identifier: "workDetail.delete") { dismiss() }
                }
            }
            .padding(16)
        }
        .background(StreetTheme.asphalt)
        .navigationTitle("作品スタジオ")
        .toolbarVisibility(.visible, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: Request(id: piece.id, retry: retry)) {
            studio = nil
            failed = false
            do {
                let result = try await PieceStudio.load(piece.id, from: store)
                try Task.checkCancellation()
                studio = result
            } catch where !Task.isCancelled { failed = true }
            catch {}
        }
    }

    private struct Request: Equatable { let id: WorkId; let retry: Int }
}

struct DeleteWorkButton: View {
    let store: StreetAppStore
    let piece: StudioPiece
    let identifier: String
    var onDelete: () -> Void = {}
    @State private var confirming = false
    @State private var deleting = false
    @State private var error: String?

    var body: some View {
        Button(role: .destructive) { confirming = true } label: {
            Label("作品を削除", systemImage: "trash")
        }
        .buttonStyle(StreetControlStyle(tint: StreetTheme.magenta))
        .accessibilityLabel("「\(piece.title)」を削除")
        .accessibilityIdentifier(identifier)
        .disabled(deleting)
        .alert("「\(piece.title)」を削除しますか？", isPresented: $confirming) {
            Button("削除する", role: .destructive) {
                deleting = true
                Task {
                    defer { deleting = false }
                    do { try await store.deleteWork(id: piece.id); onDelete() }
                    catch { self.error = error.streetMessage }
                }
            }.accessibilityIdentifier("work.delete.confirm")
            Button("キャンセル", role: .cancel) {}.accessibilityIdentifier("work.delete.cancel")
        } message: {
            Text("端末の原稿と作品への反応を削除します。公開中の作品は Feed と Map からも消えます。この操作は取り消せません。")
        }
        .streetError($error)
    }
}

private struct StudioControls: View {
    @Bindable var studio: PieceStudio
    let piece: StudioPiece
    @Environment(\.scenePhase) private var phase

    var body: some View {
        @Bindable var exporter = studio.exporter
        Picker("スタジオの表示", selection: $studio.mode) {
            Text("シーン").tag(PieceStudio.Mode.scene)
            Text("タイムラプス").tag(PieceStudio.Mode.timelapse)
        }
        .modifier(CatalogSegments())
        .accessibilityIdentifier("workDetail.mode")

        VStack(alignment: .leading, spacing: 10) {
            StreetTheme.slate.aspectRatio(4 / 3, contentMode: .fit)
                .overlay {
                    if let image = studio.image {
                        Image(uiImage: image).resizable().scaledToFit()
                    } else if studio.renderError == nil { ProgressView() }
                }
                .clipShape(.rect(cornerRadius: 14))
                .accessibilityElement()
                .accessibilityAddTraits(.isImage)
                .accessibilityLabel(studio.mode == .scene ? "シーンプレビュー" : "タイムラプスプレビュー")
                .accessibilityIdentifier(studio.mode == .scene ? "workDetail.scene.preview" : "workDetail.timelapse.preview")
            if let error = studio.renderError { Text(error).foregroundStyle(StreetTheme.amber) }
            if studio.mode == .scene { sceneControls } else { playbackControls }
        }
        .task(id: PreviewRequest(preview: studio.preview, active: phase == .active)) {
            guard phase == .active else { return }
            await studio.updatePreview()
        }
        .onChange(of: phase) { _, new in if new != .active { studio.stop() } }
        .onDisappear {
            studio.stop()
            if let file = studio.exporter.exported {
                try? file.discard()
                studio.exporter.exported = nil
            }
        }
        .sheet(item: $exporter.exported) { file in
            let credit = "\(piece.title) — \(piece.creatorName)"
            ShareSheet(items: studio.includeCredit ? [file.url, credit] : [file.url])
                .onDisappear { try? file.discard() }
        }
    }

    private struct PreviewRequest: Equatable { let preview: PieceStudio.Preview; let active: Bool }

    private var sceneControls: some View {
        let range = sceneViewingRange()
        return VStack(alignment: .leading, spacing: 12) {
            Text(String(format: "%.1f m 離れた視点 ・ 視野の幅 %.1f m（%.0f°）・ 作品 %.2f × %.2f m",
                        studio.distance, studio.viewWidthM, range.cameraHfovDeg, studio.info.widthM, studio.info.heightM))
                .font(.subheadline.monospacedDigit()).accessibilityIdentifier("workDetail.scene.caption")
            Picker("照明", selection: $studio.scene.lighting) {
                ForEach(supportedSceneLightings(), id: \.self) { Text($0.label).tag($0) }
            }
            .modifier(CatalogSegments()).accessibilityIdentifier("workDetail.scene.lighting")
            Picker("壁の素材", selection: $studio.scene.material) {
                ForEach(supportedWallMaterials(), id: \.self) { Text($0.label).tag($0) }
            }
            .modifier(CatalogSegments()).accessibilityIdentifier("workDetail.scene.material")
            Text("壁の色").font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    wallColor(nil, color: StreetTheme.slate)
                    ForEach(supportedWallColors(), id: \.id) { wallColor($0.id, color: Color(ink: $0.rgba)) }
                }
            }
            Text(String(format: "視距離 %.1f m", studio.distance)).font(.headline.monospacedDigit())
            Slider(value: $studio.distance, in: range.minDistanceM...range.maxDistanceM, step: 0.5) {
                Text("視距離")
            } minimumValueLabel: { Text("0.5") } maximumValueLabel: { Text("30 m") }
            .frame(minHeight: 44)
            .accessibilityValue(String(format: "%.1f メートル", studio.distance))
            .accessibilityIdentifier("workDetail.scene.distance")
        }
        .catalogPanel()
    }

    private func wallColor(_ id: WallColorF?, color: Color) -> some View {
        let selected = studio.scene.wallColor == id
        return Button { studio.scene.wallColor = id } label: {
            VStack(spacing: 3) {
                Circle().fill(color).frame(width: 30, height: 30)
                    .overlay { Circle().strokeBorder(selected ? StreetTheme.cyan : StreetTheme.chrome, lineWidth: selected ? 4 : 1) }
                Text(id?.label ?? "素材の色").font(.caption)
            }
            .frame(minWidth: 44, minHeight: 48)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("workDetail.scene.wallColor.\(id.map { String(describing: $0) } ?? "material")")
    }

    private var playbackControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button { studio.togglePlayback() } label: {
                    Image(systemName: studio.playing ? "pause.fill" : "play.fill")
                }
                .buttonStyle(StreetControlStyle(tint: StreetTheme.cyan, filled: true))
                .accessibilityLabel(studio.playing ? "一時停止" : "再生")
                .accessibilityIdentifier("workDetail.timelapse.playPause")
                Slider(value: Binding(get: { studio.position }, set: studio.seek), in: 0...max(1, studio.duration)) {
                    Text("再生位置")
                }
                .frame(minHeight: 44)
                .accessibilityValue(String(format: "%.1f 秒", studio.position / 1000))
                .accessibilityIdentifier("workDetail.timelapse.scrubber")
            }
            .disabled(studio.info.strokeCount == 0)
            Picker("再生速度", selection: $studio.speed) {
                ForEach([1, 2, 4, 8], id: \.self) { Text("×\($0)").tag(Double($0)) }
            }
            .modifier(CatalogSegments()).accessibilityIdentifier("workDetail.timelapse.speed")
            if let progress = studio.progress {
                let shown = progress.activeStroke.map { $0 + 1 } ?? progress.completedStrokes
                Text(String(format: "ストローク %d / %d ・ %.1f / %.1f 秒",
                            shown, studio.info.strokeCount, Double(studio.renderedMs) / 1000, studio.duration / 1000))
                    .font(.subheadline.monospacedDigit())
                    .accessibilityIdentifier("workDetail.timelapse.status")
            }
            if !studio.info.hasRecordedTiming && studio.info.strokeCount > 0 {
                Label("記録時刻がないため、描いた順に一定の速さで再生します。", systemImage: "clock")
                    .font(.subheadline).accessibilityIdentifier("workDetail.timelapse.timingNote")
            }
            Divider()
            let plan = studio.exportPlan
            Text(String(format: "%d × %d ・ %d fps ・ %.1f 秒", plan.width, plan.height, plan.fps,
                        Double(plan.videoDurationMs) / 1000)).font(.headline.monospacedDigit())
            if plan.spedUp {
                Text(String(format: "完成画を含めて %d 秒以内に収めるため、×%.1f で書き出します。",
                            plan.maxVideoMs / 1000, plan.speed)).font(.subheadline)
            }
            Toggle("共有文に作品名と作者名を添える", isOn: $studio.includeCredit)
                .frame(minHeight: 44).accessibilityIdentifier("workDetail.timelapse.credit")
            if studio.exporter.isExporting {
                ProgressView(value: studio.exporter.progress) { Text("MP4 を書き出し中") }
                    currentValueLabel: { Text(studio.exporter.progress, format: .percent) }
                    .accessibilityValue(studio.exporter.progress.formatted(.percent))
                    .accessibilityIdentifier("workDetail.timelapse.progress")
                Button("書き出しを取り消す", role: .cancel) { studio.exporter.cancel() }
                    .buttonStyle(StreetControlStyle(tint: StreetTheme.cyan)).accessibilityIdentifier("workDetail.timelapse.cancel")
            } else {
                Button { studio.export() } label: {
                    Label("MP4 を書き出して共有", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                }
                .buttonStyle(StreetControlStyle(tint: StreetTheme.cyan, filled: true))
                .disabled(studio.info.strokeCount == 0)
                .accessibilityIdentifier("workDetail.timelapse.export")
            }
            if let error = studio.exporter.errorMessage { Text(error).foregroundStyle(StreetTheme.amber) }
        }
        .catalogPanel()
    }
}

private struct DraftPublication: View {
    let store: StreetAppStore
    let draft: LocalWorkRecord
    @State private var isPublic: Bool?
    @State private var choosingSpot = false
    @State private var spotID: SpotId?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading) {
            if isPublic == true {
                CatalogAction {
                    try await store.unpublish(draft.id)
                    isPublic = false
                } label: { Label("公開を取り下げる", systemImage: "lock") }
                .buttonStyle(StreetControlStyle(tint: StreetTheme.cyan)).accessibilityIdentifier("profile.unpublish")
            } else if isPublic == false {
                Button {
                    spotID = nil
                    choosingSpot = true
                } label: { Label("作品を公開", systemImage: "globe") }
                .buttonStyle(StreetControlStyle(tint: StreetTheme.cyan)).accessibilityIdentifier("profile.publish")
            }
            if let error { Text(error).foregroundStyle(StreetTheme.amber) }
        }
        .task(id: draft.id) {
            do { isPublic = try await store.profile(id: StreetAppStore.localCreatorID).works.contains(draft.id) }
            catch { self.error = "公開状態を確認できませんでした。" }
        }
        .sheet(isPresented: $choosingSpot) {
            VStack(alignment: .leading, spacing: 14) {
                Text("公開する地点").font(.title2.bold())
                Picker("地図に載せる地点", selection: $spotID) {
                    Text("地点を付けない").tag(SpotId?.none)
                    ForEach(store.spots.filter { $0.kind != .myPieces }, id: \.id) { spot in
                        Text(spot.practiceOnly ? "\(spot.title)（練習地点）" : spot.title).tag(Optional(spot.id))
                    }
                }
                .accessibilityIdentifier("profile.publish.spot")
                CatalogAction {
                    try await store.publish(draft, at: spotID)
                    isPublic = true
                    choosingSpot = false
                } label: { Label("この設定で公開", systemImage: "globe") }
                .buttonStyle(StreetControlStyle(tint: StreetTheme.cyan, filled: true)).accessibilityIdentifier("profile.publish.confirm")
                Button("キャンセル") { choosingSpot = false }
                    .frame(minHeight: 44).accessibilityIdentifier("profile.publish.cancel")
            }
            .padding()
            .presentationDetents([.medium, .large])
        }
    }
}
