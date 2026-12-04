import Foundation

/// An APFS container accounting, not a Finder/Storage category estimate.
struct BootDiskUsage: Equatable, Sendable {
    enum Category: String, CaseIterable, Sendable {
        case system, data, support, other, unattributed, free
    }

    let capacity: Int64
    let amounts: [Category: Int64]

    static func decode(rootInfo: Data, apfsList: Data) -> Self? {
        guard let info = dictionary(rootInfo),
              let root = info["APFSContainerReference"] as? String,
              let list = dictionary(apfsList),
              let containers = list["Containers"] as? [[String: Any]],
              let container = containers.first(where: { $0["ContainerReference"] as? String == root }),
              let capacity = container["CapacityCeiling"] as? Int64, capacity > 0,
              let free = container["CapacityFree"] as? Int64, (0...capacity).contains(free),
              let volumes = container["Volumes"] as? [[String: Any]], !volumes.isEmpty else { return nil }

        var remaining = capacity - free
        var amounts: [Category: Int64] = [.free: free]
        var identifiers: Set<String> = []
        for volume in volumes {
            guard let identifier = volume["DeviceIdentifier"] as? String, identifiers.insert(identifier).inserted,
                  let allocated = volume["CapacityInUse"] as? Int64, (0...remaining).contains(allocated),
                  let roles = volume["Roles"] as? [String] else { return nil }
            let category: Category
            switch Set(roles.map { $0.lowercased() }) {
            case ["system"]: category = .system
            case ["data"]: category = .data
            case ["preboot"], ["recovery"], ["vm"], ["update"]: category = .support
            default: category = .other
            }
            amounts[category, default: 0] += allocated
            remaining -= allocated
        }
        guard amounts[.system, default: 0] > 0, amounts[.data] != nil else { return nil }
        if remaining > 0 { amounts[.unattributed] = remaining }
        return Self(capacity: capacity, amounts: amounts)
    }

    static func read() -> Self? {
        guard let rootInfo = diskutil(["info", "-plist", "/"]),
              let reference = dictionary(rootInfo)?["APFSContainerReference"] as? String,
              reference.range(of: "^disk[0-9]+$", options: .regularExpression) != nil,
              let volumes = diskutil(["apfs", "list", reference, "-plist"]) else { return nil }
        return decode(rootInfo: rootInfo, apfsList: volumes)
    }

    private static func dictionary(_ data: Data) -> [String: Any]? {
        (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any]
    }

    private static func diskutil(_ arguments: [String]) -> Data? {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? data : nil
    }
}
