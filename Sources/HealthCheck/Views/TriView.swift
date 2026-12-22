import AppKit
import SwiftUI

/// The conversation lives outside the screen, so it's still there when the person comes back from the screen the Doc
/// sent them to. Only in memory: closing the app forgets it.
@Observable @MainActor
final class DocConversation {
    static let shared = DocConversation()

    struct Reply {
        var text: String
        var source: String
        var pane: Pane?
        var streaming = false
        var actions: [TriAction] = []
        var suggestions: [String] = []
        var facts: [String] = []
        var requestID: String?
        var stopped = false
        var started = Date()
        var seconds: Double?
        /// What the app itself concluded from the readings, shown above the model's text.
        var verdict: String?
        var removed = 0
    }
    struct Entry: Identifiable {
        let id = UUID()
        let question: String
        var reply: Reply
    }

    var entries: [Entry] = []
    var lastConcreteTopic: TriTopic?
    /// A suggestion the person went to carry out on another screen.
    var tracked: DocFollowUp?

    func add(_ question: String, _ reply: Reply) {
        entries.append(Entry(question: question, reply: reply))
        if entries.count > 24 { entries.removeFirst(entries.count - 24) }
    }

    func clear() { entries.removeAll(); tracked = nil }

    // MARK: Following up

    func reading(_ system: SystemMonitor) -> DocFollowUp.Reading {
        .init(diskFree: system.disk.free, memoryUsed: Int64(clamping: system.memory.used), pressure: system.memory.pressure)
    }

    /// Runs after an action from an answer: waits for it to take effect, measures and tells the result.
    func follow(_ step: DocFollowUp, docker: DockerStore) {
        guard let metric = DocFollowUp.metric(for: step.action) else { return }
        add("", Reply(text: "", source: "Medindo de novo…", streaming: true))
        let id = entries.last!.id
        Task {
            let report: DocFollowUp.Report
            switch metric {
            case .disk:
                try? await Task.sleep(for: .seconds(3))
                report = await diskReport(step)
            case .memory:
                guard case .quitApp(let name) = step.action else { return }
                let closed = await wait(seconds: 30) { AppMatch.running(named: name).isEmpty }
                if closed { try? await Task.sleep(for: .seconds(4)) }
                let memory = MemoryReader.read()
                report = step.memoryReport(after: .init(memoryUsed: Int64(clamping: memory.used), pressure: memory.pressure), closed: closed)
            case .docker:
                report = DocFollowUp.dockerReport(running: await wait(seconds: 120, every: 5) {
                    await docker.refresh()
                    if case .running = docker.status { return true }
                    return false
                })
            }
            guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
            entries[index].reply = Self.reply(report)
        }
    }

    /// Back in the conversation after acting on another screen: tells the result only if something changed.
    func reportTracked() {
        guard let step = tracked, DocFollowUp.happensElsewhere(step.action) else { return }
        guard Date().timeIntervalSince(step.date) < 2 * 3600 else { tracked = nil; return }
        Task {
            let now = await DiskReader.readInBackground()
            guard tracked == step, now.total > 0, abs(now.free - step.before.diskFree) >= DocFollowUp.noise * 3 else { return }
            tracked = nil
            add("", Self.reply(await diskReport(step)))
        }
    }

    private func diskReport(_ step: DocFollowUp) async -> DocFollowUp.Report {
        let disk = await DiskReader.readInBackground()
        return step.diskReport(after: .init(diskFree: disk.free), level: AttentionRules.diskLevel(capacity: disk.total, free: disk.free))
    }

    private func wait(seconds: Double, every step: Double = 1, until done: () async -> Bool) async -> Bool {
        let limit = Date().addingTimeInterval(seconds)
        while Date() < limit {
            if await done() { return true }
            try? await Task.sleep(for: .seconds(step))
        }
        return false
    }

    private static func reply(_ report: DocFollowUp.Report) -> Reply {
        Reply(text: report.text, source: "Medido de novo depois da ação", actions: report.next.map { [$0] } ?? [])
    }
}

struct TriView: View {
    @Binding var selection: Pane
    @Environment(SystemMonitor.self) private var system
    @Environment(PortStore.self) private var ports
    @Environment(ProcessStore.self) private var processes
    @Environment(DockerStore.self) private var docker
    @Environment(CleanupStore.self) private var cleanup
    @State private var brain = TriBrain.shared
    @State private var checkup = CheckupStore.shared
    @State private var inbox = TriInbox.shared
    @State private var input = ""
    @State private var pending: String?
    @State private var talk = DocConversation.shared
    @FocusState private var inputFocused: Bool

    private struct Starter: Hashable { let symbol: String; let title: String; let question: String }
    private let starters = [
        Starter(symbol: "internaldrive", title: "Liberar espaço", question: "Como posso liberar espaço no meu Mac?"),
        Starter(symbol: "tortoise", title: "Mac lento", question: "Por que meu Mac está lento agora?"),
        Starter(symbol: "moon.zzz", title: "Bateria de noite", question: "Por que a bateria descarrega com o Mac dormindo?"),
        Starter(symbol: "shippingbox", title: "Docker pesado", question: "Quanto o Docker ocupa e como deixo ele mais leve?"),
        Starter(symbol: "power", title: "Abre sozinho", question: "O que abre sozinho com meu Mac e o que dá para tirar?"),
        Starter(symbol: "photo.on.rectangle", title: "Meus prints", question: "Cadê meus prints de hoje?"),
        Starter(symbol: "flame", title: "Mac quente", question: "Por que meu Mac está esquentando?"),
        Starter(symbol: "questionmark.app", title: "Processo estranho", question: "Que processo é esse usando mais CPU?"),
    ]

    private var isStreaming: Bool { talk.entries.last?.reply.streaming == true || pending != nil }
    private var context: CheckupStore.Context { .init(system: system, processes: processes, docker: docker, cleanup: cleanup) }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if talk.entries.isEmpty && pending == nil {
                            hero
                            if !brain.isInstalled { Card { DocInstallCard() } }
                            checkupStrip
                            startersGrid
                        } else {
                            compactHeader
                        }
                        ForEach(talk.entries) { entry in
                            VStack(alignment: .leading, spacing: 10) {
                                if !entry.question.isEmpty { questionBubble(entry.question) }
                                replyCard(entry)
                            }.id(entry.id)
                        }
                        if let pending {
                            questionBubble(pending)
                            HStack(spacing: 9) {
                                ProgressView().controlSize(.small)
                                Text("Doc está consultando…").font(.callout).foregroundStyle(.secondary)
                            }
                        }
                        Color.clear.frame(height: 1).id("tri-bottom")
                    }
                    .padding(.horizontal, 26).padding(.vertical, 22)
                    .frame(maxWidth: 900).frame(maxWidth: .infinity)
                }
                .onChange(of: talk.entries.count) { _, _ in scrollDown(proxy) }
                .onChange(of: talk.entries.last?.reply.text.count ?? 0) { _, _ in proxy.scrollTo("tri-bottom", anchor: .bottom) }
            }
            composer
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            brain.warmUp()
            checkup.runIfStale(context)
            inputFocused = true
            talk.reportTracked()
            consumeInbox()
        }
        .onChange(of: inbox.pending) { _, _ in consumeInbox() }
        .onChange(of: inbox.draft) { _, draft in if let draft { input = draft } }
        .onChange(of: isStreaming, initial: true) { _, streaming in inbox.answering = streaming }
    }

    private func scrollDown(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.24)) { proxy.scrollTo("tri-bottom", anchor: .bottom) }
    }

    private func consumeInbox() {
        guard let question = inbox.pending else { return }
        inbox.pending = nil
        submit(question)
    }

    // MARK: Empty state

    private var hero: some View {
        HStack(spacing: 18) {
            DocMascot().frame(width: 78, height: 78).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text("Oi, eu sou o Doc!").font(.system(size: 26, weight: .semibold))
                Text("Pergunta do teu jeito, até com erro de digitação. Eu leio o que o HealthCheck mede agora (disco, memória, bateria, sono, Docker, o que abre com o Mac) e te digo o que fazer, com botões para resolver.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                modelStatus.padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .padding(20).frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(colors: [Color(hex: 0x66B38B).opacity(0.18), Color(hex: 0x0EA5E9).opacity(0.08)],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var compactHeader: some View {
        HStack(spacing: 10) {
            DocMascot().frame(width: 28, height: 28)
            Text("Doc").font(.title3.weight(.semibold))
            modelStatus
            Spacer()
            Button { talk.clear() } label: { Label("Nova conversa", systemImage: "square.and.pencil") }
                .buttonStyle(.borderless).disabled(isStreaming)
        }
    }

    @ViewBuilder private var modelStatus: some View {
        HStack(spacing: 5) {
            switch brain.state {
            case .loading: ProgressView().controlSize(.mini); Text("Acordando o modelo…")
            case .ready: Circle().fill(.green).frame(width: 7, height: 7); Text("IA local pronta · nada sai do teu Mac")
            case .notInstalled: Image(systemName: "arrow.down.circle"); Text("Ainda não instalado · por enquanto, respostas básicas")
            case .unavailable(let reason): Image(systemName: "exclamationmark.triangle"); Text("Respostas básicas. \(reason)")
            case .idle where brain.isShortOfMemory:
                Image(systemName: "memorychip"); Text("Memória no limite: respostas básicas até liberar. Fecha algum app pesado e pergunta de novo.")
            case .idle: Image(systemName: "lock.shield"); Text("Roda só neste Mac")
            }
        }
        .font(.caption).foregroundStyle(.secondary)
    }

    @ViewBuilder private var checkupStrip: some View {
        if checkup.lastRun != nil || checkup.isRunning {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("O que eu já notei no teu Mac", systemImage: "stethoscope").font(.headline)
                    Spacer()
                    if checkup.isRunning { ProgressView().controlSize(.mini) }
                    if checkup.lastRun != nil {
                        Text("Nota \(checkup.score)/100").font(.caption.weight(.semibold)).monospacedDigit()
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(.quaternary, in: Capsule())
                        Button("Ver diagnóstico") { selection = .checkup }.buttonStyle(.link).font(.caption)
                    }
                }
                ForEach(checkup.problems.prefix(3)) { finding in
                    Button { submit("Me explica isto e como resolver: \(finding.title)") } label: {
                        HStack(spacing: 10) {
                            Image(systemName: finding.symbol)
                                .foregroundStyle(finding.level >= .warning ? Color.orange : Color.blue).frame(width: 20)
                            Text(finding.title).font(.callout).foregroundStyle(.primary).multilineTextAlignment(.leading)
                            Spacer()
                            Text("Perguntar").font(.caption).foregroundStyle(.secondary)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                        .padding(10).contentShape(Rectangle())
                        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }
                if checkup.lastRun != nil && checkup.problems.isEmpty {
                    Label("Nada preocupante agora.", systemImage: "checkmark.seal").font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var startersGrid: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Ou começa por aqui").font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(starters, id: \.self) { starter in
                    Button { submit(starter.question) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: starter.symbol).font(.body.weight(.medium))
                                .foregroundStyle(Accent.overview.gradient).frame(width: 22)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(starter.title).font(.callout.weight(.semibold))
                                Text(starter.question).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(11).frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
                        .contentShape(Rectangle())
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: Composer

    private var composer: some View {
        VStack(spacing: 6) {
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Pergunta algo sobre teu Mac…", text: $input, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...5)
                    .focused($inputFocused)
                    .onSubmit { submit(input) }
                    .demoAnchor("docInput")
                    .padding(.vertical, 9).padding(.horizontal, 12)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(inputFocused ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.12)))
                if talk.entries.last?.reply.streaming == true {
                    Button { stop() } label: {
                        Image(systemName: "stop.circle.fill").font(.system(size: 26))
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Parar a resposta")
                    .keyboardShortcut(".", modifiers: .command)
                } else {
                    Button { submit(input) } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.system(size: 26))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Color.secondary : Color.accentColor)
                    .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isStreaming)
                    .help("Enviar (Return)")
                }
            }
            Text("O Doc só sugere: nada é apagado ou fechado sem tu clicar e confirmar. Depois de cada ação, ele mede de novo e conta o resultado. A conversa não é salva.")
                .font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 26).padding(.top, 10).padding(.bottom, 12)
        .frame(maxWidth: 900).frame(maxWidth: .infinity)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    // MARK: Messages

    private func questionBubble(_ text: String) -> some View {
        HStack {
            Spacer(minLength: 60)
            Text(text).font(.callout).textSelection(.enabled)
                .padding(.vertical, 9).padding(.horizontal, 13)
                .foregroundStyle(.white)
                .background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        }
    }

    private func replyCard(_ entry: DocConversation.Entry) -> some View {
        let reply = entry.reply
        return VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                DocMascot().frame(width: 24, height: 24).accessibilityHidden(true)
                Text("Doc").font(.callout.weight(.semibold))
                Text(reply.source).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let seconds = reply.seconds {
                    Text("\(Fmt.number(seconds, decimals: 1)) s").font(.caption2).foregroundStyle(.tertiary).monospacedDigit()
                }
                if !reply.streaming && !reply.text.isEmpty {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(reply.text, forType: .string)
                    } label: { Image(systemName: "doc.on.doc") }
                    .buttonStyle(.borderless).help("Copiar resposta")
                }
            }
            if let verdict = reply.verdict {
                Label { Text(verdict).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "checkmark.shield") }
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                    .help("Conclusão calculada pelo HealthCheck a partir das leituras, sem a IA.")
            }
            if reply.text.isEmpty && reply.streaming {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Lendo o teu Mac…").foregroundStyle(.secondary) }
                    .font(.callout)
            } else {
                Text(rendered(reply.text + (reply.streaming ? " ▍" : "")))
                    .font(.system(size: 13.5)).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            if reply.stopped {
                Label("Resposta interrompida", systemImage: "stop.circle").font(.caption).foregroundStyle(.secondary)
            }
            if reply.removed > 0 {
                Label(reply.removed == 1 ? "Tirei 1 frase que não conferia com as leituras ou não era segura."
                      : "Tirei \(reply.removed) frases que não conferiam com as leituras ou não eram seguras.", systemImage: "checkmark.shield")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !reply.streaming && (reply.pane != nil || !reply.actions.isEmpty) {
                FlowRow(spacing: 6) {
                    ForEach(Array(reply.actions.enumerated()), id: \.offset) { index, action in
                        actionButton(action, prominent: index == 0)
                    }
                    if let pane = reply.pane, !reply.actions.contains(.openPane(pane.rawValue)) {
                        actionButton(.openPane(pane.rawValue), prominent: reply.actions.isEmpty)
                    }
                }
            }
            if !reply.streaming && !reply.facts.isEmpty {
                DisclosureGroup {
                    Text(reply.facts.joined(separator: "\n"))
                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                } label: {
                    Label("O que eu li do teu Mac para responder", systemImage: "eye").font(.caption).foregroundStyle(.secondary)
                }
            }
            if !reply.streaming && !reply.suggestions.isEmpty && entry.id == talk.entries.last?.id {
                FlowRow(spacing: 6) {
                    ForEach(reply.suggestions, id: \.self) { suggestion in
                        Button { submit(suggestion) } label: {
                            Label(suggestion, systemImage: "arrow.turn.down.right").font(.caption)
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(Color.accentColor.opacity(0.1), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(Color.primary.opacity(0.035)))
        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
    }

    /// A button that remembers how the Mac was before, so the Doc can say what the action changed.
    private func actionButton(_ action: TriAction, prominent: Bool) -> some View {
        ActionButton(action: action, selection: $selection, prominent: prominent,
                     onStart: {
                         guard DocFollowUp.metric(for: action) != nil else { return }
                         talk.tracked = DocFollowUp(action: action, before: talk.reading(system), date: Date())
                     },
                     onDone: {
                         guard let step = talk.tracked, step.action == action, !DocFollowUp.happensElsewhere(action) else { return }
                         talk.tracked = nil
                         talk.follow(step, docker: docker)
                     })
    }

    private func rendered(_ raw: String) -> AttributedString {
        // The model sometimes writes a screen's internal id ("**spaceCheck**"); show its real name.
        var text = raw
        for pane in Pane.allCases where pane.rawValue.count > 3 {
            for form in ["**\(pane.rawValue)**", "tela \(pane.rawValue)", "*\(pane.rawValue)*"] where text.contains(form) {
                text = text.replacingOccurrences(of: form, with: form.replacingOccurrences(of: pane.rawValue, with: pane.title))
            }
        }
        for (id, name) in ["analisar_limpeza": "Procurar o que limpar", "esvaziar_lixeira": "Esvaziar a Lixeira",
                           "reiniciar_docker": "Reiniciar o Docker", "fechar_app": "Fechar app"] {
            text = text.replacingOccurrences(of: id, with: name)
        }
        return (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }

    // MARK: Asking

    private func submit(_ value: String) {
        guard !isStreaming else { return }
        let question = String(value.trimmingCharacters(in: .whitespacesAndNewlines).prefix(512))
        guard !question.isEmpty else { return }
        input = ""
        if case .unavailable = brain.state { return answerWithRules(question) }
        brain.isInstalled ? askModel(question) : answerWithRules(question)
    }

    private func stop() {
        guard let index = talk.entries.indices.last, let id = talk.entries[index].reply.requestID else { return }
        brain.cancel(id)
        talk.entries[index].reply.stopped = true
    }

    /// The smart path: real readings + the local model, streamed into the reply card.
    private func askModel(_ question: String) {
        let history = talk.entries.filter { !$0.question.isEmpty }.suffix(3).map { ($0.question, $0.reply.text) }
        talk.entries.append(DocConversation.Entry(question: question, reply: DocConversation.Reply(text: "", source: "Leituras do HealthCheck + IA local", streaming: true)))
        if talk.entries.count > 24 { talk.entries.removeFirst(talk.entries.count - 24) }
        let id = talk.entries.last!.id
        Task {
            let facts = await TriFacts.collect(question: question, system: system, processes: processes,
                                               ports: ports, docker: docker, cleanup: cleanup)
            if let index = talk.entries.firstIndex(where: { $0.id == id }) { 
                talk.entries[index].reply.facts = TriFacts.lines(facts)
                if !DocPrompt.isGreeting(question), !DocPrompt.isDefinition(question) { talk.entries[index].reply.verdict = DocTopic.verdict(facts, question: question) }
            }
            let requestID = await brain.ask(question, facts: facts, history: history) { event in
                guard let index = talk.entries.firstIndex(where: { $0.id == id }) else { return }
                switch event {
                case .delta(let text):
                    talk.entries[index].reply.text += text
                case .done(let answer) where answer.isEmpty:
                    talk.entries.remove(at: index)
                    answerWithRules(question)
                case .done(let answer):
                    var reply = talk.entries[index].reply
                    reply.text = reply.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    reply.pane = answer.pane.flatMap(Pane.init(rawValue:))
                    var seen = Set<TriAction>()
                    reply.actions = answer.actions.compactMap(TriAction.parse).filter { action in
                        // The model can name something that isn't an open app: no button for that.
                        if case .quitApp(let name) = action, AppMatch.running(named: name).isEmpty { return false }
                        return seen.insert(action).inserted
                    }
                    reply.suggestions = answer.suggestions
                    reply.removed = answer.removed
                    reply.streaming = false
                    reply.seconds = Date().timeIntervalSince(reply.started)
                    talk.entries[index].reply = reply
                }
            }
            if let requestID, let index = talk.entries.firstIndex(where: { $0.id == id }) {
                talk.entries[index].reply.requestID = requestID
            } else if requestID == nil {
                talk.entries.removeAll { $0.id == id }
                answerWithRules(question)
            }
        }
    }

    /// Fallback when the model can't run: fixed answers built from the readings.
    private func answerWithRules(_ question: String) {
        let topic = TriTopic.classify(question, previous: talk.lastConcreteTopic)
        if topic != .unsupported && topic != .general { talk.lastConcreteTopic = topic }
        switch topic {
        case .general:
            add(question, DocConversation.Reply(text: DocGuide.answer(question), source: "Guia do macOS"))
        case .prints:
            pending = question
            Task {
                let result = await Task.detached(priority: .utility) { TriRecentScreenshots.scan() }.value
                pending = nil
                let scope = result.inspectedFolders.joined(separator: " e ")
                let text: String
                if result.inspectedFolders.isEmpty {
                    text = "Não consegui ler a Mesa nem a pasta Imagens → Capturas de Tela. Não consigo confirmar onde os prints estão."
                } else if result.captures.isEmpty {
                    text = "Não encontrei arquivos com nome de captura das últimas 24 h em \(scope). Eles podem estar em outra pasta, na área de transferência ou ainda não ter aparecido no iCloud."
                } else {
                    let matching = result.captures.map { capture in
                        let time = capture.modified.formatted(.dateTime.day().month().hour().minute())
                        let cloud = capture.cloudOnly ? " · só no iCloud (não baixado)" : ""
                        return "• \(capture.name) · \(capture.folder) · \(time)\(cloud)"
                    }.joined(separator: "\n")
                    text = "Encontrei estes arquivos recentes em \(scope), do mais novo ao mais antigo:\n\n\(matching)"
                }
                add(question, DocConversation.Reply(text: text, source: "Nomes de arquivos · últimas 24 h"))
            }
        case .windows:
            let pids = Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map(\.processIdentifier))
            pending = question
            Task {
                let values = await Task.detached(priority: .utility) { WindowInventory.scan(appPIDs: pids) }.value
                pending = nil
                let text = values.map { "\($0.values.reduce(0, +)) janela(s) comum(ns) em \($0.count) app(s) nos espaços ativos. Não inclui as minimizadas, ocultas ou de outros espaços; não atribuo memória a uma janela individual." } ?? "O macOS não retornou a lista de janelas nesta consulta."
                add(question, DocConversation.Reply(text: text, source: "Leitura local · macOS", pane: .windows))
            }
        default:
            add(question, grounded(topic))
        }
    }

    private func add(_ question: String, _ reply: DocConversation.Reply) { talk.add(question, reply) }

    private func grounded(_ topic: TriTopic) -> DocConversation.Reply {
        let evidence = "Leituras locais do HealthCheck"
        switch topic {
        case .battery:
            guard let reading = system.battery else {
                return DocConversation.Reply(text: "Não encontrei uma leitura válida da bateria neste momento.", source: evidence, pane: .battery)
            }
            var lines = ["Fonte: \(reading.source.label)."]
            if let charge = reading.charge { lines.append("Carga atual: \(Fmt.percent(charge)). Isso não é saúde da bateria.") }
            if let condition = reading.health { lines.append("Condição informada pelo macOS: \(condition).") }
            if let capacity = reading.maximumCapacityPercent { lines.append("Capacidade máxima: \(capacity)% da capacidade original.") }
            if let cycles = reading.cycleCount { lines.append("Ciclos de carga: \(cycles).") }
            if reading.health == nil && reading.maximumCapacityPercent == nil && reading.cycleCount == nil {
                lines.append("Saúde e ciclos ainda não foram confirmados nesta leitura.")
            }
            if let watts = reading.dischargeWatts {
                lines.append("Descarga estimada do Mac inteiro: \(watts.formatted(.number.precision(.fractionLength(1)))) W. Não é o consumo de um app específico.")
            }
            lines.append("Pra comparar apps, vê Bateria → Energia de CPU por app. Essa estimativa não inclui tela, GPU nem todos os processos auxiliares.")
            return DocConversation.Reply(text: lines.joined(separator: "\n"), source: evidence, pane: .battery)
        case .temperature:
            var lines = ["Pressão térmica do macOS: \(system.thermal.label)."]
            if let reading = system.cpuTemperature,
               ProcessInfo.processInfo.systemUptime - reading.sampledAt <= CPUTemperatureReader.staleAfter {
                if let p = reading.performance { lines.append("Desempenho: \(p.maximum.formatted(.number.precision(.fractionLength(1)))) °C no mais quente dos \(p.count) sensores lidos.") }
                if let e = reading.efficiency { lines.append("Eficiência: \(e.maximum.formatted(.number.precision(.fractionLength(1)))) °C no mais quente dos \(e.count) sensores lidos.") }
                lines.append("São sensores da CPU, não a temperatura do Mac inteiro.")
            } else { lines.append("Não há uma temperatura em °C confirmada nesta leitura.") }
            return DocConversation.Reply(text: lines.joined(separator: "\n"), source: evidence, pane: .temperature)
        case .memory:
            guard system.memory.used > 0 else {
                return DocConversation.Reply(text: "Não tenho uma leitura de memória válida agora.", source: evidence, pane: .memory)
            }
            var text = "O macOS indica pressão de memória \(system.memory.pressure.label.lowercased()), com \(Fmt.memory(system.memory.used)) em uso e \(Fmt.memory(system.memory.swapUsed)) de swap."
            let largest = processes.processes.filter { $0.isApp && $0.isMine && $0.memory > 0 }.max { $0.memory < $1.memory }
            if let largest {
                text += "\nDos processos principais dos teus apps que consegui medir, \(largest.name) aparece com mais memória: \(Fmt.memory(largest.memory)). Não inclui todos os auxiliares."
            }
            text += "\nRAM ocupada por si só não prova lentidão."
            return DocConversation.Reply(text: text, source: evidence, pane: .memory)
        case .downloads:
            return DocConversation.Reply(text: "No Finder, abre Downloads pela barra lateral. ⌘4 ativa a Galeria pra reconhecer pela miniatura; as setas mudam de arquivo. Na lista, a ordenação por Data de Adição ajuda a achar o último. Se o arquivo não estiver ali, vê o histórico de downloads do navegador: cada app pode usar outro destino.", source: "Orientação do HealthCheck")
        case .changes:
            guard let change = SpaceHistory.shared.change(.day) else {
                return DocConversation.Reply(text: "Ainda não tenho duas medições para comparar. Eu meço as pastas a cada hora com o HealthCheck aberto; daqui a umas 2 horas já consigo dizer o que cresceu.", source: evidence, pane: .spaceCheck)
            }
            let lines = change.lines
            return DocConversation.Reply(text: "**\(lines[0]).**\n\n" + lines.dropFirst().map { "• \($0)" }.joined(separator: "\n"), source: evidence, pane: .spaceCheck)
        case .storageAdvice:
            let disk = system.disk
            let measured = disk.total > 0 && (0...disk.total).contains(disk.free)
            let start = measured ? "O volume que o HealthCheck mediu tem \(Fmt.disk(disk.free)) livres de \(Fmt.disk(disk.total))." : "Ainda não tenho uma leitura válida do espaço livre."
            return DocConversation.Reply(text: """
                \(start)

                1. No HealthCheck, abre Raio-X de espaço → Medir pastas pra ver quais pastas locais estão maiores.
                2. Usa Mostrar no Finder e confere primeiro os arquivos grandes que tu reconhece, como downloads antigos. Se parecer uma cópia, confere onde tá o original.
                3. Depois de qualquer mudança que tu fizer, mede de novo no Raio-X. Arquivos só no iCloud e pastas que o HealthCheck não pôde medir ficam fora do mapa.

                Não recomendo apagar arquivos do sistema, backups ou snapshots pra tentar liberar espaço.
                """, source: measured ? evidence : "Orientação do HealthCheck", pane: .spaceCheck)
        case .disk:
            guard system.disk.total > 0 else {
                return DocConversation.Reply(text: "Não tenho uma leitura de espaço válida agora.", source: evidence, pane: .spaceCheck)
            }
            return DocConversation.Reply(text: "\(Fmt.disk(system.disk.free)) livres de \(Fmt.disk(system.disk.total)) no volume medido. O HealthCheck não remove arquivos por conta própria.", source: evidence, pane: .spaceCheck)
        case .network:
            guard let updated = ports.lastUpdate, Date().timeIntervalSince(updated) < 30 else {
                return DocConversation.Reply(text: "A leitura de portas ainda não está disponível ou não é recente. Confere e atualiza na tela Rede.", source: "Sem leitura recente", pane: .ports)
            }
            return DocConversation.Reply(text: "O HealthCheck detectou \(ports.listening.count) registro(s) de escuta e \(ports.connections.count) conexão(ões) TCP estabelecida(s) no escopo lido. Isso não significa que a porta está acessível pela internet.", source: evidence, pane: .ports)
        case .performance:
            guard system.cpuHistory.count > 1 else {
                return DocConversation.Reply(text: "Ainda não há amostras suficientes para investigar lentidão.", source: evidence, pane: .processes)
            }
            return DocConversation.Reply(text: "CPU total em \(Fmt.percent(system.cpu.total)) e pressão de memória \(system.memory.pressure.label.lowercased()). Uma leitura isolada não diz por que o Mac está lento; na tela Processos dá pra ver se a atividade se sustenta.", source: evidence, pane: .processes)
        case .docker:
            return DocConversation.Reply(text: "A tela Docker separa os resultados confirmados pelo motor dos dados indisponíveis. No HealthCheck, abre Docker; não recomendo limpar volumes com base numa suposição.", source: "Orientação do HealthCheck", pane: .docker)
        case .overview:
            return DocConversation.Reply(text: "Posso consultar saúde e carga da bateria, temperatura dos sensores, memória, espaço livre, portas ou janelas. Escolhe uma dessas coisas e eu te mostro a leitura e o que ela permite concluir.", source: "Doc")
        default:
            return DocConversation.Reply(text: "Não consigo confirmar isso nem executar ações. Tenta uma pergunta sobre o macOS ou pede uma leitura como “Qual é a temperatura do meu Mac?”.", source: "Limite do Doc")
        }
    }
}

/// Doc's face: the little green triangle with eyes and a smile.
struct DocMascot: View {
    var body: some View {
        GeometryReader { geometry in
            let s = min(geometry.size.width, geometry.size.height)
            ZStack {
                Path { path in
                    path.move(to: CGPoint(x: s * 0.50, y: s * 0.10))
                    path.addQuadCurve(to: CGPoint(x: s * 0.62, y: s * 0.19), control: CGPoint(x: s * 0.57, y: s * 0.10))
                    path.addLine(to: CGPoint(x: s * 0.91, y: s * 0.70))
                    path.addQuadCurve(to: CGPoint(x: s * 0.80, y: s * 0.88), control: CGPoint(x: s * 1.00, y: s * 0.87))
                    path.addLine(to: CGPoint(x: s * 0.20, y: s * 0.88))
                    path.addQuadCurve(to: CGPoint(x: s * 0.09, y: s * 0.70), control: CGPoint(x: s * 0.00, y: s * 0.87))
                    path.addLine(to: CGPoint(x: s * 0.38, y: s * 0.19))
                    path.addQuadCurve(to: CGPoint(x: s * 0.50, y: s * 0.10), control: CGPoint(x: s * 0.43, y: s * 0.10))
                    path.closeSubpath()
                }
                .fill(LinearGradient(colors: [Color(hex: 0xD3F5AA), Color(hex: 0x6DBDA0)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                ForEach([0.38, 0.62], id: \.self) { x in
                    Capsule().fill(Color(hex: 0x182C28))
                        .frame(width: s * 0.067, height: s * 0.113)
                        .position(x: s * x, y: s * 0.59)
                }
                Path { path in
                    path.move(to: CGPoint(x: s * 0.467, y: s * 0.702))
                    path.addQuadCurve(to: CGPoint(x: s * 0.533, y: s * 0.702),
                                      control: CGPoint(x: s * 0.5, y: s * 0.752))
                }.stroke(Color(hex: 0x244438), style: StrokeStyle(lineWidth: max(1, s * 0.022), lineCap: .round))
            }
        }
    }
}
