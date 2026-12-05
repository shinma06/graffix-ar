import AVKit
import Photos
import SwiftUI

@MainActor @Observable
final class StreetShutter {
    enum Mode { case photo, reel }
    struct Take: Identifiable {
        let raw: StreetCaptureFile
        let creator: String
        let track: String?
        let occlusion: String
        var id: UUID { raw.id }
    }
    var mode = Mode.photo
    var preview: Take?
    var message: String?
    private(set) var busy = false
    private(set) var service: StreetCaptureService?
    private var task: Task<Void, Never>?

    func release(service: StreetCaptureService, creator: String, track: String?, occlusion: String) {
        if self.service?.reel.isRecording == true { self.service?.reel.stop(); return }
        guard !busy else { return }
        let mode = mode
        busy = true
        self.service = service
        task = Task {
            defer { busy = false; self.service = nil; task = nil }
            do {
                let file = mode == .photo ? try await service.photo() : try await service.recordReel()
                if Task.isCancelled { try? file.discard() }
                else { preview = Take(raw: file, creator: creator, track: track, occlusion: occlusion) }
            } catch where !Task.isCancelled { message = error.streetMessage }
            catch {}
        }
    }

    func cancel() { task?.cancel(); service?.reel.cancel() }
}

struct StreetCapturePreview: View {
    let raw: StreetCaptureFile
    let creator: String
    let track: String?
    let occlusion: String
    @Environment(\.dismiss) private var dismiss
    @State private var artistOn = true
    @State private var trackOn = true
    @State private var prepared: StreetCaptureFile?
    @State private var player: AVPlayer?
    @State private var picture: UIImage?
    @State private var share: StreetCaptureFile?
    @State private var saving = false
    @State private var message: String?
    private var isMovie: Bool { raw.url.pathExtension == "mp4" }
    private var options: [Bool] { [artistOn, trackOn] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                StreetSectionHeader(title: isMovie ? "AR Reel" : "AR Photo", caption: "撮影プレビュー") {
                    StreetIcon(title: "破棄して閉じる", symbol: "xmark", id: "capture.cancel") { dismiss() }
                }
                Group {
                    if let player { VideoPlayer(player: player).aspectRatio(9 / 16, contentMode: .fit).frame(maxHeight: 365) }
                    else if let picture { Image(uiImage: picture).resizable().scaledToFit().frame(maxHeight: 365) }
                    else { ProgressView("映像を準備中").frame(height: 200) }
                }.frame(maxWidth: .infinity).accessibilityIdentifier("capture.preview")
                Label(occlusion, systemImage: "person.crop.rectangle").font(.footnote).accessibilityIdentifier("capture.occlusion")
                Toggle("作者のクレジット", isOn: $artistOn).accessibilityIdentifier("capture.creditArtist")
                if track != nil {
                    Toggle("曲名のクレジット", isOn: $trackOn).accessibilityIdentifier("capture.creditTrack")
                }
                HStack {
                    Button { share = prepared } label: { Label("共有", systemImage: "square.and.arrow.up") }
                        .buttonStyle(StreetControlStyle(tint: StreetTheme.cyan, filled: true)).accessibilityIdentifier("capture.share")
                    Button { save() } label: { Label("写真に保存", systemImage: "square.and.arrow.down") }
                        .buttonStyle(StreetControlStyle()).accessibilityIdentifier("capture.save")
                }.disabled(prepared == nil || saving)
            }.padding(22)
        }
        .disabled(saving)
        .interactiveDismissDisabled(saving)
        .presentationBackground(StreetTheme.inset)
        .task(id: options) { await prepare() }
        .onDisappear {
            player?.pause()
            discardPrepared()
            try? raw.discard()
        }
        .sheet(item: $share) { file in ShareSheet(items: [file.url]) }
        .streetError($message)
    }

    private func discardPrepared() {
        if let prepared, prepared.id != raw.id { try? prepared.discard() }
        prepared = nil
    }

    private func prepare() async {
        discardPrepared()
        player?.pause()
        player = nil
        picture = nil
        let credit = artistOn || (track != nil && trackOn)
            ? StreetCaptureCredit(creator: creator, track: track, includesCreator: artistOn, includesTrack: trackOn) : nil
        do {
            let result = try await StreetCaptureService.credit(raw: raw, with: credit)
            guard !Task.isCancelled else { if result.id != raw.id { try? result.discard() }; return }
            if isMovie { player = AVPlayer(url: result.url) }
            else { picture = UIImage(contentsOfFile: result.url.path) }
            prepared = result
        } catch where !Task.isCancelled { message = error.streetMessage }
        catch {}
    }

    private func save() {
        guard let prepared else { return }
        saving = true
        Task {
            defer { saving = false }
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                message = "写真への追加が許可されていません。"; return
            }
            let resource: PHAssetResourceType = isMovie ? .video : .photo
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetCreationRequest.forAsset().addResource(with: resource, fileURL: prepared.url, options: nil)
                }
                dismiss()
            } catch { message = error.streetMessage }
        }
    }
}
