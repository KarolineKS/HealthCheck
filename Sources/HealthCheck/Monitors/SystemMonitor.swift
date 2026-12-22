import Foundation
import Observation

/// One point per minute, kept for 24 h and saved to disk so the long charts survive restarts.
struct MinutePoint: Codable, Identifiable {
    let date: Date
    let cpu: Double
    let memory: Double
    let swapGB: Double
    let diskFreeGB: Double
    var temperature: Double? = nil
    var id: Date { date }
}

struct Sample: Identifiable {
    let date: Date
    let value: Double
    var id: Date { date }
}

/// Samples CPU, memory, GPU, network and disk on a steady beat and keeps a short history for the charts.
@Observable @MainActor
final class SystemMonitor {
    let machine = MachineInfo.current()

    private(set) var cpu = CPUSnapshot()
    private(set) var memory = MemorySnapshot()
    private(set) var gpu = GPUSnapshot()
    private(set) var network = NetworkSnapshot()
    private(set) var disk = DiskReader.read()
    private(set) var attention = AttentionRules()
    private(set) var battery: BatteryReading?
    private(set) var batteryHistory = BatteryHistory()
    private(set) var thermal = ProcessInfo.processInfo.thermalState
    private(set) var cpuTemperature: CPUTemperatureReading? {
        didSet { if let t = cpuTemperature?.hottest { temperatureHistory.append(Sample(date: Date(), value: t)); if temperatureHistory.count > 60 { temperatureHistory.removeFirst() } } }
    }
    private(set) var temperatureHistory: [Sample] = []
    @ObservationIgnored private var minuteTemps: [Double] = []

    private(set) var cpuHistory: [Sample] = []
    private(set) var memoryHistory: [Sample] = []
    private(set) var gpuHistory: [Sample] = []
    private(set) var downloadHistory: [Sample] = []
    private(set) var uploadHistory: [Sample] = []

    var interval: Double = UserDefaults.standard.double(forKey: "refreshInterval").nonZero ?? 1.5 {
        didSet {
            UserDefaults.standard.set(interval, forKey: "refreshInterval")
            schedule()
        }
    }

    let historyLength = 90
    private(set) var minutes: [MinutePoint] = SystemMonitor.loadMinutes()
    @ObservationIgnored private var minuteCPU: [Double] = []
    @ObservationIgnored private var minuteMemory: [Double] = []
    @ObservationIgnored private var minuteStart = Date()
    @ObservationIgnored private var unsavedMinutes = 0
    static weak var current: SystemMonitor?

    @ObservationIgnored private let cpuReader = CPUReader()
    @ObservationIgnored private let networkReader = NetworkReader()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lastBatterySample: TimeInterval?
    @ObservationIgnored private let modelIdentifier = Sys.string("hw.model")
    @ObservationIgnored private var lastThermalRequest: TimeInterval?
    @ObservationIgnored private var readingTemperature = false
    @ObservationIgnored private var readingDisk = false
    @ObservationIgnored private var tickCount = 0

    init() {
        tick()
        schedule()
        if CaptureCLI.requested == nil { Self.current = self }
    }

    func refreshDisk() {
        guard !readingDisk else { return }
        readingDisk = true
        Task { [weak self] in
            let snapshot = await DiskReader.readInBackground()
            guard let self else { return }
            self.readingDisk = false
            if snapshot.total > 0 { self.disk = snapshot }
        }
    }

    private func schedule() {
        timer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        let now = Date()
        let uptime = ProcessInfo.processInfo.systemUptime
        if lastBatterySample.map({ uptime - $0 >= BatteryHistory.interval }) ?? true {
            lastBatterySample = uptime
            let reading = BatteryReader.read()
            battery = reading
            batteryHistory.record(reading, at: now)
        }
        var nextAttention = attention
        cpu = cpuReader.read()
        memory = MemoryReader.read()
        nextAttention.recordMemory(pressure: memory.pressure, at: uptime)
        attention = nextAttention
        gpu = GPUReader.read()
        network = networkReader.read()
        thermal = ProcessInfo.processInfo.thermalState
        sampleCPUTemperature(uptime: uptime)
        if tickCount % 5 == 0 { refreshDisk() }
        tickCount += 1

        if cpu.valid { append(&cpuHistory, cpu.total, at: now) }
        append(&memoryHistory, memory.usedPercent, at: now)
        append(&gpuHistory, gpu.utilization, at: now)
        if network.valid {
            append(&downloadHistory, network.download, at: now)
            append(&uploadHistory, network.upload, at: now)
        }
        recordMinute(now)
    }

    private func recordMinute(_ now: Date) {
        if cpu.valid { minuteCPU.append(cpu.total) }
        minuteMemory.append(memory.usedPercent)
        if let t = cpuTemperature?.hottest { minuteTemps.append(t) }
        guard now.timeIntervalSince(minuteStart) >= 60, !minuteCPU.isEmpty else { return }
        let avg = { (values: [Double]) in values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count) }
        minutes.append(MinutePoint(date: now, cpu: avg(minuteCPU), memory: avg(minuteMemory),
                                   swapGB: Double(memory.swapUsed) / 1_073_741_824, diskFreeGB: Double(disk.free) / 1_000_000_000,
                                   temperature: minuteTemps.max()))
        minuteTemps.removeAll()
        minutes.removeAll { now.timeIntervalSince($0.date) > 86_400 }
        minuteCPU.removeAll(); minuteMemory.removeAll(); minuteStart = now
        unsavedMinutes += 1
        if unsavedMinutes >= 5 { Self.saveMinutes(minutes); unsavedMinutes = 0 }
    }

    nonisolated static var minutesURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: "HealthCheck")
        if !AppMode.isReadOnly { try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        return dir.appending(path: "historico.json")
    }

    nonisolated static func loadMinutes() -> [MinutePoint] {
        guard let data = try? Data(contentsOf: minutesURL),
              let points = try? JSONDecoder().decode([MinutePoint].self, from: data) else { return [] }
        return points.filter { Date().timeIntervalSince($0.date) <= 86_400 }
    }

    nonisolated static func saveMinutes(_ points: [MinutePoint]) {
        guard !AppMode.isReadOnly else { return }
        if let data = try? JSONEncoder().encode(points) { try? data.write(to: minutesURL, options: .atomic) }
    }

    func saveHistory() { Self.saveMinutes(minutes) }

    private func sampleCPUTemperature(uptime: TimeInterval) {
        if let reading = cpuTemperature,
           uptime - reading.sampledAt > CPUTemperatureReader.staleAfter {
            cpuTemperature = nil
        }
        guard let modelIdentifier, CPUTemperatureReader.supports(modelIdentifier),
              !readingTemperature,
              lastThermalRequest.map({ uptime - $0 >= CPUTemperatureReader.interval }) ?? true else { return }
        lastThermalRequest = uptime
        readingTemperature = true
        Task { [weak self] in
            let reading = await Task.detached(priority: .utility) {
                CPUTemperatureReader.read(modelIdentifier: modelIdentifier, sampledAt: uptime)
            }.value
            guard let self else { return }
            self.readingTemperature = false
            let lag = ProcessInfo.processInfo.systemUptime - uptime
            self.cpuTemperature = lag <= CPUTemperatureReader.staleAfter ? reading : nil
        }
    }

    private func append(_ history: inout [Sample], _ value: Double, at date: Date) {
        history.append(Sample(date: date, value: value))
        if history.count > historyLength { history.removeFirst(history.count - historyLength) }
    }
}

extension Double {
    var nonZero: Double? { self == 0 ? nil : self }
}
