import Foundation

/// Local presentation rules. No persistence, network calls or action hooks.
enum TriTips {
    struct Observation: Identifiable, Equatable {
        enum Topic: String { case thermal, storage, memory, battery }
        let id: Topic
        let title: String
        let evidence: String
        let recommendation: String
    }

    static func observations(disk: DiskSnapshot, memory: MemoryPressure, sustainedMemory: Bool,
                             thermal: ProcessInfo.ThermalState, battery: BatteryReading?) -> [Observation] {
        var result: [Observation] = []
        if thermal == .critical || thermal == .serious {
            result.append(.init(id: .thermal, title: "O Mac precisa dissipar mais calor",
                                evidence: "Pressão térmica do macOS: \(thermal.label.lowercased()).",
                                recommendation: "Deixe as saídas de ar livres e, se der, pause uma tarefa pesada que tu conhece. A leitura indica pressão térmica, não a causa."))
        }
        let diskLevel = AttentionRules.diskLevel(capacity: disk.total, free: disk.free)
        if diskLevel != .normal {
            result.append(.init(id: .storage, title: diskLevel == .critical ? "Quase sem espaço no SSD" : "A margem de espaço do SSD está baixa",
                                evidence: "\(Fmt.disk(disk.free)) livres na leitura atual.",
                                recommendation: "Abra o Raio-X pra descobrir o que pesa. Comece por arquivos grandes que tu reconhece; não apague pastas do sistema."))
        }
        if memory == .critical || (memory == .warning && sustainedMemory) {
            result.append(.init(id: .memory, title: "A RAM está sob pressão",
                                evidence: "Pressão de memória informada pelo macOS: \(memory.label.lowercased()).",
                                recommendation: "Veja quais apps estão usando mais RAM e revise o que tu não precisa manter aberto. Salve teu trabalho; não encerre processos desconhecidos."))
        }
        if let battery, let capacity = battery.maximumCapacityPercent, (1...100).contains(capacity) {
            let cycles = battery.cycleCount.flatMap { $0 >= 0 ? " · \($0) ciclos" : nil } ?? ""
            result.append(.init(id: .battery, title: "Capacidade da tua bateria",
                                evidence: "\(capacity)% da capacidade máxima original\(cycles).",
                                recommendation: "Esse número não é a carga de agora. Pra acompanhar desgaste, compare a capacidade máxima ao longo do tempo, não dia a dia."))
        }
        return result
    }
}
