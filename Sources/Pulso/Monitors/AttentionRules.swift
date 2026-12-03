import Foundation

/// Display rules use sustained signals, not one-off spikes or percent of RAM in use.
struct AttentionRules {
    enum DiskLevel: Equatable { case normal, low, critical }

    private(set) var sustainedMemoryPressure = false
    private var pressureStarted: TimeInterval?
    private var recoveryStarted: TimeInterval?
    private var lastReading: TimeInterval?

    static func diskLevel(capacity: Int64, free: Int64) -> DiskLevel {
        guard capacity > 0, (0...capacity).contains(free) else { return .normal }
        if free < 5_000_000_000 { return .critical }
        if free < 20_000_000_000 || Double(free) / Double(capacity) < 0.05 { return .low }
        return .normal
    }

    mutating func recordMemory(pressure: MemoryPressure, at uptime: TimeInterval) {
        if let previous = lastReading, uptime < previous || uptime - previous > 15 {
            pressureStarted = nil
            recoveryStarted = nil
        }
        lastReading = uptime

        switch pressure {
        case .critical:
            sustainedMemoryPressure = true
            recoveryStarted = nil
            pressureStarted = uptime
        case .warning:
            recoveryStarted = nil
            if pressureStarted == nil { pressureStarted = uptime }
            if let pressureStarted, uptime - pressureStarted >= 12 { sustainedMemoryPressure = true }
        case .normal:
            pressureStarted = nil
            guard sustainedMemoryPressure else { return }
            if recoveryStarted == nil { recoveryStarted = uptime }
            if let recoveryStarted, uptime - recoveryStarted >= 8 {
                sustainedMemoryPressure = false
                self.recoveryStarted = nil
            }
        }
    }
}
