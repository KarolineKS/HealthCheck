import Foundation

/// What the app hands to the desktop widget: things the widget can't work out alone inside its sandbox
/// (health score, the check-up's problems, Doc's advice, sensor temperatures). Compiled into both the app and the widget.
struct WidgetSnapshot: Codable, Equatable, Sendable {
    struct Issue: Codable, Equatable, Sendable {
        /// 1 tip, 2 warning, 3 critical.
        let level: Int
        let title: String
    }

    var date: Date
    var score: Int?
    var headline: String
    var issues: [Issue]
    var advice: String?
    var chipTemperature: Double?
    var fansIdle: Bool?

    /// Older than this, the widget falls back to its own readings.
    static let maxAge: TimeInterval = 45 * 60

    /// `~/Library/Application Support/HealthCheck/widget.json`, under the real home (the widget's sandbox has its
    /// own home, so it passes the real one in; it is allowed to read only this folder).
    static func url(home: String) -> URL {
        URL(fileURLWithPath: home).appendingPathComponent("Library/Application Support/HealthCheck/widget.json")
    }

    static func load(home: String, now: Date = Date()) -> WidgetSnapshot? {
        guard let data = try? Data(contentsOf: url(home: home)) else { return nil }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        guard let snapshot = try? decoder.decode(WidgetSnapshot.self, from: data),
              now.timeIntervalSince(snapshot.date) < maxAge else { return nil }
        return snapshot
    }

    func save(home: String) throws {
        let url = Self.url(home: home)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}
