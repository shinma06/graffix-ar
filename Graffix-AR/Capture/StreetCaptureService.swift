import AVFoundation
import CoreImage
import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

enum StreetCaptureError: LocalizedError {
    case unavailableFrame, cannotWrite, recordingInProgress

    var errorDescription: String? {
        switch self {
        case .unavailableFrame: "壁の映像を取得できませんでした。"
        case .cannotWrite: "撮影したファイルを書き出せませんでした。"
        case .recordingInProgress: "録画中です。"
        }
    }
}

struct StreetCaptureFile: Identifiable, Sendable {
    let id = UUID()
    let url: URL

    init(fileExtension: String) {
        url = FileManager.default.temporaryDirectory.appending(path: "Graffix-" + id.uuidString)
            .appendingPathExtension(fileExtension)
    }

    /// 共有完了、またはプレビューの破棄時に呼ぶ。別の撮影のファイルには触れない。
    func discard() throws {
        do { try FileManager.default.removeItem(at: url) }
        catch let error as CocoaError where error.code == .fileNoSuchFile {}
    }
}

/// Wall Renderer が表示した合成済みフレーム。仮想壁・再生も同じ向きの最終画像を返す。
typealias StreetFrameSource = @MainActor @Sendable () async throws -> CGImage

/// 画面の割込時は進行中の噴射・再生・撮影をその場で止める。
@MainActor
final class StreetActivityObserver {
    private let token: NSObjectProtocol

    init(onInterruption: @escaping @MainActor @Sendable () -> Void) {
        token = NotificationCenter.default.addObserver(
            forName: UIApplication.willResignActiveNotification, object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated { onInterruption() } }
    }

    isolated deinit { NotificationCenter.default.removeObserver(token) }
}

@MainActor
final class StreetCaptureService {
    let reel = ReelRecorder()
    private let source: StreetFrameSource

    init(source: @escaping StreetFrameSource) {
        self.source = source
    }

    convenience init(renderer: WallCanvasRenderer) {
        self.init { [weak renderer] in
            guard let image = await renderer?.snapshot() else { throw StreetCaptureError.unavailableFrame }
            if image.imageOrientation == .up, let cg = image.cgImage { return cg }
            let format = UIGraphicsImageRendererFormat()
            format.scale = image.scale
            let upright = UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
                image.draw(at: .zero)
            }
            guard let cg = upright.cgImage else { throw StreetCaptureError.unavailableFrame }
            return cg
        }
    }

    func photo(credit: StreetCaptureCredit? = nil) async throws -> StreetCaptureFile {
        let image = try await source()
        return try await Self.writePhoto(image, credit: credit)
    }

    @concurrent static func writePhoto(_ image: CGImage, credit: StreetCaptureCredit?) async throws -> StreetCaptureFile {
        try Task.checkCancellation()
        let final = try CreditWatermarkRenderer.photo(image, credit: credit)
        let file = StreetCaptureFile(fileExtension: "jpg")
        do {
            guard let destination = CGImageDestinationCreateWithURL(file.url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
            else { throw StreetCaptureError.cannotWrite }
            CGImageDestinationAddImage(destination, final, [kCGImageDestinationLossyCompressionQuality: 0.94] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { throw StreetCaptureError.cannotWrite }
            try Task.checkCancellation()
            return file
        } catch {
            try? file.discard()
            throw error
        }
    }

    /// 再タップは reel.stop()、画面退出・割込は reel.cancel()。正常終了後だけプレビューへ渡す。
    func recordReel(credit: StreetCaptureCredit? = nil) async throws -> StreetCaptureFile {
        try await reel.record(from: source, credit: credit)
    }
}

extension StreetCaptureService {
    /// 元の撮影を保ち、プレビューで選んだクレジットだけを共有用コピーに焼き込む。
    @concurrent static func credit(raw: StreetCaptureFile, with credit: StreetCaptureCredit?) async throws -> StreetCaptureFile {
        guard let credit else { return raw }
        if raw.url.pathExtension != "mp4" {
            guard let source = CGImageSourceCreateWithURL(raw.url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw StreetCaptureError.unavailableFrame }
            return try await writePhoto(image, credit: credit)
        }
        let asset = AVURLAsset(url: raw.url)
        guard let video = try await asset.loadTracks(withMediaType: .video).first,
              let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality)
        else { throw StreetCaptureError.cannotWrite }
        let size = try await video.load(.naturalSize)
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw StreetCaptureError.cannotWrite }
        CreditWatermarkRenderer.draw(credit, in: context, size: size)
        guard let badge = context.makeImage() else { throw StreetCaptureError.cannotWrite }
        let overlay = CIImage(cgImage: badge)
        export.videoComposition = try await AVVideoComposition(applyingFiltersTo: asset) { frame in
            AVCIImageFilteringResult(resultImage: overlay.composited(over: frame.sourceImage))
        }
        let file = StreetCaptureFile(fileExtension: "mp4")
        do {
            try await export.export(to: file.url, as: .mp4)
            try Task.checkCancellation()
            return file
        } catch {
            try? file.discard()
            throw error
        }
    }
}
