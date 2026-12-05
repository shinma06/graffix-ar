import AVFoundation
import CoreVideo
import Foundation
import Observation
import UIKit
import os

/// 1本の MP4 とそのピクセルプールを所有する。壁の撮影と Graffix Core の動画計画に共用する。
private actor StreetVideoWriter {
    let file = StreetCaptureFile(fileExtension: "mp4")
    private let writer: AVAssetWriter
    private let receiver: AVAssetWriterInput.PixelBufferReceiver
    private let size: CGSize
    private let fps: CMTimeScale
    private var count: Int64 = 0
    private var previous: CVReadOnlyPixelBuffer?

    init(width: Int, height: Int, fps: CMTimeScale, bitrate: Int) throws {
        size = CGSize(width: width, height: height)
        self.fps = fps
        writer = try AVAssetWriter(outputURL: file.url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate, AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoAllowFrameReorderingKey: false,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ])
        writer.movieTimeScale = fps
        input.mediaTimeScale = fps
        do {
            guard writer.canAdd(input) else { throw StreetCaptureError.cannotWrite }
            receiver = writer.inputPixelBufferReceiver(for: input, pixelBufferAttributes: CVPixelBufferCreationAttributes(
                pixelFormatType: CVPixelFormatType(rawValue: kCVPixelFormatType_32BGRA),
                size: CVImageSize(width: width, height: height), compatibility: [.cgBitmapContext]))
            try writer.start()
            writer.startSession(atSourceTime: .zero)
        } catch {
            try? file.discard()
            throw error
        }
    }

    func append(_ image: CGImage, credit: StreetCaptureCredit?) async throws {
        try Task.checkCancellation()
        guard let pool = receiver.pixelBufferPool else { throw StreetCaptureError.unavailableFrame }
        let mutable = try pool.makeMutablePixelBuffer()
        try mutable.withUnsafeBuffer { buffer in
            guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { throw StreetCaptureError.unavailableFrame }
            defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
            guard let base = CVPixelBufferGetBaseAddress(buffer),
                  let context = CGContext(data: base, width: Int(size.width), height: Int(size.height),
                                          bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue)
            else { throw StreetCaptureError.unavailableFrame }
            let bounds = CGRect(origin: .zero, size: size)
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fill(bounds)
            let scale = min(size.width / CGFloat(image.width), size.height / CGFloat(image.height))
            let width = CGFloat(image.width) * scale, height = CGFloat(image.height) * scale
            context.draw(image, in: CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2,
                                           width: width, height: height))
            if let credit { CreditWatermarkRenderer.draw(credit, in: context, size: size) }
        }
        previous = CVReadOnlyPixelBuffer(mutable)
        try await repeatFrame()
    }

    func repeatFrame() async throws {
        try Task.checkCancellation()
        guard let previous else { throw StreetCaptureError.unavailableFrame }
        try await receiver.append(previous, with: CMTime(value: count, timescale: fps))
        count += 1
    }

    private func finish() async throws -> StreetCaptureFile {
        try Task.checkCancellation()
        guard count > 0 else { throw StreetCaptureError.unavailableFrame }
        writer.endSession(atSourceTime: CMTime(value: count, timescale: fps))
        receiver.finish()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? StreetCaptureError.cannotWrite }
        try Task.checkCancellation()
        return file
    }

    private func cancelWriting() {
        if writer.status == .writing { writer.cancelWriting() }
    }

    func write(_ frames: @Sendable () async throws -> Void) async throws -> StreetCaptureFile {
        try await withTaskCancellationHandler {
            do {
                try await frames()
                return try await finish()
            } catch {
                cancelWriting()
                try? file.discard()
                if Task.isCancelled { throw CancellationError() }
                throw error
            }
        } onCancel: {
            // append がエンコーダの空きを待っている間も、取消が writer に届く。
            Task { await self.cancelWriting() }
        }
    }
}

@MainActor
@Observable
final class ReelRecorder {
    private(set) var isRecording = false
    @ObservationIgnored private var job: Task<StreetCaptureFile, any Error>?
    @ObservationIgnored private let stopTime = OSAllocatedUnfairLock<ContinuousClock.Instant?>(initialState: nil)

    func record(from source: @escaping StreetFrameSource, credit: StreetCaptureCredit?) async throws -> StreetCaptureFile {
        guard !isRecording else { throw StreetCaptureError.recordingInProgress }
        try Task.checkCancellation()
        isRecording = true
        let activity = StreetActivityObserver { [weak self] in self?.cancel() }
        defer { withExtendedLifetime(activity) {} }
        stopTime.withLock { $0 = nil }
        let task = Task { [stopTime] in try await Self.encode(source: source, credit: credit, stopTime: stopTime) }
        job = task
        defer { isRecording = false; job = nil }
        return try await withTaskCancellationHandler {
            let file = try await task.value
            if Task.isCancelled || task.isCancelled {
                try? file.discard()
                throw CancellationError()
            }
            return file
        } onCancel: { task.cancel() }
    }

    func stop() {
        stopTime.withLock { if $0 == nil { $0 = .now } }
    }

    func cancel() { job?.cancel() }

    @concurrent private static func encode(source: StreetFrameSource, credit: StreetCaptureCredit?,
                                           stopTime: OSAllocatedUnfairLock<ContinuousClock.Instant?>) async throws -> StreetCaptureFile {
        let fps = 30
        let clock = ContinuousClock()
        let start = clock.now
        let writer = try StreetVideoWriter(width: 1080, height: 1920, fps: CMTimeScale(fps), bitrate: 8_000_000)
        return try await writer.write {
            let frameLimit = fps * 30
            let limit = start + .seconds(30)
            var index = 0
            while index < frameLimit {
                try Task.checkCancellation()
                let deadline = start + .nanoseconds(Int64(index) * 1_000_000_000 / Int64(fps))
                try await clock.sleep(until: deadline)
                let cutoff = min(stopTime.withLock { $0 } ?? limit, limit)
                if index > 0 && deadline >= cutoff { break }
                let capturedAt = clock.now
                if index > 0 && capturedAt >= cutoff {
                    // 停止後に書き出す残りのコマでは最後の表示を保つ。
                    try await writer.repeatFrame()
                } else {
                    let image = try await source()
                    let slot = index == 0 ? 0 : min(frameLimit - 1, Int(start.duration(to: capturedAt).secondsValue * Double(fps)))
                    // 遅延時も新しい壁を取得する。その時刻までの欠けたコマだけを前の画像で埋める。
                    while index < slot {
                        try await writer.repeatFrame()
                        index += 1
                    }
                    try await writer.append(image, credit: credit)
                }
                index += 1
            }
        }
    }
}

enum TimelapseVideoExporter {
    @concurrent static func export(_ job: TimelapseExport,
                                   progress: @escaping @MainActor @Sendable (Double) -> Void) async throws -> StreetCaptureFile {
        let plan = job.plan()
        let writer = try StreetVideoWriter(width: Int(plan.width), height: Int(plan.height),
                                           fps: CMTimeScale(plan.fps), bitrate: Int(plan.averageBitrateBps))
        let file = try await writer.write {
            for index in 0..<plan.totalFrameCount {
                try Task.checkCancellation()
                if index >= plan.replayFrameCount {
                    try await writer.repeatFrame()
                } else {
                    let raster = try job.renderFrame(index: index)
                    guard let image = UIImage(raster: raster)?.cgImage else { throw StreetCaptureError.unavailableFrame }
                    try await writer.append(image, credit: nil)
                }
                if index % 4 == 0 { await progress(Double(index + 1) / Double(plan.totalFrameCount)) }
            }
        }
        await progress(1)
        return file
    }
}
