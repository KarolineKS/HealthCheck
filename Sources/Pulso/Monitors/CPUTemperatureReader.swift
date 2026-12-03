import Foundation
import IOKit

struct CPUTemperatureReading: Sendable, Equatable {
    struct Group: Sendable, Equatable {
        let maximum: Double
        let count: Int

        init?(_ values: [Double]) {
            guard let maximum = values.max() else { return nil }
            self.maximum = maximum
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

    /// AppleSMC exposes this undocumented protocol; it is valid only for the
    /// Mac15,6 hardware we verified. An OS change can make the readings unavailable.
    static func supports(_ modelIdentifier: String) -> Bool { modelIdentifier == "Mac15,6" }

    // Performance zone sensors: iSMC's M3 Pro group mapping, excluding bank-max or aggregate probes.
    // https://github.com/dkorunic/iSMC/blob/master/smc/sensors.go
    private static let performance = ["Tp05", "Tp0D", "Tp0L", "Tp0V", "Tp0b", "Tp0h", "Tp0n", "Tp1F", "Tp1R"]
    // E-zone sensors verified against Stats' M3 thermal classification and this hardware.
    // https://github.com/exelban/stats/blob/master/Modules/Sensors/values.swift
    private static let efficiency = ["Te05", "Te0P", "Te0S"]

    // Use explicit byte offsets for the 80-byte serialized AppleSMC messages.
    // No Swift struct layout, mutating driver selector or write-key opcode.
    private static let byteCount = 80
    private static let resultOffset = 40
    private static let commandOffset = 42
    private static let keyInfoOffset = 28
    private static let valueOffset = 48
    private static let floatType: UInt32 = 0x666C7420 // "flt "

    static func read(modelIdentifier: String, sampledAt: TimeInterval) -> CPUTemperatureReading? {
        guard supports(modelIdentifier) else { return nil }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var connection: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return nil }
        defer { IOServiceClose(connection) }

        let p = CPUTemperatureReading.Group(performance.compactMap { readSensor($0, using: connection) })
        let e = CPUTemperatureReading.Group(efficiency.compactMap { readSensor($0, using: connection) })
        guard p != nil || e != nil else { return nil }
        var reading = CPUTemperatureReading(performance: p, efficiency: e, sampledAt: sampledAt)
        func group(_ keys: [String]) -> CPUTemperatureReading.Group? { .init(keys.compactMap { readSensor($0, using: connection) }) }
        reading.gpu = group(["Tg0D", "Tg0L", "Tg05", "Tg1k"])
        reading.ssd = group(["TH0x", "TH0a", "TH0b"])
        reading.battery = group(["TB0T", "TB1T", "TB2T"])
        reading.palmRest = group(["Ts0P", "Ts1P"])
        reading.airflow = group(["TaLP", "TaRF"])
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
        let key = name.utf8.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        guard let info = readOnlyRequest(connection, key: key, command: 9),
              uint32LE(info, at: keyInfoOffset) == 4,
              uint32LE(info, at: keyInfoOffset + 4) == floatType,
              let response = readOnlyRequest(connection, key: key, command: 5, size: 4) else { return nil }
        let value = Double(Float(bitPattern: uint32LE(Array(response[valueOffset..<(valueOffset + 4)]), at: 0)))
        return value.isFinite && value < 20_000 ? value : nil
    }

    private static func readSensor(_ name: String, using connection: io_connect_t) -> Double? {
        let key = name.utf8.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        guard let info = readOnlyRequest(connection, key: key, command: 9),
              uint32LE(info, at: keyInfoOffset) == 4,
              uint32LE(info, at: keyInfoOffset + 4) == floatType,
              let response = readOnlyRequest(connection, key: key, command: 5, size: 4) else { return nil }
        return decodeFloat(Array(response[valueOffset..<(valueOffset + 4)]))
    }

    private static func readOnlyRequest(_ connection: io_connect_t, key: UInt32,
                                       command: UInt8, size: UInt8 = 0) -> [UInt8]? {
        // 9 = read key metadata; 5 = read key value. Do not send other operations.
        guard command == 9 || command == 5 else { return nil }
        var input = Array(repeating: UInt8(0), count: byteCount)
        var output = input
        for index in 0..<4 { input[index] = UInt8(truncatingIfNeeded: key >> (index * 8)) }
        input[keyInfoOffset] = size
        input[commandOffset] = command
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
