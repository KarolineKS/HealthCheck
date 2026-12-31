import AppKit
import Foundation
import Observation

/// Installs and removes the Doc's model from inside the app.
@Observable @MainActor
final class DocInstaller {
    static let shared = DocInstaller()

    enum Phase: Equatable {
        case idle
        case downloading
        case verifying
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var model: DocModel?
    private(set) var received: Int64 = 0
    /// Bytes per second over the last few seconds.
    private(set) var speed: Double = 0
    /// Bumped when something was installed or removed, so screens look at the disk again.
    private(set) var changes = 0

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var marks: [(date: Date, bytes: Int64)] = []

    var isBusy: Bool { phase == .downloading || phase == .verifying }
    var fraction: Double {
        guard let model, model.downloadSize > 0 else { return 0 }
        return min(1, Double(received) / Double(model.downloadSize))
    }

    var remainingText: String? {
        guard phase == .downloading, let model, speed > 50_000 else { return nil }
        let seconds = Double(model.downloadSize - received) / speed
        return seconds < 60 ? "falta menos de 1 min" : "faltam cerca de \(Int((seconds / 60).rounded(.up))) min"
    }

    /// Bytes of an interrupted download that will be reused.
    func partialBytes(_ model: DocModel) -> Int64 {
        let folder = DocLibrary.partialFolder(model)
        return model.files.reduce(0) { $0 + (DocLibrary.fileSize(folder.appendingPathComponent($1.name)) ?? 0) }
    }

    func install(_ model: DocModel) {
        guard !isBusy, !AppMode.isReadOnly else { return }
        self.model = model
        received = partialBytes(model)
        speed = 0
        marks = []
        phase = .downloading
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                             reason: "Baixando o Doc")
        task = Task {
            defer { ProcessInfo.processInfo.endActivity(activity) }
            do {
                _ = try await DocDownloader(model: model).run(
                    progress: { bytes in Task { @MainActor in self.report(bytes) } },
                    verifying: { Task { @MainActor in if self.phase == .downloading { self.phase = .verifying } } })
                UserDefaults.standard.set(model.id, forKey: "docModel")
                phase = .idle
                changes += 1
                TriBrain.shared.modelChanged()
            } catch is CancellationError {
                phase = .idle
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    /// Keeps what already arrived; the next try continues from there.
    func cancel() { task?.cancel() }

    func use(_ model: DocModel) {
        UserDefaults.standard.set(model.id, forKey: "docModel")
        changes += 1
        TriBrain.shared.modelChanged()
    }

    /// Deletes only what the installer itself downloaded.
    func remove(_ model: DocModel) async {
        guard !isBusy else { return }
        await TriBrain.shared.unload()
        let folders = [DocLibrary.folder(model), DocLibrary.partialFolder(model)]
        let error = await Task.detached { () -> String? in
            for folder in folders where FileManager.default.fileExists(atPath: folder.path) {
                do { try FileManager.default.removeItem(at: folder) } catch { return error.localizedDescription }
            }
            return nil
        }.value
        phase = error.map { .failed("Não consegui remover: \($0)") } ?? .idle
        changes += 1
        TriBrain.shared.modelChanged()
    }

    private func report(_ bytes: Int64) {
        guard phase == .downloading else { return }
        received = max(received, bytes)
        let now = Date()
        marks.append((now, bytes))
        marks.removeAll { now.timeIntervalSince($0.date) > 6 }
        if let first = marks.first, now.timeIntervalSince(first.date) > 1 {
            speed = Double(bytes - first.bytes) / now.timeIntervalSince(first.date)
        }
    }
}
