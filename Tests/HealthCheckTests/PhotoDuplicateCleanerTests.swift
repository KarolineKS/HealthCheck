import XCTest
@testable import HealthCheck

/// Moves "trashed" files into a temp folder so tests never touch the real Trash.
private final class FakeTrashFileManager: FileManager, @unchecked Sendable {
    let trash: URL
    init(trash: URL) { self.trash = trash; super.init() }
    override func trashItem(at url: URL, resultingItemURL outResultingURL: AutoreleasingUnsafeMutablePointer<NSURL?>?) throws {
        let destination = trash.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
        try moveItem(at: url, to: destination)
        outResultingURL?.pointee = destination as NSURL
    }
}

final class PhotoDuplicateCleanerTests: XCTestCase {
    private var root: URL!
    private var manager: FakeTrashFileManager!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("fotos-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("lixo"), withIntermediateDirectories: true)
        manager = FakeTrashFileManager(trash: root.appendingPathComponent("lixo"))
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func file(_ name: String, _ bytes: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(bytes.utf8).write(to: url)
        return url
    }

    func testCopyNamesAreRecognized() {
        for name in ["IMG_1 copy.jpg", "IMG_1 cópia.jpg", "IMG_1 (2).jpg", "IMG_1 copy 3.heic", "Cópia de praia.png", "foto-2.jpg"] {
            XCTAssertTrue(PhotoDuplicateCleaner.looksLikeCopy(URL(fileURLWithPath: "/x/\(name)")), name)
        }
        for name in ["IMG_1234.jpg", "praia.png", "2024-05-01.jpg"] {
            XCTAssertFalse(PhotoDuplicateCleaner.looksLikeCopy(URL(fileURLWithPath: "/x/\(name)")), name)
        }
    }

    func testKeeperPrefersOriginalOutsideDownloads() throws {
        let copy = try file("Fotos/praia copy.jpg", "a")
        let downloaded = try file("Downloads/praia.jpg", "a")
        let original = try file("Fotos/praia.jpg", "a")
        XCTAssertEqual(PhotoDuplicateCleaner.suggestedKeeper([copy, downloaded, original]), original)
    }

    func testTrashesOnlyIdenticalCopiesAndKeepsTheKeeper() throws {
        let keeper = try file("a.jpg", "mesma foto")
        let copy = try file("a copy.jpg", "mesma foto")
        let changed = try file("a (2).jpg", "foi editada")
        let outcome = PhotoDuplicateCleaner.trashCopies(keeping: keeper, copies: [keeper, copy, changed], fileManager: manager)
        XCTAssertEqual(outcome.moved.map(\.original), [copy])
        XCTAssertEqual(outcome.skipped, [changed])
        XCTAssertEqual(outcome.bytes, Int64("mesma foto".utf8.count))
        XCTAssertTrue(FileManager.default.fileExists(atPath: keeper.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: changed.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
    }

    func testNothingMovesWhenKeeperIsGone() throws {
        let keeper = try file("a.jpg", "x")
        let copy = try file("b.jpg", "x")
        try FileManager.default.removeItem(at: keeper)
        let outcome = PhotoDuplicateCleaner.trashCopies(keeping: keeper, copies: [copy], fileManager: manager)
        XCTAssertTrue(outcome.moved.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path))
    }

    func testUndoPutsFilesBack() throws {
        let keeper = try file("a.jpg", "x")
        let copy = try file("sub/b.jpg", "x")
        let outcome = PhotoDuplicateCleaner.trashCopies(keeping: keeper, copies: [copy], fileManager: manager)
        XCTAssertEqual(PhotoDuplicateCleaner.undo(outcome.moved, fileManager: manager), 1)
        XCTAssertEqual(try String(contentsOf: copy, encoding: .utf8), "x")
    }

    func testScanThenTrashLeavesOneOfEach() throws {
        let photos = root.appendingPathComponent("Fotos")
        _ = try file("Fotos/praia.jpg", "foto da praia, conteúdo igual")
        _ = try file("Fotos/praia copy.jpg", "foto da praia, conteúdo igual")
        _ = try file("Fotos/Viagem/praia (1).jpg", "foto da praia, conteúdo igual")
        _ = try file("Fotos/gato.png", "gato")
        _ = try file("Fotos/gato 2.png", "gato")
        _ = try file("Fotos/outra.jpg", "foto diferente com o mesmo tamanho!")
        let report = try PhotoDuplicateScanner.scan(photos)
        XCTAssertEqual(report.groups.count, 2)
        var moved = 0
        for group in report.groups {
            let keeper = try XCTUnwrap(PhotoDuplicateCleaner.suggestedKeeper(group.files))
            XCTAssertFalse(PhotoDuplicateCleaner.looksLikeCopy(keeper), keeper.lastPathComponent)
            moved += PhotoDuplicateCleaner.trashCopies(keeping: keeper, copies: group.files, fileManager: manager).moved.count
        }
        XCTAssertEqual(moved, 3)
        let left = try FileManager.default.subpathsOfDirectory(atPath: photos.path).filter { $0.contains(".") }.sorted()
        XCTAssertEqual(left, ["gato.png", "outra.jpg", "praia.jpg"])
        XCTAssertTrue(try PhotoDuplicateScanner.scan(photos).groups.isEmpty)
    }
}
