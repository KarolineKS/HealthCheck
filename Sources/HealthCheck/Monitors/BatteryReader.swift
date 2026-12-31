import Foundation
import IOKit
import IOKit.ps

enum BatterySource: Equatable {
    case external, battery, unknown

    var label: String {
        switch self {
        case .external: "Fonte externa"
        case .battery: "Bateria"
        case .unknown: "Indisponível"
        }
    }
}

struct BatteryReading: Equatable {
    let charge: Double?
    let source: BatterySource
    let isCharging: Bool?
    let minutes: Int?
    let dischargeWatts: Double?
    let health: String?
    let maximumCapacityPercent: Int?
    let cycleCount: Int?

    init(charge: Double?, source: BatterySource, isCharging: Bool?, minutes: Int?,
         dischargeWatts: Double?, health: String?, maximumCapacityPercent: Int? = nil,
         cycleCount: Int? = nil) {
        self.charge = charge
        self.source = source
        self.isCharging = isCharging
        self.minutes = minutes
        self.dischargeWatts = dischargeWatts
        self.health = health
        self.maximumCapacityPercent = maximumCapacityPercent
        self.cycleCount = cycleCount
    }

    var status: String {
        if isCharging == true { return "Carregando" }
        switch source {
        case .battery: return isCharging == false ? "Descarregando" : "Usando a bateria"
        case .external:
            if isCharging == nil { return "Conectado à fonte" }
            return (charge ?? 0) >= 100 ? "Carga completa" : "Conectado, sem carregar"
        case .unknown: return "Estado indisponível"
        }
    }

    var estimateLabel: String {
        isCharging == true ? "Até carga completa" : "Autonomia estimada"
    }
}

enum BatteryReader {
    @MainActor private static let healthCache = BatteryHealthCache()

    @MainActor static func read() -> BatteryReading? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [AnyObject] else { return nil }
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  let snapshot = parse(description, fallbackVoltage: smartBatteryVoltage) else { continue }
            let health = healthCache.readAndRefresh()
            return BatteryReading(charge: snapshot.charge, source: snapshot.source, isCharging: snapshot.isCharging,
                                  minutes: snapshot.minutes, dischargeWatts: snapshot.dischargeWatts,
                                  health: health?.condition ?? snapshot.health,
                                  maximumCapacityPercent: health?.maximumCapacityPercent,
                                  cycleCount: health?.cycleCount)
        }
        return nil
    }

    static func parse(_ description: [String: Any], fallbackVoltage: () -> Int? = { nil }) -> BatteryReading? {
        guard description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
              description[kIOPSIsPresentKey] as? Bool != false else { return nil }

        let source: BatterySource
        switch description[kIOPSPowerSourceStateKey] as? String {
        case kIOPSACPowerValue: source = .external
        case kIOPSBatteryPowerValue: source = .battery
        default: source = .unknown
        }

        let charging = description[kIOPSIsChargingKey] as? Bool
        let charge: Double?
        if let capacity = description[kIOPSCurrentCapacityKey] as? Int,
           let maximum = description[kIOPSMaxCapacityKey] as? Int,
           maximum > 0, (0...maximum).contains(capacity) {
            charge = Double(capacity) / Double(maximum) * 100
        } else {
            charge = nil
        }

        let minutes: Int?
        if charging == true {
            minutes = validEstimate(description[kIOPSTimeToFullChargeKey] as? Int)
        } else if source == .battery && charging == false {
            minutes = validEstimate(description[kIOPSTimeToEmptyKey] as? Int)
        } else {
            minutes = nil
        }

        let watts: Double?
        if source == .battery, charging == false, let milliamps = description[kIOPSCurrentKey] as? Int,
           (-20_000 ..< 0).contains(milliamps) {
            let voltage = (description[kIOPSVoltageKey] as? Int).flatMap { (2_000...25_000).contains($0) ? $0 : nil }
            watts = dischargeWatts(millivolts: voltage ?? fallbackVoltage(), milliamps: milliamps)
        } else {
            watts = nil
        }

        let health = BatteryHealthReader.localizedCondition(description[kIOPSBatteryHealthKey] as? String)

        return BatteryReading(charge: charge, source: source, isCharging: charging,
                              minutes: minutes, dischargeWatts: watts, health: health)
    }

    static func dischargeWatts(millivolts: Int?, milliamps: Int) -> Double? {
        guard let millivolts, (2_000...25_000).contains(millivolts),
              (-20_000 ..< 0).contains(milliamps) else { return nil }
        return Double(millivolts) * Double(-milliamps) / 1_000_000
    }

    private static func validEstimate(_ minutes: Int?) -> Int? {
        guard let minutes, (1...1_440).contains(minutes) else { return nil }
        return minutes
    }

    /// Some Macs publish signed current through IOPS but omit the voltage key there.
    /// Read only the battery service's voltage property (mV) instead of assuming a nominal voltage.
    private static func smartBatteryVoltage() -> Int? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        return IORegistryEntryCreateCFProperty(service, kIOPSVoltageKey as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Int
    }
}

struct BatteryHistory {
    private(set) var percentage: [Sample] = []
    private(set) var watts: [Sample] = []
    private(set) var dischargeStart: Sample?
    private var lastReading: Date?
    static let span: TimeInterval = 15 * 60
    static let interval: TimeInterval = 10

    mutating func record(_ reading: BatteryReading?, at date: Date) {
        guard let reading else { self = BatteryHistory(); return }
        let continuous = lastReading.map { (0...3 * Self.interval).contains(date.timeIntervalSince($0)) } ?? false
        if !continuous {
            percentage.removeAll()
            watts.removeAll()
            dischargeStart = nil
        }
        lastReading = date
        if let charge = reading.charge {
            percentage.append(.init(date: date, value: charge))
        } else {
            percentage.removeAll()
        }
        if reading.source == .battery && reading.isCharging == false {
            if let charge = reading.charge {
                if dischargeStart == nil { dischargeStart = .init(date: date, value: charge) }
            } else {
                dischargeStart = nil
            }
            if let discharge = reading.dischargeWatts {
                watts.append(.init(date: date, value: discharge))
            } else {
                watts.removeAll()
            }
        } else {
            watts.removeAll()
            dischargeStart = nil
        }
        let keepAfter = date.addingTimeInterval(-Self.span)
        percentage.removeAll { $0.date < keepAfter }
        watts.removeAll { $0.date < keepAfter }
    }

    struct DischargeTrend: Equatable {
        let points: Double
        let minutes: Int
    }

    func recentDischarge(at now: Date = Date()) -> DischargeTrend? {
        guard let start = dischargeStart, let end = percentage.last,
              (0...30).contains(now.timeIntervalSince(end.date)),
              let first = percentage.first(where: { $0.date >= start.date }),
              end.date.timeIntervalSince(first.date) >= 120,
              first.value >= end.value else { return nil }
        return .init(points: first.value - end.value,
                     minutes: Int(end.date.timeIntervalSince(first.date) / 60))
    }

    func pointsUsed(current: Double?) -> Double? {
        guard let current, let start = dischargeStart, let lastReading,
              lastReading.timeIntervalSince(start.date) >= Self.interval,
              start.value >= current else { return nil }
        return start.value - current
    }
}
