import SwiftUI
import AppKit
import ServiceManagement
import UniformTypeIdentifiers

struct StartupItemsView: View {
    @State private var items: [StartupItem] = []
    @State private var registrations: [StartupControl.BackgroundRegistration]?
    @State private var apps: [StartupControl.LoginApp]?
    @State private var authorizedRead = false
    @State private var loading = false
    @State private var busy = false
    @State private var message: String?
    @State private var pending: Change?
    @State private var filter = ""
    @State private var showLegacy = false

    private struct Change {
        let app: StartupControl.LoginApp
        let enabled: Bool
    }

    var body: some View {
        Page("Itens de início", subtitle: "Separe os apps que abrem ao entrar dos serviços que atuam sem janela.",
             symbol: "power", accent: .processes) {
            HStack(spacing: 8) {
                Button { Task { await load() } } label: { Label("Atualizar", systemImage: "arrow.clockwise") }
                    .disabled(loading || busy)
                settingsButton
            }
        } content: {
            if let message { Banner(text: message, symbol: "info.circle", color: .accentColor) { self.message = nil } }
            loginAppsCard
            registrationsCard
            legacyCard
        }
        .task { await load() }
        .alert(pending?.enabled == true ? "Abrir ao iniciar a sessão?" : "Remover da abertura automática?",
               isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
               presenting: pending) { change in
            Button("Confirmar") { setApp(change) }
            Button("Cancelar", role: .cancel) {}
        } message: { change in
            Text(change.enabled
                 ? "\(change.app.name) será adicionado à lista da tua sessão. O app não será aberto agora."
                 : "\(change.app.name) será removido dessa lista. Ele não será encerrado agora; registros próprios do app continuam sob controle do macOS.")
        }
    }

    private var settingsButton: some View {
        Button {
            SMAppService.openSystemSettingsLoginItems()
        } label: {
            Label("Abrir Ajustes", systemImage: "gear")
        }
        .help("Geral → Itens de Início e Extensões")
    }

    private var loginAppsCard: some View {
        Card(title: "Abrir ao iniciar a sessão", symbol: "macwindow.on.rectangle", accent: .processes) {
            Text("Aqui tu adicionas ou removes apps da lista de abertura da tua sessão. Isso não interfere nas extensões nem em tarefas de segundo plano.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let apps {
                if apps.isEmpty {
                    Text("Nenhum app encontrado nesta lista da sessão. Ainda pode haver registros do próprio app, listados abaixo.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                ForEach(apps) { app in
                    let manageable = StartupControl.canManageApp(app.path)
                    HStack(spacing: 10) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 26, height: 26)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.name).font(.callout.weight(.medium))
                            Text(app.enabled ? "Registrado na sessão" : "Removido por aqui")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if manageable {
                            Toggle("Abrir \(app.name) ao iniciar", isOn: Binding(get: { app.enabled }, set: {
                                pending = .init(app: app, enabled: $0)
                            }))
                            .toggleStyle(.switch).labelsHidden().disabled(loading || busy)
                        } else {
                            Pill(text: "Gerenciar nos Ajustes", color: .secondary, symbol: "lock")
                        }
                    }
                    .padding(.vertical, 2)
                }
                Button(action: addApp) { Label("Adicionar app…", systemImage: "plus") }.disabled(loading || busy)
            } else if loading && authorizedRead {
                ProgressView("Lendo a tua sessão…").controlSize(.small)
            } else {
                Text(authorizedRead
                     ? "Não consegui ler a lista. Verifica a permissão de Automação ou gerencia direto nos Ajustes."
                     : "Carrega a lista para gerenciar por aqui. O macOS pode pedir permissão para o Sinal Vital consultar os Eventos do Sistema.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(authorizedRead ? "Tentar de novo" : "Ler minha lista") {
                        authorizedRead = true
                        Task { await load() }
                    }
                    .disabled(loading || busy)
                    settingsButton
                }
            }
        }
    }

    private var registrationsCard: some View {
        Card(title: "Registros do macOS e segundo plano", symbol: "gearshape.2", accent: .processes) {
            Text("Um registro permitido não quer dizer que o app está rodando agora. Ele pode ser um atualizador, backup ou VPN. O macOS gerencia essas permissões; não desligamos serviços nem pedimos senha de administrador.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let registrations {
                TextField("Buscar app, desenvolvedor ou tipo", text: $filter)
                    .textFieldStyle(.roundedBorder).frame(maxWidth: 320)
                let results = registrations.filter { item in
                    filter.isEmpty || [item.name, item.developer ?? "", item.kind.rawValue]
                        .contains { $0.localizedCaseInsensitiveContains(filter) }
                }
                if results.isEmpty {
                    Text(filter.isEmpty ? "Nenhum registro identificado na leitura." : "Nenhum resultado para esta busca.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                ForEach(results) { item in
                    HStack(spacing: 10) {
                        Image(systemName: item.kind == .mainApp ? "macwindow" : "gearshape").foregroundStyle(.secondary).frame(width: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name).font(.callout.weight(.medium)).lineLimit(1)
                            Text([item.kind.rawValue, item.developer, item.shared ? "Compartilhado" : nil].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Spacer(minLength: 6)
                        Pill(text: item.status.rawValue, color: item.status == .registered ? .green : .secondary)
                    }
                }
            } else if loading {
                ProgressView("Lendo registros do macOS…").controlSize(.small)
            } else {
                Text("O macOS não forneceu uma leitura reconhecível. Isso não significa que a lista está vazia.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            settingsButton
            Text("Os Ajustes do Sistema mostram a lista oficial. Apps também podem reabrir pela função de restaurar janelas, que não faz parte dos itens de início.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var legacyCard: some View {
        Card(title: "Serviços encontrados em pastas tradicionais", symbol: "folder.badge.gearshape", accent: .processes) {
            DisclosureGroup(isExpanded: $showLegacy) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(items) { item in
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.vendor + " · " + item.label).font(.callout.weight(.medium))
                                Text(item.scope.rawValue + (item.running && item.scope != .system ? " · Em execução na sessão" : " · Execução não confirmada"))
                                    .font(.caption).foregroundStyle(.secondary)
                                if item.problem != nil {
                                    Text("Há algo para revisar nesta configuração; não significa que seja seguro apagar.")
                                        .font(.caption).foregroundStyle(.secondary)
                                } else if let caution = StartupControl.caution(for: item) {
                                    Text(caution).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 6)
                        }
                    }
                }
                .padding(.top, 8)
            } label: {
                Text(items.isEmpty ? "Inspeção complementar, só leitura" : "Ver \(items.count) configurações encontradas").font(.callout)
            }
            Text("Ter um arquivo de configuração não confirma que ele inicia com o Mac. Esta lista pode repetir registros do painel acima e não tem ações de remoção.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func setApp(_ change: Change) {
        busy = true
        Task {
            if let error = await StartupControl.setLoginApp(change.app, enabled: change.enabled) {
                message = error
            } else {
                message = change.enabled ? "Abertura na sessão confirmada para \(change.app.name)." : "\(change.app.name) foi removido da lista da sessão."
            }
            apps = await StartupControl.loginApps()
            busy = false
        }
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Revisar"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard StartupControl.canManageApp(url.path) else {
            message = "Escolhe um aplicativo instalado em disco local."
            return
        }
        pending = .init(app: .init(name: url.deletingPathExtension().lastPathComponent, path: url.path, enabled: false), enabled: true)
    }

    private func load() async {
        guard !loading, !busy else { return }
        loading = true
        defer { loading = false }
        async let legacy = StartupItem.scan()
        async let registered = StartupControl.backgroundRegistrations()
        if authorizedRead { apps = await StartupControl.loginApps() }
        registrations = await registered
        items = await legacy
    }
}
