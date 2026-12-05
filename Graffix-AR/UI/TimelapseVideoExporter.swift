import Foundation
import Observation

/// タイムラプス動画の書き出し状態（進捗・キャンセル・結果）。
/// フレーム時刻・長さ・サイズ・ビットレートはコアの計画（`TimelapseExport`）
/// どおりで、ここはエンコード処理の起動と UI 向けの状態だけを持つ。
@MainActor
@Observable
final class TimelapseExportModel {
    private(set) var progress: Double = 0
    private(set) var isExporting = false
    var errorMessage: String?
    var exported: StreetCaptureFile?

    @ObservationIgnored private var task: Task<Void, Never>?

    func start(_ job: TimelapseExport) {
        guard task == nil else { return }
        do { try exported?.discard() } catch {
            errorMessage = "前回の動画を削除できませんでした。"
            return
        }
        exported = nil
        progress = 0
        errorMessage = nil
        isExporting = true
        let report: @MainActor @Sendable (Double) -> Void = { [weak self] value in
            self?.progress = value
        }
        task = Task { [weak self] in
            defer {
                self?.task = nil
                self?.isExporting = false
            }
            do {
                let file = try await TimelapseVideoExporter.export(job, progress: report)
                guard let self, !Task.isCancelled else { try? file.discard(); return }
                self.exported = file
            } catch where !Task.isCancelled {
                self?.errorMessage = error.localizedDescription
            } catch {
                return
            }
        }
    }

    func cancel() {
        task?.cancel()
    }
}
