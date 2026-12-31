import AppKit
import SwiftUI

/// "Apps abertos": what is open, what it costs, and what is running with no window at all.
struct WindowsView: View {
    @Environment(ProcessStore.self) private var processes
    @State private var apps: [OpenApp] = []
    @State private var loading = false
    @State private var pendingQuit: OpenApp?
    @State private var message: String?

    struct OpenApp: Identifiable {
        let pid: Int32
        let name: String
        let icon: NSImage?
        let bundlePath: String
        let launched: Date?
        let windows: Int
        let memory: Int64
        let cpu: Double
        let isHidden: Bool
        var id: Int32 { pid }
    }

    private var withoutWindows: [OpenApp] { apps.filter { $0.windows == 0 && $0.name != "Finder" && $0.pid != getpid() }.sorted { $0.memory > $1.memory } }
    private var withWindows: [OpenApp] { apps.filter { $0.windows > 0 }.sorted { $0.memory > $1.memory } }

    var body: some View {
        Page("Apps abertos", subtitle: "O que está aberto agora, quanto cada app custa e o que roda sem nenhuma janela.",
             symbol: "macwindow.on.rectangle", accent: .processes) {
            HStack {
                if loading { ProgressView().controlSize(.small) }
                Button { Task { await load() } } label: { Label("Atualizar", systemImage: "arrow.clockwise") }.disabled(loading)
            }
        } content: {
            if let message { Banner(text: message, symbol: "checkmark.circle", color: .green) { self.message = nil } }
            HStack(spacing: 12) {
                StatTile(title: "Apps abertos", value: "\(apps.count)", detail: "\(withoutWindows.count) sem nenhuma janela",
                         symbol: "app.badge", accent: .processes)
                StatTile(title: "Janelas", value: "\(apps.reduce(0) { $0 + $1.windows })", detail: "Em todos os espaços, com minimizadas",
                         symbol: "macwindow", accent: .processes)
                StatTile(title: "RAM desses apps", value: Fmt.memory(apps.reduce(Int64(0)) { $0 + $1.memory }),
                         detail: "Somando todos os processos de cada um", symbol: "memorychip", accent: .memory)
            }

            let idle = withoutWindows.filter { $0.memory > 50_000_000 }
            if !idle.isEmpty {
                Card(title: "Abertos sem nenhuma janela", symbol: "eye.slash", accent: .cleanup) {
                    Text("Estes apps continuam rodando e ocupando memória mesmo sem janela aberta (fechar a janela no Mac nem sempre fecha o app). Encerrar os que tu não está usando libera **\(Fmt.memory(idle.reduce(Int64(0)) { $0 + $1.memory }))**.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    ForEach(idle) { row($0) }
                }
            }

            Card(title: "Com janelas abertas", symbol: "macwindow.on.rectangle", accent: .processes) {
                if apps.isEmpty && loading {
                    ProgressView("Lendo os apps…").controlSize(.small)
                } else if withWindows.isEmpty {
                    Text("Nenhum app com janela aberta.").font(.callout).foregroundStyle(.secondary)
                } else {
                    let top = Double(max(1, withWindows.first?.memory ?? 1))
                    ForEach(withWindows) { app in row(app, barFraction: Double(app.memory) / top) }
                }
                Text("Memória e CPU somam todos os processos de cada app (no Chrome, cada aba é um processo). Não lemos títulos nem conteúdo das janelas.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .task { await load() }
        .confirmationDialog("Encerrar \(pendingQuit?.name ?? "")?", isPresented: Binding(get: { pendingQuit != nil }, set: { if !$0 { pendingQuit = nil } })) {
            Button("Encerrar", role: .destructive) { if let app = pendingQuit { quit(app) } }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("O app fecha como se tu usasse ⌘Q: se tiver algo sem salvar, ele pergunta antes.")
        }
    }

    private func row(_ app: OpenApp, barFraction: Double? = nil) -> some View {
        HStack(spacing: 12) {
            if let icon = app.icon { Image(nsImage: icon).resizable().frame(width: 28, height: 28) }
            else { Image(systemName: "app").frame(width: 28, height: 28) }
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name).font(.callout.weight(.medium)).lineLimit(1)
                Text(detail(app)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(width: 230, alignment: .leading)
            if let barFraction {
                GeometryReader { geo in
                    Capsule().fill(Accent.memory.gradient).frame(width: max(4, geo.size.width * barFraction))
                        .frame(maxHeight: .infinity)
                }
                .frame(height: 6)
            } else {
                Spacer()
            }
            Text(Fmt.memory(app.memory)).font(.callout.weight(.semibold)).monospacedDigit().frame(width: 80, alignment: .trailing)
            Text("\(Int(app.cpu))% CPU").font(.caption).foregroundStyle(.secondary).monospacedDigit().frame(width: 70, alignment: .trailing)
            Button("Mostrar") { show(app) }.controlSize(.small).disabled(app.pid == ProcessInfo.processInfo.processIdentifier)
            Button("Encerrar") { pendingQuit = app }.controlSize(.small)
                .disabled(app.pid == ProcessInfo.processInfo.processIdentifier || app.name == "Finder")
        }
        .padding(.vertical, 3)
    }

    private func detail(_ app: OpenApp) -> String {
        var parts: [String] = []
        parts.append(app.windows == 0 ? "sem janela" : app.windows == 1 ? "1 janela" : "\(app.windows) janelas")
        if app.isHidden { parts.append("oculto") }
        if let launched = app.launched { parts.append("aberto há \(Fmt.duration(since: launched))") }
        return parts.joined(separator: " · ")
    }

    private func show(_ app: OpenApp) {
        guard let running = NSRunningApplication(processIdentifier: app.pid) else { return }
        running.unhide()
        running.activate()
    }

    private func quit(_ app: OpenApp) {
        guard let running = NSRunningApplication(processIdentifier: app.pid) else { return }
        message = running.terminate() ? "Pedi para \(app.name) encerrar. Se ele tiver algo sem salvar, vai perguntar." : "\(app.name) não aceitou encerrar."
        Task { try? await Task.sleep(for: .seconds(2)); await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        let pids = Set(running.map(\.processIdentifier))
        let counts = await Task.detached(priority: .utility) { WindowInventory.scanAllSpaces(appPIDs: pids) }.value ?? [:]
        let all = processes.processes
        apps = running.compactMap { app -> OpenApp? in
            let bundle = app.bundleURL?.path ?? ""
            let members = all.filter { $0.pid == app.processIdentifier || (!bundle.isEmpty && $0.path.hasPrefix(bundle + "/")) }
            return OpenApp(pid: app.processIdentifier, name: app.localizedName ?? "App", icon: app.icon, bundlePath: bundle,
                           launched: app.launchDate, windows: counts[app.processIdentifier] ?? 0,
                           memory: members.reduce(Int64(0)) { $0 + $1.memory }, cpu: members.reduce(0) { $0 + $1.cpu },
                           isHidden: app.isHidden)
        }
    }
}
