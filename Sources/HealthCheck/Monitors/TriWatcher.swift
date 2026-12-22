import AppKit
import Foundation
import Observation
import UserNotifications

/// Doc keeps an eye on the Mac while HealthCheck is open (even only in the menu bar) and sends a notification when
/// something goes wrong. Each kind of alert has a cool-down so it never nags. Clicking opens Doc on that problem.
@Observable @MainActor
final class TriWatcher: NSObject, UNUserNotificationCenterDelegate {
    static let shared = TriWatcher()

    struct Alert: Identifiable, Hashable {
        let id = UUID()
        let kind: String
        let title: String
        let body: String
        let question: String
        let date: Date
    }

    private(set) var recent: [Alert] = []
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var lastSent: [String: Date] = [:]
    @ObservationIgnored private var strikes: [String: Int] = [:]
    @ObservationIgnored var open: ((String) -> Void)?

    var enabled: Bool { UserDefaults.standard.object(forKey: "triAlerts") as? Bool ?? true }

    func start(system: SystemMonitor, processes: ProcessStore, docker: DockerStore) {
        guard task == nil else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(45)) // let the readings settle after launch
            while !Task.isCancelled {
                self?.check(system: system, processes: processes, docker: docker)
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    /// A condition must hold for `times` checks in a row (one per minute) before Doc says anything.
    private func sustained(_ kind: String, _ condition: Bool, times: Int) -> Bool {
        strikes[kind] = condition ? (strikes[kind] ?? 0) + 1 : 0
        return (strikes[kind] ?? 0) >= times
    }

    private func check(system: SystemMonitor, processes: ProcessStore, docker: DockerStore) {
        guard enabled else { return }
        let disk = system.disk
        if disk.total > 0, sustained("disk", AttentionRules.diskLevel(capacity: disk.total, free: disk.free) != .normal, times: 2) {
            let docker = docker.safeReclaimable > 1_000_000_000 ? " A limpeza segura do Docker devolve ~\(Fmt.disk(docker.safeReclaimable)) sem risco." : ""
            send("disk", every: 6, title: "Pouco espaço no disco: \(Fmt.disk(disk.free)) livres",
                 body: "Com pouco espaço o Mac pode ficar lento e não conseguir atualizar.\(docker)",
                 question: "Meu disco está quase cheio. O que eu limpo primeiro?")
        }

        if let change = SpaceHistory.shared.change(.day), sustained("disk-drop", change.freeDelta <= -10_000_000_000, times: 2) {
            let top = change.items.first { $0.delta > 0 }
            send("disk-drop", every: 24, title: "Teu disco perdeu \(Fmt.disk(-change.freeDelta))",
                 body: "Desde \(SpaceChange.moment(change.since))." + (top.map { " Quem mais cresceu: \($0.name), \(SpaceChange.signed($0.delta))." } ?? ""),
                 question: "O que mudou no meu disco e o que eu faço?")
        }

        let memory = system.memory
        if sustained("memory", memory.pressure != .normal, times: 3) {
            let heavy = ProcessStore.heaviestApp(processes.processes)
            send("memory", every: 2, title: memory.pressure == .critical ? "Memória no limite" : "Memória apertada",
                 body: "Faz 3 minutos que o macOS sinaliza falta de RAM (\(Fmt.memory(memory.swapUsed)) no disco)."
                    + (heavy.map { " \($0.name) usa \(Fmt.memory($0.bytes)); fechar ele alivia." } ?? ""),
                 question: "A memória está apertada. O que eu fecho?")
        }

        let hog = processes.processes.filter { $0.sustainedCPU && $0.cpu > 120 }.max { $0.cpu < $1.cpu }
        if sustained("cpu", hog != nil, times: 5), let hog {
            let info = ProcessGlossary.explain(hog.name).map { " (\($0.what.lowercased()))" } ?? ""
            send("cpu-\(hog.name)", every: 3, title: "\(hog.name) está pesado há 5 minutos",
                 body: "Usando \(Fmt.percent(hog.cpu)) de CPU\(info). Isso esquenta o Mac e gasta bateria.",
                 question: "Por que \(hog.name) está usando tanta CPU e o que eu faço?")
        }

        if sustained("thermal", system.thermal == .serious || system.thermal == .critical, times: 2) {
            send("thermal", every: 2, title: "Teu Mac está quente demais",
                 body: "O macOS está reduzindo a velocidade para resfriar. Fecha apps pesados e deixa a ventilação livre.",
                 question: "Meu Mac está esquentando. O que eu faço?")
        }

        if let hot = system.cpuTemperature?.battery?.maximum, sustained("battery-heat", hot >= 42, times: 3) {
            send("battery-heat", every: 3, title: "Bateria quente: \(Int(hot)) °C",
                 body: "Calor é o que mais envelhece a bateria. Tira o Mac de cima de tecido e, se estiver carregando, deixa esfriar.",
                 question: "Minha bateria está quente. Por quê e o que eu faço?")
        }

        if let battery = system.battery, battery.source == .battery, battery.isCharging != true,
           let charge = battery.charge, sustained("battery", charge <= 15, times: 1) {
            let hog = processes.processes.filter { $0.cpu > 40 }.max { $0.cpu < $1.cpu }
            send("battery", every: 4, title: "Bateria em \(Fmt.percent(charge))",
                 body: hog.map { "\($0.name) é o que mais gasta agora. Fechar ele estica a bateria." } ?? "Conecta o carregador quando puder.",
                 question: "Minha bateria está acabando. O que está gastando mais?")
        }

        if case .notResponding = docker.status, sustained("docker", true, times: 3) {
            send("docker", every: 6, title: "Docker travado",
                 body: "Está aberto mas não responde, e segura memória sem funcionar. Reiniciar resolve.",
                 question: "O Docker travou. Como resolvo?")
        } else if case .running = docker.status {
            strikes["docker"] = 0
        }
    }

    private func send(_ kind: String, every hours: Double, title: String, body: String, question: String) {
        if let last = lastSent[kind], Date().timeIntervalSince(last) < hours * 3600 { return }
        lastSent[kind] = Date()
        let alert = Alert(kind: kind, title: title, body: body, question: question, date: Date())
        recent.insert(alert, at: 0)
        recent = Array(recent.prefix(8))

        let content = UNMutableNotificationContent()
        content.title = "Doc: " + title
        content.body = body
        content.userInfo = ["question": question]
        content.sound = .default
        let request = UNNotificationRequest(identifier: alert.id.uuidString, content: content, trigger: nil)
        Task {
            let center = UNUserNotificationCenter.current()
            let status = await center.notificationSettings().authorizationStatus
            if status == .authorized || status == .provisional, (try? await center.add(request)) != nil { return }
            // macOS refused (common while the app is signed only on this Mac): show Doc's own banner instead.
            AlertToast.show(title: content.title, body: body) { [weak self] in self?.open?(question) }
        }
    }

    /// For the settings screen: shows what an alert looks like.
    func sendTest() {
        lastSent["test"] = nil
        send("test", every: 0, title: "Assim eu te aviso", body: "Quando algo sair do normal no teu Mac, eu mando um aviso assim. Clica para conversar comigo.",
             question: "O que tu está vigiando no meu Mac?")
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let question = response.notification.request.content.userInfo["question"] as? String ?? ""
        Task { @MainActor in self.open?(question) }
        completionHandler()
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
