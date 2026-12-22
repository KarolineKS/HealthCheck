import Darwin
import Foundation

/// Which file this is, no matter its name: survives moves inside the volume, changes inside a folder and restarts.
struct ItemIdentity: Hashable, Sendable {
    let volume: String
    let inode: UInt64

    init(volume: String, inode: UInt64) {
        self.volume = volume
        self.inode = inode
    }

    init?(path: String) {
        var info = stat()
        guard lstat(path, &info) == 0,
              let volume = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
        else { return nil }
        self.init(volume: volume, inode: UInt64(info.st_ino))
    }
}

struct TrashRecord: Codable, Identifiable, Hashable {
    enum RestoreCheck: Equatable {
        case ready
        /// Cleaned by a version that didn't record which file it was; restoring needs the person's OK.
        case unverified
        case otherItem
        case gone
    }

    let id: UUID
    let original: String
    let trashed: String
    let size: Int64
    let date: Date
    var restored: Bool
    // Absent in histories written up to 0.12.0.
    var volume: String? = nil
    var inode: UInt64? = nil

    var name: String { (original as NSString).lastPathComponent }

    var restoreCheck: RestoreCheck {
        var info = stat()
        guard lstat(trashed, &info) == 0 else { return .gone }
        guard let volume, let inode else { return .unverified }
        return ItemIdentity(path: trashed) == ItemIdentity(volume: volume, inode: inode) ? .ready : .otherItem
    }
}

/// The undo history on disk. A damaged file never wipes the good records, and is kept aside.
enum TrashHistoryFile {
    private struct Lenient: Decodable {
        let record: TrashRecord?
        init(from decoder: Decoder) { record = try? TrashRecord(from: decoder) }
    }

    /// Reads what it can. `damaged` is true when something couldn't be read; the original is then copied aside.
    static func load(_ url: URL, now: Date = Date()) -> (records: [TrashRecord], damaged: Bool) {
        guard let data = try? Data(contentsOf: url) else { return ([], false) }
        let entries = try? JSONDecoder().decode([Lenient].self, from: data)
        let records = entries?.compactMap(\.record) ?? []
        guard entries == nil || records.count != entries?.count else { return (records, false) }
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyyMMdd-HHmmss"
        let aside = url.deletingLastPathComponent()
            .appendingPathComponent("historico-limpeza-ilegivel-\(stamp.string(from: now)).json")
        try? FileManager.default.copyItem(at: url, to: aside)
        return (records, true)
    }

    static func save(_ records: [TrashRecord], to url: URL) throws {
        try JSONEncoder().encode(records).write(to: url, options: .atomic)
    }
}
