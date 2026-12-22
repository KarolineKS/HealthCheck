import Darwin
import Foundation

struct AppEnergyCounter: Equatable, Sendable {
    let pid: Int32
    let uid: UInt32
    let started: Date
    let uptime: TimeInterval
    let nanojoules: UInt64

    func power(after previous: Self) -> Double? {
        let seconds = uptime - previous.uptime
        guard pid == previous.pid, uid == previous.uid, started == previous.started,
              (4...12).contains(seconds), previous.nanojoules > 0, nanojoules > previous.nanojoules else { return nil }
        return Double(nanojoules - previous.nanojoules) / 1_000_000_000 / seconds
    }
}

enum AppPowerReading: Equatable {
    case waiting, unavailable, measured(watts: Double)

    init(current: AppEnergyCounter?, previous: AppEnergyCounter?) {
        guard let current else { self = .unavailable; return }
        guard let previous, previous.pid == current.pid,
              previous.uid == current.uid, previous.started == current.started,
              (4...12).contains(current.uptime - previous.uptime) else { self = .waiting; return }
        guard let power = current.power(after: previous) else { self = .unavailable; return }
        self = .measured(watts: power)
    }

    var watts: Double? {
        if case .measured(let watts) = self { return watts }
        return nil
    }
}

enum AppEnergyReader {
    static var supportedArchitecture: Bool {
        #if arch(arm64)
        true
        #else
        false
        #endif
    }

    static func capture(pid: Int32, launchedAt: Date) -> AppEnergyCounter? {
        #if arch(arm64)
        guard pid > 1, let before = ownProcess(pid: pid),
              abs(before.start.timeIntervalSince(launchedAt)) < 2 else { return nil }
        var usage = rusage_info_v6()
        let rc = withUnsafeMutablePointer(to: &usage) { ptr in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V6, $0)
            }
        }
        let uptime = ProcessInfo.processInfo.systemUptime
        guard rc == 0, usage.ri_energy_nj > 0, let after = ownProcess(pid: pid),
              before.uid == after.uid, before.start == after.start else { return nil }
        return .init(pid: pid, uid: before.uid, started: before.start, uptime: uptime, nanojoules: usage.ri_energy_nj)
        #else
        return nil
        #endif
    }

    private static func ownProcess(pid: Int32) -> (uid: UInt32, start: Date)? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_uid == getuid(), let start = ProcessSampler.startTime(info) else { return nil }
        return (info.pbi_uid, start)
    }
}
