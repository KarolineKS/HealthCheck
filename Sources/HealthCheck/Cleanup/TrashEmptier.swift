import Foundation

/// Measures and empties the Trash.
///
/// macOS doesn't let apps read `~/.Trash` without Full Disk Access, so "couldn't read" must never look like "empty".
/// Emptying goes through Finder, which needs only the Automation permission macOS asks for on the first use.
enum TrashEmptier {
    enum Outcome: Equatable, Sendable {
        case emptied(Int)
        case alreadyEmpty
        /// Finder finished but some items stayed (in use or locked).
        case partial(remaining: Int)
        /// The person (or macOS) said no to "HealthCheck wants to control Finder".
        case denied
        case cancelled
        case failed(String)

        /// True only when Finder confirmed there is nothing left.
        var isEmpty: Bool {
            switch self {
            case .emptied, .alreadyEmpty: true
            default: false
            }
        }

        var message: String {
            switch self {
            case .emptied(let count): "Lixeira vazia · \(count) \(count == 1 ? "item apagado" : "itens apagados")"
            case .alreadyEmpty: "A Lixeira já estava vazia"
            case .partial(let left):
                left == 1 ? "Sobrou 1 item na Lixeira: ele está em uso ou bloqueado. Feche o app que o usa e tente de novo."
                    : "Sobraram \(left) itens na Lixeira: estão em uso ou bloqueados. Feche os apps que os usam e tente de novo."
            case .denied: "O macOS não deixou o HealthCheck pedir isso ao Finder. Ligue “Finder” em Ajustes do Sistema → Privacidade e Segurança → Automação → HealthCheck e tente de novo."
            case .cancelled: "Cancelado. Nada foi apagado."
            case .failed(let reason): "O Finder não esvaziou a Lixeira: \(reason)"
            }
        }
    }

    /// Prints "<items before>\t<items after>". Finder may still be deleting when `empty trash` returns, so it waits a little.
    static let script = [
        "with timeout of 1800 seconds",
        "tell application \"Finder\"",
        "set startCount to count of items of trash",
        "if startCount is 0 then return \"0\" & tab & \"0\"",
        "empty trash",
        "set leftCount to count of items of trash",
        "repeat 40 times",
        "if leftCount is 0 then exit repeat",
        "delay 0.5",
        "set leftCount to count of items of trash",
        "end repeat",
        "return (startCount as text) & tab & (leftCount as text)",
        "end tell",
        "end timeout",
    ]

    static func empty() async -> Outcome {
        parse(await Shell.run("/usr/bin/osascript", script.flatMap { ["-e", $0] }, timeout: 1900))
    }

    static func parse(_ result: ShellResult) -> Outcome {
        if result.timedOut { return .failed("ele não respondeu a tempo. Confira a Lixeira no Finder.") }
        guard result.ok else {
            let text = result.errorMessage
            if text.contains("-1743") || text.contains("-1744") { return .denied }
            if text.contains("-128") { return .cancelled }
            return .failed(text)
        }
        let counts = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\t").compactMap { Int($0) }
        guard counts.count == 2 else { return .failed("resposta inesperada do Finder.") }
        if counts[0] == 0 { return .alreadyEmpty }
        return counts[1] == 0 ? .emptied(counts[0]) : .partial(remaining: counts[1])
    }

    /// Bytes in the Trash, or nil when macOS doesn't let the app look inside.
    static func size(of folder: URL = Scanner.trashURL) -> Int64? {
        guard (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) != nil else { return nil }
        return Scanner.size(of: folder)
    }
}
