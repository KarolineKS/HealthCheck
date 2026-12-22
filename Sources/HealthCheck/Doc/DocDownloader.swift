import CryptoKit
import Foundation

enum DocDownloadError: LocalizedError, Equatable {
    case noSpace(needed: Int64)
    case server(Int)
    case wrongSize(String)
    case corrupted(String)

    var errorDescription: String? {
        switch self {
        case .noSpace(let needed): "Falta espaço no disco: libere pelo menos \(Fmt.disk(needed)) e tente de novo."
        case .server(let code): "O servidor de download respondeu com o erro \(code). Tente de novo mais tarde."
        case .wrongSize(let name): "O arquivo \(name) chegou com o tamanho errado. Tente de novo."
        case .corrupted(let name): "O arquivo \(name) chegou diferente do original e foi descartado. Tente de novo."
        }
    }
}

/// Downloads one model: resumes where it stopped, checks every file and only then puts the folder in place.
final class DocDownloader: @unchecked Sendable {
    /// Room left free on the disk after the download.
    static let margin: Int64 = 3_000_000_000

    let model: DocModel
    let base: URL
    private let source: @Sendable (DocModel.File) -> URL
    private let configuration: URLSessionConfiguration

    init(model: DocModel, base: URL = DocLibrary.base(), configuration: URLSessionConfiguration? = nil,
         source: (@Sendable (DocModel.File) -> URL)? = nil) {
        self.model = model
        self.base = base
        self.source = source ?? { model.url(for: $0) }
        let session = configuration ?? .ephemeral
        // Nothing about the person goes along: no cookies, no accounts, a generic name.
        session.httpAdditionalHeaders = ["User-Agent": "HealthCheck", "Accept-Encoding": "identity"]
        session.httpShouldSetCookies = false
        session.urlCache = nil
        session.timeoutIntervalForRequest = 60
        session.waitsForConnectivity = true
        session.timeoutIntervalForResource = 24 * 3600
        self.configuration = session
    }

    static func availableSpace(at url: URL) -> Int64? {
        var folder = url
        while !FileManager.default.fileExists(atPath: folder.path), folder.path != "/" { folder.deleteLastPathComponent() }
        let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        let important = values?.volumeAvailableCapacityForImportantUsage ?? 0
        return important > 0 ? important : values?.volumeAvailableCapacity.map(Int64.init)
    }

    /// `progress` gets the bytes already on disk; `verifying` is called when only the check is left.
    func run(availableSpace: Int64? = nil, progress: @escaping @Sendable (Int64) -> Void,
             verifying: @escaping @Sendable () -> Void) async throws -> URL {
        let fm = FileManager.default
        let final = DocLibrary.folder(model, base: base)
        if DocLibrary.isComplete(model, in: final) { return final }
        let partial = DocLibrary.partialFolder(model, base: base)

        var onDisk = model.files.reduce(Int64(0)) { $0 + (DocLibrary.fileSize(partial.appendingPathComponent($1.name)) ?? 0) }
        let missing = max(0, model.downloadSize - onDisk)
        if let free = availableSpace ?? Self.availableSpace(at: base), free < missing + Self.margin {
            throw DocDownloadError.noSpace(needed: missing + Self.margin - free)
        }
        try fm.createDirectory(at: partial, withIntermediateDirectories: true)
        progress(onDisk)

        for file in model.files {
            let target = partial.appendingPathComponent(file.name)
            let before = onDisk - (DocLibrary.fileSize(target) ?? 0)
            try await fetch(file, to: target) { progress(before + $0) }
            onDisk = before + file.size
            progress(onDisk)
        }

        verifying()
        for file in model.files {
            try Task.checkCancellation()
            let target = partial.appendingPathComponent(file.name)
            guard try Self.sha256(of: target) == file.sha256 else {
                try? fm.removeItem(at: target)
                throw DocDownloadError.corrupted(file.name)
            }
        }
        if fm.fileExists(atPath: final.path) { try fm.removeItem(at: final) } // an incomplete copy: it failed isComplete above
        try fm.moveItem(at: partial, to: final)
        return final
    }

    private func fetch(_ file: DocModel.File, to target: URL, progress: @escaping @Sendable (Int64) -> Void) async throws {
        var attempt = 0
        while true {
            try Task.checkCancellation()
            var have = DocLibrary.fileSize(target) ?? 0
            if have > file.size { try FileManager.default.removeItem(at: target); have = 0 }
            if have == file.size { return }
            do {
                try await FileTransfer(url: source(file), target: target, offset: have, limit: file.size,
                                       configuration: configuration, progress: progress).run()
                guard DocLibrary.fileSize(target) == file.size else { throw DocDownloadError.wrongSize(file.name) }
                return
            } catch {
                if Task.isCancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
                // A dropped connection continues from where it stopped; server errors that won't change don't repeat.
                if case DocDownloadError.server(let code) = error, (400..<500).contains(code), code != 408, code != 429 { throw error }
                let advanced = (DocLibrary.fileSize(target) ?? 0) > have
                attempt = advanced ? 1 : attempt + 1
                guard attempt < 4 else { throw error }
                try await Task.sleep(for: .seconds(Double(attempt) * 2))
            }
        }
    }

    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try autoreleasepool(invoking: { try handle.read(upToCount: 4 << 20) }), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// One HTTP transfer appended to a file, so gigabytes never sit in memory and a stop keeps what arrived.
private final class FileTransfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let url: URL, target: URL, limit: Int64
    private var offset: Int64
    private let configuration: URLSessionConfiguration
    private let progress: @Sendable (Int64) -> Void
    private var handle: FileHandle?
    private var failure: Error?
    private var continuation: CheckedContinuation<Void, Error>?
    private var lastReport = Date.distantPast

    init(url: URL, target: URL, offset: Int64, limit: Int64, configuration: URLSessionConfiguration,
         progress: @escaping @Sendable (Int64) -> Void) {
        self.url = url; self.target = target; self.offset = offset; self.limit = limit
        self.configuration = configuration; self.progress = progress
    }

    func run() async throws {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url)
        if offset > 0 { request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range") }
        let task = session.dataTask(with: request)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                queue.addOperation { self.continuation = continuation; task.resume() }
            }
        } onCancel: { task.cancel() }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        do {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 200
            if status == 416 { try? FileManager.default.removeItem(at: target) }
            guard status == 200 || status == 206 else { throw DocDownloadError.server(status) }
            if status == 200 { offset = 0 } // the server sent the whole file again
            if !FileManager.default.fileExists(atPath: target.path) {
                guard FileManager.default.createFile(atPath: target.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
            }
            let handle = try FileHandle(forWritingTo: target)
            try handle.truncate(atOffset: UInt64(offset))
            self.handle = handle
            completionHandler(.allow)
        } catch {
            failure = error
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil else { return }
        do {
            guard offset + Int64(data.count) <= limit else { throw DocDownloadError.wrongSize(target.lastPathComponent) }
            try handle?.write(contentsOf: data)
            offset += Int64(data.count)
            if Date().timeIntervalSince(lastReport) > 0.2 { lastReport = Date(); progress(offset) }
        } catch {
            failure = error
            dataTask.cancel()
        }
    }

    /// Only encrypted addresses, also after a redirect (local ones are used by the tests).
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard request.url?.scheme == "https" || request.url?.host == "127.0.0.1" else { return completionHandler(nil) }
        var next = request
        if offset > 0 { next.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range") }
        completionHandler(next)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        try? handle?.close()
        progress(offset)
        if let error = failure ?? error { continuation?.resume(throwing: error) } else { continuation?.resume() }
        continuation = nil
    }
}
