import Foundation
import CryptoKit
import Darwin
import CoreGraphics

struct PhotoDuplicateGroup: Identifiable, Sendable {
    let id: String
    let fileSize: Int
    let files: [URL]
    var preview: CGImage? = nil
}

struct PhotoDuplicateReport: Sendable {
    let groups: [PhotoDuplicateGroup]
    let eligible: Int
    let checked: Int
    let skipped: Int
    let reachedLimit: Bool
}

enum PhotoDuplicateScanner {
    enum ScanError: LocalizedError {
        case unsupportedFolder
        case unavailableFolder

        var errorDescription: String? {
            switch self {
            case .unsupportedFolder: "Escolha uma pasta normal. A fototeca do app Fotos e outros pacotes ficam fora da análise."
            case .unavailableFolder: "O HealthCheck não conseguiu ler a pasta escolhida."
            }
        }
    }

    struct Limits: Sendable {
        var entries = 12_000
        var bytes = 1_073_741_824
    }

    private static let imageExtensions: Set<String> = [
        "heic", "heif", "jpg", "jpeg", "png", "webp", "avif", "tif", "tiff",
        "gif", "bmp", "dng", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2"
    ]
    private static let keys: Set<URLResourceKey> = [
        .isDirectoryKey, .isRegularFileKey, .fileSizeKey, .isPackageKey,
        .isSymbolicLinkKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey
    ]

    static func scan(_ folder: URL, limits: Limits = .init()) throws -> PhotoDuplicateReport {
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }

        guard folder.isFileURL, let root = try? folder.resourceValues(forKeys: keys), root.isDirectory == true
        else { throw ScanError.unavailableFolder }
        guard root.isSymbolicLink != true, !isPackage(folder, root),
              folder.standardizedFileURL.pathComponents.allSatisfy({ !isPhotoPackage($0) })
        else { throw ScanError.unsupportedFolder }

        var skipped = 0
        guard let listing = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { _, _ in skipped += 1; return true }
        ) else { throw ScanError.unavailableFolder }

        var buckets: [Int: [URL]] = [:]
        var visited = 0
        var limited = false
        for case let url as URL in listing {
            try Task.checkCancellation()
            visited += 1
            guard visited <= limits.entries else { limited = true; break }
            let values: URLResourceValues
            do { values = try url.resourceValues(forKeys: keys) }
            catch { skipped += 1; listing.skipDescendants(); continue }
            if values.isSymbolicLink == true || isPackage(url, values) {
                listing.skipDescendants()
                continue
            }
            if values.isUbiquitousItem == true && values.ubiquitousItemDownloadingStatus != .current
                && values.ubiquitousItemDownloadingStatus != .downloaded {
                skipped += 1
                if values.isDirectory == true { listing.skipDescendants() }
                continue
            }
            guard values.isRegularFile == true,
                  imageExtensions.contains(url.pathExtension.lowercased()),
                  let size = values.fileSize, size > 0 else { continue }
            buckets[size, default: []].append(url)
        }

        var remaining = max(0, limits.bytes)
        var matches: [PhotoDuplicateGroup] = []
        var checked = 0
        for (size, files) in buckets.sorted(by: { $0.key < $1.key }) where files.count > 1 {
            var digests: [String: [URL]] = [:]
            for url in files {
                try Task.checkCancellation()
                guard size <= remaining else { limited = true; continue }
                // Budget also counts failed reads; do not try to guess how much was read.
                remaining -= size
                do {
                    let digest = try hashFile(url, size: size)
                    checked += 1
                    digests[digest, default: []].append(url)
                } catch is CancellationError { throw CancellationError() }
                catch { skipped += 1 }
            }
            for (digest, files) in digests where files.count > 1 {
                matches.append(.init(id: "\(size)-\(digest)", fileSize: size,
                                     files: files.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }))
            }
        }
        matches.sort { lhs, rhs in
            lhs.fileSize == rhs.fileSize ? lhs.id < rhs.id : lhs.fileSize > rhs.fileSize
        }
        // A single image represents every file in a byte-identical group.
        // Do not re-open arbitrary paths for previews once the folder scope ends.
        // Previews share the read budget and are limited to the first 18 groups.
        var previewRemaining = min(remaining, 64 * 1024 * 1024)
        for index in matches.indices.prefix(18) {
            try Task.checkCancellation()
            let size = matches[index].fileSize
            guard let first = matches[index].files.first, size <= previewRemaining else { continue }
            previewRemaining -= size
            matches[index].preview = try? PhotoSimilarityScanner.groupPreview(first, folder: folder, size: size)
        }
        try Task.checkCancellation()
        return .init(groups: matches, eligible: buckets.values.reduce(0) { $0 + $1.count },
                     checked: checked, skipped: skipped, reachedLimit: limited)
    }

    private static func isPhotoPackage(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return ["photoslibrary", "photolibrary", "aplibrary", "migratedphotolibrary"].contains(ext)
    }

    private static func isPackage(_ url: URL, _ info: URLResourceValues) -> Bool {
        info.isPackage == true || isPhotoPackage(url.lastPathComponent)
    }

    private static func hashFile(_ url: URL, size: Int) throws -> String {
        // Provider placeholders may exist without iCloud's URL resource flags.
        var metadata = stat()
        let fd = url.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path, lstat(path, &metadata) == 0,
                  metadata.st_mode & S_IFMT == S_IFREG,
                  metadata.st_flags & UInt32(SF_DATALESS) == 0 else { return -1 }
            return open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        }
        guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }

        var original = stat()
        guard fstat(fd, &original) == 0, original.st_mode & S_IFMT == S_IFREG,
              original.st_size == size, original.st_ino == metadata.st_ino,
              original.st_dev == metadata.st_dev,
              original.st_flags & UInt32(SF_DATALESS) == 0 else { throw CocoaError(.fileReadUnknown) }
        var yetToRead = size
        var hasher = SHA256()
        while yetToRead > 0 {
            try Task.checkCancellation()
            guard let data = try handle.read(upToCount: min(yetToRead, 524_288)), !data.isEmpty
            else { throw CocoaError(.fileReadUnknown) }
            hasher.update(data: data)
            yetToRead -= data.count
        }
        var after = stat()
        guard fstat(fd, &after) == 0, after.st_size == original.st_size,
              after.st_mtimespec.tv_sec == original.st_mtimespec.tv_sec,
              after.st_mtimespec.tv_nsec == original.st_mtimespec.tv_nsec
        else { throw CocoaError(.fileReadUnknown) }
        return String(describing: hasher.finalize())
    }
}
