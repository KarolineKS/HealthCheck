import AppKit
import Darwin
import Observation

struct ProcInfo: Identifiable, Hashable {
    let pid: Int32
    var ppid: Int32
    var name: String
    var path: String
    var user: String
    var uid: UInt32
    /// Percent of one core, like Activity Monitor (can pass 100).
    var cpu: Double
    /// Bytes; physical footprint when readable, resident size otherwise.
    var memory: Int64
    var threads: Int
    var bundleID: String?
    var isApp: Bool
    var started: Date?
    var hasIntervalCPU = false
    var recentCPU: Double?
    var sustainedCPU = false

    var id: Int32 { pid }
    var isMine: Bool { uid == getuid() }
    var isSystem: Bool { uid == 0 || user.hasPrefix("_") }
    /// Only the person's own processes, and only when we can tell this PID hasn't been reused.
    var canQuit: Bool { isMine && !isSystem && pid > 1 && pid != getpid() && started != nil }
}

struct AppMeta: Sendable {
    let name: String
    let bundleID: String?
}

/// Reads every process on the Mac. Own processes come from libproc (exact footprint and CPU time);
/// processes of root and other users come from `ps`, which macOS lets read them.
final class ProcessSampler: @unchecked Sendable {
    private var lastCPUTime: [Int32: (time: UInt64, start: Date?)] = [:]
    private var lastSampleTime: UInt64 = 0
    private var users: [UInt32: String] = [:]

    func sample(apps: [Int32: AppMeta]) -> [ProcInfo] {
        let now = mach_absolute_time()
        let elapsed = lastSampleTime == 0 ? 0 : Double(now - lastSampleTime)
        lastSampleTime = now

        let fallback = psStats()
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(estimate) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))

        var result: [ProcInfo] = []
        var cpuTimes: [Int32: (time: UInt64, start: Date?)] = [:]
        result.reserveCapacity(Int(count))

        for pid in pids.prefix(Int(max(count, 0))) where pid > 0 {
            var bsd = proc_bsdinfo()
            let bsdSize = Int32(MemoryLayout<proc_bsdinfo>.stride)
            if proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, bsdSize) != bsdSize {
                // Processes of macOS and other users only give the short version; numbers come from `ps`.
                guard let other = Self.otherUserProcess(pid), let stats = fallback[pid] else { continue }
                result.append(ProcInfo(pid: pid, ppid: other.ppid, name: other.name, path: other.path,
                                       user: userName(other.uid), uid: other.uid, cpu: stats.cpu, memory: stats.rss,
                                       threads: 0, bundleID: apps[pid]?.bundleID, isApp: false, started: nil))
                continue
            }

            var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
            let path = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count)) > 0 ? String(cString: pathBuffer) : ""

            let app = apps[pid]
            var name = app?.name ?? ""
            if name.isEmpty {
                name = path.isEmpty ? Sys.tupleString(bsd.pbi_name) : (path as NSString).lastPathComponent
            }
            if name.isEmpty { name = Sys.tupleString(bsd.pbi_comm) }

            let started = Self.startTime(bsd)
            var cpu = 0.0
            var intervalCPU = false
            var memory: Int64 = -1
            var threads = 0

            var usage = rusage_info_v2()
            let usageOK = withUnsafeMutablePointer(to: &usage) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
                }
            } == 0

            if usageOK {
                memory = Int64(usage.ri_phys_footprint)
                // Both counters are in mach ticks, so the ratio needs no unit conversion.
                let time = usage.ri_user_time + usage.ri_system_time
                cpuTimes[pid] = (time, started)
                if let previous = lastCPUTime[pid], let started, previous.start == started,
                   elapsed > 0, time >= previous.time {
                    cpu = Double(time - previous.time) / elapsed * 100
                    intervalCPU = true
                }
                var task = proc_taskinfo()
                let taskSize = Int32(MemoryLayout<proc_taskinfo>.stride)
                if proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task, taskSize) == taskSize {
                    threads = Int(task.pti_threadnum)
                }
            } else if let stats = fallback[pid] {
                memory = stats.rss
                cpu = stats.cpu
            }

            result.append(ProcInfo(
                pid: pid,
                ppid: Int32(bsd.pbi_ppid),
                name: name,
                path: path,
                user: userName(bsd.pbi_uid),
                uid: bsd.pbi_uid,
                cpu: cpu,
                memory: memory,
                threads: threads,
                bundleID: app?.bundleID,
                isApp: app != nil,
                started: started,
                hasIntervalCPU: intervalCPU
            ))
        }
        lastCPUTime = cpuTimes
        return result
    }

    private static func otherUserProcess(_ pid: pid_t) -> (ppid: Int32, uid: UInt32, name: String, path: String)? {
        var short = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.stride)
        guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &short, size) == size else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let path = proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : ""
        let name = path.isEmpty ? Sys.tupleString(short.pbsi_comm) : (path as NSString).lastPathComponent
        return (Int32(bitPattern: short.pbsi_ppid), short.pbsi_uid, name, path)
    }

    static func startTime(_ info: proc_bsdinfo) -> Date? {
        guard info.pbi_start_tvsec > 0 else { return nil }
        return Date(timeIntervalSince1970: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000)
    }

    private func userName(_ uid: UInt32) -> String {
        if let cached = users[uid] { return cached }
        let name = getpwuid(uid).map { String(cString: $0.pointee.pw_name) } ?? "\(uid)"
        users[uid] = name
        return name
    }

    private func psStats() -> [Int32: (rss: Int64, cpu: Double)] {
        let output = Shell.runSync("/bin/ps", ["-axo", "pid=,rss=,%cpu="], timeout: 5).stdout
        var stats: [Int32: (Int64, Double)] = [:]
        for line in output.split(separator: "\n") {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count >= 3, let pid = Int32(parts[0]), let rss = Int64(parts[1]) else { continue }
            stats[pid] = (rss * 1024, Double(parts[2]) ?? 0)
        }
        return stats
    }
}

struct RecentProcessCPU {
    struct Point {
        let time: TimeInterval
        let percent: Double
    }

    static func average(_ samples: [Point]) -> Double? {
        guard samples.count >= 4, let first = samples.first, let last = samples.last,
              last.time - first.time >= 10,
              samples.allSatisfy({ $0.percent.isFinite && $0.percent >= 0 }) else { return nil }
        var total = 0.0
        for (previous, current) in zip(samples, samples.dropFirst()) {
            let duration = current.time - previous.time
            guard duration > 0, duration <= 6 else { return nil }
            total += current.percent * duration
        }
        return total / (last.time - first.time)
    }

    static func heldHigh(_ samples: [Point]) -> Bool {
        average(samples) != nil && samples.dropFirst().allSatisfy { $0.percent >= 75 }
    }
}

@Observable @MainActor
final class ProcessStore {
    private(set) var processes: [ProcInfo] = []
    private(set) var lastUpdate = Date()
    var lastError: String?

    @ObservationIgnored private let sampler = ProcessSampler()
    @ObservationIgnored private let queue = DispatchQueue(label: "healthcheck.processes", qos: .utility)
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var busy = false
    @ObservationIgnored private var recentSamples: [Int32: (Date, [RecentProcessCPU.Point])] = [:]

    private func captureRecent(_ list: [ProcInfo], at now: TimeInterval) -> [ProcInfo] {
        var next: [Int32: (Date, [RecentProcessCPU.Point])] = [:]
        let annotated = list.map { previous -> ProcInfo in
            var process = previous
            guard process.hasIntervalCPU, let start = process.started else { return process }
            let prior = recentSamples[process.pid]
            var points = prior?.0 == start ? (prior?.1 ?? []) : []
            points.removeAll { now - $0.time > 17 }
            points.append(.init(time: now, percent: process.cpu))
            if let gap = zip(points, points.dropFirst()).filter({ $0.1.time - $0.0.time > 6 }).last {
                points.removeAll { $0.time < gap.1.time }
            }
            next[process.pid] = (start, points)
            process.recentCPU = RecentProcessCPU.average(points)
            process.sustainedCPU = RecentProcessCPU.heldHigh(points)
            return process
        }
        recentSamples = next
        return annotated
    }

    init() {
        refresh()
        let timer = Timer(timeInterval: 2.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func refresh() {
        guard !busy else { return }
        busy = true
        var apps: [Int32: AppMeta] = [:]
        for app in NSWorkspace.shared.runningApplications {
            apps[app.processIdentifier] = AppMeta(name: app.localizedName ?? "", bundleID: app.bundleIdentifier)
        }
        let sampler = self.sampler
        queue.async {
            let sampleTime = ProcessInfo.processInfo.systemUptime
            let list = sampler.sample(apps: apps)
            Task { @MainActor [weak self] in
                if let self { self.processes = self.captureRecent(list, at: sampleTime) }
                self?.lastUpdate = Date()
                self?.busy = false
            }
        }
    }

    /// The open app (all its parts summed) that uses the most memory, among those the person can close.
    nonisolated static func heaviestApp(_ list: [ProcInfo]) -> (name: String, bytes: Int64)? { heaviestApps(list, limit: 1).first }

    nonisolated static func heaviestApps(_ list: [ProcInfo], limit: Int) -> [(name: String, bytes: Int64)] {
        Dictionary(grouping: list.filter { $0.isMine && $0.memory > 0 && $0.pid != getpid() }, by: { MemoryExplainer.appName($0) })
            .filter { name, parts in parts.contains(where: \.isApp) && name != "Finder" }
            .map { (name: $0.key, bytes: $0.value.reduce(Int64(0)) { $0 + $1.memory }) }
            .sorted { $0.bytes > $1.bytes }.prefix(limit).map { $0 }
    }

    func top(by keyPath: KeyPath<ProcInfo, Double>, limit: Int) -> [ProcInfo] {
        Array(processes.sorted { $0[keyPath: keyPath] > $1[keyPath: keyPath] }.prefix(limit))
    }

    func topMemory(limit: Int) -> [ProcInfo] {
        Array(processes.sorted { $0.memory > $1.memory }.prefix(limit))
    }

    func process(pid: Int32) -> ProcInfo? {
        processes.first { $0.pid == pid }
    }

    /// Asks one of the person's own processes to quit. Apps get a normal Quit (they can ask to save first);
    /// `force` ends it without asking. Refuses when the PID now belongs to something else.
    @discardableResult
    func terminate(identified process: ProcInfo, force: Bool) -> Bool {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        guard process.pid > 1, process.pid != getpid(), process.isMine, !process.isSystem,
              let started = process.started,
              proc_pidinfo(process.pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_uid == process.uid, ProcessSampler.startTime(info) == started else {
            lastError = "O processo mudou ou não pertence a você. Atualize a lista e confira antes de encerrar."
            return false
        }
        if !force, let app = NSRunningApplication(processIdentifier: process.pid) {
            lastError = nil
            guard app.terminate() else {
                lastError = "O app não aceitou o pedido para encerrar. Feche pelo próprio app."
                return false
            }
            scheduleRefresh()
            return true
        }
        lastError = nil
        let app = NSRunningApplication(processIdentifier: process.pid)
        guard app?.forceTerminate() == true || kill(process.pid, force ? SIGKILL : SIGTERM) == 0 else {
            lastError = String(cString: strerror(errno))
            return false
        }
        scheduleRefresh()
        return true
    }

    private func scheduleRefresh() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(700))
            refresh()
        }
    }
}

/// Icons for processes, cached so lists stay smooth.
@MainActor
enum IconCache {
    private static var cache: [String: NSImage] = [:]
    private static let generic = NSWorkspace.shared.icon(for: .unixExecutable)

    static func icon(for process: ProcInfo) -> NSImage {
        let key = process.bundleID ?? process.path
        if let cached = cache[key] { return cached }
        var image = generic
        if process.isApp, let app = NSRunningApplication(processIdentifier: process.pid), let icon = app.icon {
            image = icon
        } else if let bundle = appBundle(in: process.path) {
            image = NSWorkspace.shared.icon(forFile: bundle)
        }
        cache[key] = image
        return image
    }

    static func icon(forCommand command: String, pid: Int32) -> NSImage {
        if let app = NSRunningApplication(processIdentifier: pid), let icon = app.icon { return icon }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        if proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0, let bundle = appBundle(in: String(cString: buffer)) {
            return cache[bundle] ?? {
                let image = NSWorkspace.shared.icon(forFile: bundle)
                cache[bundle] = image
                return image
            }()
        }
        return generic
    }

    /// The outermost .app that contains an executable, so helpers show their parent app's icon.
    static func appBundle(in path: String) -> String? {
        guard let range = path.range(of: ".app/") else { return nil }
        return String(path[..<range.lowerBound]) + ".app"
    }
}
