import Foundation

/// UI テスト用の決定的な保存作品。GFXC（`core/src/serialize.rs` の
/// ワイヤ形式）をテスト側で組み立て、起動環境変数でアプリに渡す。
/// アプリ側は Debug ビルドで `-GraffixUITestSeedWorks` があるときだけ
/// これを専用ディレクトリに書き出す（`LocalWorkStore.swift`）。
enum WorkFixtures {
    static let launchArgument = "-GraffixUITestSeedWorks"
    static let environmentKey = "GRAFFIX_UITEST_WORKS"

    struct Fixture {
        let id: String
        let title: String
        let createdAt: TimeInterval
        let latitude: Double?
        let longitude: Double?
        let canvas: Data
    }

    /// 3 ストローク、記録時刻つき（300 ms/ダブ、ストローク間 300 ms）。
    static let recorded = Fixture(
        id: "uitest-recorded",
        title: "UIテスト 時刻あり",
        createdAt: 1_794_700_000,
        latitude: 35.6595,
        longitude: 139.7005,
        canvas: GFXC.encode(created: 1_794_700_000, strokes: timedStrokes)
    )

    /// 2 ストローク、時刻なし（旧形式）。
    static let reconstructed = Fixture(
        id: "c549d895-4a7d-4607-9a3c-842fe924f6cc",
        title: "UIテスト 時刻なし",
        createdAt: 1_731_600_000,
        latitude: nil,
        longitude: nil,
        canvas: try! Data(contentsOf: Bundle(for: WorkDetailUITests.self).url(forResource: "untimed-install", withExtension: "gfxc")!)
    )

    static let all = [recorded, reconstructed]

    /// アプリの `UITestWorkFixtures` が読む JSON（`[{record, canvas}]`、canvas は base64）。
    static func environmentPayload(_ fixtures: [Fixture] = all) -> String {
        struct Record: Encodable {
            let id: String
            let title: String
            let createdAt: TimeInterval
            let latitude: Double?
            let longitude: Double?
            let canonical: Bool
        }
        struct Entry: Encodable {
            let record: Record
            let canvas: Data
        }
        let entries = fixtures.map {
            Entry(record: Record(id: $0.id, title: $0.title, createdAt: $0.createdAt,
                                 latitude: $0.latitude, longitude: $0.longitude, canonical: $0.id != reconstructed.id),
                  canvas: $0.canvas)
        }
        let data = try! JSONEncoder().encode(entries)
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - Strokes

    private static let dabsPerStroke = 61
    /// `MAX_PAUSE_MS`（400 ms）未満なので圧縮されず、全体は約 54.6 秒。
    /// 遅い CI ランナーでも ×1 再生の途中で一時停止できる長さにしている。
    private static let dabIntervalMs: UInt32 = 300
    private static let strokeGapMs: UInt32 = 300

    private static var timedStrokes: [GFXC.Stroke] {
        let n = dabsPerStroke
        let line = (0..<n).map { i -> GFXC.Dab in
            let t = Float(i) / Float(n - 1)
            return .circle(u: -0.6 + 1.2 * t, v: 0.45, radius: 0.05, opacity: 0.9, softness: 0.4)
        }
        let diagonal = (0..<n).map { i -> GFXC.Dab in
            let t = Float(i) / Float(n - 1)
            return .circle(u: -0.6 + 1.2 * t, v: 0.0 + 0.6 * t, radius: 0.04, opacity: 0.85, softness: 0.3)
        }
        let ring = (0..<n).map { i -> GFXC.Dab in
            let a = 2 * Float.pi * Float(i) / Float(n - 1)
            return GFXC.Dab(u: 0.25 * cos(a), v: 0.3 + 0.25 * sin(a),
                            side: 0.03, up: 0.06, down: 0.03, opacity: 0.8, softness: 0.5)
        }
        let strokeMs = UInt32(n - 1) * dabIntervalMs
        let offsets = (0..<n).map { UInt32($0) * dabIntervalMs }
        return [line, diagonal, ring].enumerated().map { k, dabs in
            let start = UInt32(k) * (strokeMs + strokeGapMs)
            let drips: [GFXC.Drip] = k == 1
                ? [GFXC.Drip(u: 0.6, v: 0.6, len: 0.06, width: 0.004, opacity: 0.8)] : []
            return GFXC.Stroke(
                paletteIndex: [3, 8, 5][k],
                dabs: dabs,
                drips: drips,
                timing: GFXC.Timing(startMs: start, dabMs: offsets,
                                    dripMs: drips.map { _ in strokeMs })
            )
        }
    }

}

/// GFXC の独立エンコーダ（テスト専用。形式は `core/src/serialize.rs` 参照）。
enum GFXC {
    struct Dab {
        var u, v, side, up, down, opacity, softness: Float

        static func circle(u: Float, v: Float, radius: Float, opacity: Float, softness: Float) -> Dab {
            Dab(u: u, v: v, side: radius, up: radius, down: radius, opacity: opacity, softness: softness)
        }
    }

    struct Drip {
        var u, v, len, width, opacity: Float
    }

    struct Timing {
        var startMs: UInt32
        var dabMs: [UInt32]
        var dripMs: [UInt32]
    }

    struct Stroke {
        var paletteIndex: UInt8
        var dabs: [Dab]
        var drips: [Drip]
        /// 時刻ありの fixture だけに書き出す。
        var timing: Timing?
    }

    static func encode(created: UInt64, strokes: [Stroke]) -> Data {
        func number<T: FixedWidthInteger>(_ value: T) -> [UInt8] {
            withUnsafeBytes(of: value.littleEndian) { Array($0) }
        }
        func chunk(_ tag: UInt8, _ value: [UInt8]) -> [UInt8] {
            [tag] + number(UInt32(value.count)) + value
        }
        func mark(_ kind: UInt8, _ ms: UInt32, _ u: Float, _ v: Float,
                  _ side: Float, _ up: Float, _ down: Float, _ flow: Float, _ softness: Float) -> [UInt8] {
            var bytes = [kind] + number(ms)
            for value in [u, v] { bytes += number((value == 0 ? Float(0) : value).bitPattern) }
            for value in [side * 1000, up * 1000, down * 1000, flow * 10_000, softness * 10_000] {
                bytes += number(UInt16(value.rounded()))
            }
            return bytes
        }
        let colors: [UInt8: [UInt8]] = [3: [226, 35, 26], 8: [30, 90, 220], 5: [250, 220, 40],
                                         6: [40, 170, 80], 10: [225, 50, 150]]
        var layers: [UInt8] = [1, 1, 0, 1, 0]
        layers += number(UInt32(strokes.count))
        var endMs: UInt32 = 0
        for (i, stroke) in strokes.enumerated() {
            let start = stroke.timing?.startMs ?? (i == 0 ? 0 : endMs + 250)
            layers += number(UInt32(i)) + number(start) + [0] + colors[stroke.paletteIndex]!
            layers += number(UInt32(stroke.dabs.count + stroke.drips.count))
            for (j, d) in stroke.dabs.enumerated() {
                let ms = stroke.timing?.dabMs[j] ?? UInt32(j) * 16
                layers += mark(0, ms, d.u, d.v, d.side, d.up, d.down, d.opacity, d.softness)
                endMs = start + ms
            }
            for (j, d) in stroke.drips.enumerated() {
                layers += mark(1, stroke.timing?.dripMs[j] ?? (endMs - start),
                               d.u, d.v, d.width, 0, d.len, d.opacity, 0)
            }
        }
        let meta = number(created * 1000) + number(endMs) + [0, 0]
        let payload = chunk(1, layers) + chunk(2, [1, 0]) + chunk(3, meta)
        var bytes: [UInt8] = [0x43, 0x58, 0x46, 0x47, 1, 0xA5, 0, 0]
        bytes += number(UInt32(payload.count)) + payload
        bytes += number(crc32(bytes))
        return Data(bytes)
    }

    private static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for b in bytes {
            crc ^= UInt32(b)
            for _ in 0..<8 {
                crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1
            }
        }
        return ~crc
    }
}
