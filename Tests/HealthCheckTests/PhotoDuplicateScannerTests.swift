import Foundation
import XCTest
@testable import HealthCheck

final class PhotoDuplicateScannerTests: XCTestCase {
    private func withFixture(_ body: (URL, URL) throws -> Void) throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        let scope = base.appendingPathComponent("Pictures", isDirectory: true)
        try fm.createDirectory(at: scope, withIntermediateDirectories: false)
        try body(base, scope)
    }

    func testGroupsOnlyExactBytesAndSkipsLinkedAndPackagedContent() throws {
        try withFixture { base, folder in
            let fm = FileManager.default
            let package = folder.appendingPathComponent("Demo.photoslibrary", isDirectory: true)
            let nested = folder.appendingPathComponent("nested", isDirectory: true)
            try fm.createDirectory(at: package, withIntermediateDirectories: false)
            try fm.createDirectory(at: nested, withIntermediateDirectories: false)
            let same = Data([1, 2, 3, 4])
            for file in [folder.appendingPathComponent("a.jpg"), nested.appendingPathComponent("b.heic"),
                         package.appendingPathComponent("hidden.jpg"), base.appendingPathComponent("outside.jpg"),
                         folder.appendingPathComponent("ignored.txt")] {
                try same.write(to: file)
            }
            try Data([4, 3, 2, 1]).write(to: folder.appendingPathComponent("changed.jpg"))
            try fm.createSymbolicLink(at: folder.appendingPathComponent("link.jpg"),
                                      withDestinationURL: base.appendingPathComponent("outside.jpg"))
            let result = try PhotoDuplicateScanner.scan(folder)
            XCTAssertEqual(result.eligible, 3)
            XCTAssertEqual(result.groups.count, 1)
            XCTAssertEqual(Set(result.groups.first?.files.map(\.lastPathComponent) ?? []), ["a.jpg", "b.heic"])
            XCTAssertNoThrow(try PhotoDuplicateScanner.scan(nested))
            XCTAssertThrowsError(try PhotoDuplicateScanner.scan(package))
        }
    }

    func testBudgetMarksPartialWithoutInventingAMatch() throws {
        try withFixture { _, folder in
            for name in ["first.png", "second.png"] {
                try Data([1, 2, 3, 4]).write(to: folder.appendingPathComponent(name))
            }
            let bytes = try PhotoDuplicateScanner.scan(folder, limits: .init(entries: 5, bytes: 4))
            XCTAssertTrue(bytes.reachedLimit)
            XCTAssertTrue(bytes.groups.isEmpty)
            let entries = try PhotoDuplicateScanner.scan(folder, limits: .init(entries: 1, bytes: 100))
            XCTAssertTrue(entries.reachedLimit)
            XCTAssertTrue(entries.groups.isEmpty)
        }
    }
}
