import Foundation
import Darwin

enum StorageMapScanner {
    struct Target: Identifiable, Sendable {
        let id: String
        let title: String
        let icon: String
        let url: URL
    }

    struct Branch: Identifiable, Sendable {
        let url: URL
        var bytes: Int64
        var id: URL { url }
    }

    struct Row: Identifiable, Sendable {
        let target: Target
        let bytes: Int64
        let files: Int
        let skipped: Int
        let truncated: Bool
        let unavailable: Bool
        let branches: [Branch]
        var id: String { target.id }
    }

    static func targets(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [Target] {
        func personal(_ folder: String, _ title: String, _ icon: String) -> Target {
            Target(id: folder, title: title, icon: icon, url: home.appendingPathComponent(folder, isDirectory: true))
        }
        return [
            personal("Desktop", "Mesa", "desktopcomputer"),
            personal("Downloads", "Downloads", "arrow.down.circle"),
            personal("Documents", "Documentos", "doc"),
            personal("Pictures", "Imagens", "photo.on.rectangle"),
            personal("Movies", "Filmes", "film"),
            personal("Music", "Música", "music.note"),
            personal("Developer", "Projetos", "hammer"),
            Target(id: "Applications", title: "Aplicativos", icon: "square.grid.2x2",
                   url: URL(fileURLWithPath: "/Applications", isDirectory: true))
        ]
    }

    private struct FileID: Hashable {
        let device: dev_t
        let inode: ino_t
    }

    private static func metadata(_ url: URL) -> stat? {
        var result = stat()
        let status = url.withUnsafeFileSystemRepresentation { path in
            path.map { lstat($0, &result) } ?? -1
        }
        return status == 0 ? result : nil
    }

    static func scan(_ targets: [Target], entryLimit: Int = 20_000, secondsPerFolder: Double = 0.7) throws -> [Row] {
        var countedLinks = Set<FileID>()
        return try targets.map {
            try Task.checkCancellation()
            return try scanFolder($0, entryLimit: max(0, entryLimit), seconds: max(0, secondsPerFolder), countedLinks: &countedLinks)
        }.sorted {
            $0.bytes == $1.bytes ? $0.target.title < $1.target.title : $0.bytes > $1.bytes
        }
    }

    private static func scanFolder(_ target: Target, entryLimit: Int, seconds: Double,
                                   countedLinks: inout Set<FileID>) throws -> Row {
        let keys: [URLResourceKey] = [.isPackageKey, .isUbiquitousItemKey]
        let root = target.url.standardizedFileURL
        func blocked() -> Row {
            Row(target: target, bytes: 0, files: 0, skipped: 0, truncated: false, unavailable: true, branches: [])
        }
        guard let rootStat = metadata(root), rootStat.st_mode & S_IFMT == S_IFDIR,
              rootStat.st_flags & UInt32(bitPattern: SF_DATALESS) == 0,
              (try? root.resourceValues(forKeys: Set(keys)).isUbiquitousItem) != true else { return blocked() }
        // Finder paths like /var can be emitted by the enumerator as /private/var.
        guard let canonical = root.withUnsafeFileSystemRepresentation({ path in
            path.flatMap { realpath($0, nil) }
        }) else { return blocked() }
        let canonicalPath = String(cString: canonical)
        Darwin.free(canonical)
        let base = URL(fileURLWithPath: canonicalPath, isDirectory: true)
        var inaccessible = 0
        guard let walker = FileManager.default.enumerator(at: base, includingPropertiesForKeys: keys,
                                                           options: [.skipsHiddenFiles],
                                                           errorHandler: { _, _ in inaccessible += 1; return true })
        else { return blocked() }
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        let prefix = canonicalPath + "/"
        var skipped = 0, seen = 0, files = 0
        var bytes: Int64 = 0
        var byBranch: [String: Int64] = [:]
        var truncated = false
        while let url = walker.nextObject() as? URL {
            try Task.checkCancellation()
            guard seen < entryLimit, ProcessInfo.processInfo.systemUptime < deadline else {
                truncated = true
                break
            }
            seen += 1
            guard let meta = metadata(url), meta.st_dev == rootStat.st_dev,
                  meta.st_flags & UInt32(bitPattern: SF_DATALESS) == 0, meta.st_mode & S_IFMT != S_IFLNK,
                  url.path.hasPrefix(prefix),
                  let values = try? url.resourceValues(forKeys: Set(keys)), values.isUbiquitousItem != true
            else { skipped += 1; walker.skipDescendants(); continue }

            let relative = url.path.dropFirst(prefix.count)
            guard let first = relative.split(separator: "/", maxSplits: 1).first else { continue }
            let ext = url.pathExtension.lowercased()
            if meta.st_mode & S_IFMT == S_IFDIR {
                // App bundles in /Applications are in scope; personal packages are not.
                if values.isPackage == true && !(target.id == "Applications" && ext == "app") {
                    skipped += 1
                    walker.skipDescendants()
                }
                continue
            }
            guard meta.st_mode & S_IFMT == S_IFREG, meta.st_blocks >= 0,
                  meta.st_blocks <= Int64.max / 512 else { skipped += 1; continue }
            if meta.st_nlink > 1 && !countedLinks.insert(.init(device: meta.st_dev, inode: meta.st_ino)).inserted {
                continue
            }
            let size = Int64(meta.st_blocks) * 512
            let sum = bytes.addingReportingOverflow(size)
            if sum.overflow { truncated = true; break }
            bytes = sum.partialValue
            files += 1
            byBranch[String(first), default: 0] += size
        }
        let branches = byBranch.filter { $0.value > 0 }
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .prefix(5)
            .map { Branch(url: root.appendingPathComponent($0.key), bytes: $0.value) }
        return Row(target: target, bytes: bytes, files: files, skipped: skipped + inaccessible,
                   truncated: truncated, unavailable: files == 0 && inaccessible > 0, branches: branches)
    }
}
