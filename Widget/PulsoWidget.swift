import WidgetKit
import SwiftUI
import IOKit.ps
import Darwin
import AppKit

/// Reads the Mac's vitals directly (works inside the widget sandbox, no data shared with the app needed).
struct Vitals {
    var cpu: Double = 0
    var memoryUsed: Double = 0
    var memoryTotal: Double = 1
    var swap: Double = 0
    var pressure: Int = 1
    var diskFree: Double = 0
    var diskTotal: Double = 1
    var battery: Int?
    var charging = false
    var chipTemp: Double?
    var thermal: ProcessInfo.ThermalState = .nominal

    static func read() -> Vitals {
        var v = Vitals()
        v.cpu = cpuUsage()
        var total: UInt64 = 0; var size = MemoryLayout<UInt64>.size
        sysctlbyname("hw.memsize", &total, &size, nil, 0)
        v.memoryTotal = Double(total)
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let page = Double(vm_kernel_page_size)
        if withUnsafeMutablePointer(to: &stats, {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }) == KERN_SUCCESS {
            let app = Double(stats.internal_page_count) - Double(stats.purgeable_count)
            v.memoryUsed = (app + Double(stats.wire_count) + Double(stats.compressor_page_count)) * page
        }
        var swap = xsw_usage(); size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 { v.swap = Double(swap.xsu_used) }
        var level: Int32 = 1; size = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 { v.pressure = Int(level) }
        if let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]) {
            v.diskFree = Double(values.volumeAvailableCapacityForImportantUsage ?? 0)
            v.diskTotal = Double(values.volumeTotalCapacity ?? 1)
        }
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] {
            for source in list {
                guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                      let cap = d[kIOPSCurrentCapacityKey] as? Int else { continue }
                v.battery = cap
                v.charging = (d[kIOPSIsChargingKey] as? Bool) ?? false
            }
        }
        v.thermal = ProcessInfo.processInfo.thermalState
        v.chipTemp = SMC.hottestCPU()
        return v
    }

    private static func ticks() -> [UInt64]? {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount) == KERN_SUCCESS,
              let info else { return nil }
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride)) }
        var busy: UInt64 = 0, all: UInt64 = 0
        for i in 0..<Int(cpuCount) {
            let base = i * Int(CPU_STATE_MAX)
            let user = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]))
            let system = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]))
            let nice = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)]))
            let idle = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]))
            busy += user + system + nice; all += user + system + nice + idle
        }
        return [busy, all]
    }

    private static func cpuUsage() -> Double {
        guard let a = ticks() else { return 0 }
        usleep(400_000)
        guard let b = ticks(), b[1] > a[1] else { return 0 }
        return Double(b[0] - a[0]) / Double(b[1] - a[1]) * 100
    }
}

struct VitalsEntry: TimelineEntry {
    let date: Date
    let vitals: Vitals
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> VitalsEntry {
        VitalsEntry(date: .now, vitals: Vitals(cpu: 23, memoryUsed: 11e9, memoryTotal: 18e9, swap: 1e9, pressure: 1,
                                               diskFree: 120e9, diskTotal: 500e9, battery: 82, charging: false))
    }
    func getSnapshot(in context: Context, completion: @escaping (VitalsEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : VitalsEntry(date: .now, vitals: .read()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<VitalsEntry>) -> Void) {
        let entry = VitalsEntry(date: .now, vitals: .read())
        completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(5 * 60))))
    }
}

extension Color {
    static let pulse = Color(red: 0x2F / 255, green: 0xBF / 255, blue: 0x8F / 255)
    static let amber = Color(red: 0xE8 / 255, green: 0xA3 / 255, blue: 0x3D / 255)
    static let coral = Color(red: 0xE5 / 255, green: 0x53 / 255, blue: 0x4B / 255)
    static let violet = Color(red: 0x8B / 255, green: 0x5C / 255, blue: 0xF6 / 255)
    static let sky = Color(red: 0x38 / 255, green: 0xBD / 255, blue: 0xF8 / 255)
}

func gb(_ bytes: Double) -> String {
    bytes >= 100e9 ? String(format: "%.0f GB", bytes / 1e9) : String(format: "%.1f GB", bytes / 1e9).replacingOccurrences(of: ".", with: ",")
}

/// Minimal read-only AppleSMC reader (same protocol as the app). Returns nil when the sandbox or the model doesn't allow it.
enum SMC {
    static func hottestCPU() -> Double? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var conn: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &conn) == KERN_SUCCESS else { return nil }
        defer { IOServiceClose(conn) }
        let keys = ["Tp05", "Tp0D", "Tp0L", "Tp0V", "Tp0b", "Tp0h", "Tp0n", "Tp1F", "Tp1R", "Te05", "Te0P", "Te0S", "Tg0D", "Tg0L"]
        return keys.compactMap { read($0, conn) }.max()
    }

    private static func read(_ name: String, _ conn: io_connect_t) -> Double? {
        let key = name.utf8.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        func call(_ cmd: UInt8, _ size: UInt8) -> [UInt8]? {
            var input = [UInt8](repeating: 0, count: 80); var output = input
            for i in 0..<4 { input[i] = UInt8(truncatingIfNeeded: key >> (i * 8)) }
            input[28] = size; input[42] = cmd
            var outSize = 80
            let r = input.withUnsafeBytes { a in output.withUnsafeMutableBytes { b in
                IOConnectCallStructMethod(conn, 2, a.baseAddress, a.count, b.baseAddress, &outSize) } }
            return r == KERN_SUCCESS && output[40] == 0 ? output : nil
        }
        guard let info = call(9, 0), info[28] == 4, info[32] == 0x20, info[33] == 0x74, // "flt "
              let v = call(5, 4) else { return nil }
        let bits = UInt32(v[48]) | UInt32(v[49]) << 8 | UInt32(v[50]) << 16 | UInt32(v[51]) << 24
        let value = Double(Float(bitPattern: bits))
        return value.isFinite && (15...120).contains(value) && value != 40 ? value : nil
    }
}

struct PulsoWidgetView: View {
    @Environment(\.widgetFamily) private var systemFamily
    let entry: VitalsEntry
    /// Only for rendering previews outside WidgetKit.
    var familyOverride: WidgetFamily? = nil
    private var family: WidgetFamily { familyOverride ?? systemFamily }

    private var v: Vitals { entry.vitals }
    private var diskUsed: Double { v.diskTotal > 0 ? 1 - v.diskFree / v.diskTotal : 0 }
    private var diskFreePct: Double { 1 - diskUsed }

    private var status: (title: String, detail: String, color: Color) {
        if let b = v.battery, b <= 10, !v.charging { return ("Bateria em \(b)%", "Conecte o carregador", .coral) }
        if diskFreePct < 0.06 { return ("Disco quase cheio", "Só \(gb(v.diskFree)) livres", .coral) }
        if v.pressure >= 4 { return ("Memória no limite", "Feche apps pesados", .coral) }
        if v.thermal == .serious || v.thermal == .critical { return ("Mac quente", "Reduzindo a velocidade", .coral) }
        if v.pressure >= 2 { return ("Memória apertada", "\(ram(v.swap)) de swap no disco", .amber) }
        if diskFreePct < 0.12 { return ("Pouco espaço", "\(gb(v.diskFree)) livres", .amber) }
        if v.cpu > 85 { return ("CPU ocupada", "\(Int(v.cpu))% em uso", .amber) }
        return ("Tudo certo", "Nada pedindo atenção", .pulse)
    }

    private var tempText: String {
        if let t = v.chipTemp { return "\(Int(t))°" }
        switch v.thermal {
        case .nominal: return "ok"
        case .fair: return "morno"
        default: return "quente"
        }
    }
    private var tempFraction: Double { v.chipTemp.map { min(1, max(0, ($0 - 30) / 75)) } ?? (v.thermal == .nominal ? 0.3 : v.thermal == .fair ? 0.6 : 0.95) }
    private var tempColor: Color { (v.chipTemp ?? 0) >= 95 || v.thermal == .serious || v.thermal == .critical ? .coral : (v.chipTemp ?? 0) >= 85 ? .amber : .pulse }

    var body: some View {
        Group {
            switch family {
            case .systemSmall: small
            case .systemLarge: large
            default: medium
            }
        }
        .containerBackground(for: .widget) {
            ZStack {
                LinearGradient(colors: [Color(red: 0.07, green: 0.13, blue: 0.11), Color(red: 0.03, green: 0.07, blue: 0.06)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(colors: [status.color.opacity(0.22), .clear], center: .topLeading, startRadius: 0, endRadius: 220)
            }
        }
        .environment(\.colorScheme, .dark)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "waveform.path.ecg").font(.caption.weight(.bold)).foregroundStyle(status.color)
            Text(status.title).font(.caption.weight(.semibold)).foregroundStyle(status.color).lineLimit(1)
            Spacer(minLength: 0)
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            Grid(horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Ring(value: v.cpu / 100, label: "CPU", text: "\(Int(v.cpu))%", color: .pulse)
                    Ring(value: v.memoryUsed / v.memoryTotal, label: "RAM", text: "\(Int(v.memoryUsed / v.memoryTotal * 100))%",
                         color: v.pressure >= 2 ? .amber : .violet)
                }
                GridRow {
                    Ring(value: diskUsed, label: "Livre", text: gbShort(v.diskFree), color: diskFreePct < 0.1 ? .coral : .sky)
                    if let b = v.battery {
                        Ring(value: Double(b) / 100, label: v.charging ? "Carregando" : "Bateria", text: "\(b)%", color: b < 20 ? .coral : .amber)
                    } else {
                        Ring(value: tempFraction, label: "Temp.", text: tempText, color: tempColor)
                    }
                }
            }
        }
    }

    private var medium: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                header
                Text(entry.date.formatted(date: .omitted, time: .shortened)).font(.caption2).foregroundStyle(.tertiary)
            }
            HStack(spacing: 12) {
                Ring(value: v.cpu / 100, label: "CPU", text: "\(Int(v.cpu))%", color: .pulse, size: 50)
                Ring(value: v.memoryUsed / v.memoryTotal, label: "RAM", text: ramShort(v.memoryUsed), color: v.pressure >= 2 ? .amber : .violet, size: 50)
                Ring(value: diskUsed, label: "Disco livre", text: gbShort(v.diskFree), color: diskFreePct < 0.1 ? .coral : .sky, size: 50)
                Ring(value: tempFraction, label: "Chip", text: tempText, color: tempColor, size: 50)
                if let b = v.battery {
                    Ring(value: Double(b) / 100, label: v.charging ? "Carregando" : "Bateria", text: "\(b)%", color: b < 20 ? .coral : .amber, size: 50)
                }
            }
            .frame(maxWidth: .infinity)
            Text(status.detail + (v.swap > 2e9 && v.pressure < 2 ? " · \(ram(v.swap)) de swap" : ""))
                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                header
                Text("Atualizado \(entry.date.formatted(date: .omitted, time: .shortened))").font(.caption2).foregroundStyle(.tertiary)
            }
            Text(status.detail).font(.title3.weight(.semibold))
            HStack(spacing: 14) {
                Ring(value: v.cpu / 100, label: "CPU", text: "\(Int(v.cpu))%", color: .pulse, size: 64)
                Ring(value: v.memoryUsed / v.memoryTotal, label: "RAM", text: ramShort(v.memoryUsed), color: v.pressure >= 2 ? .amber : .violet, size: 64)
                Ring(value: tempFraction, label: "Chip", text: tempText, color: tempColor, size: 64)
            }
            .frame(maxWidth: .infinity)
            VStack(spacing: 9) {
                line("Memória", "\(ram(v.memoryUsed)) de \(ram(v.memoryTotal))", v.memoryUsed / v.memoryTotal, v.pressure >= 2 ? .amber : .violet)
                line("Swap (disco como RAM)", ram(v.swap), min(1, v.swap / 8e9), .amber)
                line("Disco", "\(gb(v.diskFree)) livres de \(gb(v.diskTotal))", diskUsed, diskFreePct < 0.1 ? .coral : .sky)
                if let b = v.battery { line(v.charging ? "Bateria · carregando" : "Bateria", "\(b)%", Double(b) / 100, b < 20 ? .coral : .amber) }
            }
            Spacer(minLength: 0)
            Text("Abra o HealthCheck para ver o que fazer.").font(.caption2).foregroundStyle(.tertiary)
        }
    }

    private func line(_ title: String, _ value: String, _ fraction: Double, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(value).font(.caption.weight(.semibold)).monospacedDigit()
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.1))
                    Capsule().fill(color).frame(width: max(3, geo.size.width * min(1, max(0, fraction))))
                }
            }
            .frame(height: 5)
        }
    }
}

struct Ring: View {
    let value: Double
    let label: String
    let text: String
    let color: Color
    var size: CGFloat = 46

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Circle().stroke(.white.opacity(0.1), lineWidth: size * 0.11)
                Circle().trim(from: 0, to: min(1, max(0.02, value)))
                    .stroke(color, style: StrokeStyle(lineWidth: size * 0.11, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(text).font(.system(size: size * 0.24, weight: .semibold, design: .rounded)).monospacedDigit()
                    .minimumScaleFactor(0.6).lineLimit(1).padding(.horizontal, size * 0.14)
            }
            .frame(width: size, height: size)
            Text(label).font(.system(size: 9, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

/// RAM is measured in binary gigabytes (an "18 GB" Mac has 18 GiB).
func ram(_ bytes: Double) -> String { String(format: "%.1f GB", bytes / 1_073_741_824).replacingOccurrences(of: ".", with: ",") }
func ramShort(_ bytes: Double) -> String { String(format: "%.0fG", bytes / 1_073_741_824) }

func gbShort(_ bytes: Double) -> String {
    bytes >= 10e9 ? String(format: "%.0fG", bytes / 1e9) : String(format: "%.1fG", bytes / 1e9).replacingOccurrences(of: ".", with: ",")
}

struct PulsoWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PulsoVitals", provider: Provider()) { PulsoWidgetView(entry: $0) }
            .configurationDisplayName("HealthCheck")
            .description("Saúde do teu Mac: CPU, memória, disco, temperatura e bateria.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

#if !WIDGET_PREVIEW
@main
#endif
struct PulsoWidgets: WidgetBundle {
    var body: some Widget { PulsoWidget() }
}
