import SwiftUI

/// Top of the overview: answers "is my Mac OK?" right away, with the most important problems and a button for each.
struct StatusBanner: View {
    @Binding var selection: Pane
    @Environment(SystemMonitor.self) private var system
    @Environment(ProcessStore.self) private var processes
    @Environment(DockerStore.self) private var docker
    @Environment(CleanupStore.self) private var cleanup
    private var store: CheckupStore { CheckupStore.shared }

    private var problems: [Finding] {
        store.findings.filter { $0.level >= .warning }.sorted { $0.level > $1.level }
    }

    private var tone: Color {
        if store.findings.isEmpty { return Color.secondary }
        if problems.contains(where: { $0.level == .critical }) { return Color(hex: 0xE5534B) }
        if !problems.isEmpty { return Color(hex: 0xE8A33D) }
        return Color(hex: 0x2FBF8F)
    }

    private var headline: (String, String) {
        if store.findings.isEmpty { return ("Examinando teu Mac…", "Leva alguns segundos: disco, memória, bateria, sono, itens de início e Docker.") }
        let critical = problems.filter { $0.level == .critical }.count
        switch (critical, problems.count) {
        case (_, 0): return ("Teu Mac está em ordem", "Nada pedindo atenção agora. O Doc continua de olho e te avisa se algo mudar.")
        case (0, 1): return ("Um ponto de atenção", "O resto está em ordem.")
        case (0, let n): return ("\(n) pontos de atenção", "Nada urgente, mas vale resolver quando puder.")
        case (1, _): return ("Uma coisa precisa de ti agora", problems.count == 2 ? "E mais 1 ponto de atenção." : problems.count > 2 ? "E mais \(problems.count - 1) pontos de atenção." : "O resto está em ordem.")
        case (let c, _): return ("\(c) coisas precisam de ti agora", "Comece pela primeira: é a que mais pesa.")
        }
    }

    var body: some View {
        let (title, subtitle) = headline
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 18) {
                ZStack {
                    Circle().stroke(tone.opacity(0.18), lineWidth: 8)
                    Circle().trim(from: 0, to: store.findings.isEmpty ? 0.08 : Double(store.score) / 100)
                        .stroke(tone, style: StrokeStyle(lineWidth: 8, lineCap: .round)).rotationEffect(.degrees(-90))
                        .animation(.easeOut(duration: 0.6), value: store.score)
                    VStack(spacing: -2) {
                        Text(store.findings.isEmpty ? "…" : "\(store.score)")
                            .font(.system(size: 28, weight: .semibold, design: .rounded)).monospacedDigit()
                        Text("saúde").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 86, height: 86)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.title.weight(.semibold))
                    Text(subtitle).font(.callout).foregroundStyle(.secondary)
                    if let last = store.lastRun {
                        Text("Diagnóstico \(last.formatted(.relative(presentation: .named)))")
                            .font(.caption).foregroundStyle(.tertiary)
                    }
                }
                Spacer(minLength: 0)
                if store.isRunning { ProgressView().controlSize(.small) }
            }

            if !problems.isEmpty {
                VStack(spacing: 8) {
                    ForEach(problems.prefix(3)) { finding in problemRow(finding) }
                }
                if problems.count > 3 {
                    Button("Ver os \(problems.count) pontos no Diagnóstico") { selection = .checkup }.buttonStyle(.link)
                }
            }

            HStack(spacing: 8) {
                Text("Atalhos").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                shortcut("Liberar espaço", "internaldrive", .spaceCheck)
                shortcut("Mac lento", "speedometer", .processes)
                shortcut("Bateria", "battery.75percent", .battery)
                shortcut("Temperatura", "thermometer.medium", .temperature)
                shortcut("Perguntar ao Doc", "triangle", .tri)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 18)
                .fill(LinearGradient(colors: [tone.opacity(0.13), tone.opacity(0.03)], startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(tone.opacity(0.22)))
        .task {
            let context = CheckupStore.Context(system: system, processes: processes, docker: docker, cleanup: cleanup)
            while !Task.isCancelled {
                store.runIfStale(context, maxAge: 600)
                store.refreshReadings(context)
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    private func problemRow(_ finding: Finding) -> some View {
        let color = finding.level == .critical ? Color(hex: 0xE5534B) : Color(hex: 0xE8A33D)
        return HStack(alignment: .center, spacing: 12) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 4)
            Image(systemName: finding.symbol).foregroundStyle(color).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(finding.title).font(.callout.weight(.semibold))
                Text(finding.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 8)
            if let action = finding.actions.first {
                ActionButton(action: action, selection: $selection, prominent: finding.level == .critical)
            }
        }
        .padding(.vertical, 8).padding(.trailing, 10)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
        .fixedSize(horizontal: false, vertical: true)
    }

    private func shortcut(_ title: String, _ symbol: String, _ pane: Pane) -> some View {
        Button { selection = pane } label: { Label(title, systemImage: symbol).font(.caption) }
            .buttonStyle(.bordered).controlSize(.small)
    }
}
