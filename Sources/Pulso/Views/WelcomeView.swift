import SwiftUI

extension Pane {
    /// One plain sentence about what each screen is for, shown on hover in the sidebar and read by VoiceOver.
    var purpose: String {
        switch self {
        case .overview: "Resumo de como o Mac está agora, num olhar só."
        case .tri: "Pergunte qualquer coisa sobre o Mac do teu jeito. O Doc responde com as medições reais."
        case .tips: "O que vale fazer para o Mac ficar rápido e durar mais."
        case .glossary: "O que quer dizer cada palavra técnica que aparece no app."
        case .checkup: "Nota de saúde de 0 a 100 e a lista do que resolver primeiro."
        case .spaceCheck: "O que está ocupando o disco, pasta por pasta."
        case .cleanup: "Libera espaço com segurança: tudo vai para a Lixeira antes."
        case .battery: "Carga, saúde e quanto tempo a bateria ainda aguenta."
        case .windows: "Apps abertos, inclusive os que estão sem janela gastando memória."
        case .apps: "Quanto cada app ocupa, limpeza de cache e backup."
        case .processes: "Tudo que está rodando agora, por trás dos apps."
        case .startup: "O que abre sozinho quando o Mac liga. Dá para desligar o que não precisa."
        case .cpu: "Quanto o processador está trabalhando."
        case .temperature: "Calor do chip, da bateria e das ventoinhas."
        case .memory: "Se a memória está dando conta dos apps abertos."
        case .gpu: "Uso do chip gráfico (vídeo, jogos e IA)."
        case .ports: "Para quem programa: que programas estão recebendo conexões."
        case .docker: "Para quem programa: contêineres, imagens e o espaço que o Docker ocupa."
        }
    }
}

/// First-launch tour: what the app does, that nothing is deleted without asking, and where to start.
struct WelcomeView: View {
    @Binding var selection: Pane
    @Environment(\.dismiss) private var dismiss

    private let steps: [(symbol: String, title: String, text: String)] = [
        ("heart.text.square", "Veja como o Mac está",
         "O Diagnóstico dá uma nota de 0 a 100 e mostra, em português claro, o que resolver primeiro."),
        ("triangle", "Pergunte ao Doc",
         "O Doc é o assistente do app. Pergunte do teu jeito, como “por que o Mac está lento?”. Você baixa uma vez, dentro do app, e ele responde no teu Mac: nada do que ele lê vai para a internet."),
        ("lock.shield", "Nada some sem tu confirmar",
         "Antes de apagar, fechar ou desligar qualquer coisa, o HealthCheck pergunta. O que é apagado vai para a Lixeira e dá para desfazer."),
        ("character.book.closed", "Não entendeu uma palavra?",
         "Passe o mouse sobre os itens da barra lateral para ver para que servem, ou abra o Glossário."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 14) {
                DocMascot().frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Boas-vindas ao HealthCheck").font(.title2.weight(.bold))
                    Text("A saúde do teu Mac, explicada.").foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 16) {
                ForEach(steps, id: \.title) { step in
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: step.symbol)
                            .font(.title2)
                            .foregroundStyle(Color(hex: 0x16A47A))
                            .frame(width: 30)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(step.title).font(.headline)
                            Text(step.text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            Label("Esta é uma versão de testes gratuita. Teu feedback decide o que vem a seguir: use Enviar feedback, no canto de cima da janela.",
                  systemImage: "sparkles")
                .font(.callout)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(hex: 0x16A47A).opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Explorar sozinho") { finish(.overview) }
                Spacer()
                Button("Começar pelo Diagnóstico") { finish(.checkup) }
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.large)
            }
        }
        .padding(28)
        .frame(width: 520)
    }

    private func finish(_ pane: Pane) {
        selection = pane
        dismiss()
    }
}
