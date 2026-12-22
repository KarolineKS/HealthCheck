import Foundation

/// Picks which file of an identical group to keep and moves the other copies to the Trash, re-checking every copy
/// byte by byte against the kept file right before moving it. Everything goes to the Trash, so it can be undone.
enum PhotoDuplicateCleaner {
    struct Moved: Sendable, Equatable {
        let original: URL
        let inTrash: URL
        let bytes: Int64
    }

    struct Outcome: Sendable {
        var moved: [Moved] = []
        /// Copies left alone because they changed, vanished or could not be moved.
        var skipped: [URL] = []
        var bytes: Int64 { moved.reduce(0) { $0 + $1.bytes } }
    }

    /// The file most likely to be the original: not named like a copy, not in Downloads, oldest, shortest path.
    static func suggestedKeeper(_ files: [URL]) -> URL? {
        files.min { rank($0) < rank($1) }
    }

    static func looksLikeCopy(_ url: URL) -> Bool {
        let name = url.deletingPathExtension().lastPathComponent.lowercased()
        let patterns = [#"\s(c[oó]pia|copy)(\s\d+)?$"#, #"\s?\(\d+\)$"#, #"(?<=[a-zà-ú])[\s_-]\d{1,2}$"#, #"^(c[oó]pia de|copy of)\s"#]
        return patterns.contains { name.range(of: $0, options: .regularExpression) != nil }
    }

    private static func rank(_ url: URL) -> (Int, Int, Date, Int, String) {
        let created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantFuture
        let inDownloads = url.pathComponents.contains("Downloads") ? 1 : 0
        return (looksLikeCopy(url) ? 1 : 0, inDownloads, created, url.path.count, url.path)
    }

    static func trashCopies(keeping keeper: URL, copies: [URL], fileManager: FileManager = .default) -> Outcome {
        var outcome = Outcome()
        for copy in copies where copy.standardizedFileURL != keeper.standardizedFileURL {
            // Never trust the scan blindly: the files may have changed since.
            // Two names for the same file: trashing one frees nothing.
            if let a = ItemIdentity(path: keeper.path), a == ItemIdentity(path: copy.path) { outcome.skipped.append(copy); continue }
            guard fileManager.fileExists(atPath: keeper.path),
                  fileManager.contentsEqual(atPath: keeper.path, andPath: copy.path) else {
                outcome.skipped.append(copy); continue
            }
            let size = Int64((try? copy.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            var resulting: NSURL?
            do {
                try fileManager.trashItem(at: copy, resultingItemURL: &resulting)
                outcome.moved.append(Moved(original: copy, inTrash: (resulting as URL?) ?? copy, bytes: size))
            } catch {
                outcome.skipped.append(copy)
            }
        }
        return outcome
    }

    /// Puts the files back where they were. Returns how many came back.
    @discardableResult
    static func undo(_ moved: [Moved], fileManager: FileManager = .default) -> Int {
        var restored = 0
        for item in moved where !fileManager.fileExists(atPath: item.original.path) {
            do {
                try fileManager.createDirectory(at: item.original.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fileManager.moveItem(at: item.inTrash, to: item.original)
                restored += 1
            } catch { continue }
        }
        return restored
    }
}
