import AppKit
import SwiftUI

// MARK: - Running actions (shared by the diagnóstico and Doc)

struct ActionButton: View {
    let action: TriAction
    @Binding var selection: Pane
    var prominent = false
    /// Called once the person confirmed, right before running.
    var onStart: () -> Void = {}
    /// Called only when the action really happened.
    var onDone: () -> Void = {}
    @Environment(ProcessStore.self) private var processes
    @Environment(DockerStore.self) private var docker
    @Environment(CleanupStore.self) private var cleanup
    @Environment(SystemMonitor.self) private var system
    @State private var confirming = false
    @State private var working = false
    @State private var done: String?
    @State private var failure: String?
    @State private var failedByPermission = false

    private var context: CheckupStore.Context { .init(system: system, processes: processes, docker: docker, cleanup: cleanup) }

    var body: some View {
        Group {
            if prominent {
                button.buttonStyle(.borderedProminent)
            } else {
                button.buttonStyle(.bordered)
            }
        }
        .controlSize(.small)
        .confirmationDialog(action.label + "?", isPresented: $confirming) {
            Button(action.label, role: .destructive) { Task { await run() } }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text(action.confirmation ?? "")
        }
        .alert("Não deu certo", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            if failedByPermission { Button("Abrir Ajustes de Automação") { SystemSettings.open(.automation) } }
            if action == .emptyTrash { Button("Abrir a Lixeira no Finder") { NSWorkspace.shared.open(Scanner.trashURL) } }
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    private var button: some View {
        Button {
            if action.confirmation != nil { confirming = true } else { Task { await run() } }
        } label: {
            HStack(spacing: 5) {
                if working { ProgressView().controlSize(.mini) } else { Image(systemName: done == nil ? action.symbol : "checkmark") }
                Text(done ?? action.label)
            }
        }
        .disabled(working || done != nil)
    }

    private func run() async {
        working = true
        defer { working = false }
        onStart()
        switch action {
        case .openPane(let raw):
            if let pane = Pane(rawValue: raw) { selection = pane }
        case .settings(let which):
            if let url = TriAction.settingsURL[which].flatMap(URL.init(string:)) { NSWorkspace.shared.open(url) }
        case .reveal(let path):
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        case .emptyTrash:
            let outcome = await cleanup.emptyTrash()
            system.refreshDisk()
            CheckupStore.shared.refreshReadings(context)
            if outcome.isEmpty {
                done = outcome.message
                onDone()
            } else if outcome != .cancelled {
                failedByPermission = outcome == .denied
                failure = outcome.message
            }
        case .scanCleanup:
            selection = .cleanup
            await cleanup.scan()
        case .restartDocker:
            await docker.restartDockerDesktop()
            done = "Docker reiniciando"
            onDone()
        case .quitApp(let name):
            let apps = AppMatch.running(named: name)
            if apps.isEmpty {
                done = "\(name) não está aberto como app"
            } else if apps.filter({ $0.terminate() }).isEmpty {
                failure = "\(name) não aceitou o pedido para fechar. Feche pelo próprio app."
            } else {
                done = "Pedi para \(name) fechar"
                onDone()
            }
        case .runCheckup:
            selection = .checkup
            await CheckupStore.shared.run(context)
        }
    }
}

// MARK: - Diagnóstico

struct CheckupView: View {
    @Binding var selection: Pane
    @Environment(SystemMonitor.self) private var system
    @Environment(ProcessStore.self) private var processes
    @Environment(DockerStore.self) private var docker
    @Environment(CleanupStore.self) private var cleanup
    @State private var store = CheckupStore.shared
    @State private var showGood = false

    private var context: CheckupStore.Context { .init(system: system, processes: processes, docker: docker, cleanup: cleanup) }

    var body: some View {
        Page("Diagnóstico", subtitle: "Tudo que pode estar deixando o teu Mac lento, cheio ou sem bateria, num lugar só.",
             symbol: "stethoscope", accent: .overview) {
            Button { Task { await store.run(context) } } label: {
                Label(store.isRunning ? "Analisando…" : "Analisar de novo", systemImage: "arrow.clockwise")
            }
            .disabled(store.isRunning)
        } content: {
            header
            if store.lastRun == nil && store.isRunning {
                Card { HStack { ProgressView(); Text(store.progress).foregroundStyle(.secondary) }.frame(maxWidth: .infinity).padding() }
            }
            let problems = store.problems
            if store.lastRun != nil && problems.isEmpty {
                Card { EmptyState(symbol: "checkmark.seal.fill", title: "Nada preocupante agora", message: "O teu Mac está saudável nas leituras do HealthCheck.") }
            }
            ForEach(problems) { finding in FindingCard(finding: finding, selection: $selection) }
            let good = store.findings.filter { $0.level == .good }
            if !good.isEmpty {
                DisclosureGroup(isExpanded: $showGood) {
                    VStack(spacing: 8) { ForEach(good) { FindingCard(finding: $0, selection: $selection) } }.padding(.top, 8)
                } label: {
                    Label("\(good.count) coisa(s) em ordem", systemImage: "checkmark.circle").font(.headline)
                }
            }
        }
        .task {
            store.runIfStale(context, maxAge: 300)
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                store.refreshReadings(context)
            }
        }
    }

    private var header: some View {
        Card(padding: 20) {
            HStack(spacing: 22) {
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.08), lineWidth: 11)
                    Circle().trim(from: 0, to: CGFloat(store.score) / 100)
                        .stroke(scoreColor.gradient, style: StrokeStyle(lineWidth: 11, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.spring(duration: 0.8), value: store.score)
                    VStack(spacing: 0) {
                        Text(store.lastRun == nil ? "–" : "\(store.score)")
                            .font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
                            .contentTransition(.numericText())
                        Text("de 100").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 104, height: 104)
                VStack(alignment: .leading, spacing: 6) {
                    Text(headline).font(.title2.weight(.semibold))
                    Text(subline).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        let counts = Dictionary(grouping: store.problems, by: \.level).mapValues(\.count)
                        if let n = counts[.critical] { Pill(text: "\(n) grave(s)", color: .red, symbol: "exclamationmark.octagon.fill") }
                        if let n = counts[.warning] { Pill(text: "\(n) atenção", color: .orange, symbol: "exclamationmark.triangle.fill") }
                        if let n = counts[.tip] { Pill(text: "\(n) dica(s)", color: .blue, symbol: "lightbulb.fill") }
                        if store.isRunning { ProgressView().controlSize(.mini); Text(store.progress).font(.caption).foregroundStyle(.secondary) }
                    }
                    if store.lastRun != nil {
                        Button { selection = .tri; TriInbox.shared.pending = "Faz um resumo do meu diagnóstico e me diz por onde começar." } label: {
                            Label("Pedir para o Doc explicar e priorizar", systemImage: "sparkle")
                        }
                        .buttonStyle(.bordered).controlSize(.small).padding(.top, 2)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var scoreColor: Color {
        store.score >= 85 ? Color(hex: 0x10B981) : store.score >= 60 ? Color(hex: 0xF59E0B) : Color(hex: 0xEF4444)
    }
    private var headline: String {
        guard store.lastRun != nil else { return "Analisando o teu Mac…" }
        return store.score >= 85 ? "Teu Mac está bem" : store.score >= 60 ? "Algumas coisas pedem atenção" : "Teu Mac precisa de cuidado"
    }
    private var subline: String {
        guard let date = store.lastRun else { return "Leio disco, memória, CPU, sono, bateria e o que inicia junto com o Mac. Nada é apagado sem tu pedir." }
        return "Análise de \(date.formatted(date: .omitted, time: .shortened)). Cada item diz o que é e o que fazer; ações que apagam ou fecham algo pedem confirmação."
    }
}

struct FindingCard: View {
    let finding: Finding
    @Binding var selection: Pane

    private var color: Color {
        switch finding.level {
        case .critical: Color(hex: 0xEF4444)
        case .warning: Color(hex: 0xF59E0B)
        case .tip: Color(hex: 0x3B82F6)
        case .good: Color(hex: 0x10B981)
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 13) {
            Image(systemName: finding.symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 34, height: 34)
                .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 5) {
                Text(finding.title).font(.callout.weight(.semibold))
                Text(finding.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if !finding.actions.isEmpty {
                    FlowRow(spacing: 6) {
                        ForEach(Array(finding.actions.enumerated()), id: \.offset) { index, action in
                            ActionButton(action: action, selection: $selection, prominent: index == 0 && finding.level >= .warning)
                        }
                    }
                    .padding(.top, 3)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(color.opacity(finding.level == .good ? 0.03 : 0.06)))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(color.opacity(0.18)))
    }
}

/// Lets other screens hand a question to Doc.
@Observable @MainActor
final class TriInbox {
    static let shared = TriInbox()
    var pending: String?
    /// Text shown in the question field before it is sent (used by the demo to type).
    var draft: String?
    /// True while Doc is writing an answer.
    var answering = false
}

// MARK: - Startup items

struct StartupItemsView: View {
    @State private var items: [StartupItem] = []
    @State private var disabled: Set<String> = []
    @State private var apps: [StartupControl.LoginApp]?
    @State private var loading = false
    @State private var message: String?
    @State private var busy: String?
    @State private var showAll = false
    @State private var pendingOff: StartupItem?
    @State private var pendingTrash: StartupItem?
    @State private var filter = ""

    private var services: [StartupItem] { items.filter { !$0.isOrphan && ($0.runsAtLoad || $0.keepsAlive) } }
    private func isOn(_ item: StartupItem) -> Bool { !disabled.contains(item.label) }

    var body: some View {
        Page("Itens de início", subtitle: "Escolha o que abre sozinho quando você liga o Mac.",
             symbol: "power", accent: .processes) {
            HStack {
                if loading || busy != nil { ProgressView().controlSize(.small) }
                Button { Task { await load() } } label: { Label("Atualizar", systemImage: "arrow.clockwise") }.disabled(loading)
            }
        } content: {
            if let message { Banner(text: message, symbol: "info.circle", color: .accentColor) { self.message = nil } }
            let orphans = items.filter(\.isOrphan)
            HStack(spacing: 12) {
                StatTile(title: "Apps ao entrar", value: apps.map { "\($0.filter(\.enabled).count)" } ?? "—",
                         detail: "Abrem com a tua sessão", symbol: "macwindow", accent: .processes)
                StatTile(title: "Serviços ligados", value: "\(services.filter(isOn).count)",
                         detail: "de \(services.count) em segundo plano", symbol: "gearshape.2", accent: .processes)
                StatTile(title: "Sobras de apps removidos", value: "\(orphans.count)", detail: "Podem ir para a Lixeira",
                         symbol: "puzzlepiece.extension", accent: .cleanup, tint: orphans.isEmpty ? nil : .orange)
            }

            loginAppsCard

            if !orphans.isEmpty {
                Card(title: "Sobras de apps removidos", symbol: "exclamationmark.triangle", accent: .cleanup) {
                    Text("Mandam o Mac iniciar programas que não existem mais. Os que são só teus podem ir para a Lixeira daqui; os demais pedem senha, pelo Finder. Costumam ser a causa do aviso “Itens em segundo plano adicionados”.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    ForEach(orphans) { row($0) }
                }
            }

            servicesCard

            Card(padding: 14) {
                HStack(spacing: 10) {
                    Image(systemName: "info.circle").foregroundStyle(.secondary)
                    Text("Alguns apps novos se registram direto no macOS e só podem ser desligados nos Ajustes do Sistema (Geral → Itens de Início → “Permitir em segundo plano”).")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Abrir Ajustes") { NSWorkspace.shared.open(URL(string: TriAction.settingsURL["loginItems"]!)!) }
                }
            }
        }
        .task { if items.isEmpty { await load() } }
        .confirmationDialog("Desligar \(pendingOff?.vendor ?? "")?", isPresented: Binding(get: { pendingOff != nil }, set: { if !$0 { pendingOff = nil } })) {
            Button("Desligar mesmo assim", role: .destructive) { if let item = pendingOff { toggle(item, on: false) } }
            Button("Manter ligado", role: .cancel) {}
        } message: {
            Text((pendingOff.flatMap(StartupControl.caution) ?? "") + " Dá para religar aqui quando quiser.")
        }
        .confirmationDialog("Mover \(pendingTrash?.label ?? "") para a Lixeira?", isPresented: Binding(get: { pendingTrash != nil }, set: { if !$0 { pendingTrash = nil } })) {
            Button("Mover para a Lixeira", role: .destructive) { if let item = pendingTrash { trash(item) } }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("\(pendingTrash?.problem ?? "") Dá para desfazer com “Colocar de volta” na Lixeira.")
        }
    }

    // MARK: Apps

    private var loginAppsCard: some View {
        Card(title: "Apps que abrem quando você entra", symbol: "macwindow.on.rectangle", accent: .processes) {
            if let apps {
                if apps.isEmpty {
                    Text("Nenhum app abre sozinho. Use “Adicionar app” para escolher algum.").font(.callout).foregroundStyle(.secondary)
                }
                ForEach(apps) { app in
                    HStack(spacing: 10) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 26, height: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(app.name).font(.callout.weight(.medium))
                            Text(app.enabled ? "Abre ao ligar o Mac" : "Desligado pelo HealthCheck").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(get: { app.enabled }, set: { setApp(app, $0) }))
                            .toggleStyle(.switch).labelsHidden().disabled(busy != nil)
                    }
                    .padding(.vertical, 2)
                    .opacity(app.enabled ? 1 : 0.6)
                }
                Button { addApp() } label: { Label("Adicionar app…", systemImage: "plus") }.disabled(busy != nil)
            } else if loading {
                ProgressView("Lendo os itens…").controlSize(.small)
            } else {
                Text("Para ligar e desligar apps aqui, o HealthCheck precisa da tua permissão para controlar os “Eventos do Sistema”. O macOS pergunta uma vez.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Tentar de novo") { Task { apps = await StartupControl.loginApps() } }
                    Button("Abrir Ajustes de Automação") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
                    }
                }
            }
        }
    }

    private func setApp(_ app: StartupControl.LoginApp, _ on: Bool) {
        busy = app.path
        Task {
            if let error = await StartupControl.setLoginApp(app, enabled: on) {
                message = "Não consegui mudar \(app.name): \(error)"
            } else {
                message = on ? "\(app.name) vai abrir quando você ligar o Mac." : "\(app.name) não abre mais sozinho."
            }
            apps = await StartupControl.loginApps()
            busy = nil
        }
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Abrir ao iniciar"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        setApp(.init(name: url.deletingPathExtension().lastPathComponent, path: url.path, enabled: false), true)
    }

    // MARK: Services

    private var servicesCard: some View {
        Card(title: "Serviços em segundo plano", symbol: "gearshape.2", accent: .processes) {
            Text("Ajudantes que os apps deixam rodando sem janela: atualizadores, sincronização, VPN. Desligar não apaga nada, e religar é só ativar de novo.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextField("Filtrar por nome", text: $filter).textFieldStyle(.roundedBorder).frame(maxWidth: 260)
            let list = services.filter { filter.isEmpty || $0.vendor.localizedCaseInsensitiveContains(filter) || $0.label.localizedCaseInsensitiveContains(filter) }
            let grouped = Dictionary(grouping: list, by: \.vendor).sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
            ForEach(showAll || !filter.isEmpty ? grouped : Array(grouped.prefix(10)), id: \.key) { vendor, entries in
                VStack(alignment: .leading, spacing: 6) {
                    Text(vendor).font(.callout.weight(.semibold))
                    ForEach(entries) { item in serviceRow(item) }
                }
                Divider()
            }
            if grouped.count > 10 && filter.isEmpty {
                Button(showAll ? "Mostrar menos" : "Mostrar todos (\(grouped.count))") { showAll.toggle() }.buttonStyle(.link)
            }
        }
    }

    private func serviceRow(_ item: StartupItem) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.label).font(.caption).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                    if item.running && isOn(item) { Pill(text: "rodando", color: .green) }
                    if item.scope == .system { Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.secondary).help("Pede senha de administrador") }
                }
                Text(StartupControl.caution(for: item) ?? item.scope.rawValue).font(.caption2).foregroundStyle(.tertiary)
            }
            Spacer()
            Toggle("", isOn: Binding(get: { isOn(item) }, set: { on in
                if !on, StartupControl.caution(for: item) != nil { pendingOff = item } else { toggle(item, on: on) }
            }))
            .toggleStyle(.switch).controlSize(.small).labelsHidden().disabled(busy != nil)
        }
        .padding(.leading, 8)
    }

    private func toggle(_ item: StartupItem, on: Bool) {
        busy = item.label
        Task {
            if let error = await StartupControl.setService(item, enabled: on) {
                message = "\(item.vendor): \(error)"
            } else {
                message = on ? "\(item.vendor) (\(item.label)) ligado de novo." : "\(item.vendor) (\(item.label)) desligado. Vale a partir de agora e depois de reiniciar."
            }
            disabled = await StartupControl.disabledLabels()
            items = await StartupItem.scan()
            busy = nil
        }
    }

    private func row(_ item: StartupItem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "puzzlepiece.extension").foregroundStyle(.orange).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(item.vendor) · \(item.label)").font(.callout.weight(.medium))
                Text(item.problem ?? "").font(.caption).foregroundStyle(.secondary)
                Text(Fmt.shortPath(item.path) + " · " + item.scope.rawValue).font(.caption2).foregroundStyle(.tertiary)
            }
            Spacer()
            if item.canTrash {
                Button("Mover para a Lixeira…") { pendingTrash = item }.controlSize(.small)
            } else {
                Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)]) }
                    .controlSize(.small).help("Precisa de senha de administrador para remover; arraste para a Lixeira no Finder.")
            }
        }
    }

    private func trash(_ item: StartupItem) {
        do {
            try FileManager.default.trashItem(at: URL(fileURLWithPath: item.path), resultingItemURL: nil)
            // Only after the file is safely in the Trash: a failed move must not leave the service stopped.
            let label = item.label
            Task { _ = await Shell.run("/bin/launchctl", ["bootout", "gui/\(getuid())/\(label)"], timeout: 5) }
            message = "\(item.label) foi para a Lixeira. Para desfazer, use “Colocar de volta” na Lixeira."
            items.removeAll { $0.id == item.id }
        } catch {
            message = "Não consegui mover: \(error.localizedDescription)"
        }
    }

    private func load() async {
        loading = true
        async let scanned = StartupItem.scan()
        async let off = StartupControl.disabledLabels()
        items = await scanned
        disabled = await off
        apps = CaptureCLI.requested == nil ? await StartupControl.loginApps()
                                           : [.init(name: "Spotify", path: "/Applications/Spotify.app", enabled: true),
                                              .init(name: "Docker", path: "/Applications/Docker.app", enabled: false)]
        loading = false
    }
}

// MARK: - Sleep card (Battery screen)

struct SleepCard: View {
    @State private var report: SleepReport? = CheckupStore.shared.sleep

    var body: some View {
        Card(title: "Sono e despertares", symbol: "moon.zzz", accent: Accent(start: Color(hex: 0x6366F1), end: Color(hex: 0x0EA5E9))) {
            if let report {
                HStack(spacing: 12) {
                    StatTile(title: "Acordou sozinho (24 h)", value: "\(report.darkWakes24h)×", detail: "Despertares rápidos de rede/iCloud",
                             symbol: "moon.stars", accent: .ports, tint: report.darkWakes24h > 60 ? .orange : nil)
                    StatTile(title: "Bateria perdida dormindo", value: report.sleepDrop.map { "\($0)%" } ?? "—",
                             detail: report.sleptHours > 0 ? "Em \(Fmt.number(report.sleptHours, decimals: report.sleptHours < 2 ? 1 : 0)) h de sono fora da tomada" : "Não dormiu fora da tomada em 24 h", symbol: "battery.50percent", accent: .ports)
                    StatTile(title: "Impedindo o sono agora", value: "\(report.relevantBlockers.count)",
                             detail: report.relevantBlockers.first?.process ?? "Nada fora do normal", symbol: "cup.and.saucer", accent: .ports,
                             tint: report.relevantBlockers.isEmpty ? nil : .orange)
                }
                ForEach(report.relevantBlockers) { blocker in
                    Label("\(blocker.process) (há \(blocker.durationText)): \(blocker.explanation)", systemImage: "exclamationmark.circle")
                        .font(.callout)
                }
                if !report.topReasons.isEmpty {
                    Text("Por que acordou: " + report.topReasons.map { "\($0.0) (\($0.1)×)" }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Text("Uma perda de 1% a 5% numa noite é normal. Se for mais, desligue “Despertar para acesso à rede” e Power Nap em Ajustes → Bateria → Opções.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Abrir Ajustes de Bateria") { NSWorkspace.shared.open(URL(string: TriAction.settingsURL["battery"]!)!) }
                    .controlSize(.small)
            } else {
                HStack { ProgressView().controlSize(.small); Text("Lendo o registro de energia…").foregroundStyle(.secondary) }
            }
        }
        .task { report = await SleepReport.read() }
    }
}

// MARK: - Hidden space card (Space check screen)

struct HiddenSpaceCard: View {
    @Binding var selection: Pane
    @State private var hogs: [SpaceHog]?
    @State private var snapshots = 0

    var body: some View {
        Card(title: "Para onde foi o espaço (inclusive “Dados do Sistema”)", symbol: "eye", accent: .disk) {
            if let hogs {
                Text("Os lugares que mais enchem o disco sem aparecer no Finder. Cada um diz o que é e se é seguro mexer.")
                    .font(.callout).foregroundStyle(.secondary)
                let top = hogs.first?.size ?? 1
                ForEach(hogs.prefix(12)) { hog in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(hog.name).font(.callout.weight(.medium))
                            SafetyBadge(safety: hog.safety)
                            Spacer()
                            Text(Fmt.disk(hog.size)).font(.callout.weight(.semibold)).monospacedDigit()
                        }
                        GeometryReader { geo in
                            Capsule().fill(Accent.disk.gradient)
                                .frame(width: max(4, geo.size.width * CGFloat(Double(hog.size) / Double(top))))
                        }.frame(height: 5)
                        HStack(alignment: .top) {
                            Text("\(hog.what) \(hog.advice)").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            if let pane = hog.pane.flatMap(Pane.init(rawValue:)) {
                                Button("Abrir \(pane.title)") { selection = pane }.controlSize(.small)
                            }
                            Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: hog.path)]) } label: {
                                Image(systemName: "folder")
                            }.controlSize(.small).help("Mostrar no Finder")
                        }
                    }
                    .padding(.vertical, 3)
                }
                if snapshots > 0 {
                    Label("\(snapshots) snapshot(s) local(is) do Time Machine também contam como Dados do Sistema; o macOS os apaga sozinho quando precisa de espaço.",
                          systemImage: "clock.arrow.circlepath").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                HStack { ProgressView().controlSize(.small); Text("Medindo pastas escondidas… (leva uns segundos)").foregroundStyle(.secondary) }
            }
        }
        .task {
            async let found = SpaceHog.scan()
            async let snaps = SpaceHog.localSnapshots()
            hogs = await found
            snapshots = await snaps
        }
    }
}
