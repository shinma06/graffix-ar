import SwiftUI
import UIKit

/// SNS 共有用のシステム共有シート（UIActivityViewController）。
struct ShareSheet: View {
    let items: [Any]

    var body: some View {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-GraffixStreetUITest") {
            ShareReceipt(items: items)
        } else { ActivitySheet(items: items) }
        #else
        ActivitySheet(items: items)
        #endif
    }
}

private struct ActivitySheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

#if DEBUG && targetEnvironment(simulator)
private struct ShareReceipt: View {
    let items: [Any]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 18) {
            if let file = items.compactMap({ $0 as? URL }).first,
               let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 {
                Text(file.lastPathComponent).accessibilityIdentifier("share.received")
                Text("\(size) bytes")
            } else { Text("共有するファイルを読み込めませんでした。") }
            Button("プレビューに戻る") { dismiss() }
                .buttonStyle(StreetControlStyle(tint: StreetTheme.cyan))
                .accessibilityIdentifier("share.close")
        }
        .padding()
    }
}
#endif
