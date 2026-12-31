import SwiftUI

enum Pane: String, CaseIterable, Identifiable, Hashable {
    case overview, tri, tips, glossary, checkup, spaceCheck, cpu, temperature, gpu, memory, battery, processes, windows, apps, startup, ports, docker, cleanup

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: "Visão geral"
        case .tri: "Doc · Assistente"
        case .tips: "Dicas"
        case .glossary: "Glossário"
        case .checkup: "Diagnóstico"
        case .startup: "Itens de início"
        case .apps: "Meus apps"
        case .spaceCheck: "Raio-X de espaço"
        case .cpu: "CPU"
        case .temperature: "Temperatura"
        case .gpu: "GPU"
        case .memory: "Memória"
        case .battery: "Bateria"
        case .processes: "Processos"
        case .windows: "Apps abertos"
        case .ports: "Rede"
        case .docker: "Docker"
        case .cleanup: "Limpeza"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "gauge.with.dots.needle.67percent"
        case .tri: "triangle"
        case .tips: "lightbulb"
        case .glossary: "character.book.closed"
        case .checkup: "heart.text.square"
        case .startup: "power"
        case .apps: "square.grid.2x2"
        case .spaceCheck: "viewfinder"
        case .cpu: "cpu"
        case .temperature: "thermometer.medium"
        case .gpu: "cube.transparent"
        case .memory: "memorychip"
        case .battery: "battery.100percent"
        case .processes: "list.bullet.rectangle"
        case .windows: "macwindow.on.rectangle"
        case .ports: "network"
        case .docker: "shippingbox"
        case .cleanup: "sparkles"
        }
    }

    var accent: Accent {
        switch self {
        case .overview, .spaceCheck, .tri, .tips, .glossary, .checkup: .overview
        case .cpu: .cpu
        case .temperature: .gpu
        case .gpu: .gpu
        case .memory: .memory
        case .battery: .disk
        case .processes, .windows, .startup: .processes
        case .apps: .cleanup
        case .ports: .ports
        case .docker: .docker
        case .cleanup: .cleanup
        }
    }
}

struct ContentView: View {
    @Environment(SystemMonitor.self) private var system
    @Environment(PortStore.self) private var ports
    @Environment(ProcessStore.self) private var processes
    @Environment(HealthCheckNavigation.self) private var navigation
    @Environment(CleanupStore.self) private var cleanup
    @SceneStorage("section") private var selection: Pane = .overview
    @AppStorage("welcomeSeen") private var welcomeSeen = false
    @AppStorage("showDeveloperTools") private var showDeveloperTools = false
    /// Fixed screen for off-screen captures (`--capturar`).
    var capturePane: Pane?

    var body: some View {
        NavigationSplitView {
            List(selection: Binding<Pane?>(get: { capturePane ?? selection }, set: { if let value = $0 { selection = value } })) {
                SwiftUI.Section("Saúde") {
                    ForEach([Pane.overview, .tri, .checkup]) { row($0) }
                }
                SwiftUI.Section("Cuidar do Mac") {
                    ForEach([Pane.cleanup, .apps, .spaceCheck, .startup, .battery]) { row($0) }
                }
                SwiftUI.Section("Desempenho") {
                    ForEach([Pane.temperature, .memory, .cpu, .gpu, .processes, .windows]) { row($0) }
                }
                if showDeveloperTools {
                    SwiftUI.Section("Para quem programa") {
                        ForEach([Pane.ports, .docker]) { row($0) }
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 176, ideal: 197, max: 235)
            .safeAreaInset(edge: .bottom) { sidebarFooter }
        } detail: {
            detail
                .navigationTitle((capturePane ?? selection).title)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        if let url = Feedback.url() {
                            Link(destination: url) { Label("Enviar feedback", systemImage: "bubble.left.and.text.bubble.right") }
                                .help("Conta o que achou, o que faltou ou o que deu errado. Ajuda muito nesta fase de testes.")
                        }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        SettingsLink { Label("Ajustes", systemImage: "gearshape") }
                            .help("Ajustes do HealthCheck")
                    }
                }
        }
        .overlay { if DemoDirector.isActive { DemoCursorLayer() } }
        .onAppear { DemoDirector.shared.start(navigation: navigation, cleanup: cleanup) }
        .onChange(of: navigation.requestedPane, initial: true) { _, pane in
            if let pane {
                selection = pane
                navigation.requestedPane = nil
            }
        }
        .sheet(isPresented: Binding(get: { !welcomeSeen && capturePane == nil }, set: { if !$0 { welcomeSeen = true } })) {
            WelcomeView(selection: $selection)
        }
        .alert("Não deu certo", isPresented: Binding(get: { processes.lastError != nil }, set: { if !$0 { processes.lastError = nil } })) {
            Button("OK") { processes.lastError = nil }
        } message: {
            Text(processes.lastError ?? "")
        }
    }

    private func row(_ section: Pane) -> some View {
        HStack(spacing: 10) {
            Image(systemName: section.symbol)
                .frame(width: 17)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(section.title)
            Spacer()
            if let badge = badge(for: section) {
                Text(badge)
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .help(DemoDirector.isActive ? "" : section.purpose)
        .accessibilityHint(section.purpose)
        .demoAnchor(section.rawValue)
        .tag(section)
    }

    private func badge(for section: Pane) -> String? {
        switch section {
        case .battery: system.battery?.charge.map { Fmt.percent($0) }
        case .checkup: CheckupStore.shared.lastRun == nil ? nil : "\(CheckupStore.shared.score)"
        case .ports: ports.listening.isEmpty ? nil : "\(ports.listening.count)"
        default: nil
        }
    }

    private var sidebarFooter: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            HStack(spacing: 4) {
                helpButton(.tips, "Dicas")
                helpButton(.glossary, "Glossário")
                if let url = Feedback.url() {
                    Link(destination: url) { helpLabel("bubble.left.and.text.bubble.right", "Feedback", selected: false) }
                        .buttonStyle(.plain)
                        .help("Conta o que achou, o que faltou ou o que deu errado.")
                }
            }
            .padding(.horizontal, 8)
            HStack(spacing: 8) {
                Image(systemName: "internaldrive").foregroundStyle(Accent.disk.gradient)
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(Fmt.disk(system.disk.free)) livres")
                        .font(.caption.weight(.semibold))
                    ProgressView(value: system.disk.usedPercent, total: 100)
                        .tint(diskTint)
                        .controlSize(.small)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
            .help("Disco: \(Fmt.disk(system.disk.used)) usados de \(Fmt.disk(system.disk.total))")
        }
    }

    private var diskTint: Color {
        switch AttentionRules.diskLevel(capacity: system.disk.total, free: system.disk.free) {
        case .normal: Accent.disk.start
        case .low: Color(hex: 0xF59E0B)
        case .critical: Color(hex: 0xEF4444)
        }
    }

    private func helpButton(_ pane: Pane, _ title: String) -> some View {
        let current = (capturePane ?? selection) == pane
        return Button { selection = pane } label: { helpLabel(pane.symbol, title, selected: current) }
            .buttonStyle(.plain)
            .demoAnchor(pane.rawValue)
            .help(pane.purpose)
    }

    private func helpLabel(_ symbol: String, _ title: String, selected: Bool) -> some View {
        VStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 15))
            Text(title).font(.caption2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .foregroundStyle(selected ? Color.accentColor : .secondary)
        .background(selected ? Color.accentColor.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
    }

    @ViewBuilder private var detail: some View {
        switch capturePane ?? selection {
        case .overview: OverviewView(selection: $selection)
        case .tri: TriView(selection: $selection)
        case .tips: TriTipsView(selection: $selection)
        case .glossary: GlossaryView(selection: $selection)
        case .checkup: CheckupView(selection: $selection)
        case .startup: StartupItemsView()
        case .apps: AppsView()
        case .spaceCheck: SpaceCheckView(selection: $selection)
        case .cpu: CPUView()
        case .temperature: TemperatureView(selection: $selection)
        case .gpu: GPUView()
        case .memory: MemoryView()
        case .battery: BatteryView()
        case .processes: ProcessesView()
        case .windows: WindowsView()
        case .ports: PortsView()
        case .docker: DockerView()
        case .cleanup: CleanupView()
        }
    }
}
