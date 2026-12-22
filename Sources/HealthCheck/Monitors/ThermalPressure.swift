import Foundation

/// ProcessInfo exposes system thermal pressure, not a numeric CPU or enclosure sensor.
extension ProcessInfo.ThermalState {
    var label: String {
        switch self {
        case .nominal: "Normal"
        case .fair: "Moderada"
        case .serious: "Alta"
        case .critical: "Crítica"
        @unknown default: "Indisponível"
        }
    }

    var thermalExplanation: String {
        switch self {
        case .nominal: "O macOS não sinaliza pressão térmica elevada. Isso não quer dizer que a CPU esteja fria."
        case .fair: "O macOS detectou pressão térmica moderada. Esse nível não indica, por si só, queda de desempenho."
        case .serious: "O macOS indica pressão térmica alta. Reduzir tarefas intensas pode ajudar."
        case .critical: "O macOS indica pressão térmica crítica. Pause tarefas pesadas e verifique a ventilação."
        @unknown default: "O macOS não forneceu um nível térmico reconhecido."
        }
    }
}
