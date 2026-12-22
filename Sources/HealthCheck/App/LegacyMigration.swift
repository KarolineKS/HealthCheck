import Foundation

/// Until version 0.12 the app was called Pulso inside. On the first launch after that, this brings over the
/// preferences and the history (which holds the undo of past cleanups). It copies and never touches the old files,
/// and can go away once nobody updates from 0.12.
struct LegacyMigration {
    static let oldBundleID = "local.pulso.app"
    static let doneKey = "legacyMigrationDone"
    private static let renamedKeys = [
        "pulsoDisabledLoginApps": "healthCheckDisabledLoginApps",
        "NSWindow Frame PulsoDesktopWidget": "NSWindow Frame HealthCheckDesktopWidget",
    ]

    let support: URL
    let oldPreferences: [String: Any]
    let defaults: UserDefaults

    static func runIfNeeded() {
        guard Bundle.main.bundleIdentifier != nil, !AppMode.isReadOnly else { return }
        LegacyMigration(support: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0],
                        oldPreferences: UserDefaults.standard.persistentDomain(forName: oldBundleID) ?? [:],
                        defaults: .standard).run()
    }

    func run() {
        guard !defaults.bool(forKey: Self.doneKey) else { return }
        for (key, value) in oldPreferences {
            let name = Self.renamedKeys[key] ?? key
            if defaults.object(forKey: name) == nil { defaults.set(value, forKey: name) }
        }
        let files = FileManager.default
        let old = support.appendingPathComponent("Pulso", isDirectory: true)
        let new = support.appendingPathComponent("HealthCheck", isDirectory: true)
        try? files.createDirectory(at: new, withIntermediateDirectories: true)
        for name in ["historico.json", "historico-limpeza.json"] {
            let source = old.appendingPathComponent(name), target = new.appendingPathComponent(name)
            guard files.fileExists(atPath: source.path), !files.fileExists(atPath: target.path) else { continue }
            // A failed copy leaves the mark off, so the next launch tries again.
            do { try files.copyItem(at: source, to: target) } catch { return }
        }
        defaults.set(true, forKey: Self.doneKey)
    }
}
