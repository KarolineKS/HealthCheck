import Foundation
import IOKit
import Darwin

// MARK: - CPU

struct CPUSnapshot {
    /// CPU use is the difference between two samples; the first one has nothing to compare with.
    var valid = false
    var total: Double = 0
    var user: Double = 0
    var system: Double = 0
    var cores: [Double] = []
    var load1: Double = 0
    var load5: Double = 0
    var load15: Double = 0
}

final class CPUReader {
    private var previous: [[UInt32]] = []

    func read() -> CPUSnapshot {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount) == KERN_SUCCESS,
              let info else { return CPUSnapshot() }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)),
                          vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }

        var current: [[UInt32]] = []
        for cpu in 0..<Int(cpuCount) {
            let base = Int(CPU_STATE_MAX) * cpu
            current.append([
                UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]),
                UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]),
                UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]),
                UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)]),
            ])
        }
        defer { previous = current }

        var snapshot = CPUSnapshot()
        var loads = [Double](repeating: 0, count: 3)
        getloadavg(&loads, 3)
        snapshot.load1 = loads[0]
        snapshot.load5 = loads[1]
        snapshot.load15 = loads[2]

        guard previous.count == current.count else {
            snapshot.cores = Array(repeating: 0, count: current.count)
            return snapshot
        }

        var userSum = 0.0, systemSum = 0.0, totalSum = 0.0
        for (now, before) in zip(current, previous) {
            let user = Double(now[0] &- before[0]) + Double(now[3] &- before[3])
            let system = Double(now[1] &- before[1])
            let idle = Double(now[2] &- before[2])
            let total = user + system + idle
            snapshot.cores.append(total > 0 ? (user + system) / total * 100 : 0)
            userSum += user
            systemSum += system
            totalSum += total
        }
        if totalSum > 0 {
            snapshot.valid = true
            snapshot.user = userSum / totalSum * 100
            snapshot.system = systemSum / totalSum * 100
            snapshot.total = snapshot.user + snapshot.system
        }
        return snapshot
    }
}

// MARK: - Memory

enum MemoryPressure {
    case normal, warning, critical

    var label: String {
        switch self {
        case .normal: "Normal"
        case .warning: "Alta"
        case .critical: "Crítica"
        }
    }
}

struct MemorySnapshot {
    var total: UInt64 = ProcessInfo.processInfo.physicalMemory
    /// Memory apps hold on to (Activity Monitor's "App Memory").
    var app: UInt64 = 0
    /// Locked by the kernel; can't be paged out.
    var wired: UInt64 = 0
    var compressed: UInt64 = 0
    /// File cache: macOS hands it back the moment an app needs it.
    var cached: UInt64 = 0
    var swapUsed: UInt64 = 0
    var swapTotal: UInt64 = 0
    var pressure: MemoryPressure = .normal

    var used: UInt64 { app + wired + compressed }
    var free: UInt64 { total > used + cached ? total - used - cached : 0 }
    var usedPercent: Double { total > 0 ? Double(used) / Double(total) * 100 : 0 }
}

enum MemoryReader {
    static func read() -> MemorySnapshot {
        var snapshot = MemorySnapshot()
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        if result == KERN_SUCCESS {
            var pageSize: vm_size_t = 0
            host_page_size(mach_host_self(), &pageSize)
            let page = UInt64(pageSize)
            let internalPages = UInt64(stats.internal_page_count)
            let purgeable = UInt64(stats.purgeable_count)
            snapshot.app = (internalPages > purgeable ? internalPages - purgeable : 0) * page
            snapshot.wired = UInt64(stats.wire_count) * page
            snapshot.compressed = UInt64(stats.compressor_page_count) * page
            snapshot.cached = (UInt64(stats.external_page_count) + purgeable) * page
        }

        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 {
            snapshot.swapUsed = swap.xsu_used
            snapshot.swapTotal = swap.xsu_total
        }

        switch Sys.int("kern.memorystatus_vm_pressure_level") ?? 1 {
        case 4: snapshot.pressure = .critical
        case 2: snapshot.pressure = .warning
        default: snapshot.pressure = .normal
        }
        return snapshot
    }
}

// MARK: - GPU

struct GPUSnapshot {
    var available = false
    var utilization: Double = 0
    var renderer: Double = 0
    var tiler: Double = 0
    var memoryUsed: UInt64 = 0
}

enum GPUReader {
    static func read() -> GPUSnapshot {
        var snapshot = GPUSnapshot()
        forEachAccelerator { properties in
            guard let stats = properties["PerformanceStatistics"] as? [String: Any] else { return }
            snapshot.available = true
            snapshot.utilization = max(snapshot.utilization, number(stats["Device Utilization %"]))
            snapshot.renderer = max(snapshot.renderer, number(stats["Renderer Utilization %"]))
            snapshot.tiler = max(snapshot.tiler, number(stats["Tiler Utilization %"]))
            snapshot.memoryUsed += UInt64(number(stats["In use system memory"]))
        }
        return snapshot
    }

    static func info() -> (name: String, cores: Int) {
        var name = ""
        var cores = 0
        forEachAccelerator { properties in
            if name.isEmpty {
                if let model = properties["model"] as? String {
                    name = model
                } else if let data = properties["model"] as? Data {
                    name = String(decoding: data.prefix { $0 != 0 }, as: UTF8.self)
                }
            }
            cores = max(cores, Int(number(properties["gpu-core-count"])))
        }
        return (name.isEmpty ? "GPU" : name, cores)
    }

    private static func forEachAccelerator(_ body: ([String: Any]) -> Void) {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iterator) }
        var service = IOIteratorNext(iterator)
        while service != 0 {
            var properties: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let dictionary = properties?.takeRetainedValue() as? [String: Any] {
                body(dictionary)
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
    }

    private static func number(_ value: Any?) -> Double {
        (value as? NSNumber)?.doubleValue ?? 0
    }
}

// MARK: - Network

struct NetworkSnapshot {
    var valid = false
    var download: Double = 0
    var upload: Double = 0
}

final class NetworkReader {
    struct Counters: Equatable { var received: UInt32; var sent: UInt32 }
    private var previous: (counters: [String: Counters], uptime: TimeInterval)?

    func read() -> NetworkSnapshot {
        guard let counters = Self.counters() else { return NetworkSnapshot() }
        let now = ProcessInfo.processInfo.systemUptime
        defer { previous = (counters, now) }
        guard let previous else { return NetworkSnapshot() }
        return Self.rate(from: previous.counters, to: counters, seconds: now - previous.uptime)
    }

    /// The kernel counters are 32-bit and wrap around every 4 GB, so each interface is compared on its own.
    static func rate(from before: [String: Counters], to now: [String: Counters], seconds: TimeInterval) -> NetworkSnapshot {
        guard seconds > 0 else { return NetworkSnapshot() }
        var received = 0.0, sent = 0.0
        for (name, current) in now {
            guard let old = before[name] else { continue } // just appeared: nothing to compare with
            let down = current.received &- old.received, up = current.sent &- old.sent
            // More than half the range in one sample means the interface was reset, not that it wrapped.
            if down < 1 << 31 { received += Double(down) }
            if up < 1 << 31 { sent += Double(up) }
        }
        return NetworkSnapshot(valid: true, download: received / seconds, upload: sent / seconds)
    }

    private static func counters() -> [String: Counters]? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return nil }
        defer { freeifaddrs(head) }
        var result: [String: Counters] = [:]
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor?.pointee {
            let name = String(cString: entry.ifa_name)
            if let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_LINK),
               let data = entry.ifa_data, name.hasPrefix("en") {
                let counters = data.assumingMemoryBound(to: if_data.self).pointee
                result[name] = Counters(received: counters.ifi_ibytes, sent: counters.ifi_obytes)
            }
            cursor = entry.ifa_next
        }
        return result
    }
}

// MARK: - Disk

struct DiskSnapshot {
    var total: Int64 = 0
    /// Truly free right now.
    var free: Int64 = 0
    /// What Finder shows as available: free plus space macOS can purge on its own.
    var available: Int64 = 0

    var used: Int64 { max(0, total - free) }
    var usedPercent: Double { total > 0 ? Double(used) / Double(total) * 100 : 0 }
}

enum DiskReader {
    static func read() -> DiskSnapshot {
        let keys: Set<URLResourceKey> = [
            .volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
        ]
        guard let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys) else { return DiskSnapshot() }
        let free = Int64(values.volumeAvailableCapacity ?? 0)
        return DiskSnapshot(
            total: Int64(values.volumeTotalCapacity ?? 0),
            free: free,
            available: max(free, values.volumeAvailableCapacityForImportantUsage ?? 0)
        )
    }

    /// The "available" part asks a system service that can take a moment, so never wait for it on the main thread.
    static func readInBackground() async -> DiskSnapshot {
        await Task.detached(priority: .userInitiated) { read() }.value
    }
}

// MARK: - Machine

struct MachineInfo {
    let productName: String
    let chip: String
    let performanceCores: Int
    let efficiencyCores: Int
    let totalCores: Int
    let memory: UInt64
    let osVersion: String
    let gpuName: String
    let gpuCores: Int
    let computerName: String
    let bootDate: Date

    static func current() -> MachineInfo {
        let gpu = GPUReader.info()
        let performance = Sys.int("hw.perflevel0.logicalcpu") ?? 0
        let efficiency = Sys.int("hw.perflevel1.logicalcpu") ?? 0
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return MachineInfo(
            productName: marketingName() ?? Sys.string("hw.model") ?? "Mac",
            chip: Sys.string("machdep.cpu.brand_string") ?? "Apple Silicon",
            performanceCores: performance,
            efficiencyCores: efficiency,
            totalCores: ProcessInfo.processInfo.activeProcessorCount,
            memory: ProcessInfo.processInfo.physicalMemory,
            osVersion: "macOS \(os.majorVersion).\(os.minorVersion)" + (os.patchVersion > 0 ? ".\(os.patchVersion)" : ""),
            gpuName: gpu.name,
            gpuCores: gpu.cores,
            computerName: Host.current().localizedName ?? "Mac",
            bootDate: bootDate()
        )
    }

    /// "MacBook Air (M2, 2022)" on Apple Silicon, read from the device tree.
    private static func marketingName() -> String? {
        let entry = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        guard entry != 0 else { return nil }
        defer { IOObjectRelease(entry) }
        guard let value = IORegistryEntryCreateCFProperty(entry, "product-name" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Data else { return nil }
        let name = String(decoding: value.prefix { $0 != 0 }, as: UTF8.self)
        return name.isEmpty ? nil : name
    }

    private static func bootDate() -> Date {
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        guard sysctl(&mib, 2, &boot, &size, nil, 0) == 0 else { return Date() }
        return Date(timeIntervalSince1970: TimeInterval(boot.tv_sec))
    }
}
