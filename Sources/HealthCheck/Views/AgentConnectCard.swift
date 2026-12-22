import AppKit
import SwiftUI

/// Shows how to plug HealthCheck into another AI assistant through MCP, with ready-to-copy setup.
struct AgentConnectCard: View {
    @State private var copied: String?

    private var binary: String { Bundle.main.executablePath ?? "/Applications/HealthCheck.app/Contents/MacOS/HealthCheck" }

    private var options: [(id: String, title: String, hint: String, text: String)] {
        [
            ("claude-code", "Claude Code", "Cole no Terminal:",
             "claude mcp add healthcheck -- \"\(binary)\" --mcp"),
            ("json", "Claude Desktop, Cursor e outros", "Cole no arquivo de configuração MCP do app (em \"mcpServers\"):",
             """
             "healthcheck": {
               "command": "\(binary)",
               "args": ["--mcp"]
             }
             """),
        ]
    }

    var body: some View {
        Card(title: "Usar com outro assistente de IA", symbol: "point.3.connected.trianglepath.dotted", accent: .overview) {
            Text("O HealthCheck também fala MCP, o padrão para ligar ferramentas a assistentes de IA. Conectado, teu assistente consegue ver a nota de saúde, a memória, o disco, a temperatura e os apps mais pesados deste Mac.")
                .fixedSize(horizontal: false, vertical: true)
            Label("Só leitura: o assistente não consegue apagar, fechar nem mudar nada pelo HealthCheck.", systemImage: "lock.shield")
                .font(.callout).foregroundStyle(.secondary)
            ForEach(options, id: \.id) { option in
                VStack(alignment: .leading, spacing: 6) {
                    Text(option.title).font(.headline)
                    Text(option.hint).font(.callout).foregroundStyle(.secondary)
                    HStack(alignment: .top) {
                        Text(option.text)
                            .font(.system(.callout, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                        Button(copied == option.id ? "Copiado" : "Copiar") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(option.text, forType: .string)
                            copied = option.id
                        }
                    }
                }
                .padding(.top, 6)
            }
            Text("Funciona melhor com o HealthCheck na pasta Aplicativos, para o caminho não mudar.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
