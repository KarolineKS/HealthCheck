import AppKit
import Darwin
import Observation

enum Exposure {
    /// Only this Mac can reach it.
    case local
    /// Binds outside loopback; reachability is not tested.
    case network

    var label: String { self == .local ? "Só este Mac" : "Fora do localhost" }
}

struct PortEntry: Identifiable, Hashable {
    let port: Int
    let proto: String
    var addresses: [String]
    let pid: Int32
    let command: String
    let user: String
    var workingDirectory: String?
    var executablePath: String?

    var id: String { "\(pid)-\(proto)-\(port)" }

    var exposure: Exposure {
        let loopback = !addresses.isEmpty && addresses.allSatisfy { $0.hasPrefix("127.") || ["[::1]", "::1", "localhost"].contains($0.lowercased()) }
        return loopback ? .local : .network
    }

    var service: KnownPort? { KnownPort.lookup(port) }
    var projectName: String? { workingDirectory.map { ($0 as NSString).lastPathComponent } }
    var program: String { executablePath.map { ($0 as NSString).lastPathComponent } ?? command }
    var listenerAddresses: [String] { addresses.sorted().map { "\($0):\(port)" } }
    var url: URL? {
        guard proto == "TCP", service?.isWeb == true else { return nil }
        let address: String
        if addresses.contains(where: { ["*", "0.0.0.0", "127.0.0.1"].contains($0) }) { address = "127.0.0.1" }
        else if addresses.contains(where: { ["[::]", "[::1]"].contains($0) }) { address = "[::1]" }
        else if let local = addresses.first(where: { $0.hasPrefix("127.") }) { address = local }
        else { return nil }
        return URL(string: "\(port == 443 ? "https" : "http")://\(address):\(port)")
    }
    var isDockerListener: Bool {
        if executablePath?.hasPrefix("/Applications/Docker.app/") == true { return true }
        return ["com.docker.backend", "com.docker.prox", "docker-proxy"].contains(command)
    }
}

struct Connection: Identifiable, Hashable {
    var id: String { "\(pid)|\(proto)|\(local)|\(remote)" }
    let pid: Int32
    let command: String
    let proto: String
    let local: String
    let remote: String

    var remotePort: Int? { Int(remote.split(separator: ":").last ?? "") }
    var remoteHost: String {
        guard let index = remote.lastIndex(of: ":") else { return remote }
        return String(remote[..<index])
    }
}

struct KnownPort {
    let name: String
    let isWeb: Bool

    static func lookup(_ port: Int) -> KnownPort? { table[port] }

    private static let table: [Int: KnownPort] = [
        22: .init(name: "SSH", isWeb: false),
        53: .init(name: "DNS", isWeb: false),
        80: .init(name: "HTTP", isWeb: true),
        443: .init(name: "HTTPS", isWeb: true),
        631: .init(name: "Impressão (CUPS)", isWeb: true),
        1025: .init(name: "SMTP de teste (Mailpit)", isWeb: false),
        1420: .init(name: "Tauri", isWeb: true),
        2375: .init(name: "Docker API", isWeb: false),
        3000: .init(name: "Dev server (Node / Next / Rails)", isWeb: true),
        3001: .init(name: "Dev server", isWeb: true),
        3306: .init(name: "MySQL", isWeb: false),
        4000: .init(name: "Dev server", isWeb: true),
        4200: .init(name: "Angular", isWeb: true),
        5000: .init(name: "Flask / AirPlay", isWeb: true),
        5173: .init(name: "Vite", isWeb: true),
        5174: .init(name: "Vite", isWeb: true),
        5432: .init(name: "PostgreSQL", isWeb: false),
        5672: .init(name: "RabbitMQ", isWeb: false),
        5900: .init(name: "Compartilhamento de tela", isWeb: false),
        6006: .init(name: "Storybook", isWeb: true),
        6379: .init(name: "Redis", isWeb: false),
        7000: .init(name: "AirPlay", isWeb: false),
        8000: .init(name: "Laravel / Django", isWeb: true),
        8025: .init(name: "Mailpit", isWeb: true),
        8080: .init(name: "HTTP alternativo", isWeb: true),
        8081: .init(name: "Metro (React Native)", isWeb: true),
        8888: .init(name: "Jupyter", isWeb: true),
        9000: .init(name: "PHP-FPM / MinIO", isWeb: false),
        9090: .init(name: "Prometheus", isWeb: true),
        9200: .init(name: "Elasticsearch", isWeb: true),
        9229: .init(name: "Depurador do Node", isWeb: false),
        11434: .init(name: "Ollama", isWeb: true),
        15672: .init(name: "RabbitMQ (painel)", isWeb: true),
        19000: .init(name: "Expo", isWeb: true),
        27017: .init(name: "MongoDB", isWeb: false),
        54321: .init(name: "Supabase", isWeb: true),
    ]
}

@Observable @MainActor
final class PortStore {
    private(set) var listening: [PortEntry] = []
    private(set) var connections: [Connection] = []
    private(set) var isLoading = false
    private(set) var includesSystem = false
    private(set) var lastUpdate: Date?
    var lastError: String?

    @ObservationIgnored private var timer: Timer?

    init() {
        Task { await refresh() }
        let timer = Timer(timeInterval: 8, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    var portsByPID: [Int32: [Int]] {
        Dictionary(grouping: listening, by: \.pid).mapValues { $0.map(\.port).sorted() }
    }

    func refresh() async {
        guard !isLoading, !includesSystem else { return }
        isLoading = true
        defer { isLoading = false }
        async let listen = Shell.run("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-FpcLPn"], timeout: 15)
        async let established = Shell.run("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:ESTABLISHED", "-FpcLPn"], timeout: 15)
        async let udp = Shell.run("/usr/sbin/lsof", ["-nP", "-iUDP", "-FpcLPn"], timeout: 15)
        let (listenResult, connectionResult, udpResult) = await (listen, established, udp)
        guard !includesSystem else { return }
        let failed = [listenResult, connectionResult, udpResult].contains {
            $0.timedOut || ($0.status != 0 && !($0.status == 1 && $0.stderr.isEmpty))
        }
        if failed {
            lastError = lastUpdate == nil ? "A coleta de portas falhou." : "A coleta falhou. Mostrando a leitura anterior."
            return
        }
        lastError = nil
        apply(listenOutput: [listenResult.stdout, udpResult.stdout].joined(separator: "\n"), connectionOutput: connectionResult.stdout)
    }

    /// Also lists ports opened by root and other users (asks for the admin password once).
    func refreshIncludingSystem() {
        let command = "/usr/sbin/lsof -nP -iTCP -sTCP:LISTEN -FpcLPn; /usr/sbin/lsof -nP -iUDP -FpcLPn; echo '#####'; /usr/sbin/lsof -nP -iTCP -sTCP:ESTABLISHED -FpcLPn; true"
        switch Admin.run(command) {
        case .success(let output):
            let parts = output.components(separatedBy: "#####")
            includesSystem = true
            apply(listenOutput: parts.first ?? "", connectionOutput: parts.count > 1 ? parts[1] : "")
        case .failure(let error):
            if !error.cancelled { lastError = error.message }
        }
    }

    func stopIncludingSystem() {
        includesSystem = false
        Task { await refresh() }
    }

    private func apply(listenOutput: String, connectionOutput: String) {
        var merged: [String: PortEntry] = [:]
        for record in Self.parse(listenOutput) {
            guard let (address, port) = Self.boundEndpoint(record.name), ["TCP", "UDP"].contains(record.proto),
                  // UDP has no "listening" state; these high numbers are apps talking out (browsers, calls), not servers.
                  record.proto != "UDP" || port < 49_152 else { continue }
            let key = "\(record.pid)-\(record.proto)-\(port)"
            if merged[key] != nil {
                if !merged[key]!.addresses.contains(address) { merged[key]!.addresses.append(address) }
            } else {
                merged[key] = PortEntry(port: port, proto: record.proto, addresses: [address], pid: record.pid,
                                        command: record.command, user: record.user,
                                        workingDirectory: Self.workingDirectory(of: record.pid),
                                        executablePath: Self.executable(of: record.pid))
            }
        }
        listening = merged.values.sorted { ($0.port, $0.proto, $0.pid) < ($1.port, $1.proto, $1.pid) }
        connections = Self.establishedConnections(connectionOutput)
        lastUpdate = Date()
    }

    nonisolated static func establishedConnections(_ output: String) -> [Connection] {
        var seen = Set<String>()
        return parse(output).compactMap { record in
            let ends = record.name.components(separatedBy: "->")
            guard record.proto == "TCP", ends.count == 2,
                  boundEndpoint(ends[0]) != nil, boundEndpoint(ends[1]) != nil else { return nil }
            let item = Connection(pid: record.pid, command: record.command,
                                  proto: record.proto, local: ends[0], remote: ends[1])
            return seen.insert(item.id).inserted ? item : nil
        }
    }

    // MARK: - lsof parsing

    struct Record {
        let pid: Int32
        let command: String
        let user: String
        let proto: String
        let name: String
    }

    /// Parses `lsof -F pcLPn`: one field per line, the first character names the field.
    nonisolated static func parse(_ output: String) -> [Record] {
        var records: [Record] = []
        var pid: Int32 = 0
        var command = ""
        var user = ""
        var proto = ""
        for line in output.split(separator: "\n") {
            guard let field = line.first else { continue }
            let value = String(line.dropFirst())
            switch field {
            case "p": pid = Int32(value) ?? 0; command = ""; user = ""; proto = ""
            case "c": command = value
            case "L": user = value
            case "f": proto = ""
            case "P": proto = value
            case "n": if pid > 0, !command.isEmpty, !proto.isEmpty {
                records.append(Record(pid: pid, command: command, user: user, proto: proto, name: value))
            }
            default: break
            }
        }
        return records
    }

    nonisolated static func boundEndpoint(_ name: String) -> (String, Int)? {
        guard !name.contains("->"), let (address, port) = split(name),
              !address.isEmpty, (1...65535).contains(port) else { return nil }
        return (address, port)
    }

    /// "*:3000" → ("*", 3000); "[::1]:5432" → ("[::1]", 5432).
    nonisolated static func split(_ name: String) -> (String, Int)? {
        guard let index = name.lastIndex(of: ":"), let port = Int(name[name.index(after: index)...]) else { return nil }
        return (String(name[..<index]), port)
    }

    nonisolated static func workingDirectory(of pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.stride)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = Sys.tupleString(info.pvi_cdir.vip_path)
        return path.isEmpty || path == "/" ? nil : path
    }

    nonisolated static func executable(of pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX) * 4)
        return buffer.withUnsafeMutableBufferPointer { ptr in
            guard let base = ptr.baseAddress, proc_pidpath(pid, base, UInt32(ptr.count)) > 0 else { return nil }
            return String(cString: base)
        }
    }
}
