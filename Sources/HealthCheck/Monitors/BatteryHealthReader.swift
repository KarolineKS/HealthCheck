import Foundation

struct BatteryHealthReport: Equatable, Sendable {
    let condition: String?
    let maximumCapacityPercent: Int?
    let cycleCount: Int?
}

enum BatteryHealthReader {
    static func read() async -> BatteryHealthReport? {
        // mini detail level omits the condition on macOS 15. Use normal JSON and
        // retain only the three named health fields; never log the report output.
        let result = await Shell.run("/usr/sbin/system_profiler", ["SPPowerDataType", "-json", "-timeout", "6"],
                                     timeout: 8)
        guard result.ok else { return nil }
        return parse(Data(result.stdout.utf8))
    }

    static func parse(_ data: Data) -> BatteryHealthReport? {
        guard let source = try? JSONDecoder().decode(PowerReport.self, from: data) else { return nil }
        for row in source.rows {
            guard let health = row.health else { continue }
            let condition = localizedCondition(health.condition)
            let capacity = health.capacity.flatMap { (1...100).contains($0) ? $0 : nil }
            let cycles = health.cycles.flatMap { (0...100_000).contains($0) ? $0 : nil }
            if condition != nil || capacity != nil || cycles != nil {
                return BatteryHealthReport(condition: condition, maximumCapacityPercent: capacity, cycleCount: cycles)
            }
        }
        return nil
    }

    static func localizedCondition(_ value: String?) -> String? {
        switch value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "good", "normal": "Normal"
        case "fair", "replace soon": "Capacidade reduzida"
        case "poor", "check battery", "replace now", "service battery", "service recommended": "Manutenção recomendada"
        default: nil
        }
    }

    private struct PowerReport: Decodable {
        let rows: [PowerRow]
        enum CodingKeys: String, CodingKey { case rows = "SPPowerDataType" }
    }

    private struct PowerRow: Decodable {
        let health: HealthRow?
        enum CodingKeys: String, CodingKey { case health = "sppower_battery_health_info" }
    }

    private struct HealthRow: Decodable {
        let condition: String?
        let capacity: Int?
        let cycles: Int?
        enum CodingKeys: String, CodingKey {
            case condition = "sppower_battery_health"
            case capacity = "sppower_battery_health_maximum_capacity"
            case cycles = "sppower_battery_cycle_count"
        }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            condition = try? fields.decode(String.self, forKey: .condition)
            if let integer = try? fields.decode(Int.self, forKey: .capacity) {
                capacity = integer
            } else if let string = try? fields.decode(String.self, forKey: .capacity) {
                let value = string.trimmingCharacters(in: .whitespacesAndNewlines)
                capacity = Int(value.hasSuffix("%")
                    ? value.dropLast().trimmingCharacters(in: .whitespacesAndNewlines)
                    : value)
            } else {
                capacity = nil
            }
            cycles = (try? fields.decode(Int.self, forKey: .cycles))
                ?? (try? fields.decode(String.self, forKey: .cycles)).flatMap { Int($0) }
        }
    }
}

@MainActor
final class BatteryHealthCache {
    private var cached: BatteryHealthReport?
    private var nextRefresh: TimeInterval = 0
    private var loading = false

    func readAndRefresh() -> BatteryHealthReport? {
        if !loading, ProcessInfo.processInfo.systemUptime >= nextRefresh {
            loading = true
            Task { [weak self] in
                let report = await BatteryHealthReader.read()
                guard let self else { return }
                self.cached = report
                self.nextRefresh = ProcessInfo.processInfo.systemUptime + (report == nil ? 60 : 600)
                self.loading = false
            }
        }
        return cached
    }
}
