import Foundation

/// A language model the Doc can use, pinned to one exact published version: every file has a known size and SHA-256,
/// so what arrives is byte by byte what was tested.
struct DocModel: Identifiable, Hashable, Sendable {
    struct File: Hashable, Sendable {
        let name: String
        let size: Int64
        let sha256: String
    }

    let id: String
    let title: String
    let detail: String
    let revision: String
    let files: [File]

    var downloadSize: Int64 { files.reduce(0) { $0 + $1.size } }

    func url(for file: File) -> URL {
        URL(string: "https://huggingface.co/mlx-community/\(id)/resolve/\(revision)/\(file.name)")!
    }

    private static let tokenizer = File(name: "tokenizer.json", size: 11_422_654,
                                        sha256: "aeb13307a71acd8fe81861d94ad54ab689df773318809eed3cbe794b4492dae4")

    static let complete = DocModel(
        id: "Qwen3-4B-Instruct-2507-4bit", title: "Doc completo",
        detail: "Respostas melhores. Para Macs com 16 GB de memória ou mais.",
        revision: "50d427756c6b1b2fe0c0a10f67fbda1fc8e82c1b",
        files: [
            .init(name: "config.json", size: 938, sha256: "574349e5a343236546fda55e4744a76e181f534182d7dc60ff1bad7e7a502849"),
            .init(name: "generation_config.json", size: 238, sha256: "835fffe355c9438e7a25be099b3fccaa98350b83451f9fd2d99512e74f1ade48"),
            .init(name: "tokenizer_config.json", size: 5_440, sha256: "4397cc477eb6d79715ccd2000accd6b3531928f30029665832fa1b255f24d2b9"),
            .init(name: "chat_template.jinja", size: 4_040, sha256: "40c21f34cf67d8c760ef72f8ad3ae5afad514299d4b06e91dd9a8d705af7b541"),
            .init(name: "model.safetensors.index.json", size: 63_964, sha256: "388d811b8b7c2608dd04cce1bcb04a8bf715d19b42790894e6d3427ff429a777"),
            tokenizer,
            .init(name: "model.safetensors", size: 2_263_022_417, sha256: "2a73c6c248601ab904e035548abd8e6abb65ea27dcb5f342fb0a8910eb44173f"),
        ])

    static let light = DocModel(
        id: "Qwen3-1.7B-4bit", title: "Doc leve",
        detail: "Menor e mais rápido, com respostas mais simples. Para Macs com 8 GB de memória.",
        revision: "3b1b1768f8f8cf8351c712464f906e86c2b8269e",
        files: [
            .init(name: "config.json", size: 937, sha256: "507a6701220524eb8b283425bf0856a9ae4f21f4052e563896ddd668994b1dc7"),
            .init(name: "tokenizer_config.json", size: 9_706, sha256: "253153d0738ceb4c668d2eff957714dd2bea0b56de772a9fdccd96cbf517e6a0"),
            .init(name: "model.safetensors.index.json", size: 49_731, sha256: "1e3058d4ba4b04e4de35b74467725cbef90ff022198404218e48f21adc9cfa15"),
            tokenizer,
            .init(name: "model.safetensors", size: 968_080_210, sha256: "0e86d9677e519323849eac1bc272caae88567a481ff188c431f70be543d9995f"),
        ])

    static let all = [complete, light]

    /// 4B is comfortable from 16 GB up; on 8 GB Macs the small one leaves room for the person's apps.
    static func recommended(memory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> DocModel {
        memory <= 12 * 1_073_741_824 ? light : complete
    }
}

/// Where the Doc's models live on this Mac.
enum DocLibrary {
    static let supportDirectory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/HealthCheck/Doc", isDirectory: true)

    /// `HEALTHCHECK_DOC_DIR` points tests and developers somewhere else.
    static func base(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        guard let custom = environment["HEALTHCHECK_DOC_DIR"], !custom.isEmpty else { return supportDirectory }
        return URL(fileURLWithPath: custom, isDirectory: true)
    }

    /// Folder managed by the installer. It only gets this name after every file passed the check.
    static func folder(_ model: DocModel, base: URL = base()) -> URL {
        base.appendingPathComponent("models/\(model.id)", isDirectory: true)
    }

    static func partialFolder(_ model: DocModel, base: URL = base()) -> URL {
        base.appendingPathComponent("models/.baixando-\(model.id)", isDirectory: true)
    }

    /// Copy left by the versions that ran on Python, in the Hugging Face cache layout.
    static func legacyFolder(_ model: DocModel, base: URL = base()) -> URL {
        base.appendingPathComponent("hf/hub/models--mlx-community--\(model.id)/snapshots/\(model.revision)", isDirectory: true)
    }

    static func location(of model: DocModel, base: URL = base()) -> URL? {
        [folder(model, base: base), legacyFolder(model, base: base)].first { isComplete(model, in: $0) }
    }

    static func isManaged(_ model: DocModel, base: URL = base()) -> Bool { isComplete(model, in: folder(model, base: base)) }

    static func isComplete(_ model: DocModel, in folder: URL) -> Bool {
        model.files.allSatisfy { fileSize(folder.appendingPathComponent($0.name)) == $0.size }
    }

    static func fileSize(_ url: URL) -> Int64? {
        // Follows symbolic links, which is how the old cache stores its files.
        (try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path))?[.size] as? Int64
    }

    /// The model to use: the person's choice, then the one that suits this Mac, then whatever is here.
    static func installed(base: URL = base(), preferred: String? = UserDefaults.standard.string(forKey: "docModel"),
                          memory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> (model: DocModel, folder: URL)? {
        let recommended = DocModel.recommended(memory: memory)
        let order = DocModel.all.filter { $0.id == preferred } + [recommended] + DocModel.all
        for model in order { if let folder = location(of: model, base: base) { return (model, folder) } }
        return nil
    }
}
