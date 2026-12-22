import Foundation

/// Display rules use sustained signals, not one-off spikes or percent of RAM in use.
struct AttentionRules {
    enum DiskLevel: Equatable { case normal, low, critical }

    private(set) var sustainedMemoryPressure = false
    private var pressureStarted: TimeInterval?
    private var recoveryStarted: TimeInterval?
    private var lastReading: TimeInterval?

    /// Swap worth half the RAM means the open apps don't fit, even in the moments when macOS reports normal pressure.
    static func swapIsHeavy(used: UInt64, total: UInt64) -> Bool { total > 0 && used >= total / 2 }

    /// The one rule for "is the disk full?", used by every screen, alert and the Doc.
    /// The 5% part only counts below 50 GB free: 5% of a 4 TB disk is plenty.
    static func diskLevel(capacity: Int64, free: Int64) -> DiskLevel {
        guard capacity > 0, (0...capacity).contains(free) else { return .normal }
        if free < 5_000_000_000 { return .critical }
        if free < 20_000_000_000 || (free < 50_000_000_000 && Double(free) / Double(capacity) < 0.05) { return .low }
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
