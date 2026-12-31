import AppKit
import Foundation

/// Turns things that start with the Mac on and off.
/// - Apps that open at login: through System Events (asks for Automation permission once).
/// - Background services (launchd): `launchctl disable/enable`, which survives restarts and keeps the file in place,
///   so turning one back on is always possible. System daemons ask for the admin password.
enum StartupControl {
    struct LoginApp: Identifiable, Hashable {
        let name: String
        let path: String
        var enabled: Bool
        var id: String { path }
    }

    private static let disabledAppsKey = "healthCheckDisabledLoginApps"

    static func osascript(_ lines: [String], _ args: [String] = []) async -> ShellResult {
        await Shell.run("/usr/bin/osascript", lines.flatMap { ["-e", $0] } + args, timeout: 20)
    }

    /// nil when HealthCheck isn't allowed to ask System Events.
    static func loginApps() async -> [LoginApp]? {
        let result = await osascript([
            "set out to \"\"",
            "tell application \"System Events\"",
            "repeat with i in login items",
            "set out to out & (name of i) & tab & (POSIX path of (path of i)) & linefeed",
            "end repeat",
            "end tell",
            "return out",
        ])
        guard result.ok else { return nil }
        var apps = result.stdout.split(separator: "\n").compactMap { line -> LoginApp? in
            let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return nil }
            return LoginApp(name: parts[0], path: parts[1], enabled: true)
        }
        let active = Set(apps.map(\.path))
        for path in UserDefaults.standard.stringArray(forKey: disabledAppsKey) ?? [] where !active.contains(path) {
            guard FileManager.default.fileExists(atPath: path) else { continue }
            apps.append(LoginApp(name: FileManager.default.displayName(atPath: path).replacingOccurrences(of: ".app", with: ""),
                                 path: path, enabled: false))
        }
        return apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func setLoginApp(_ app: LoginApp, enabled: Bool) async -> String? {
        var disabled = Set(UserDefaults.standard.stringArray(forKey: disabledAppsKey) ?? [])
        let result: ShellResult
        if enabled {
            result = await osascript(["on run argv",
                                      "tell application \"System Events\" to make login item at end with properties {path:(item 1 of argv), hidden:false}",
                                      "end run"], [app.path])
            if result.ok { disabled.remove(app.path) }
        } else {
            result = await osascript(["on run argv",
                                      "tell application \"System Events\" to delete (every login item whose path is (item 1 of argv))",
                                      "end run"], [app.path])
            if result.ok { disabled.insert(app.path) }
        }
        UserDefaults.standard.set(Array(disabled), forKey: disabledAppsKey)
        return result.ok ? nil : result.errorMessage
    }

    // MARK: Background services

    static func disabledLabels() async -> Set<String> {
        var labels = Set<String>()
        for domain in ["gui/\(getuid())", "system"] {
            labels.formUnion(parseDisabled(await Shell.run("/bin/launchctl", ["print-disabled", domain], timeout: 6).stdout))
        }
        return labels
    }

    /// `"com.foo" => disabled` (macOS 14+) or `"com.foo" => true` (older).
    static func parseDisabled(_ output: String) -> Set<String> {
        var labels = Set<String>()
        for line in output.split(separator: "\n") where line.contains("=> disabled") || line.contains("=> true") {
            if let first = line.firstIndex(of: "\""), let last = line[line.index(after: first)...].firstIndex(of: "\"") {
                labels.insert(String(line[line.index(after: first)..<last]))
            }
        }
        return labels
    }

    static func safe(_ text: String, path: Bool = false) -> Bool {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: path ? "._-/ @+" : "._-@+"))
        return !text.isEmpty && text.unicodeScalars.allSatisfy(allowed.contains) && !text.hasPrefix("-")
    }

    static func setService(_ item: StartupItem, enabled: Bool) async -> String? {
        guard safe(item.label), safe(item.path, path: true) else { return "Nome de serviço inesperado; não mexi nele." }
        if item.scope == .system {
            let domain = "system"
            let cmd = enabled
                ? "/bin/launchctl enable \(domain)/\(item.label); /bin/launchctl bootstrap \(domain) '\(item.path)' 2>/dev/null; true"
                : "/bin/launchctl disable \(domain)/\(item.label); /bin/launchctl bootout \(domain)/\(item.label) 2>/dev/null; true"
            let result = await osascript(["on run argv", "do shell script (item 1 of argv) with administrator privileges", "end run"], [cmd])
            return result.ok ? nil : (result.errorMessage.contains("-128") ? "Cancelado." : result.errorMessage)
        }
        let domain = "gui/\(getuid())"
        if enabled {
            let r = await Shell.run("/bin/launchctl", ["enable", "\(domain)/\(item.label)"], timeout: 6)
            guard r.ok else { return r.errorMessage }
            _ = await Shell.run("/bin/launchctl", ["bootstrap", domain, item.path], timeout: 8)
        } else {
            let r = await Shell.run("/bin/launchctl", ["disable", "\(domain)/\(item.label)"], timeout: 6)
            guard r.ok else { return r.errorMessage }
            _ = await Shell.run("/bin/launchctl", ["bootout", "\(domain)/\(item.label)"], timeout: 8)
        }
        return nil
    }

    /// Things people usually want kept on, with the reason.
    static func caution(for item: StartupItem) -> String? {
        let l = item.label.lowercased()
        if l.contains("warsaw") || l.contains("topaz") { return "Proteção do banco: sem ele o internet banking pode não abrir." }
        if l.contains("tailscale") || l.contains("cloudflare") || l.contains("vpn") { return "VPN: desligar derruba a conexão ao iniciar." }
        if l.contains("docker") && l.contains("privileged") { return "Ajudante do Docker: sem ele o Docker pede senha ou não sobe." }
        if l.contains("keystone") || l.contains("update") || l.contains("updater") { return "Atualizador: desligar evita processo em segundo plano, mas o app para de se atualizar sozinho." }
        if l.contains("backup") || l.contains("dropbox") || l.contains("drive") || l.contains("onedrive") { return "Sincronização: desligar pausa o backup até abrir o app." }
        return nil
    }
}
