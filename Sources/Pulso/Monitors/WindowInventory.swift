import CoreGraphics
import Foundation

enum WindowInventory {
    struct Candidate {
        let pid: Int32
        let windowID: UInt32
        let layer: Int
        let onScreen: Bool
        let frame: CGRect
        let alpha: Double
    }

    static func count(_ candidates: [Candidate], appPIDs: Set<Int32>) -> [Int32: Int] {
        var seen = Set<UInt32>()
        var result: [Int32: Int] = [:]
        for entry in candidates where appPIDs.contains(entry.pid) && entry.windowID != 0 &&
            entry.onScreen && entry.layer == 0 && entry.alpha > 0 &&
            entry.frame.width.isFinite && entry.frame.height.isFinite &&
            entry.frame.width >= 40 && entry.frame.height >= 40 && seen.insert(entry.windowID).inserted {
            result[entry.pid, default: 0] += 1
        }
        return result
    }

    /// Window metadata only. Never accesses titles, contents, screenshots, or Accessibility.
    static func scan(appPIDs: Set<Int32>) -> [Int32: Int]? {
        guard let native = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        let candidates: [Candidate] = native.compactMap { row in
            guard let pid = row[kCGWindowOwnerPID as String] as? NSNumber, appPIDs.contains(pid.int32Value),
                  let id = row[kCGWindowNumber as String] as? NSNumber,
                  let layer = row[kCGWindowLayer as String] as? NSNumber,
                  let bounds = row[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return nil }
            let isOnScreen = (row[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? true
            let alpha = (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
            return .init(pid: pid.int32Value, windowID: id.uint32Value, layer: layer.intValue,
                         onScreen: isOnScreen, frame: frame, alpha: alpha)
        }
        return count(candidates, appPIDs: appPIDs)
    }
}

extension WindowInventory {
    /// Like `scan`, but counts windows on every Space and minimized ones too (still metadata only).
    static func scanAllSpaces(appPIDs: Set<Int32>) -> [Int32: Int]? {
        guard let native = CGWindowListCopyWindowInfo([.excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        var seen = Set<UInt32>()
        var result: [Int32: Int] = [:]
        for row in native {
            guard let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, appPIDs.contains(pid),
                  let id = (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value, id != 0,
                  (row[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let bounds = row[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  frame.width >= 120, frame.height >= 80, seen.insert(id).inserted else { continue }
            result[pid, default: 0] += 1
        }
        return result
    }
}
