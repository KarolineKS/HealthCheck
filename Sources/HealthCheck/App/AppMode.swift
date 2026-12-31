import Foundation

/// `--mcp`, `--capturar` and the diagnostic modes promise to be read-only: they must not write the person's history,
/// feed the widget or load the Doc's model.
enum AppMode {
    static let isReadOnly = isReadOnly(CommandLine.arguments)

    static func isReadOnly(_ arguments: [String]) -> Bool {
        ["--mcp", "--capturar", "--diagnostico", "--testar-aviso", "--testar-doc"].contains(where: arguments.contains)
    }
}
