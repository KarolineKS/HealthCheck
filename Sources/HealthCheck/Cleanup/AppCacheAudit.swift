import AppKit
import Darwin

struct AppCacheCandidate: Sendable, Identifiable {
    var id: String { bundleID }
    let bundleID: String
    let name: String
    let app: URL
    let bytes: Int64?
    let stamp: AppCacheAudit.Stamp?
    let isInUse: Bool?
}

enum AppCacheAudit {
    enum Failure: Error {
        case changed, inUse, unverified
    }

    struct Stamp: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t
    }

    static let root = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Caches", isDirectory: true)

    static func validBundleID(_ id: String) -> Bool {
        guard id.utf8.count <= 255 else { return false }
        let parts = id.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count >= 2 && parts.allSatisfy { part in
            !part.isEmpty && part.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 }
        }
    }

    private static func statAt(_ url: URL) -> stat? {
        var value = stat()
        return url.withUnsafeFileSystemRepresentation { path in
            guard let path, lstat(path, &value) == 0 else { return nil }
            return value
        }
    }

    static func directoryStamp(_ url: URL) -> Stamp? {
        guard let meta = statAt(url), meta.st_mode & S_IFMT == S_IFDIR,
              url.resolvingSymlinksInPath().path == url.standardizedFileURL.path else { return nil }
        return Stamp(device: meta.st_dev, inode: meta.st_ino)
    }

    static func cacheURL(root: URL, bundleID: String) -> URL? {
        guard validBundleID(bundleID), let base = directoryStamp(root) else { return nil }
        let child = root.appendingPathComponent(bundleID, isDirectory: true)
        guard let stamp = directoryStamp(child), stamp.device == base.device else { return nil }
        return child
    }

    /// Check every node without following symbolic links. A partial check never permits moving the directory.
    static func measure(_ directory: URL) -> Int64? {
        guard let stamp = directoryStamp(directory) else { return nil }
        var ok = true
        guard let entries = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil,
                                                           options: [], errorHandler: { _, _ in ok = false; return false })
        else { return nil }
        var count = 0
        var total: Int64 = 0
        for case let entry as URL in entries {
            count += 1
            guard count <= 100_000, !Task.isCancelled,
                  let meta = statAt(entry), meta.st_dev == stamp.device else { return nil }
            let kind = meta.st_mode & S_IFMT
            guard kind == S_IFDIR || (kind == S_IFREG && meta.st_nlink == 1), meta.st_blocks >= 0 else { return nil }
            let (bytes, overflow) = Int64(meta.st_blocks).multipliedReportingOverflow(by: 512)
            let (sum, sumOverflow) = total.addingReportingOverflow(bytes)
            guard !overflow, !sumOverflow else { return nil }
            total = sum
        }
        guard ok, directoryStamp(directory) == stamp else { return nil }
        return total
    }

    @MainActor static func installedCacheApps() -> [(id: String, name: String, url: URL)]? {
        guard directoryStamp(root) != nil,
              let dirs = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return nil }
        return dirs.compactMap { dir in
            let id = dir.lastPathComponent
            guard cacheURL(root: root, bundleID: id) != nil, let url = installedApp(id) else { return nil }
            return (id, FileManager.default.displayName(atPath: url.path), url)
        }
    }

    @MainActor private static func installedApp(_ id: String) -> URL? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id),
              url.isFileURL, url.pathExtension == "app", Bundle(url: url)?.bundleIdentifier == id else { return nil }
        return url.resolvingSymlinksInPath()
    }

    /// Snapshot both visible apps and same-user helpers whose executable is inside the app bundle.
    /// If any live same-user path cannot be inspected, the absence of a helper is not assumed.
    struct RunningSnapshot {
        let identifiers: Set<String>
        let paths: [String]
        let complete: Bool

        func isInUse(bundleID: String, app: URL) -> Bool? {
            let prefix = app.resolvingSymlinksInPath().path + "/"
            if identifiers.contains(where: { $0 == bundleID || $0.hasPrefix(bundleID + ".") })
                || paths.contains(where: { $0.hasPrefix(prefix) }) { return true }
            return complete ? false : nil
        }
    }

    @MainActor static func running() -> RunningSnapshot {
        let apps = NSWorkspace.shared.runningApplications.filter { !$0.isTerminated }
        var paths = apps.compactMap { $0.executableURL?.resolvingSymlinksInPath().path }
        let identifiers = Set(apps.compactMap(\.bundleIdentifier))
        let estimate = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), nil, 0)
        guard estimate > 0 else { return RunningSnapshot(identifiers: identifiers, paths: paths, complete: false) }
        var pids = [pid_t](repeating: 0, count: Int(estimate) / MemoryLayout<pid_t>.stride + 128)
        let bytes = Int32(pids.count * MemoryLayout<pid_t>.stride)
        let read = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), &pids, bytes)
        var complete = read > 0 && read < bytes
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        for pid in pids.prefix(Int(max(0, read)) / MemoryLayout<pid_t>.stride) where pid > 0 {
            if proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 {
                paths.append(URL(fileURLWithPath: String(cString: buffer)).resolvingSymlinksInPath().path)
            } else if getpgid(pid) >= 0 || errno != ESRCH {
                complete = false
            }
        }
        return RunningSnapshot(identifiers: identifiers, paths: paths, complete: complete)
    }

    @MainActor static func moveToTrash(_ candidate: AppCacheCandidate) async throws -> Int64 {
        guard let app = installedApp(candidate.bundleID), app == candidate.app,
              let dir = cacheURL(root: root, bundleID: candidate.bundleID),
              let stamp = candidate.stamp, directoryStamp(dir) == stamp else {
            throw Failure.changed
        }
        switch running().isInUse(bundleID: candidate.bundleID, app: app) {
        case true?: throw Failure.inUse
        case nil: throw Failure.unverified
        case false?: break
        }
        let checked = await Task.detached(priority: .utility) { measure(dir) }.value
        guard let checked, checked > 0, checked == candidate.bytes,
              installedApp(candidate.bundleID) == app,
              cacheURL(root: root, bundleID: candidate.bundleID) == dir,
              directoryStamp(dir) == stamp else { throw Failure.changed }
        switch running().isInUse(bundleID: candidate.bundleID, app: app) {
        case true?: throw Failure.inUse
        case nil: throw Failure.unverified
        case false?: break
        }
        guard directoryStamp(dir) == stamp else { throw Failure.changed }
        try FileManager.default.trashItem(at: dir, resultingItemURL: nil)
        return checked
    }
}
