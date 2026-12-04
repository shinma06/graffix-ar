import CoreGraphics
import CoreText
import Foundation

struct StreetCaptureCredit: Sendable {
    var creator: String
    var track: String?
    var includesCreator = true
    var includesTrack = true
}

/// 写真と Reel の最終出力座標で同じバッジを描く。nil はクレジット全体をオフにする。
enum CreditWatermarkRenderer {
    static func photo(_ image: CGImage, credit: StreetCaptureCredit?) throws -> CGImage {
        guard let credit else { return image }
        let size = CGSize(width: image.width, height: image.height)
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw StreetCaptureError.unavailableFrame
        }
        context.draw(image, in: CGRect(origin: .zero, size: size))
        draw(credit, in: context, size: size)
        guard let result = context.makeImage() else { throw StreetCaptureError.unavailableFrame }
        return result
    }

    static func draw(_ credit: StreetCaptureCredit, in context: CGContext, size: CGSize) {
        let unit = min(size.width, size.height) / 1080
        guard unit > 0 else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.scaleBy(x: unit, y: unit)
        context.textMatrix = .identity

        let margin: CGFloat = 28
        let padding: CGFloat = 18
        let maxWidth = size.width / unit - 2 * (margin + padding)
        let metadata = [credit.includesCreator ? credit.creator : nil, credit.includesTrack ? credit.track : nil]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ·  ")
        func line(_ value: String, font: CTFontUIFontType, size: CGFloat, color: CGColor) -> CTLine {
            let attributes: [NSAttributedString.Key: Any] = [
                .init(kCTFontAttributeName as String): CTFontCreateUIFontForLanguage(font, size, nil)
                    ?? CTFontCreateWithName("Helvetica" as CFString, size, nil),
                .init(kCTForegroundColorAttributeName as String): color,
            ]
            let text = CTLineCreateWithAttributedString(NSAttributedString(string: value, attributes: attributes))
            let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
            return CTLineCreateTruncatedLine(text, maxWidth, .end, ellipsis) ?? text
        }
        let brand = line("Graffix AR", font: .emphasizedSystem, size: 22,
                         color: CGColor(srgbRed: 0.32, green: 0.93, blue: 0.99, alpha: 1))
        let details = line(metadata, font: .system, size: 26, color: CGColor(gray: 0.96, alpha: 1))
        let width = min(maxWidth, max(CTLineGetTypographicBounds(brand, nil, nil, nil),
                                       CTLineGetTypographicBounds(details, nil, nil, nil)))
        let rect = CGRect(x: margin, y: margin, width: ceil(width) + padding * 2, height: metadata.isEmpty ? 54 : 89)
        context.addPath(CGPath(roundedRect: rect, cornerWidth: 12, cornerHeight: 12, transform: nil))
        context.setFillColor(CGColor(srgbRed: 0.063, green: 0.075, blue: 0.098, alpha: 0.94))
        context.fillPath()
        context.textPosition = CGPoint(x: rect.minX + padding, y: rect.minY + 18)
        CTLineDraw(brand, context)
        if !metadata.isEmpty {
            context.textPosition = CGPoint(x: rect.minX + padding, y: rect.minY + 52)
            CTLineDraw(details, context)
        }
    }
}
