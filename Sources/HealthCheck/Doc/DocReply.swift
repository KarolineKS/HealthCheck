import Foundation

/// Checks every measurement the model writes ("4,8 GB", "97%", "62 °C") against what it was given. A sentence with a
/// number that isn't there is dropped: on a health screen a wrong number is worse than a shorter answer.
struct DocNumberCheck {
    struct Quantity: Hashable { let value: Double; let decimals: Int; let unit: String }

    private let allowed: [Quantity]

    /// `sources`: the readings, the question and the fixed knowledge.
    init(sources: [String]) { allowed = sources.flatMap(Self.quantities) }

    private static let pattern = try! NSRegularExpression(
        pattern: #"(?<![\w.,])(\d{1,3}(?:[.,]\d{3})+(?:[.,]\d+)?|\d+(?:[.,]\d+)?)\s?(%|°\s?C|ºC|graus|degrees|TB|GB|MB|KB|GiB|gigas?|W\b|watts?|rpm|×|vezes|times|ciclos|cycles)"#,
        options: [.caseInsensitive])

    static func quantities(_ text: String) -> [Quantity] {
        let plain = text.replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ")
        return pattern.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)).compactMap { match in
            guard let number = Range(match.range(at: 1), in: plain), let unit = Range(match.range(at: 2), in: plain),
                  let (value, decimals) = parse(String(plain[number])) else { return nil }
            switch plain[unit].lowercased().replacingOccurrences(of: " ", with: "") {
            case "tb": return Quantity(value: value * 1000, decimals: decimals - 3, unit: "GB")
            case "gb", "gib", "giga", "gigas": return Quantity(value: value, decimals: decimals, unit: "GB")
            case "mb": return Quantity(value: value / 1000, decimals: decimals + 3, unit: "GB")
            case "kb": return Quantity(value: value / 1_000_000, decimals: decimals + 6, unit: "GB")
            case "%": return Quantity(value: value, decimals: decimals, unit: "%")
            case "w", "watt", "watts": return Quantity(value: value, decimals: decimals, unit: "W")
            case "rpm": return Quantity(value: value, decimals: decimals, unit: "rpm")
            case "×", "vezes", "times": return Quantity(value: value, decimals: decimals, unit: "×")
            case "ciclos", "cycles": return Quantity(value: value, decimals: decimals, unit: "ciclos")
            default: return Quantity(value: value, decimals: decimals, unit: "°C")
            }
        }
    }

    /// "4,87", "4.87" and "1.234,5".
    private static func parse(_ text: String) -> (Double, Int)? {
        let separators = text.filter { $0 == "," || $0 == "." }
        var plain = text
        if separators.count > 1, let last = separators.last {
            let first = separators.first!
            plain = text.replacingOccurrences(of: String(first), with: "")
            if last == first { return Double(plain).map { ($0, 0) } }
        }
        plain = plain.replacingOccurrences(of: ",", with: ".")
        guard let value = Double(plain) else { return nil }
        return (value, plain.split(separator: ".").count > 1 ? plain.split(separator: ".")[1].count : 0)
    }

    /// True when the number is one that was given, or that number rounded.
    private func isKnown(_ q: Quantity) -> Bool {
        let step = pow(10, -Double(q.decimals))
        return allowed.contains { $0.unit == q.unit && abs($0.value - q.value) <= step * 0.5 + 1e-9 }
            // Cycles are written without the unit in the readings.
            || (q.unit == "ciclos" && !allowed.contains { $0.unit == "ciclos" })
    }

    func accepts(_ sentence: String) -> Bool { !Self.isUnsafe(sentence) && Self.quantities(sentence).allSatisfy(isKnown) }

    /// Advice that can destroy data never reaches the screen, whatever the model says: Docker volumes hold databases,
    /// and commands typed as administrator have no undo.
    static func isUnsafe(_ sentence: String) -> Bool {
        let text = DocTopic.fold(sentence)
        func has(_ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
        if has(#"\b(nao|nunca|jamais|sem|never|not|don't|dont|without|no|evita|avoid)\b"#) { return false }
        let erases = has(#"\b(apag|limp|remov|delet|exclu|esvazi|clean|eras|borr|elimin)\w*"#)
        return (erases && has(#"\bvolum(e|es|en|enes)\b"#) && !has(#"\bvolume (do|de) (mac|disco|som)"#)) || has(#"\bsudo\b|\brm -"#)
    }

    /// Keeps the sentences that check out. Returns nil when nothing is left.
    func filter(_ line: String) -> (text: String?, removed: Int) {
        let sentences = Self.sentences(line)
        let kept = sentences.filter(accepts)
        let removed = sentences.count - kept.count
        guard removed > 0 else { return (line, 0) }
        let text = kept.joined().trimmingCharacters(in: .whitespaces)
        // A list marker alone ("2.") is not content.
        let content = text.range(of: #"^\s*(\d+[.)]|[-•])?\s*$"#, options: .regularExpression) == nil
        // Dropping one side of a pair of asterisks would leave the rest of the line bold.
        let balanced = text.components(separatedBy: "**").count % 2 == 1 ? text : text.replacingOccurrences(of: "**", with: "")
        return (content ? balanced : nil, removed)
    }

    /// Splits at sentence ends, keeping "4.8", "2." list markers and "ex.:" together.
    static func sentences(_ line: String) -> [String] {
        var result: [String] = [], current = ""
        let characters = Array(line)
        for (index, character) in characters.enumerated() {
            current.append(character)
            let next = index + 1 < characters.count ? characters[index + 1] : " "
            let isMarker = current.range(of: #"^\s*\d+[.)]$"#, options: .regularExpression) != nil
            if ".!?;".contains(character), next == " " || next == "*", !isMarker, current.count > 3 {
                result.append(current)
                current = ""
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }
}

/// Turns the model's raw text into the answer: takes out the TELA/AÇÃO/SUGESTÃO lines and checks the numbers.
struct DocReplyReader {
    private(set) var pane: String?
    private(set) var actions: [String] = []
    private(set) var suggestions: [String] = []
    /// Sentences dropped: a number that isn't in the readings, or advice that could destroy data.
    private(set) var removed = 0
    private let check: DocNumberCheck?
    private var line = ""
    private var started = false
    private var blank = false
    private var item = 0

    init(check: DocNumberCheck? = nil) { self.check = check }

    /// Text ready to show. Whole lines only, because a line can still turn out to be a marker or fail the check.
    mutating func add(_ text: String) -> String {
        line += text
        var out = ""
        while let end = line.firstIndex(of: "\n") {
            let complete = String(line[..<end])
            line = String(line[line.index(after: end)...])
            out += take(complete)
        }
        return out
    }

    mutating func finish() -> String {
        defer { line = "" }
        return take(line)
    }

    private mutating func take(_ raw: String) -> String {
        let text = raw.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { blank = started; return "" }
        if readMarker(text) || Self.isHeading(text) { return "" }
        // The model sometimes forgets the word SUGESTÃO and just leaves the question at the end.
        if started, blank, text.count <= 90, text.hasSuffix("?"),
           text.range(of: #"^(como|o que|qual|quais|quanto|quantos|how|what|which|cómo|qué|cuál) "#, options: [.regularExpression, .caseInsensitive]) != nil {
            if suggestions.count < 2, !suggestions.contains(text) { suggestions.append(text) }
            return ""
        }
        let result = check?.filter(raw) ?? (text: raw, removed: 0)
        removed += result.removed
        guard var shown = result.text else { return "" }
        // Steps are numbered again, in case one was dropped.
        if let range = shown.range(of: #"^\s*\d+[.)]\s+"#, options: .regularExpression) {
            item += 1
            shown.replaceSubrange(range, with: "\(item). ")
        }
        defer { started = true; blank = false }
        return (started ? (blank ? "\n\n" : "\n") : "") + shown
    }

    /// The names of the blocks it was given, copied back as titles.
    private static func isHeading(_ text: String) -> Bool {
        let name = DocTopic.fold(text).uppercased().trimmingCharacters(in: CharacterSet(charactersIn: "*#: "))
        return ["CONCLUSOES DO HEALTHCHECK", "CONCLUSAO DO HEALTHCHECK", "LEITURAS", "RESPOSTA", "PERGUNTA", "ANSWER"].contains(name)
    }

    private mutating func readMarker(_ text: String) -> Bool {
        let clean = text.trimmingCharacters(in: CharacterSet(charactersIn: "*-#•` "))
        guard let colon = clean.firstIndex(of: ":") else { return false }
        let head = DocTopic.fold(String(clean[..<colon])).uppercased().trimmingCharacters(in: CharacterSet(charactersIn: "* "))
        guard DocPrompt.markers.contains(head) else { return false }
        let value = clean[clean.index(after: colon)...].trimmingCharacters(in: CharacterSet(charactersIn: "*`\"“” "))
        guard !value.isEmpty else { return true }
        if head.hasPrefix("TELA") || head == "SCREEN" {
            let id = value.split(separator: ",")[0].trimmingCharacters(in: CharacterSet(charactersIn: " .`"))
            if Pane(rawValue: id) != nil { pane = id }
        } else if head.hasPrefix("AC") {
            if actions.count < 2 { actions.append(value) }
        } else if suggestions.count < 2, value.count <= 90, value.hasSuffix("?"), !suggestions.contains(value) {
            suggestions.append(value)
        }
        return true
    }
}
