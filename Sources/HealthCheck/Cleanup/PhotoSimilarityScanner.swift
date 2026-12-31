import Foundation
import Darwin
import ImageIO
import Vision

struct PhotoSimilarityReport: Sendable {
    struct Candidate: Sendable {
        let url: URL
        let preview: CGImage
    }

    struct Match: Identifiable, Sendable {
        let first: Candidate
        let second: Candidate
        let distance: Float
        var id: URL { first.url }
    }

    let matches: [Match]
    let compared: Int
    let skipped: Int
    let partial: Bool
}

enum PhotoSimilarityScanner {
    static let imageLimit = 96
    private static let entryLimit = 2_500
    private static let readLimit = 256 * 1024 * 1024
    private static let fileLimit = 16 * 1024 * 1024
    private static let maxSourcePixels = 48_000_000
    private static let maxWidthOrHeight = 12_000
    private static let imageTypes: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "tif", "tiff", "webp"]
    // Applies only to feature print revision 2. This is a conservative product
    // heuristic for suggestions, not a confidence percentage or proof of a duplicate.
    // The synthetic PNG/JPEG pair measures ~0.38; distinct compositions in that
    // fixture are >0.98. This does not calibrate accuracy for a real photo library.
    private static let distanceLimit: Float = 0.45
    private static let metadataKeys: Set<URLResourceKey> = [
        .isDirectoryKey, .isRegularFileKey, .isPackageKey, .isSymbolicLinkKey, .fileSizeKey,
        .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey
    ]

    private struct Observed {
        let candidate: PhotoSimilarityReport.Candidate
        let feature: VNFeaturePrintObservation
    }

    static func scan(_ folder: URL) throws -> PhotoSimilarityReport {
        let scope = folder.startAccessingSecurityScopedResource()
        defer { if scope { folder.stopAccessingSecurityScopedResource() } }
        guard folder.isFileURL, let values = try? folder.resourceValues(forKeys: metadataKeys),
              values.isDirectory == true
        else { throw PhotoDuplicateScanner.ScanError.unavailableFolder }
        let root = folder.resolvingSymlinksInPath().standardizedFileURL
        guard values.isSymbolicLink != true, values.isPackage != true,
              root.pathComponents.allSatisfy({ !isLibraryPackage(URL(fileURLWithPath: $0)) })
        else { throw PhotoDuplicateScanner.ScanError.unsupportedFolder }

        var skipped = 0
        guard let listing = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: Array(metadataKeys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { _, _ in skipped += 1; return true }
        ) else { throw PhotoDuplicateScanner.ScanError.unavailableFolder }

        var seen = 0
        var attempted = 0
        var bytesRemaining = readLimit
        var partial = false
        var observations: [Observed] = []
        for case let url as URL in listing {
            try Task.checkCancellation()
            seen += 1
            if seen > entryLimit { partial = true; break }
            guard let metadata = try? url.resourceValues(forKeys: metadataKeys) else {
                skipped += 1
                listing.skipDescendants()
                continue
            }
            if metadata.isSymbolicLink == true || metadata.isPackage == true || isLibraryPackage(url) {
                listing.skipDescendants()
                continue
            }
            if metadata.isUbiquitousItem == true && metadata.ubiquitousItemDownloadingStatus != .current
                && metadata.ubiquitousItemDownloadingStatus != .downloaded {
                if metadata.isDirectory == true { listing.skipDescendants() }
                skipped += 1
                continue
            }
            guard metadata.isRegularFile == true, imageTypes.contains(url.pathExtension.lowercased()) else { continue }
            guard let size = metadata.fileSize, (1...fileLimit).contains(size) else { skipped += 1; continue }
            if attempted >= imageLimit || size > bytesRemaining { partial = true; break }
            attempted += 1
            bytesRemaining -= size
            do {
                let item = try autoreleasepool { () throws -> Observed in
                    let data = try readLocalImage(url, folder: folder.standardizedFileURL, root: root, size: size)
                    try Task.checkCancellation()
                    let image = try thumbnail(data)
                    let request = VNGenerateImageFeaturePrintRequest()
                    request.revision = VNGenerateImageFeaturePrintRequestRevision2
                    request.imageCropAndScaleOption = .scaleFit
                    try VNImageRequestHandler(cgImage: image).perform([request])
                    guard let feature = request.results?.first else { throw CocoaError(.fileReadUnknown) }
                    return Observed(candidate: .init(url: url, preview: image), feature: feature)
                }
                observations.append(item)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                skipped += 1
            }
        }
        try Task.checkCancellation()
        var ranked: [(a: Int, b: Int, distance: Float)] = []
        for a in observations.indices {
            for b in (a + 1)..<observations.count {
                try Task.checkCancellation()
                var distance: Float = 0
                do {
                    try observations[a].feature.computeDistance(&distance, to: observations[b].feature)
                } catch {
                    partial = true
                    continue
                }
                if distance.isFinite && (0...distanceLimit).contains(distance) {
                    ranked.append((a, b, distance))
                }
            }
        }

        // Pair greedily by closest visual match, without repeating an image
        // across a grid of equivalent pairings.
        ranked.sort { lhs, rhs in
            (lhs.distance, lhs.a, lhs.b) < (rhs.distance, rhs.a, rhs.b)
        }
        var used: Set<Int> = []
        var matches: [PhotoSimilarityReport.Match] = []
        for item in ranked where !used.contains(item.a) && !used.contains(item.b) {
            used.insert(item.a)
            used.insert(item.b)
            matches.append(.init(first: observations[item.a].candidate, second: observations[item.b].candidate,
                                 distance: item.distance))
        }
        return .init(matches: matches, compared: observations.count, skipped: skipped, partial: partial)
    }

    // The exact mode uses the same bounded read and decode path for its optional
    // group preview. Caller holds the selected folder's security scope.
    static func groupPreview(_ url: URL, folder: URL, size: Int) throws -> CGImage {
        guard (1...fileLimit).contains(size) else { throw CocoaError(.fileReadTooLarge) }
        return try autoreleasepool {
            let root = folder.resolvingSymlinksInPath().standardizedFileURL
            let input = try readLocalImage(url, folder: folder.standardizedFileURL, root: root, size: size)
            try Task.checkCancellation()
            return try thumbnail(input)
        }
    }

    private static func isLibraryPackage(_ url: URL) -> Bool {
        ["photoslibrary", "photolibrary", "aplibrary", "migratedphotolibrary"].contains(url.pathExtension.lowercased())
    }

    private static func readLocalImage(_ url: URL, folder: URL, root: URL, size: Int) throws -> Data {
        let components = url.standardizedFileURL.pathComponents
        guard components.starts(with: folder.pathComponents) else { throw CocoaError(.fileReadNoPermission) }
        let relative = components.dropFirst(folder.pathComponents.count)
        guard let name = relative.last,
              relative.allSatisfy({ $0 != "." && $0 != ".." && !isLibraryPackage(URL(fileURLWithPath: $0)) })
        else { throw CocoaError(.fileReadNoPermission) }

        // Walk from the selected root with directory descriptors. O_NOFOLLOW
        // also applies to ancestors, not just the file's final path component.
        let flags = O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC
        var directory = root.withUnsafeFileSystemRepresentation { path in
            path.map { open($0, flags | O_DIRECTORY) } ?? -1
        }
        guard directory >= 0 else { throw CocoaError(.fileReadNoPermission) }
        defer { close(directory) }
        for component in relative.dropLast() {
            let next = component.withCString { openat(directory, $0, flags | O_DIRECTORY) }
            guard next >= 0 else { throw CocoaError(.fileReadNoPermission) }
            close(directory)
            directory = next
        }
        var metadata = stat()
        let fd = name.withCString { path -> Int32 in
            guard fstatat(directory, path, &metadata, AT_SYMLINK_NOFOLLOW) == 0,
                  metadata.st_mode & S_IFMT == S_IFREG,
                  metadata.st_size == size,
                  metadata.st_flags & UInt32(SF_DATALESS) == 0 else { return -1 }
            return openat(directory, path, flags)
        }
        guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var original = stat()
        guard fstat(fd, &original) == 0, original.st_mode & S_IFMT == S_IFREG,
              original.st_size == size, original.st_ino == metadata.st_ino,
              original.st_dev == metadata.st_dev,
              original.st_flags & UInt32(SF_DATALESS) == 0
        else { throw CocoaError(.fileReadUnknown) }

        var content = Data()
        content.reserveCapacity(size)
        while content.count < size {
            try Task.checkCancellation()
            guard let chunk = try file.read(upToCount: min(size - content.count, 524_288)), !chunk.isEmpty
            else { throw CocoaError(.fileReadUnknown) }
            content.append(chunk)
        }
        var after = stat()
        guard fstat(fd, &after) == 0, after.st_size == original.st_size,
              after.st_mtimespec.tv_sec == original.st_mtimespec.tv_sec,
              after.st_mtimespec.tv_nsec == original.st_mtimespec.tv_nsec
        else { throw CocoaError(.fileReadUnknown) }
        return content
    }

    private static func thumbnail(_ data: Data) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(data as CFData,
            [kCGImageSourceShouldCache: false] as CFDictionary),
            CGImageSourceGetCount(source) == 1,
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int,
            (1...maxWidthOrHeight).contains(width), (1...maxWidthOrHeight).contains(height),
            width * height <= maxSourcePixels,
            let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 384,
                kCGImageSourceShouldCacheImmediately: true
            ] as CFDictionary)
        else { throw CocoaError(.fileReadCorruptFile) }
        return image
    }
}
