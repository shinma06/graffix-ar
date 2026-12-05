import CoreLocation
import Foundation
import CryptoKit

/// ローカルに保存した自分の作品 1 件。
/// ファイルは Documents/works/<id>.json（本レコード）と <id>.gfxc
/// （GFXC シリアライズ済みキャンバス）に分かれる。
/// 作品詳細（シーンシミュレーション・タイムラプス）は GFXC 側の
/// データだけで描けるので、レコードはマップのピンと一覧に必要な分だけ。
struct LocalWorkRecord: Codable, Identifiable, Hashable {
    /// UUID。ファイル名（<id>.json / <id>.gfxc）にも使う。
    var id: String
    var title: String
    /// Unix epoch 秒（GFXC の created と同じ基準）。
    var createdAt: TimeInterval
    /// 保存時の位置。権限が無い・未取得なら nil で、ピンは出ない。
    var latitude: Double?
    var longitude: Double?
    var canonical: Bool?
    var reconstructedTiming: Bool?

    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

/// Documents ディレクトリ内の簡易作品ストア。
/// 位置付きの保存を `.workMine` ピンとしてマップに載せる。
@MainActor
@Observable
final class LocalWorkStore {
    private(set) var works: [LocalWorkRecord] = []

    private var recordFiles: [String: URL] = [:]
    var pendingDeletions: [WorkId] {
        recordFiles.compactMap { $0.value.pathExtension == "deleting" ? $0.key : nil }
    }
    private var worksDir: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    private struct Index: Sendable {
        let directory: URL
        var works: [LocalWorkRecord] = []
        var files: [String: URL] = [:]
    }

    private init(index: Index) {
        worksDir = index.directory
        works = index.works
        recordFiles = index.files
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    }

    convenience init(fileManager: FileManager = .default, directory: URL? = nil) {
        self.init(index: Self.prepare(directory: directory, fileManager: fileManager))
    }

    @concurrent static func open(directory: URL? = nil) async -> LocalWorkStore {
        let index = prepare(directory: directory, fileManager: .default)
        return await LocalWorkStore(index: index)
    }

    nonisolated private static func prepare(directory: URL?, fileManager: FileManager) -> Index {
        let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        var worksDir = directory ?? docs.appendingPathComponent("works", isDirectory: true)
        #if DEBUG
        if directory == nil, let fixtureDir = UITestWorkFixtures.seedIfRequested(
            documents: docs, fileManager: fileManager, encoder: JSONEncoder()) {
            worksDir = fixtureDir
        }
        #endif
        try? fileManager.createDirectory(at: worksDir, withIntermediateDirectories: true)
        return scan(worksDir)
    }

    func reload() {
        let index = Self.scan(worksDir)
        works = index.works
        recordFiles = index.files
    }

    nonisolated private static func scan(_ directory: URL) -> Index {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        )) ?? []
        var index = Index(directory: directory)
        let decoder = JSONDecoder()
        for file in urls where file.pathExtension == "json" || file.pathExtension == "deleting" {
            let sourceID = file.deletingPathExtension().lastPathComponent
            guard let data = try? Data(contentsOf: file),
                  var record = try? decoder.decode(LocalWorkRecord.self, from: data),
                  sourceID == record.id else {
                // マーカー名は確認済み原稿の元ファイル名。旧形式にも取込時と同じ ID を使う。
                if file.pathExtension == "deleting",
                   (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                    index.files[Self.importID(for: sourceID)] = file
                }
                continue
            }
            if record.canonical != true {
                record.id = Self.importID(for: record.id)
            }
            guard index.files[record.id] == nil else { continue }
            index.files[record.id] = file
            index.works.append(record)
        }
        index.works.sort { $0.createdAt > $1.createdAt }
        return index
    }

    /// キャンバスを GFXC バイト列として保存し、レコードを返す。
    @discardableResult
    func save(
        canvasBytes: Data,
        title: String,
        coordinate: CLLocationCoordinate2D?
    ) throws -> LocalWorkRecord {
        let id = UUID().uuidString.lowercased()
        let record = LocalWorkRecord(
            id: id,
            title: title,
            createdAt: Date().timeIntervalSince1970,
            latitude: coordinate?.latitude,
            longitude: coordinate?.longitude,
            canonical: true
        )
        _ = try SavedWork(bytes: canvasBytes)
        let file = worksDir.appendingPathComponent(id).appendingPathExtension("json")
        let drawing = file.deletingPathExtension().appendingPathExtension("gfxc")
        try Self.writeDurably(canvasBytes, to: drawing)
        do {
            try Self.writeDurably(encoder.encode(record), to: file)
        } catch {
            try? FileManager.default.removeItem(at: drawing)
            throw error
        }
        recordFiles[id] = file
        works.insert(record, at: 0)
        return record
    }

    private struct ImportReceipt: Codable {
        let workID: String
        let sourceDigest: String
        let recorded: Bool
        let sourceFrame: [Float]?
    }

    // 取込コピーと受領記録は、詳細画面とサムネイルが同時に開いても一緒に更新する。
    private let importLock = NSLock()

    /// 元のバイト列を保持し、検算済みコピーと取込記録の両方が揃った時点で返す。
    func canvas(for record: LocalWorkRecord) throws -> (bytes: Data, recorded: Bool) {
        guard let file = recordFiles[record.id], file.pathExtension == "json" else { throw CocoaError(.fileNoSuchFile) }
        return try Self.readCanvas(record, file: file, lock: importLock)
    }

    func decodedCanvas(for record: LocalWorkRecord) async throws -> (work: SavedWork, recorded: Bool) {
        guard let file = recordFiles[record.id], file.pathExtension == "json" else { throw CocoaError(.fileNoSuchFile) }
        return try await Self.decode(record, file: file, lock: importLock)
    }

    @concurrent private static func decode(_ record: LocalWorkRecord, file: URL, lock: NSLock) async throws
        -> (work: SavedWork, recorded: Bool) {
        try Task.checkCancellation()
        let source = try readCanvas(record, file: file, lock: lock)
        return (try SavedWork(bytes: source.bytes), source.recorded)
    }

    nonisolated private static func readCanvas(_ record: LocalWorkRecord, file: URL, lock: NSLock) throws
        -> (bytes: Data, recorded: Bool) {
        lock.lock()
        defer { lock.unlock() }
        let source = try Data(contentsOf: file.deletingPathExtension().appendingPathExtension("gfxc"))
        if record.canonical == true { return (source, record.reconstructedTiming != true) }
        let dir = file.deletingLastPathComponent().appendingPathComponent("imports", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let digest = SHA256.hash(data: source).map { String(format: "%02x", $0) }.joined()
        let destination = dir.appendingPathComponent(record.id).appendingPathExtension("gfxc")
        let receiptURL = destination.deletingPathExtension().appendingPathExtension("json")
        if let data = try? Data(contentsOf: receiptURL),
           let receipt = try? JSONDecoder().decode(ImportReceipt.self, from: data),
           receipt.workID == record.id, receipt.sourceDigest == digest,
           let bytes = try? Data(contentsOf: destination), (try? SavedWork(bytes: bytes)) != nil {
            return (bytes, receipt.recorded)
        }
        let result = try importInstalledCanvas(bytes: source, title: record.title)
        try Self.writeDurably(result.canonical, to: destination)
        let bytes = try Data(contentsOf: destination)
        _ = try SavedWork(bytes: bytes)
        let frame = result.sourceFrame.map { [$0.origin, $0.axisU, $0.axisV, $0.normal].flatMap { [$0.x, $0.y, $0.z] } }
        let receipt = ImportReceipt(workID: record.id, sourceDigest: digest, recorded: result.hasRecordedTiming, sourceFrame: frame)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try Self.writeDurably(encoder.encode(receipt), to: receiptURL)
        return (bytes, receipt.recorded)
    }

    nonisolated private static func importID(for sourceID: String) -> String {
        if let uuid = UUID(uuidString: sourceID) { return uuid.uuidString.lowercased() }
        var bytes = Array(SHA256.hash(data: Data(sourceID.utf8)).prefix(16))
        bytes[6] = bytes[6] & 0x0f | 0x80
        bytes[8] = bytes[8] & 0x3f | 0x80
        return NSUUID(uuidBytes: bytes).uuidString.lowercased()
    }

    nonisolated private static func writeDurably(_ bytes: Data, to url: URL) throws {
        let tmp = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try bytes.write(to: tmp)
        let handle = try FileHandle(forWritingTo: tmp)
        try handle.synchronize()
        try handle.close()
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
        } else {
            try FileManager.default.moveItem(at: tmp, to: url)
        }
    }

    /// 原稿のメタデータを削除の記録に転用する。Core の登録解除まで残し、途中終了時は起動時に再開する。
    func beginDeletion(_ record: LocalWorkRecord) throws {
        guard let file = recordFiles[record.id] else { throw CocoaError(.fileNoSuchFile) }
        guard file.pathExtension != "deleting" else { return }
        let marker = file.deletingPathExtension().appendingPathExtension("deleting")
        try FileManager.default.moveItem(at: file, to: marker)
        recordFiles[record.id] = marker
    }

    func deleteFiles(for id: WorkId) throws {
        guard let file = recordFiles[id], file.pathExtension == "deleting" else { throw CoreError.Conflict }
        importLock.lock()
        defer { importLock.unlock() }
        func removeIfPresent(_ url: URL) throws {
            do { try FileManager.default.removeItem(at: url) }
            catch let error as CocoaError where error.code == .fileNoSuchFile {}
        }
        try removeIfPresent(file.deletingPathExtension().appendingPathExtension("gfxc"))
        let imported = worksDir.appendingPathComponent("imports", isDirectory: true).appendingPathComponent(id)
        for ext in ["gfxc", "json"] {
            try removeIfPresent(imported.appendingPathExtension(ext))
        }
    }

    func finishDeletion(_ id: WorkId) throws {
        guard let marker = recordFiles[id], marker.pathExtension == "deleting" else { throw CoreError.Conflict }
        try FileManager.default.removeItem(at: marker)
        recordFiles[id] = nil
        works.removeAll { $0.id == id }
    }

    /// 保存時のデフォルトタイトル。
    static func defaultTitle(now: Date = Date()) -> String {
        "作品 " + now.formatted(.dateTime.month().day().hour().minute())
    }

}

#if DEBUG
/// UI テスト専用のシード（Debug ビルドのみ）。起動引数
/// `-GraffixUITestSeedWorks` があるときだけ、`GRAFFIX_UITEST_WORKS`
/// 環境変数の JSON（`[{record, canvas(base64 GFXC)}]`）を専用ディレクトリ
/// `Documents/UITestWorks` に書き出し、ストアをそこに向ける。
/// 通常起動では何もせず、実際の `Documents/works` には触れない。
enum UITestWorkFixtures {
    static let launchArgument = "-GraffixUITestSeedWorks"
    static let environmentKey = "GRAFFIX_UITEST_WORKS"

    private struct Fixture: Decodable {
        var record: LocalWorkRecord
        var canvas: Data
    }

    static func seedIfRequested(
        documents: URL,
        fileManager: FileManager,
        encoder: JSONEncoder,
        processInfo: ProcessInfo = .processInfo
    ) -> URL? {
        guard processInfo.arguments.contains(launchArgument) else { return nil }
        let dir = documents.appendingPathComponent("UITestWorks", isDirectory: true)
        try? fileManager.removeItem(at: dir)
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        let payload = processInfo.environment[environmentKey].map { Data($0.utf8) } ?? Data("[]".utf8)
        do {
            for fixture in try JSONDecoder().decode([Fixture].self, from: payload) {
                let id = fixture.record.id
                guard !id.isEmpty, id.utf8.count <= 64,
                      id.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 })
                else { throw CocoaError(.fileWriteInvalidFileName) }
                try fixture.canvas.write(to: dir.appendingPathComponent("\(id).gfxc"))
                try encoder.encode(fixture.record).write(to: dir.appendingPathComponent("\(id).json"))
            }
        } catch {
            assertionFailure("UI test fixtures could not be seeded: \(error)")
        }
        return dir
    }
}
#endif
