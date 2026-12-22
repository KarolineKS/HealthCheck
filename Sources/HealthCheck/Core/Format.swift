import Foundation
import Darwin

enum Fmt {
    /// RAM-style sizes (powers of 1024), like Activity Monitor.
    static func memory<T: BinaryInteger>(_ bytes: T) -> String {
        bytesText(Int64(clamping: bytes), .memory)
    }

    /// Disk-style sizes (powers of 1000), like Finder.
    static func disk<T: BinaryInteger>(_ bytes: T) -> String {
        bytesText(Int64(clamping: bytes), .file)
    }

    private static func bytesText(_ bytes: Int64, _ style: ByteCountFormatter.CountStyle) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = style
        formatter.allowsNonnumericFormatting = false // "0 KB", not "Zero KB"
        return formatter.string(fromByteCount: bytes)
    }

    static func rate(_ bytesPerSecond: Double) -> String {
        disk(Int64(clamping: Int(bytesPerSecond.isFinite ? min(max(0, bytesPerSecond), 1e15) : 0))) + "/s"
    }

    static func percent(_ value: Double, decimals: Int = 0) -> String {
        number(value, decimals: decimals) + "%"
    }

    /// Same decimal separator as the byte sizes beside it.
    static func number(_ value: Double, decimals: Int = 0) -> String {
        String(format: "%.\(decimals)f", locale: .current, value)
    }

    static func relative(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "pt_BR")
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    static func duration(since date: Date) -> String {
        let seconds = Int(Date().timeIntervalSince(date))
        let days = seconds / 86_400
        let hours = (seconds % 86_400) / 3_600
        let minutes = (seconds % 3_600) / 60
        if days > 0 { return "\(days) d \(hours) h" }
        if hours > 0 { return "\(hours) h \(minutes) min" }
        return "\(minutes) min"
    }

    static func shortPath(_ path: String) -> String {
        let home = NSHomeDirectory()
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }
}

/// Small wrappers over the C APIs the monitors use.
enum Sys {
    static func string(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }

    static func int(_ name: String) -> Int? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0 else { return nil }
        if size == MemoryLayout<Int32>.size {
            var value: Int32 = 0
            guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
            return Int(value)
        }
        var value: Int64 = 0
        size = MemoryLayout<Int64>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return Int(value)
    }

    /// Reads a fixed-size C char array (imported as a tuple) up to its first NUL.
    static func tupleString<T>(_ tuple: T) -> String {
        withUnsafeBytes(of: tuple) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    static let timebase: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom)
    }()
}
