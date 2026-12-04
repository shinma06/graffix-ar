import Darwin
import Foundation

/// ファイル名は端末側で固定する。高水位・receipt・権利は一つの snapshot として公開する。
final class LocalStreetStore: StreetStore, Sendable {
    private struct Envelope: Codable {
        let revision: UInt64
        let data: Data
    }

    private let directory: URL

    init(directory: URL = URL.applicationSupportDirectory.appendingPathComponent("Street", isDirectory: true)) {
        self.directory = directory
    }

    private var file: URL { directory.appendingPathComponent("street.json") }

    func read() throws -> StreetStoreSnapshotF {
        try locked {
            let saved = try load()
            return StreetStoreSnapshotF(revision: saved.revision, data: saved.data)
        }
    }

    func compareExchange(expectedRevision: UInt64, data: Data) throws -> Bool {
        try locked {
            guard try load().revision == expectedRevision else { return false }
            guard expectedRevision < UInt64.max else { throw CoreError.Conflict }
            let next = Envelope(revision: expectedRevision + 1, data: data)
            let temporary = directory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: temporary) }
            try JSONEncoder().encode(next).write(to: temporary)
            let handle = try FileHandle(forWritingTo: temporary)
            try handle.synchronize()
            try handle.close()
            guard rename(temporary.path, file.path) == 0 else { throw CoreError.Conflict }
            let folder = open(directory.path, O_RDONLY | O_CLOEXEC)
            guard folder >= 0 else { throw CoreError.Conflict }
            defer { close(folder) }
            guard fsync(folder) == 0 else { throw CoreError.Conflict }
            return true
        }
    }

    private func load() throws -> Envelope {
        do {
            return try JSONDecoder().decode(Envelope.self, from: Data(contentsOf: file))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return Envelope(revision: 0, data: Data())
        } catch is DecodingError {
            throw CoreError.CorruptData("収集記録を読み込めません")
        }
    }

    private func locked<T>(_ body: () throws -> T) throws -> T {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let fd = open(directory.appendingPathComponent("street.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
            guard fd >= 0 else { throw CoreError.Conflict }
            defer { close(fd) }
            guard flock(fd, LOCK_EX) == 0 else { throw CoreError.Conflict }
            defer { flock(fd, LOCK_UN) }
            return try body()
        } catch let error as CoreError {
            throw error
        } catch {
            throw CoreError.Conflict
        }
    }
}
