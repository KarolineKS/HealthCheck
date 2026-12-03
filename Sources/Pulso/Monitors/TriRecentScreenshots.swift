import Foundation
import Darwin

enum TriRecentScreenshots {
    struct Capture: Equatable {
        let name: String
        let folder: String
        let modified: Date
        let cloudOnly: Bool
    }

    struct Result {
        let captures: [Capture]
        let inspectedFolders: [String]
    }

    static func scan(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                     now: Date = Date()) -> Result {
        scan(folders: [
            ("Mesa", home.appendingPathComponent("Desktop", isDirectory: true)),
            ("Imagens → Capturas de Tela", home.appendingPathComponent("Pictures/Capturas de Tela", isDirectory: true))
        ], now: now)
    }

    static func scan(folders: [(String, URL)], now: Date) -> Result {
        let earliest = now.addingTimeInterval(-24 * 60 * 60)
        var found: [Capture] = []
        var inspected: [String] = []
        for (label, directory) in folders {
            guard let children = try? FileManager.default.contentsOfDirectory(at: directory,
                   includingPropertiesForKeys: nil, options: [.skipsSubdirectoryDescendants]) else { continue }
            inspected.append(label)
            for url in children where isCaptureName(url) {
                var info = stat()
                let result = url.withUnsafeFileSystemRepresentation { path in
                    path.map { lstat($0, &info) } ?? -1
                }
                guard result == 0, info.st_mode & S_IFMT == S_IFREG else { continue }
                let timestamp = Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec)
                                     + Double(info.st_mtimespec.tv_nsec) / 1_000_000_000)
                guard timestamp >= earliest, timestamp <= now else { continue }
                found.append(Capture(name: url.lastPathComponent, folder: label, modified: timestamp,
                                     cloudOnly: info.st_flags & 0x40000000 != 0))
            }
        }
        let sorted = found.sorted {
            if $0.modified != $1.modified { return $0.modified > $1.modified }
            return ($0.folder, $0.name) < ($1.folder, $1.name)
        }
        return Result(captures: Array(sorted.prefix(4)), inspectedFolders: inspected)
    }

    private static func isCaptureName(_ url: URL) -> Bool {
        let name = url.deletingPathExtension().lastPathComponent
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "pt_BR"))
        let extensions = Set(["png", "jpg", "jpeg", "heic", "tif", "tiff", "pdf"])
        return extensions.contains(url.pathExtension.lowercased())
            && ["captura de tela ", "screenshot ", "screen shot "].contains { name.hasPrefix($0) }
    }
}
