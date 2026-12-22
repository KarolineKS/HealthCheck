import Foundation
import AppKit

struct ShellResult {
    let status: Int32
    let stdout: String
    let stderr: String
    let timedOut: Bool

    var ok: Bool { status == 0 && !timedOut }

    /// The most useful line to show a person when something failed.
    var errorMessage: String {
        if timedOut { return "O comando não respondeu a tempo." }
        let text = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { return text }
        return stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Runs command-line tools without ever blocking the UI, and with a hard timeout:
/// a hung daemon (Docker, for instance) must never freeze the app.
enum Shell {
    static let searchPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

    static func run(_ executable: String, _ arguments: [String], timeout: TimeInterval = 20) async -> ShellResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: runSync(executable, arguments, timeout: timeout))
            }
        }
    }

    static func runSync(_ executable: String, _ arguments: [String], timeout: TimeInterval) -> ShellResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = searchPath + ":" + (environment["PATH"] ?? "")
        environment["LC_ALL"] = "C"
        process.environment = environment

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.nullDevice

        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }

        // Drain both pipes concurrently, so a chatty process never blocks on a full buffer.
        let outBox = DataBox()
        let errBox = DataBox()
        let readers = DispatchGroup()
        readers.enter()
        DispatchQueue.global().async {
            outBox.data = outPipe.fileHandleForReading.readDataToEndOfFile()
            readers.leave()
        }
        readers.enter()
        DispatchQueue.global().async {
            errBox.data = errPipe.fileHandleForReading.readDataToEndOfFile()
            readers.leave()
        }

        do {
            try process.run()
        } catch {
            try? outPipe.fileHandleForWriting.close()
            try? errPipe.fileHandleForWriting.close()
            return ShellResult(status: -1, stdout: "", stderr: error.localizedDescription, timedOut: false)
        }

        var timedOut = false
        if exited.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            process.terminate()
            if exited.wait(timeout: .now() + 2) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
            }
        }
        _ = readers.wait(timeout: .now() + 3)

        return ShellResult(
            status: timedOut ? -2 : process.terminationStatus,
            stdout: String(decoding: outBox.data, as: UTF8.self),
            stderr: String(decoding: errBox.data, as: UTF8.self),
            timedOut: timedOut
        )
    }

    /// Finds a tool the way a terminal would, since apps launched from Finder get a minimal PATH.
    static func which(_ tool: String, extra: [String] = []) -> String? {
        let candidates = extra + searchPath.split(separator: ":").map { "\($0)/\(tool)" }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}

private final class DataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var payload = Data()

    var data: Data {
        get { lock.withLock { payload } }
        set { lock.withLock { payload = newValue } }
    }
}

/// Commands that need an administrator password. macOS shows its own password prompt;
/// the app never sees or stores the password.
enum Admin {
    @MainActor
    static func run(_ command: String) -> Result<String, AdminError> {
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with administrator privileges"
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else {
            return .failure(AdminError(message: "Não foi possível preparar o comando."))
        }
        let output = script.executeAndReturnError(&error)
        if let error {
            let code = error[NSAppleScript.errorNumber] as? Int ?? 0
            if code == -128 { return .failure(AdminError(message: "Cancelado.", cancelled: true)) }
            let message = error[NSAppleScript.errorMessage] as? String ?? "Falhou."
            return .failure(AdminError(message: message))
        }
        return .success(output.stringValue ?? "")
    }
}

struct AdminError: Error {
    let message: String
    var cancelled = false
}
