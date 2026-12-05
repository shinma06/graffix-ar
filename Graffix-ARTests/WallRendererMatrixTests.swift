import Metal
import XCTest
import UIKit
@testable import Graffix_AR

@MainActor
final class WallRendererMatrixTests: XCTestCase {
    private let materials: [WallMaterialF] = [.concrete, .brick, .metalShutter]
    private let lights = [WallFixture.day, WallFixture.dusk, WallFixture.night]
    private typealias Pixels = WallFixture.Pixels

    // 同じ壁座標、視点、時刻で左から UV、Neon、Wet Matte、Chrome を比較する。
    private func stripes(matteWetness: UInt8? = nil) -> CanvasSurfaceF {
        let bands: [(UInt32, FinishF, [UInt8], [UInt8])] = [
            (8, .uvNight, [92, 152, 195, 255], [0, 0, 255, 255]),
            (22, .neonLuminous, [36, 185, 92, 255], [0, 0, 200, 0]),
            (36, .matte, [28, 28, 28, 255], [255, 0, 0, 0]),
            (50, .chrome, [28, 28, 28, 255], [0, 255, 0, 0])
        ]
        var patches: [DirtyPatchF] = [], layers: [LayerF] = []
        for (i, band) in bands.enumerated() {
            let id = LayerId(i + 1)
            layers.append(.init(id: id, role: .tag, finish: matteWetness == nil ? band.1 : .matte, visible: true))
            patches.append(WallFixture.patch(band.0, 8, 6, 48, color: band.2,
                                             aux: matteWetness.map { [$0, 0, 0, 0] } ?? band.3, layer: id))
        }
        return WallFixture.frame(1, patches, layers: layers)
    }

    private func draw(_ renderer: PhotorealWallRenderer, _ material: WallMaterialF, _ mix: LightingMixF) throws -> Pixels {
        try Pixels(renderer.renderOffscreen(size: CGSize(width: 64, height: 64), wallStyle: material,
                                            lighting: mix, canvasMs: 1000, reduceMotion: true))
    }

    private func luminance(_ frame: Pixels, _ xs: Range<Int>, _ ys: Range<Int>) -> Double {
        func linear(_ code: Int) -> Double {
            let c = Double(code) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        var sum = 0.0
        for y in ys {
            for x in xs {
                let rgb = frame.rgb(x, y)
                sum += 0.2126 * linear(rgb.x) + 0.7152 * linear(rgb.y) + 0.0722 * linear(rgb.z)
            }
        }
        return sum / Double(xs.count * ys.count)
    }

    func testLightingEmissionSpillAndHighlightsAcrossAllNineScenes() throws {
        let renderer = try PhotorealWallRenderer(device: WallFixture.device())
        for material in materials {
            try renderer.surface.replace(with: WallFixture.frame(1, []))
            let bare = try lights.map { try draw(renderer, material, $0) }
            try renderer.surface.replace(with: stripes(matteWetness: 0))
            let matte = try lights.map { try draw(renderer, material, $0) }
            try renderer.surface.replace(with: stripes(matteWetness: 255))
            let wetMatte = try lights.map { try draw(renderer, material, $0) }
            try renderer.surface.replace(with: stripes())
            let painted = try lights.map { try draw(renderer, material, $0) }

            let wall = bare.map { luminance($0, 0..<64, 0..<64) }
            XCTAssertLessThan(wall[2], wall[1], "\(material) Night/Dusk")
            XCTAssertLessThan(wall[1], wall[0], "\(material) Dusk/Day")
            // 塗膜と左右の halo を含め、UV だけを含む昼の領域は全画素が下地に一致する。
            let dayUVIsHidden = (0..<64).allSatisfy { y in
                (4..<18).allSatisfy { x in painted[0].rgb(x, y) == bare[0].rgb(x, y) }
            }
            XCTAssertTrue(dayUVIsHidden, "\(material) Day UV")
            for x in [8, 22] {
                let center = (x + 1)..<(x + 5), spill = (x + 6)..<(x + 7)
                let emitted = luminance(painted[2], center, 16..<48)
                XCTAssertGreaterThan(emitted - luminance(bare[2], center, 16..<48), 0.15, "\(material) Night x=\(x)")
                XCTAssertGreaterThan(emitted - luminance(matte[2], center, 16..<48), 0.2, "\(material) 発光 x=\(x)")
                let halo = luminance(painted[2], spill, 16..<48) - luminance(bare[2], spill, 16..<48)
                XCTAssertGreaterThan(halo, 0.02, "\(material) 隣接裸壁 x=\(x)")
            }
            for i in lights.indices {
                let wet = luminance(painted[i], 37..<41, 12..<52) - luminance(matte[i], 37..<41, 12..<52)
                let chrome = luminance(painted[i], 51..<55, 12..<52) - luminance(matte[i], 51..<55, 12..<52)
                let chromeOverWet = luminance(painted[i], 51..<55, 12..<52) - luminance(wetMatte[i], 51..<55, 12..<52)
                XCTAssertGreaterThan(wet, 0.025, "\(material) wet/dry 照明 \(i)")
                XCTAssertGreaterThan(chrome, 0.06, "\(material) Chrome/dry 照明 \(i)")
                XCTAssertGreaterThan(chromeOverWet, 0.025, "\(material) Chrome/wet 照明 \(i)")
            }
            print("Wall Renderer \(material) 裸壁の平均相対輝度 [Day,Dusk,Night] \(wall)")
        }
    }

    func testNineScenesMatchTheReferenceImage() throws {
        let renderer = try PhotorealWallRenderer(device: WallFixture.device())
        try renderer.surface.replace(with: stripes())
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "wall-renderer-matrix", withExtension: "png"))
        let image = try XCTUnwrap(UIImage(contentsOfFile: url.path)?.cgImage)
        XCTAssertEqual(image.width, 192)
        XCTAssertEqual(image.height, 192)
        let context = try XCTUnwrap(CGContext(data: nil, width: 192, height: 192, bitsPerComponent: 8,
                                              bytesPerRow: 192 * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue
                                                | CGImageAlphaInfo.premultipliedFirst.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 192, height: 192))
        let reference = try Pixels(XCTUnwrap(context.makeImage()))
        for (row, material) in materials.enumerated() {
            for (col, light) in lights.enumerated() {
                let frame = try draw(renderer, material, light)
                var totalError = 0, outliers = 0
                for y in 0..<64 {
                    for x in 0..<64 {
                        let actual = frame.rgb(x, y), expected = reference.rgb(col * 64 + x, row * 64 + y)
                        let dr = abs(actual.x - expected.x), dg = abs(actual.y - expected.y), db = abs(actual.z - expected.z)
                        totalError += dr + dg + db
                        if max(dr, dg, db) > 4 { outliers += 1 }
                    }
                }
                // sRGB8 の機種間丸めを許容。1シーンの平均誤差は1階調以下、4階調超は0.4%以下。
                XCTAssertLessThanOrEqual(totalError, 64 * 64 * 3, "\(material) 照明 \(col)")
                XCTAssertLessThanOrEqual(outliers, 16, "\(material) 照明 \(col)")
            }
        }
    }
}
