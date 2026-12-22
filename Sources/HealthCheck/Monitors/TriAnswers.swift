import Foundation

enum TriTopic: String {
    case overview, battery, temperature, memory, disk, network, windows, performance, docker, prints, downloads, storageAdvice, changes, general, unsupported

    static func classify(_ question: String, previous: Self? = nil) -> Self {
        let folded = question.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "pt_BR"))
        let terms = folded.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let q = " " + terms.joined(separator: " ") + " "
        func has(_ words: [String]) -> Bool { words.contains { q.contains(" \($0) ") } }
        let first = terms.first ?? ""
        let educational = ["como", "por", "o", "qual", "explique"].contains(first)
        let own = has(["meu", "minha", "neste", "nesse", "agora", "tenho","hoje"]) || q.hasPrefix(" como esta ") || q.hasPrefix(" como ta ")
        let advisory = ["como", "qual", "quais", "onde", "posso", "consigo", "explique", "quero", "preciso", "gostaria"].contains(first)
            || q.hasPrefix(" o que ") || q.hasPrefix(" da para ") || q.hasPrefix(" me ajuda ") || q.contains(" o que ") || q.contains(" posso ")
        // Requests for action stay blocked. Guidance about reviewing storage is read-only.
        if has(["execute","rode","apague","delete","envie","instale","reinicie","desligue","sudo","hackear"])
            || (!advisory && has(["otimize","otimizar","limpe","limpa","limpar","libere","liberar","apagar","deletar"])) {
            return .unsupported
        }
        let storage = has(["disco","armazenamento","espaco","espaço","esaco","espco","espaso","espao","ssd"])
        if DocTopic.asksWhatChanged(question), storage || has(["mudou", "cresceu"]) { return .changes }
        let followUps: Set<String> = ["e agora","e ai","o que eu faco","qual o proximo passo","onde vejo isso","e onde vejo","como vejo isso","me explica melhor","pode explicar melhor","o que significa isso"]
        if followUps.contains(terms.joined(separator: " ")), let previous, previous != .general && previous != .unsupported {
            return previous == .disk ? .storageAdvice : previous
        }
        if advisory && (storage || has(["limpeza"])) &&
            has(["otimizar","otimizo","limpar","liberar","recuperar","economizar","ganhar","revisar","limpeza","apagar"]) {
            return .storageAdvice
        }
        if has(["print","prints","captura","capturas","screenshot","screenshots"]) &&
            has(["onde","achei","achar","encontrar","ficam","ficou","salvo","salvos","salvou","recente","recentes","tirar","tirei","fiz","pra onde"]) {
            return .prints
        }
        if has(["download","downloads","baixei","baixados","baixo"]) &&
            has(["onde","achar","encontro","achando","procuro","buscar","ficam","ficou","sumiram","sumiu","acabei"]) {
            return .downloads
        }
        if has(["bateria","ciclos"]) && has(["saude","capacidade","ciclos"]) && has(["ver","vejo","olho","consultar","esta","ta","quanto","quantos"]) {
            return .battery
        }
        if !own && educational && (q.hasPrefix(" como ") || q.hasPrefix(" o que ") ||
            q.hasPrefix(" explique ") || (q.hasPrefix(" qual ") && has(["diferenca","funcao","significado"]))) {
            return has(["mac","macos","finder","apple","bateria","cpu","gpu","memoria","ram","swap","disco","armazenamento","icloud","porta","rede","temperatura","dock","aplicativo","app","janela","janelas","docker","teclado","captura","monitor","ventoinha","processos","impressora","bluetooth","energia","energia baixa","wi fi","wifi","safari","time machine","brilho","notificacoes","arquivo","arquivos"]) ? .general : .unsupported
        }
        if has(["bateria","ciclos","autonomia","carregando","descarga","watts","carregador","tomada"]) { return .battery }
        if has(["temperatura","graus","termica","quente","calor","ventoinha","aquecendo","esquentando"]) { return .temperature }
        if has(["janelas","janela"]) { return .windows }
        if has(["memoria","ram","swap"]) { return .memory }
        if storage { return .disk }
        if has(["porta","portas","rede","conexao","conexoes","tcp","udp"]) { return .network }
        if has(["docker","container","containers"]) { return .docker }
        if has(["cpu","processos","processo","lento","lentidao","travando","desempenho"]) { return .performance }
        if has(["mac","resumo","panorama","insights"]) { return .overview }
        return .unsupported
    }
}
