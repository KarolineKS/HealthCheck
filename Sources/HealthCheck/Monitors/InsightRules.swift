import Foundation

enum InsightRules {
    struct CPUWindow: Equatable {
        let seconds: Int
        let floor: Double
    }

    // Only use recent, continuous readings; do not promote a single spike.
    static func sustainedCPU(_ history: [Sample], now: Date = Date()) -> CPUWindow? {
        guard let last = history.last,
              (0...8).contains(now.timeIntervalSince(last.date)) else { return nil }
        let samples = Array(history.reversed().prefix {
            let age = last.date.timeIntervalSince($0.date)
            return (0...32).contains(age) && $0.value.isFinite && (85...100).contains($0.value)
        }.reversed())
        guard let first = samples.first, samples.count >= 4,
              last.date.timeIntervalSince(first.date) >= 15,
              zip(samples.dropFirst(), samples).allSatisfy({
                  $0.0.date.timeIntervalSince($0.1.date) > 0 &&
                  $0.0.date.timeIntervalSince($0.1.date) <= 5
              })
        else { return nil }
        return CPUWindow(seconds: Int(last.date.timeIntervalSince(first.date).rounded(.down)),
                         floor: samples.map(\.value).min() ?? 85)
    }
}
