import Foundation

struct PowerComparison {
    enum Outcome: Equatable {
        case lower(Double), higher(Double), similar
    }

    struct Window: Equatable {
        let end: Date
        let watts: Double
    }

    // Compare short sustained windows instead of attributing instantaneous spikes.
    static func recent(_ samples: [Sample], after boundary: Date? = nil) -> Window? {
        guard let last = samples.last else { return nil }
        let window = samples.suffix(whileWithin: 45, of: last.date).filter { sample in
            boundary.map { cutoff in sample.date > cutoff } ?? true
        }
        guard window.count >= 4, let first = window.first,
              last.date.timeIntervalSince(first.date) >= 30,
              zip(window.dropFirst(), window).allSatisfy({
                  (1...20).contains($0.0.date.timeIntervalSince($0.1.date))
              }), window.allSatisfy({ $0.value.isFinite && $0.value > 0 })
        else { return nil }
        let sorted = window.map(\.value).sorted()
        let middle = sorted.count / 2
        let median = sorted.count.isMultiple(of: 2)
            ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
        return Window(end: last.date, watts: median)
    }

    static func change(before: Window, after: Window) -> Outcome {
        let delta = after.watts - before.watts
        let margin = max(1, before.watts * 0.10)
        if delta <= -margin { return .lower(-delta) }
        if delta >= margin { return .higher(delta) }
        return .similar
    }
}

private extension Array where Element == Sample {
    func suffix(whileWithin duration: TimeInterval, of end: Date) -> [Sample] {
        Array(reversed().prefix { end.timeIntervalSince($0.date) <= duration }.reversed())
    }
}
