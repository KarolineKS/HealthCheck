import Foundation

/// Where the Doc's local model lives: the Python environment (`venv`) and the downloaded weights (`hf`).
/// Nothing depends on the name or place of the project folder.
enum DocRuntime {
    static let supportDirectory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/HealthCheck/Doc", isDirectory: true)

    /// The checkout this binary was compiled from, for `swift run` and builds made on this Mac.
    static let projectRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // Monitors
        .deletingLastPathComponent() // Pulso
        .deletingLastPathComponent() // Sources
        .deletingLastPathComponent()

    /// Places to look, in order: an explicit override, the app's support folder, then the project's `.mlx`.
    static func candidates(environment: [String: String] = ProcessInfo.processInfo.environment) -> [URL] {
        var list: [URL] = []
        if let custom = environment["HEALTHCHECK_DOC_DIR"], !custom.isEmpty {
            list.append(URL(fileURLWithPath: custom, isDirectory: true))
        }
        list.append(supportDirectory)
        list.append(projectRoot.appendingPathComponent(".mlx", isDirectory: true))
        return list
    }

    static func python(in base: URL) -> URL { base.appendingPathComponent("venv/bin/python") }

    /// The first place with a working Python environment, or the support folder when the Doc isn't installed yet.
    static func base(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        candidates(environment: environment).first { FileManager.default.isExecutableFile(atPath: python(in: $0).path) }
            ?? supportDirectory
    }

    /// A helper script shipped inside the app, or the project's copy when running from source.
    static func script(_ name: String) -> URL? {
        if let bundled = Bundle.main.url(forResource: name, withExtension: "py") { return bundled }
        let local = projectRoot.appendingPathComponent("scripts/\(name).py")
        return FileManager.default.fileExists(atPath: local.path) ? local : nil
    }
}
