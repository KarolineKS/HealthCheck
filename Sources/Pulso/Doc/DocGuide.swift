import Foundation

/// Reviewed answers to common macOS questions, used while the Doc's model isn't installed.
enum DocGuide {
    static let fallback = "Ainda não tenho uma resposta verificada pra essa pergunta. Posso explicar bateria, armazenamento, memória, janelas, rede, capturas ou backups."

    private static let entries: [(terms: [String], text: String)] = [
        (["pouca energia", "low power", "baixo consumo", "economia de energia", "modo economico"],
         "O Modo Pouca Energia reduz a energia usada pelo Mac e pode limitar desempenho para fazer a bateria durar mais. Veja as opções em Ajustes do Sistema → Bateria; elas dependem do modelo e da versão do macOS."),
        (["capacidade maxima", "saude da bateria", "ciclos da bateria", "battery health", "battery cycle"],
         "A capacidade máxima compara o que a bateria armazena hoje com a capacidade quando era nova. É diferente da carga de agora. No macOS, veja Ajustes do Sistema → Bateria → Saúde da Bateria; o Relatório do Sistema, em Alimentação, também mostra ciclos quando disponíveis."),
        (["print", "captura", "gravar tela", "screenshot", "screen shot", "screen recording", "foto da tela", "foto so de um pedaco"],
         "⌘⇧3 captura a tela inteira; ⌘⇧4 seleciona uma área. Use ⌘⇧5 → Opções para ver ou escolher onde salvar. Esses atalhos não organizam arquivos que já existem."),
        (["dados do sistema", "espaco disponivel", "disco cheio", "armazenamento", "purgeable", "disk full", "mac sem espaco"],
         "Ajustes do Sistema → Geral → Armazenamento separa o uso por categoria. ‘Dados do Sistema’ é uma categoria ampla, não uma pasta única que seja seguro apagar. Espaço disponível pode incluir dados que o macOS consegue liberar."),
        (["icloud", "remover download", "baixar agora", "nuvem", "only in the cloud"],
         "No Finder, com iCloud Drive, itens só na nuvem precisam baixar pra abrir offline. Quando um arquivo já está sincronizado e a opção aparece, Remover Download tira a cópia local, ao contrário de mover o arquivo para a Lixeira."),
        (["swap", "pressao de memoria", "memory pressure", "ram cheia", "memoria virtual"],
         "Pressão de memória é um indicador de como o macOS está atendendo à demanda de RAM; ela considera, entre outros fatores, troca com o disco. Swap é espaço do disco usado para memória virtual. RAM cheia ou swap isoladamente não identificam o app que causou lentidão."),
        (["mission control", "mission", "janelas abertas", "todas as janelas", "spaces", "espacos", "window manager", "minimizada"],
         "Mission Control reúne as janelas e os Espaços. Use Control + seta para cima ou o atalho do trackpad, se estiver configurado. Memória é medida por processo: duas janelas do mesmo app não têm, necessariamente, um total de RAM separável pelo macOS."),
        (["impacto energetico", "impacto de energia", "energia por app", "gasta bateria", "power per app", "energy impact", "consumo por app"],
         "Em Monitor de Atividade → Energia, Impacto Energético é uma medida relativa por app, não watts da bateria. O consumo total também inclui tela e componentes compartilhados."),
        (["uso de cpu", "cpu alta", "cpu acima", "100% cpu", "processador", "processos cpu"],
         "Na lista de processos, uso de CPU pode ultrapassar 100% porque 100% corresponde a um núcleo ocupado. Uma leitura alta isolada é uma pista; compare a atividade por um intervalo antes de atribuir lentidão a um app."),
        (["pressao termica", "temperatura", "ventoinha", "thermal", "fan", "superaquec"],
         "Pressão térmica é um sinal do macOS sobre a condição térmica do sistema, não um número em °C. Temperaturas dependem do sensor: CPU, GPU e bateria podem mostrar valores diferentes."),
        (["localhost", "porta", "pid", "tcp", "udp", "conexao", "firewall", "rede"],
         "Uma porta de escuta indica um processo pronto para receber tráfego. Um endereço localhost é acessível só no próprio Mac. Escutar fora do localhost não comprova acesso externo, que também depende da rede e do firewall."),
        (["time machine", "backup", "copia de seguranca", "restaurar"],
         "O Time Machine cria backups que permitem recuperar arquivos e versões anteriores. As opções ficam em Ajustes do Sistema → Geral → Time Machine. Uma cópia sincronizada no iCloud não substitui um histórico de backup."),
    ]

    /// The entry whose terms match best; nothing when two subjects are too close to call.
    static func answer(_ question: String) -> String {
        let folded = DocTopic.fold(question)
        let hits = entries.map { entry in (entry.terms.filter(folded.contains).map(\.count).max() ?? 0, entry.text) }
            .filter { $0.0 > 0 }.sorted { $0.0 > $1.0 }
        guard let best = hits.first, hits.count == 1 || best.0 - hits[1].0 >= 3 else { return fallback }
        return best.1
    }
}
