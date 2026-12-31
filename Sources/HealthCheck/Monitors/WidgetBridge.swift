import Foundation
import WidgetKit

/// Keeps the desktop widget's summary fresh: every minute it writes the latest check-up result and sensor readings,
/// and asks WidgetKit to redraw only when something the widget shows has changed.
@MainActor
enum WidgetBridge {
    private static var task: Task<Void, Never>?
    private static var lastWritten: WidgetSnapshot?

    static func start(_ context: CheckupStore.Context) {
        guard task == nil else { return }
        task = Task {
            try? await Task.sleep(for: .seconds(20))
            while !Task.isCancelled {
                CheckupStore.shared.runIfStale(context, maxAge: 30 * 60)
                CheckupStore.shared.refreshReadings(context)
                publish(system: context.system)
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    static func snapshot(store: CheckupStore, system: SystemMonitor, now: Date = Date()) -> WidgetSnapshot {
        let problems = store.problems.sorted { $0.level > $1.level }
        let critical = problems.filter { $0.level == .critical }.count
        let headline: String
        switch (store.lastRun, critical, problems.count) {
        case (nil, _, _): headline = "Examinando teu Mac…"
        case (_, 0, 0): headline = "Tudo certo"
        case (_, 0, 1): headline = "1 ponto de atenção"
        case (_, 0, let n): headline = "\(n) pontos de atenção"
        case (_, 1, _): headline = "1 coisa precisa de ti"
        case (_, let c, _): headline = "\(c) coisas precisam de ti"
        }
        let temperature = system.cpuTemperature
        return WidgetSnapshot(
            date: now,
            score: store.lastRun == nil ? nil : store.score,
            headline: headline,
            issues: problems.prefix(3).map { .init(level: $0.level.rawValue, title: $0.title) },
            advice: problems.first.map { shortened($0.detail) },
            chipTemperature: temperature?.hottest,
            fansIdle: temperature.flatMap { $0.fans.isEmpty ? nil : $0.fans.allSatisfy(\.isIdle) })
    }

    /// First sentence, at most ~110 characters, so it fits the widget.
    static func shortened(_ text: String) -> String {
        let sentence = text.split(separator: ".", maxSplits: 1).first.map(String.init) ?? text
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count > 110 ? String(trimmed.prefix(107)) + "…" : trimmed + "."
    }

    private static func publish(system: SystemMonitor) {
        guard !AppMode.isReadOnly else { return }
        let snapshot = snapshot(store: CheckupStore.shared, system: system)
        try? snapshot.save(home: NSHomeDirectory())
        var comparable = snapshot
        comparable.date = lastWritten?.date ?? snapshot.date
        comparable.chipTemperature = lastWritten?.chipTemperature
        let tempChanged = abs((snapshot.chipTemperature ?? 0) - (lastWritten?.chipTemperature ?? 0)) >= 15
        if comparable != lastWritten || tempChanged || Date().timeIntervalSince(lastWritten?.date ?? .distantPast) > 15 * 60 {
            lastWritten = snapshot
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
}
