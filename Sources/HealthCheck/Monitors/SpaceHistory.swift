import Foundation
import Observation

/// How big each known folder was at one moment. A few of these are enough to answer "what ate my disk since yesterday?".
struct SpaceSnapshot: Codable, Equatable, Sendable {
    let date: Date
    let capacity: Int64
    let free: Int64
    /// Disk set aside for swap: it grows by gigabytes when memory runs short and looks like space that vanished.
    let swap: Int64
    /// Folder path → bytes.
    let sizes: [String: Int64]
    /// Folders that exist but couldn't be measured this time. Missing is not the same as empty.
    var unread: [String] = []

    fileprivate func failedToRead(_ path: String) -> Bool { unread.contains { path == $0 || path.hasPrefix($0 + "/") } }
}

/// The difference between two snapshots.
struct SpaceChange: Equatable, Sendable {
    struct Item: Equatable, Identifiable, Sendable {
        let name: String
        /// nil for swap, which isn't a folder of the person's.
        let path: String?
        let delta: Int64
        var id: String { path ?? name }
    }

    let since: Date
    /// Positive: there is more free space now.
    let freeDelta: Int64
    /// Folders that changed enough to matter, biggest change first.
    let items: [Item]
    /// Used space that changed somewhere HealthCheck doesn't measure.
    let elsewhere: Int64

    static let worthShowing: Int64 = 300_000_000

    /// nil when the two can't be compared.
    init?(from base: SpaceSnapshot, to now: SpaceSnapshot) {
        guard base.capacity == now.capacity, now.date > base.date else { return nil }
        since = base.date
        freeDelta = now.free - base.free
        var all: [Item] = Set(base.sizes.keys).union(now.sizes.keys).compactMap { path in
            guard !base.failedToRead(path), !now.failedToRead(path) else { return nil }
            return Item(name: SpaceHog.name(for: path), path: path, delta: (now.sizes[path] ?? 0) - (base.sizes[path] ?? 0))
        }
        all.append(Item(name: "Swap (memória guardada no disco)", path: nil, delta: now.swap - base.swap))
        items = all.filter { abs($0.delta) >= Self.worthShowing }.sorted { (abs($0.delta), $1.name) > (abs($1.delta), $0.name) }
        elsewhere = -freeDelta - items.reduce(0) { $0 + $1.delta }
    }

    var headline: String {
        if abs(freeDelta) < Self.worthShowing { return "O espaço livre ficou praticamente igual" }
        return freeDelta < 0 ? "\(Fmt.disk(-freeDelta)) a menos de espaço livre" : "\(Fmt.disk(freeDelta)) a mais de espaço livre"
    }

    static func signed(_ bytes: Int64) -> String { (bytes < 0 ? "−" : "+") + Fmt.disk(abs(bytes)) }

    /// "O que mudou" in sentences, for the Doc and for the basic answers.
    var lines: [String] {
        var out = ["\(headline) desde \(Self.moment(since))"]
        out += items.prefix(6).map { "\($0.name): \(Self.signed($0.delta))" }
        if abs(elsewhere) >= Self.worthShowing { out.append("Lugares que o HealthCheck não mede: \(Self.signed(elsewhere))") }
        return out
    }

    static func moment(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(date, inSameDayAs: now) { return "hoje às \(time)" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return "ontem às \(time)" }
        return date.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "pt_BR"))) + " às \(time)"
    }
}

/// Keeps the snapshots: about one an hour for the last day, then one a day for a month. Only on this Mac.
@Observable @MainActor
final class SpaceHistory {
    static let shared = SpaceHistory()

    enum Span: String, CaseIterable, Identifiable {
        case day = "1 dia", week = "7 dias"
        var id: String { rawValue }
        var seconds: TimeInterval { self == .day ? 86_400 : 7 * 86_400 }
    }

    private(set) var snapshots: [SpaceSnapshot]
    @ObservationIgnored private let file: URL

    nonisolated static var defaultFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("HealthCheck/historico-espaco.json")
    }

    init(file: URL = SpaceHistory.defaultFile) {
        self.file = file
        snapshots = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([SpaceSnapshot].self, from: $0) } ?? []
    }

    func record(_ snapshot: SpaceSnapshot, readOnly: Bool = AppMode.isReadOnly) {
        guard snapshot.capacity > 0 else { return }
        snapshots = Self.pruned(snapshots + [snapshot], now: snapshot.date)
        guard !readOnly else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(snapshots) { try? data.write(to: file, options: .atomic) }
    }

    /// Change between about `span` ago and the latest snapshot.
    func change(_ span: Span) -> SpaceChange? {
        guard let now = snapshots.last, let base = Self.baseline(snapshots, span: span, now: now.date) else { return nil }
        return SpaceChange(from: base, to: now)
    }

    /// The most recent snapshot that is old enough. For a day, a younger one still says something after two hours.
    nonisolated static func baseline(_ all: [SpaceSnapshot], span: Span, now: Date) -> SpaceSnapshot? {
        let age = { (s: SpaceSnapshot) in now.timeIntervalSince(s.date) }
        if let match = all.last(where: { age($0) >= span.seconds * 0.9 }) { return match }
        return span == .day ? all.first { age($0) >= 2 * 3600 } : nil
    }

    nonisolated static func pruned(_ all: [SpaceSnapshot], now: Date, calendar: Calendar = .current) -> [SpaceSnapshot] {
        var kept: [SpaceSnapshot] = []
        for snapshot in all.sorted(by: { $0.date < $1.date }) {
            let age = now.timeIntervalSince(snapshot.date)
            guard age >= 0, age <= 31 * 86_400 else { continue }
            if let last = kept.last, snapshot.date != now {
                if age > 30 * 3600, calendar.isDate(last.date, inSameDayAs: snapshot.date) { continue }
                if snapshot.date.timeIntervalSince(last.date) < 50 * 60 { continue }
            }
            kept.append(snapshot)
        }
        return kept
    }
}
