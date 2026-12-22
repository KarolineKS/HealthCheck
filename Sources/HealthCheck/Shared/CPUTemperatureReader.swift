import Foundation
import IOKit

struct CPUTemperatureReading: Sendable, Equatable {
    struct Group: Sendable, Equatable {
        let maximum: Double
        let count: Int

        /// The hottest reading. With many sensors (newer chips expose 50+), a couple of them are hotspot probes that
        /// run well above the cores, so the 85th percentile stands in for "hottest" there.
        init?(_ values: [Double]) {
            guard !values.isEmpty else { return nil }
            let sorted = values.sorted()
            self.maximum = sorted.count >= 8 ? sorted[Int((Double(sorted.count - 1) * 0.85).rounded())] : sorted[sorted.count - 1]
            self.count = values.count
        }
    }

    let performance: Group?
    let efficiency: Group?
    let sampledAt: TimeInterval
    /// Other parts of the Mac (nil when the sensor isn't there).
    var gpu: Group? = nil
    var ssd: Group? = nil
    var battery: Group? = nil
    var palmRest: Group? = nil
    var airflow: Group? = nil
    var fans: [Fan] = []

    struct Fan: Sendable, Equatable {
        let rpm: Double
        let minimum: Double
        let maximum: Double
        var fraction: Double { maximum > 0 ? min(1, rpm / maximum) : 0 }
        /// How hard it is working above its idle speed: 0 = stopped or at minimum, 1 = full.
        var effort: Double {
            guard rpm >= 1, maximum > minimum else { return 0 }
            return min(1, max(0, (rpm - minimum) / (maximum - minimum)))
        }
        var isIdle: Bool { effort < 0.05 }
    }

    var hottest: Double? { [performance?.maximum, efficiency?.maximum].compactMap { $0 }.max() }
}

enum CPUTemperatureReader {
    static let interval: TimeInterval = 5
    static let staleAfter: TimeInterval = 15

    /// Which part of the Mac a temperature key belongs to, by the naming convention every Apple Silicon generation
    /// (M1 to M4) shares: Tp = performance cores (all cores on M1/M2), Te = efficiency cores, Tg = GPU, TH = SSD,
    /// TB…T = battery, Ts…P = palm rest, Ta = internal air. TC/TG cover Intel Macs.
    enum Part: String, Sendable, CaseIterable {
        case performance, efficiency, gpu, ssd, battery, palmRest, airflow
    }

    static func part(of key: String) -> Part? {
        guard key.count == 4, key.first == "T" else { return nil }
        let prefix = String(key.prefix(2)), last = key.last
        switch prefix {
        case "Tp", "TC": return .performance
        case "Te": return .efficiency
        case "Tg", "TG": return .gpu
        case "TH": return .ssd
        case "TB": return last == "T" ? .battery : nil
        case "Ts": return last == "P" ? .palmRest : nil
        case "Ta": return .airflow
        default: return nil
        }
    }

    /// Temperature keys this Mac exposes, found once by listing the SMC (read-only) and kept for the session.
    static let sensors: [Part: [String]] = discover()

    /// True when this Mac exposes at least one CPU temperature sensor. The model name is kept for logging only.
    static func supports(_ modelIdentifier: String) -> Bool {
        sensors[.performance] != nil || sensors[.efficiency] != nil
    }

    private static func discover() -> [Part: [String]] {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return [:] }
        defer { IOObjectRelease(service) }
        var connection: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return [:] }
        defer { IOServiceClose(connection) }
        guard let count = keyCount(using: connection) else { return [:] }
        var found: [Part: [String]] = [:]
        for index in 0..<min(count, 6000) {
            guard let name = keyName(at: index, using: connection), let part = part(of: name),
                  readSensor(name, using: connection) != nil else { continue }
            found[part, default: []].append(name)
        }
        return found
    }

    private static func keyCount(using connection: io_connect_t) -> Int? {
        let key = fourCC("#KEY")
        guard let info = readOnlyRequest(connection, key: key, command: 9),
              uint32LE(info, at: keyInfoOffset) == 4,
              let response = readOnlyRequest(connection, key: key, command: 5, size: 4) else { return nil }
        // ui32 values come big-endian.
        let b = Array(response[valueOffset..<(valueOffset + 4)])
        return Int(UInt32(b[0]) << 24 | UInt32(b[1]) << 16 | UInt32(b[2]) << 8 | UInt32(b[3]))
    }

    private static func keyName(at index: Int, using connection: io_connect_t) -> String? {
        guard let response = readOnlyRequest(connection, key: 0, command: 8, index: UInt32(index)) else { return nil }
        let key = uint32LE(response, at: 0)
        let chars = (0..<4).reversed().map { UInt8(truncatingIfNeeded: key >> ($0 * 8)) }
        guard chars.allSatisfy({ $0 >= 32 && $0 < 127 }) else { return nil }
        return String(bytes: chars, encoding: .ascii)
    }

    private static func fourCC(_ name: String) -> UInt32 { name.utf8.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) } }

    // Use explicit byte offsets for the 80-byte serialized AppleSMC messages.
    // No Swift struct layout, mutating driver selector or write-key opcode.
    private static let byteCount = 80
    private static let resultOffset = 40
    private static let commandOffset = 42
    private static let indexOffset = 44
    private static let keyInfoOffset = 28
    private static let valueOffset = 48
    private static let floatType: UInt32 = 0x666C7420 // "flt "
    private static let fixedType: UInt32 = 0x73703738 // "sp78" (Intel)

    static func read(modelIdentifier: String, sampledAt: TimeInterval) -> CPUTemperatureReading? {
        guard supports(modelIdentifier) else { return nil }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var connection: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return nil }
        defer { IOServiceClose(connection) }

        func group(_ part: Part) -> CPUTemperatureReading.Group? {
            .init((sensors[part] ?? []).compactMap { readSensor($0, using: connection) })
        }
        let p = group(.performance), e = group(.efficiency)
        guard p != nil || e != nil else { return nil }
        var reading = CPUTemperatureReading(performance: p, efficiency: e, sampledAt: sampledAt)
        reading.gpu = group(.gpu)
        reading.ssd = group(.ssd)
        reading.battery = group(.battery)
        reading.palmRest = group(.palmRest)
        reading.airflow = group(.airflow)
        reading.fans = (0..<4).compactMap { index -> CPUTemperatureReading.Fan? in
            guard let rpm = readRaw("F\(index)Ac", using: connection),
                  let maximum = readRaw("F\(index)Mx", using: connection), maximum > 0 else { return nil }
            return .init(rpm: max(0, rpm), minimum: readRaw("F\(index)Mn", using: connection) ?? 0, maximum: maximum)
        }
        return reading
    }

    static func decodeFloat(_ bytes: [UInt8]) -> Double? {
        guard bytes.count == 4 else { return nil }
        let value = Double(Float(bitPattern: uint32LE(bytes, at: 0)))
        // Discard firmware sentinels and implausible internal sensor responses.
        guard value.isFinite, (15...120).contains(value), value != 40 else { return nil }
        return value
    }

    /// Any float key without the temperature sanity range (fan speeds).
    private static func readRaw(_ name: String, using connection: io_connect_t) -> Double? {
        let key = fourCC(name)
        guard let info = readOnlyRequest(connection, key: key, command: 9),
              uint32LE(info, at: keyInfoOffset) == 4,
              uint32LE(info, at: keyInfoOffset + 4) == floatType,
              let response = readOnlyRequest(connection, key: key, command: 5, size: 4) else { return nil }
        let value = Double(Float(bitPattern: uint32LE(Array(response[valueOffset..<(valueOffset + 4)]), at: 0)))
        return value.isFinite && value < 20_000 ? value : nil
    }

    private static func readSensor(_ name: String, using connection: io_connect_t) -> Double? {
        let key = fourCC(name)
        guard let info = readOnlyRequest(connection, key: key, command: 9) else { return nil }
        let size = uint32LE(info, at: keyInfoOffset), type = uint32LE(info, at: keyInfoOffset + 4)
        if size == 4, type == floatType,
           let response = readOnlyRequest(connection, key: key, command: 5, size: 4) {
            return decodeFloat(Array(response[valueOffset..<(valueOffset + 4)]))
        }
        if size == 2, type == fixedType,
           let response = readOnlyRequest(connection, key: key, command: 5, size: 2) {
            return decodeFixed(Array(response[valueOffset..<(valueOffset + 2)]))
        }
        return nil
    }

    /// Intel "sp78": signed 8.8 fixed point, big-endian.
    static func decodeFixed(_ bytes: [UInt8]) -> Double? {
        guard bytes.count == 2 else { return nil }
        let value = Double(Int16(bitPattern: UInt16(bytes[0]) << 8 | UInt16(bytes[1]))) / 256
        return (15...120).contains(value) ? value : nil
    }

    private static func readOnlyRequest(_ connection: io_connect_t, key: UInt32,
                                       command: UInt8, size: UInt8 = 0, index: UInt32 = 0) -> [UInt8]? {
        // 9 = read key metadata; 5 = read key value; 8 = name of the key at an index. All read-only.
        // Never send other operations (writing keys could change fan or power settings).
        guard command == 9 || command == 5 || command == 8 else { return nil }
        var input = Array(repeating: UInt8(0), count: byteCount)
        var output = input
        for i in 0..<4 { input[i] = UInt8(truncatingIfNeeded: key >> (i * 8)) }
        input[keyInfoOffset] = size
        input[commandOffset] = command
        for i in 0..<4 { input[indexOffset + i] = UInt8(truncatingIfNeeded: index >> (i * 8)) }
        var outputSize = byteCount
        let result = input.withUnsafeBytes { request in
            output.withUnsafeMutableBytes { response in
                IOConnectCallStructMethod(connection, 2, request.baseAddress, request.count,
                                          response.baseAddress, &outputSize)
            }
        }
        guard result == KERN_SUCCESS, outputSize == byteCount, output[resultOffset] == 0 else { return nil }
        return output
    }

    private static func uint32LE(_ bytes: [UInt8], at index: Int) -> UInt32 {
        UInt32(bytes[index]) | (UInt32(bytes[index + 1]) << 8) |
            (UInt32(bytes[index + 2]) << 16) | (UInt32(bytes[index + 3]) << 24)
    }
}
