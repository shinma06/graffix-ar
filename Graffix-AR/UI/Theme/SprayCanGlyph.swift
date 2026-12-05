import SwiftUI

/// ノズル・肩・胴を一つの記号にまとめ、タブと壁上の導線で共用する。
struct SprayCanGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRoundedRect(in: CGRect(x: 7, y: 6, width: 7, height: 4), cornerSize: CGSize(width: 1, height: 1))
        path.move(to: .init(x: 8, y: 11))
        path.addQuadCurve(to: .init(x: 5, y: 15), control: .init(x: 6, y: 12))
        path.addLine(to: .init(x: 17, y: 15))
        path.addQuadCurve(to: .init(x: 13, y: 11), control: .init(x: 16, y: 12))
        path.closeSubpath()
        path.addRoundedRect(in: CGRect(x: 5, y: 16, width: 12, height: 13), cornerSize: CGSize(width: 2, height: 2))
        for p in [CGPoint(x: 16, y: 7), .init(x: 19, y: 5), .init(x: 21, y: 8), .init(x: 23, y: 3)] {
            path.addEllipse(in: CGRect(origin: p, size: CGSize(width: 1.9, height: 1.9)))
        }
        let scale = min(rect.width, rect.height) / 32
        return path.applying(CGAffineTransform(translationX: rect.midX - 16 * scale, y: rect.midY - 16 * scale)
            .scaledBy(x: scale, y: scale))
    }

    @MainActor static func tabIcon() -> UIImage? {
        let renderer = ImageRenderer(content: SprayCanGlyph().fill(StreetTheme.shadow).frame(width: 28, height: 28))
        renderer.scale = 3
        return renderer.uiImage?.withRenderingMode(.alwaysTemplate)
    }
}

/// 選択中の缶。帯は実際に装填している色を示す。
struct CanSample: View {
    let color: Color

    var body: some View {
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 2).fill(StreetTheme.chrome)
                .overlay(alignment: .trailing) { Circle().fill(StreetTheme.asphalt).frame(width: 3).padding(2) }
                .frame(width: 10, height: 7)
            UnevenRoundedRectangle(topLeadingRadius: 10, topTrailingRadius: 10)
                .fill(metal).frame(width: 26, height: 8)
            RoundedRectangle(cornerRadius: 3).fill(metal)
                .overlay {
                    Rectangle().fill(color.gradient).frame(height: 16)
                        .overlay { Image(systemName: "line.diagonal").font(.caption.bold()).foregroundStyle(StreetTheme.shadow.opacity(0.6)) }
                }.frame(width: 27, height: 32)
            Capsule().fill(StreetTheme.chrome).frame(width: 28, height: 2)
        }.rotationEffect(.degrees(8)).frame(width: 37, height: 53)
            .accessibilityHidden(true)
    }

    private var metal: LinearGradient {
        LinearGradient(colors: [StreetTheme.slate, StreetTheme.chrome, StreetTheme.steel, StreetTheme.slate], startPoint: .leading, endPoint: .trailing)
    }
}
