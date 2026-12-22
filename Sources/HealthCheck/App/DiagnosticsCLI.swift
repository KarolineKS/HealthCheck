import Foundation
import AppKit

/// `HealthCheck --diagnostico`: prints the diagnóstico readings in the terminal and exits (for testing).
enum DiagnosticsCLI {
    static func run() -> Never {
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            let sleep = await SleepReport.read()
            print("SONO: acordou sozinho \(sleep.darkWakes24h)× · pela pessoa \(sleep.userWakes24h)× · perdeu \(sleep.sleepDrop.map { "\($0)%" } ?? "—") em \(String(format: "%.1f", sleep.sleptHours)) h")
            print("  motivos:", sleep.topReasons.map { "\($0.0) \($0.1)×" })
            print("  impedindo agora:", sleep.relevantBlockers.map { "\($0.process) \($0.kind) \($0.duration)" })
            let items = await StartupItem.scan()
            print("INÍCIO: \(items.count) itens · rodando \(items.filter(\.running).count)")
            for item in items where item.isOrphan { print("  SOBRA \(item.vendor) · \(item.label) · \(item.problem ?? "")") }
            let hogs = await SpaceHog.scan()
            print("ESPAÇO:")
            for hog in hogs.prefix(12) { print("  \(Fmt.disk(hog.size))\t\(hog.name)") }
            print("SNAPSHOTS:", await SpaceHog.localSnapshots())
            for name in ["kernel_task", "WindowServer", "Google Chrome Helper (Renderer)", "mds_stores", "Finder"] {
                print("GLOSSÁRIO \(name):", ProcessGlossary.explain(name)?.what ?? "—")
            }
            if let r = CPUTemperatureReader.read(modelIdentifier: Sys.string("hw.model") ?? "", sampledAt: 0) {
                func g(_ x: CPUTemperatureReading.Group?) -> String { x.map { String(format: "%.1f °C (%d)", $0.maximum, $0.count) } ?? "—" }
                print("SENSORES: P \(g(r.performance)) · E \(g(r.efficiency)) · GPU \(g(r.gpu)) · SSD \(g(r.ssd)) · bateria \(g(r.battery)) · mãos \(g(r.palmRest)) · ar \(g(r.airflow))")
                print("VENTOINHAS:", r.fans.map { "\(Int($0.rpm))/\(Int($0.maximum)) rpm" })
            } else {
                print("SENSORES: indisponíveis neste modelo")
            }
            if CommandLine.arguments.contains("--testar-inicio") { await startupToggleTest() }
            print("AÇÕES:", ["esvaziar_lixeira", "fechar_app: Docker", "ajustes: battery", "mostrar: /var/log/x", "mostrar: ~/Downloads", "tela: docker", "abrir: startup", "rm -rf /"].map { "\($0) → \(TriAction.parse($0).map { $0.label } ?? "rejeitada")" })
            done.signal()
        }
        done.wait()
        exit(failures == 0 ? 0 : 1)
    }

    nonisolated(unsafe) static var failures = 0

    static func check(_ ok: Bool, _ what: String) {
        print(ok ? "  ✔︎ \(what)" : "  ✘ \(what)")
        if !ok { failures += 1 }
    }

    /// Creates a harmless agent (/usr/bin/true), turns it off and on with the app's own code, then removes it.
    static func startupToggleTest() async {
        print("TESTE LIGA/DESLIGA:")
        let label = "local.healthcheck.teste-inicio"
        let path = NSHomeDirectory() + "/Library/LaunchAgents/\(label).plist"
        let plist: [String: Any] = ["Label": label, "ProgramArguments": ["/usr/bin/true"], "RunAtLoad": false]
        let data = try! PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try! data.write(to: URL(fileURLWithPath: path))
        defer {
            _ = Shell.runSync("/bin/launchctl", ["bootout", "gui/\(getuid())/\(label)"], timeout: 5)
            _ = Shell.runSync("/bin/launchctl", ["enable", "gui/\(getuid())/\(label)"], timeout: 5)
            try? FileManager.default.removeItem(atPath: path)
        }
        _ = await Shell.run("/bin/launchctl", ["bootstrap", "gui/\(getuid())", path], timeout: 8)
        let items = await StartupItem.scan()
        guard let item = items.first(where: { $0.label == label }) else { check(false, "serviço de teste aparece na lista"); return }
        check(item.scope == .user && !item.isOrphan, "serviço de teste aparece como item do usuário, não como sobra")
        check(await StartupControl.setService(item, enabled: false) == nil, "desligar sem erro")
        check(await StartupControl.disabledLabels().contains(label), "launchctl marca como desligado")
        let loaded = await Shell.run("/bin/launchctl", ["print", "gui/\(getuid())/\(label)"], timeout: 5)
        check(!loaded.ok, "deixou de estar carregado")
        check(await StartupControl.setService(item, enabled: true) == nil, "religar sem erro")
        check(!(await StartupControl.disabledLabels().contains(label)), "launchctl marca como ligado de novo")
        let reloaded = await Shell.run("/bin/launchctl", ["print", "gui/\(getuid())/\(label)"], timeout: 5)
        check(reloaded.ok, "voltou a estar carregado")
        let bad = StartupItem(path: path, label: "x; touch /tmp/hack", program: "", scope: .user, runsAtLoad: true,
                              keepsAlive: false, problem: nil, running: false)
        check(await StartupControl.setService(bad, enabled: false) != nil, "recusa nome com comando embutido")
    }
}
