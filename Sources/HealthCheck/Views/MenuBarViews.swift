import SwiftUI
import ServiceManagement
import Observation

struct MenuBarLabel: View {
    let navigation: HealthCheckNavigation
    @Environment(SystemMonitor.self) private var system
    @Environment(ProcessStore.self) private var processes
    @Environment(DockerStore.self) private var docker
    @Environment(CleanupStore.self) private var cleanup
    @Environment(\.openWindow) private var openWindow
    @AppStorage("menuBarShowsCPU") private var showsCPU = true

    var body: some View {
        Group {
            if showsCPU {
                Text("\(Image(systemName: "waveform.path.ecg")) \(Int(system.cpu.total.rounded()))%")
                    .monospacedDigit()
            } else {
                Image(systemName: "waveform.path.ecg")
            }
        }
        .task {
            // The menu bar label lives as long as the app, so Doc watches even with the window closed.
            guard CaptureCLI.requested == nil, Bundle.main.bundleIdentifier != nil else { return }
            let watcher = TriWatcher.shared
            watcher.open = { [navigation, openWindow] question in
                if !question.isEmpty { TriInbox.shared.pending = question }
                navigation.requestedPane = .tri
                openWindow(id: "main")
                NSApp.setActivationPolicy(.regular)
                NSApp.activate(ignoringOtherApps: true)
            }
            watcher.start(system: system, processes: processes, docker: docker)
            WidgetBridge.start(.init(system: system, processes: processes, docker: docker, cleanup: cleanup))
            DesktopWidget.shared.restore(system: system)
            Task { await docker.refresh() }
        }
    }
}

@Observable @MainActor
final class HealthCheckNavigation {
    var requestedPane: Pane?
}

struct MenuBarPanel: View {
    let navigation: HealthCheckNavigation
    @Environment(SystemMonitor.self) private var system
    @Environment(PortStore.self) private var ports
    @Environment(\.openWindow) private var openWindow
    @AppStorage("menuBarShowsCPU") private var showsCPU = true

    private struct Finding {
        let title: String
        let evidence: String
        let icon: String
        let color: Color
        let action: String
        let pane: Pane
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 9) {
                IconBadge(symbol: "waveform.path.ecg", accent: .overview, size: 29)
                VStack(alignment: .leading, spacing: 1) {
                    Text("HealthCheck").font(.headline)
                    Text(system.machine.chip).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text("AGORA").font(.caption2.weight(.semibold)).tracking(1.1).foregroundStyle(.secondary)
            }

            findingCard

            if let version = AppUpdater.shared.readyVersion {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill").foregroundStyle(.tint)
                    Text("Versão \(version) pronta").font(.callout.weight(.medium))
                    Spacer()
                    Button("Reiniciar e atualizar") { AppUpdater.shared.restartToUpdate() }.controlSize(.small)
                }
                .padding(.horizontal, 9)
            }

            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    metric("CPU", value: system.cpuHistory.count > 1 ? Fmt.percent(system.cpu.total) : "—",
                           symbol: "cpu", accent: .cpu, pane: .cpu)
                    metric("Memória", value: system.memory.total > 0 ? Fmt.percent(system.memory.usedPercent) : "—",
                           symbol: "memorychip", accent: .memory, pane: .memory)
                }
                GridRow {
                    metric("Disco livre", value: system.disk.total > 0 ? Fmt.disk(system.disk.free) : "—",
                           symbol: "internaldrive", accent: .disk, pane: .spaceCheck)
                    metric("Bateria", value: system.battery?.charge.map { Fmt.percent($0) } ?? "—",
                           symbol: "battery.100percent", accent: .cleanup, pane: .battery)
                }
            }

            Button { navigate(.ports) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "network").foregroundStyle(.secondary)
                    Text("Rede e portas").font(.callout.weight(.medium))
                    Spacer()
                    Text(ports.lastUpdate == nil ? "Sem leitura" : "\(ports.listening.count) portas")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 9).padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Abre a seção Rede no HealthCheck")

            Divider()

            if let alert = TriWatcher.shared.recent.first, Date().timeIntervalSince(alert.date) < 6 * 3600 {
                Button {
                    TriInbox.shared.pending = alert.question
                    navigate(.tri)
                } label: {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "triangle.fill").foregroundStyle(Color(hex: 0x6DBDA0)).font(.caption)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(alert.title).font(.callout.weight(.semibold))
                            Text("Aviso do Doc · \(alert.date.formatted(date: .omitted, time: .shortened)) · clique para conversar")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(9)
                    .background(Color(hex: 0xE8A33D).opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: 12) {
                Button("Abrir o HealthCheck") { navigate(.overview) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Spacer()
                Button { showsCPU.toggle() } label: {
                    Image(systemName: showsCPU ? "percent" : "waveform.path.ecg")
                }
                .buttonStyle(.borderless)
                .help(showsCPU ? "Mostrar só o ícone na barra" : "Mostrar a porcentagem de CPU na barra")
                .accessibilityLabel(showsCPU ? "Mostrar só o ícone na barra" : "Mostrar CPU na barra")
                SettingsLink { Image(systemName: "gearshape") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Ajustes")
                Button { NSApp.terminate(nil) } label: { Label("Sair", systemImage: "power") }
                    .buttonStyle(.bordered).controlSize(.small)
                    .help("Sair do HealthCheck")
                    .accessibilityLabel("Sair do HealthCheck")
            }
        }
        .padding(15)
        .frame(width: 314)
    }

    private func navigate(_ pane: Pane) {
        navigation.requestedPane = pane
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }

    private var finding: Finding {
        let disk = AttentionRules.diskLevel(capacity: system.disk.total, free: system.disk.free)
        if disk == .critical {
            return .init(title: "Disco quase cheio", evidence: "\(Fmt.disk(system.disk.free)) livres no volume do macOS.",
                         icon: "internaldrive", color: .orange, action: "Abrir Raio-X", pane: .spaceCheck)
        }
        if system.thermal == .serious || system.thermal == .critical {
            return .init(title: "Pressão térmica \(system.thermal.label.lowercased())", evidence: "Nível informado pelo macOS. Não é uma medição em graus.",
                         icon: "thermometer.medium", color: .orange, action: "Ver atividade da CPU", pane: .cpu)
        }
        if system.attention.sustainedMemoryPressure && system.memory.pressure != .normal {
            return .init(title: "Pressão de memória persistente", evidence: "O macOS sinalizou pressão, não apenas RAM ocupada.",
                         icon: "memorychip", color: .orange, action: "Ver memória", pane: .memory)
        }
        if disk == .low {
            return .init(title: "Vale revisar o disco", evidence: "\(Fmt.disk(system.disk.free)) livres nesta leitura.",
                         icon: "internaldrive", color: .orange, action: "Abrir Raio-X", pane: .spaceCheck)
        }
        if let watts = system.battery?.dischargeWatts {
            return .init(title: "Mac na bateria",
                         evidence: "\(watts.formatted(.number.precision(.fractionLength(0...1)))) W de descarga do Mac agora.",
                         icon: "bolt", color: .mint, action: "Comparar consumo", pane: .battery)
        }
        if system.disk.total <= 0 {
            return .init(title: "Leitura parcial", evidence: "O espaço livre ainda não foi medido.",
                         icon: "questionmark.circle", color: .secondary, action: "Conferir leitura", pane: .spaceCheck)
        }
        return .init(title: "Sem alertas agora", evidence: "Não há alertas ativos de disco, memória ou pressão térmica.",
                     icon: "checkmark.shield", color: .green, action: "Ver diagnóstico", pane: .overview)
    }

    private var findingCard: some View {
        let item = finding
        return HStack(alignment: .top, spacing: 9) {
            Image(systemName: item.icon).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(item.color).frame(width: 30, height: 30)
                .background(item.color.opacity(0.13), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).font(.callout.weight(.semibold))
                Text(item.evidence).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button { navigate(item.pane) } label: {
                    Label(item.action, systemImage: "arrow.up.right")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.link)
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(.quaternary.opacity(0.52), in: RoundedRectangle(cornerRadius: 10))
    }

    private func metric(_ title: String, value: String, symbol: String, accent: Accent, pane: Pane) -> some View {
        Button { navigate(pane) } label: {
            VStack(alignment: .leading, spacing: 4) {
                Label(title, systemImage: symbol).font(.caption2).foregroundStyle(.secondary)
                Text(value).font(.callout.weight(.semibold).monospacedDigit()).foregroundStyle(accent.gradient)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9).padding(.vertical, 7)
            .background(.quaternary.opacity(0.36), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(value)
        .accessibilityHint("Abre esta seção no HealthCheck")
    }
}

struct SettingsView: View {
    @Environment(SystemMonitor.self) private var system
    @AppStorage("showMenuBarExtra") private var showMenuBarExtra = true
    @AppStorage("menuBarShowsCPU") private var menuBarShowsCPU = true
    @AppStorage("triAlerts") private var triAlerts = true
    @AppStorage("showDeveloperTools") private var showDeveloperTools = false
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        @Bindable var system = system
        @Bindable var updater = AppUpdater.shared
        Form {
            SwiftUI.Section("Geral") {
                Toggle("Abrir ao iniciar o Mac", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        do {
                            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                            loginError = nil
                        } catch {
                            loginError = "Funciona quando o HealthCheck está em /Applications. (\(error.localizedDescription))"
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.orange)
                }
                Toggle("Mostrar na barra de menus", isOn: $showMenuBarExtra)
                Text(showMenuBarExtra ? "Fechar a janela deixa o HealthCheck só na barra de menus, vigiando. Para sair de vez: ⌘Q ou o botão ⏻ no menu."
                                      : "Fechar a janela encerra o HealthCheck.")
                    .font(.caption).foregroundStyle(.secondary)
                Picker("Na barra de menus", selection: $menuBarShowsCPU) {
                    Text("Só o ícone").tag(false)
                    Text("Ícone e uso de CPU").tag(true)
                }
                .disabled(!showMenuBarExtra)
            }
            SwiftUI.Section("Doc, o assistente") {
                DocInstallCard(compact: true)
            }
            SwiftUI.Section("Doc de olho no Mac") {
                Toggle("Me avisar quando algo sair do normal", isOn: $triAlerts)
                Text("Pouco espaço no disco, memória apertada por 3 min, app pesado por 5 min, Mac quente, bateria baixa, Docker travado. Cada aviso se repete no máximo a cada algumas horas.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Mandar um aviso de teste") { TriWatcher.shared.sendTest() }
                    .disabled(!triAlerts)
            }
            SwiftUI.Section("Widget de mesa") {
                Toggle("Mostrar o HealthCheck na mesa", isOn: Binding(get: { DesktopWidget.shared.isShown },
                                                               set: { DesktopWidget.shared.set($0, system: system) }))
                Text("Um painel pequeno fixo na mesa (atrás das janelas), com CPU, memória, disco e bateria. Arraste para posicionar.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            SwiftUI.Section("Monitoramento") {
                Picker("Atualizar a cada", selection: $system.interval) {
                    Text("1 segundo").tag(1.0)
                    Text("1,5 segundo").tag(1.5)
                    Text("3 segundos").tag(3.0)
                    Text("5 segundos").tag(5.0)
                }
                Text("Intervalos maiores gastam menos bateria.").font(.caption).foregroundStyle(.secondary)
            }
            SwiftUI.Section("Para quem programa") {
                Toggle("Mostrar Rede e Docker na barra lateral", isOn: $showDeveloperTools)
                Text("Portas de rede e contêineres. Quem não programa pode deixar desligado.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            SwiftUI.Section("Permissões") {
                LabeledContent("Acesso total ao disco") {
                    Button("Abrir Ajustes") { SystemSettings.open(.fullDiskAccess) }
                }
                Text("Opcional. Permite medir pastas protegidas (como a Lixeira e dados de outros apps) na Limpeza.")
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent("Automação (Finder)") {
                    Button("Abrir Ajustes") { SystemSettings.open(.automation) }
                }
                Text("Só para esvaziar a Lixeira e mexer nos apps que abrem com o Mac. O macOS pergunta na primeira vez.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            SwiftUI.Section("Versão e atualizações") {
                LabeledContent("Versão", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")
                if updater.isAvailable {
                    Toggle("Atualizar sozinho", isOn: $updater.isAutomatic)
                    Text("Uma vez por dia o HealthCheck vê no GitHub se saiu versão nova, baixa e instala quando tu sair do app. Nenhuma leitura do teu Mac vai junto.")
                        .font(.caption).foregroundStyle(.secondary)
                    if let version = updater.readyVersion {
                        LabeledContent("Versão \(version) pronta") {
                            Button("Reiniciar e atualizar") { updater.restartToUpdate() }
                        }
                    }
                    Button("Procurar agora") { updater.check() }.disabled(!updater.canCheck)
                }
                Link("Ver o que mudou em cada versão", destination: AppUpdater.releasesPage)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .padding(.vertical, 8)
    }
}
