import AppKit

/// Finds the running app a finding or the Doc is talking about. Whole names only: "Code" must never match "Xcode".
enum AppMatch {
    static func normalized(_ name: String) -> String {
        var text = name.precomposedStringWithCanonicalMapping
        text.unicodeScalars.removeAll { $0.properties.generalCategory == .format }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return text.hasSuffix(".app") ? String(text.dropLast(4)) : text
    }

    static func matches(_ wanted: String, names: [String?]) -> Bool {
        let target = normalized(wanted)
        return !target.isEmpty && names.contains { $0.map(normalized) == target }
    }

    @MainActor static func running(named name: String) -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { app in
            app.activationPolicy == .regular && app.processIdentifier != getpid()
                && matches(name, names: [app.localizedName, app.bundleURL?.lastPathComponent,
                                         app.bundleURL.flatMap { Bundle(url: $0)?.infoDictionary?["CFBundleName"] as? String }])
        }
    }
}
