import Foundation

/// Plain-language explanations for every technical word the app shows, each pointing to where it appears.
enum Glossary {
    struct Term: Identifiable, Hashable, Sendable {
        let name: String
        let topic: Topic
        let meaning: String
        /// What it means for the person in practice.
        let inPractice: String
        let pane: Pane?
        var id: String { name }
    }

    enum Topic: String, CaseIterable, Sendable {
        case basics = "O básico"
        case memory = "Memória"
        case disk = "Disco e arquivos"
        case heat = "Temperatura e energia"
        case apps = "Apps e processos"
        case developer = "Para quem programa"
        case app = "Do HealthCheck"
    }

    static let terms: [Term] = [
        .init(name: "CPU (processador)", topic: .basics,
              meaning: "A parte do Mac que faz as contas de tudo que está rodando.",
              inPractice: "Picos curtos são normais. Só preocupa se ficar alta por vários minutos com o Mac lento ou quente.", pane: .cpu),
        .init(name: "Núcleos de desempenho e de eficiência", topic: .basics,
              meaning: "Os chips da Apple têm núcleos fortes para trabalho pesado e núcleos econômicos para tarefas leves.",
              inPractice: "O macOS escolhe sozinho qual usar. Tu não precisa fazer nada.", pane: .cpu),
        .init(name: "GPU", topic: .basics,
              meaning: "A parte do chip que desenha a tela, vídeos, jogos e roda IA, como o Doc.",
              inPractice: "Sobe quando tu edita vídeo, joga ou conversa com o Doc. Depois volta.", pane: .gpu),
        .init(name: "Nota de saúde", topic: .app,
              meaning: "Um número de 0 a 100 que resume o diagnóstico: cada problema encontrado tira pontos.",
              inPractice: "Acima de 80 está ótimo. Abaixo de 55, vale resolver o primeiro item da lista.", pane: .checkup),
        .init(name: "Memória (RAM)", topic: .memory,
              meaning: "Onde ficam os apps abertos enquanto tu usa. É rápida e se esvazia quando o Mac desliga.",
              inPractice: "Ver a RAM quase cheia é normal no macOS. O que importa é a pressão de memória.", pane: .memory),
        .init(name: "Pressão de memória", topic: .memory,
              meaning: "Mostra se a RAM está dando conta: normal, apertada ou no limite.",
              inPractice: "Se fica apertada por muito tempo, fecha apps pesados (navegador com muitas abas costuma ser o maior).", pane: .memory),
        .init(name: "Swap", topic: .memory,
              meaning: "Quando a RAM não basta, o Mac guarda parte dela no disco. Funciona, mas é bem mais lento.",
              inPractice: "Alguns GB de swap com o Mac lento indicam falta de RAM: feche apps ou abas.", pane: .memory),
        .init(name: "Memória comprimida", topic: .memory,
              meaning: "O macOS espreme dados pouco usados para caber mais coisa na RAM antes de recorrer ao swap.",
              inPractice: "É um truque do sistema, não um problema.", pane: .memory),
        .init(name: "Disco (SSD)", topic: .disk,
              meaning: "Onde ficam guardados teus arquivos, apps e o sistema, mesmo com o Mac desligado.",
              inPractice: "Deixe pelo menos 20 GB livres: com pouco espaço o Mac pode ficar lento e não conseguir atualizar.", pane: .spaceCheck),
        .init(name: "Espaço livre e disponível", topic: .disk,
              meaning: "Livre é o que está vazio agora. Disponível soma o que o macOS consegue apagar sozinho quando precisar (caches e cópias locais).",
              inPractice: "Por isso o Finder às vezes mostra mais espaço que o HealthCheck.", pane: .spaceCheck),
        .init(name: "Dados do Sistema", topic: .disk,
              meaning: "Nome que o macOS dá para tudo que não se encaixa nas outras categorias: caches, registros, cópias do Time Machine, máquinas virtuais.",
              inPractice: "Não é uma pasta única. O Raio-X mostra o que está pesando de verdade.", pane: .spaceCheck),
        .init(name: "Cache", topic: .disk,
              meaning: "Cópias que os apps guardam para abrir as coisas mais rápido da próxima vez.",
              inPractice: "Pode ir para a Lixeira com o app fechado: ele recria o que precisar. Na primeira abertura pode ficar um pouco mais lento.", pane: .cleanup),
        .init(name: "Lixeira", topic: .disk,
              meaning: "Onde vão os arquivos apagados. Eles ainda ocupam espaço até tu esvaziar.",
              inPractice: "O HealthCheck sempre manda para a Lixeira, para tu poder recuperar.", pane: .cleanup),
        .init(name: "Snapshot local", topic: .disk,
              meaning: "Cópia de segurança temporária que o Time Machine guarda no próprio disco.",
              inPractice: "O macOS apaga sozinho quando precisa de espaço.", pane: .spaceCheck),
        .init(name: "Temperatura do chip", topic: .heat,
              meaning: "O calor medido pelos sensores dentro do processador.",
              inPractice: "Até uns 90 °C é normal sob uso. Acima de 100 °C por muito tempo, o Mac reduz a velocidade para se proteger.", pane: .temperature),
        .init(name: "Redução térmica (throttling)", topic: .heat,
              meaning: "Quando esquenta demais, o macOS diminui a velocidade do chip para esfriar.",
              inPractice: "O Mac fica lento. Deixe as saídas de ar livres e feche o que está pesado.", pane: .temperature),
        .init(name: "Ventoinha", topic: .heat,
              meaning: "O ventilador interno. MacBook Air não tem: ele esfria sem ventoinha.",
              inPractice: "Ventoinha alta por muito tempo indica um app trabalhando pesado.", pane: .temperature),
        .init(name: "Ciclo de bateria", topic: .heat,
              meaning: "Cada vez que somam 100% de carga usada (pode ser em vários dias) conta um ciclo.",
              inPractice: "As baterias da Apple aguentam cerca de 1000 ciclos mantendo boa capacidade.", pane: .battery),
        .init(name: "Saúde da bateria", topic: .heat,
              meaning: "Quanto a bateria ainda guarda comparado a quando era nova.",
              inPractice: "Abaixo de 80% ela dura bem menos e vale pensar em trocar.", pane: .battery),
        .init(name: "Processo", topic: .apps,
              meaning: "Qualquer programa rodando, inclusive partes invisíveis de apps e do próprio macOS.",
              inPractice: "Um app pode ter vários processos (o navegador tem um por aba).", pane: .processes),
        .init(name: "App sem janela", topic: .apps,
              meaning: "App que continua aberto mesmo sem janela na tela (o ponto embaixo do ícone no Dock).",
              inPractice: "Ocupa memória à toa. Encerrar libera RAM.", pane: .windows),
        .init(name: "Item de início", topic: .apps,
              meaning: "Algo que abre sozinho quando tu liga o Mac ou entra na tua conta.",
              inPractice: "Muitos deixam o Mac lento para começar. Desligue o que tu não usa todo dia.", pane: .startup),
        .init(name: "Serviço em segundo plano (agente)", topic: .apps,
              meaning: "Parte invisível de um app que roda sempre, para atualizar ou sincronizar.",
              inPractice: "Alguns são necessários (VPN, banco, nuvem). O HealthCheck avisa antes de desligar esses.", pane: .startup),
        .init(name: "kernel_task", topic: .apps,
              meaning: "O próprio macOS. Quando o Mac esquenta, ele ocupa a CPU de propósito para forçar o resfriamento.",
              inPractice: "Não dá para fechar e não é vírus.", pane: .processes),
        .init(name: "WindowServer", topic: .apps,
              meaning: "Parte do macOS que desenha tudo que aparece na tela.",
              inPractice: "Sobe com muitas janelas, monitores externos ou animações.", pane: .processes),
        .init(name: "Spotlight (mds)", topic: .apps,
              meaning: "A busca do Mac. Ela lê os arquivos para conseguir encontrá-los depois.",
              inPractice: "Pesa depois de atualizações ou quando chegam muitos arquivos. Passa sozinho.", pane: .processes),
        .init(name: "Porta de rede", topic: .developer,
              meaning: "Um número por onde um programa recebe conexões, como uma porta de entrada.",
              inPractice: "Útil para descobrir qual programa está usando a porta que teu projeto precisa.", pane: .ports),
        .init(name: "localhost", topic: .developer,
              meaning: "O próprio Mac. Algo em localhost só é acessível de dentro dele.",
              inPractice: "Servidores de desenvolvimento costumam ficar aqui.", pane: .ports),
        .init(name: "Docker", topic: .developer,
              meaning: "Ferramenta que roda programas em caixas isoladas, chamadas contêineres.",
              inPractice: "Costuma ocupar muitos GB de disco com imagens e cache antigos.", pane: .docker),
        .init(name: "Contêiner, imagem e volume", topic: .developer,
              meaning: "Imagem é o molde, contêiner é o programa rodando a partir dele, volume é onde ele guarda dados.",
              inPractice: "Volumes podem ter dados importantes (bancos de dados). A limpeza segura nunca mexe neles.", pane: .docker),
        .init(name: "Cache de build", topic: .developer,
              meaning: "Pedaços guardados pelo Docker para montar imagens mais rápido.",
              inPractice: "Pode apagar sem medo: no máximo o próximo build demora mais.", pane: .docker),
        .init(name: "Doc", topic: .app,
              meaning: "O assistente do HealthCheck. Uma IA que roda no teu Mac e lê as medições do app.",
              inPractice: "Pergunte do teu jeito. Ele só sugere: nada é apagado sem tu confirmar.", pane: .tri),
        .init(name: "IA local", topic: .app,
              meaning: "Inteligência artificial que roda no próprio computador, sem mandar nada para a internet.",
              inPractice: "Tuas perguntas e dados não saem do Mac.", pane: .tri),
        .init(name: "Widget", topic: .app,
              meaning: "Mini painel que fica na mesa do Mac ou na Central de Notificações.",
              inPractice: "Clique com o botão direito na mesa → Editar Widgets → HealthCheck.", pane: nil),
    ]

    /// Accent- and case-insensitive search over names and explanations.
    static func search(_ query: String) -> [Term] {
        let q = fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !q.isEmpty else { return terms }
        return terms.filter { fold($0.name).contains(q) || fold($0.meaning).contains(q) || fold($0.inPractice).contains(q) }
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "pt_BR"))
    }
}
