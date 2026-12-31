import AppKit
import Foundation

/// After the person acts on a suggestion, the Doc measures again and says what really happened, even when it's nothing.
struct DocFollowUp: Equatable, Sendable {
    enum Metric: Sendable { case disk, memory, docker }

    struct Reading: Equatable, Sendable {
        var diskFree: Int64 = 0
        var memoryUsed: Int64 = 0
        var pressure: MemoryPressure = .normal
    }

    struct Report: Equatable {
        let text: String
        /// What makes sense to do next; nil when there is nothing left to do.
        let next: TriAction?
    }

    let action: TriAction
    let before: Reading
    let date: Date

    /// Smaller differences happen by themselves all the time.
    static let noise: Int64 = 100_000_000

    static func metric(for action: TriAction) -> Metric? {
        switch action {
        case .emptyTrash, .scanCleanup, .openPane("cleanup"), .openPane("spaceCheck"), .openPane("docker"): .disk
        case .quitApp: .memory
        case .restartDocker: .docker
        default: nil
        }
    }

    /// These only open a screen: the person does the work there, and the Doc reports when they come back.
    static func happensElsewhere(_ action: TriAction) -> Bool {
        switch action {
        case .scanCleanup, .openPane: true
        default: false
        }
    }

    func diskReport(after: Reading, level: AttentionRules.DiskLevel) -> Report {
        let gained = after.diskFree - before.diskFree
        let values = "Antes: \(Fmt.disk(before.diskFree)) livres. Agora: \(Fmt.disk(after.diskFree))."
        let next: TriAction? = level == .normal ? nil : action == .scanCleanup ? .openPane("spaceCheck") : .scanCleanup
        let ending = level == .normal ? " O espaço já está tranquilo." : " Ainda está apertado: o próximo passo está no botão abaixo."
        if gained >= Self.noise { return Report(text: "Medi de novo: **liberou \(Fmt.disk(gained))**. \(values)\(ending)", next: next) }
        if gained <= -Self.noise {
            return Report(text: "Medi de novo e o espaço livre **diminuiu \(Fmt.disk(-gained))**. \(values) Outra coisa ocupou espaço ao mesmo tempo, como swap ou um download.\(ending)", next: next)
        }
        return Report(text: "Medi de novo e **o espaço livre não mudou**. \(values) O macOS às vezes demora a devolver o espaço, por causa dos snapshots do Time Machine.\(ending)", next: next)
    }

    func memoryReport(after: Reading, closed: Bool) -> Report {
        guard case .quitApp(let name) = action else { return Report(text: "", next: nil) }
        guard closed else {
            return Report(text: "**\(name) ainda está aberto.** Ele pode estar perguntando se salva alguma coisa: dá uma olhada na janela dele.", next: nil)
        }
        let freed = before.memoryUsed - after.memoryUsed
        let state = after.pressure == .normal ? "A pressão de memória está normal." : "A memória continua apertada: vale fechar mais um app pesado."
        let values = "Memória em uso: \(Fmt.memory(before.memoryUsed)) antes, \(Fmt.memory(after.memoryUsed)) agora."
        let result = freed >= Self.noise ? "**\(name) fechou e liberou \(Fmt.memory(freed)).**" : "**\(name) fechou**, mas a memória em uso quase não mudou: outros apps ocuparam o lugar."
        return Report(text: "\(result) \(values) \(state)", next: after.pressure == .normal ? nil : .openPane("memory"))
    }

    static func dockerReport(running: Bool) -> Report {
        running ? Report(text: "**O Docker voltou a responder.** Confere se os teus containers subiram.", next: .openPane("docker"))
            : Report(text: "**O Docker ainda não respondeu** depois de 2 minutos. Abre o Docker Desktop e vê se ele mostra algum erro.", next: .openPane("docker"))
    }
}
