import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import HealthCheck

final class PhotoSimilarityScannerTests: XCTestCase {
    func testMakesOneLocalSuggestionAndSkipsInvalidAndLinkedFiles() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let folder = base.appendingPathComponent("Images", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        let image = try fixture(size: 128)
        let first = folder.appendingPathComponent("a.png")
        let second = folder.appendingPathComponent("b.jpg")
        let decoy = folder.appendingPathComponent("c.png")
        try write(image, url: first, type: .png)
        try write(image, url: second, type: .jpeg)
        try write(fixture(size: 128, decoy: true), url: decoy, type: .png)
        try Data([1, 2, 3]).write(to: folder.appendingPathComponent("invalid.png"))
        try fm.createSymbolicLink(at: folder.appendingPathComponent("link.png"), withDestinationURL: first)
        let package = folder.appendingPathComponent("Hidden.photoslibrary", isDirectory: true)
        try fm.createDirectory(at: package, withIntermediateDirectories: false)
        try write(image, url: package.appendingPathComponent("excluded.png"), type: .png)

        let report = try PhotoSimilarityScanner.scan(folder)
        XCTAssertEqual(report.compared, 3)
        XCTAssertEqual(report.skipped, 1)
        XCTAssertEqual(report.matches.count, 1)
        let match = try XCTUnwrap(report.matches.first)
        XCTAssertEqual(Set([match.first.url.lastPathComponent, match.second.url.lastPathComponent]), ["a.png", "b.jpg"])
        XCTAssertNotEqual(try Data(contentsOf: first), try Data(contentsOf: second))
        XCTAssertLessThanOrEqual(match.distance, 0.45)
        XCTAssertThrowsError(try PhotoSimilarityScanner.scan(package))
    }

    func testExactGroupProducesOneBoundedPreviewForByteIdenticalCopies() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let first = folder.appendingPathComponent("first.png")
        let copy = folder.appendingPathComponent("copy.png")
        try write(fixture(size: 512), url: first, type: .png)
        try fm.copyItem(at: first, to: copy)
        let report = try PhotoDuplicateScanner.scan(folder)
        XCTAssertEqual(report.eligible, 2)
        XCTAssertEqual(report.checked, 2)
        XCTAssertEqual(report.groups.count, 1)
        let preview = try XCTUnwrap(report.groups.first?.preview)
        XCTAssertLessThanOrEqual(preview.width, 384)
        XCTAssertLessThanOrEqual(preview.height, 384)
    }

    private func fixture(size: Int, decoy: Bool = false) throws -> CGImage {
        let color = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = try XCTUnwrap(CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                          bytesPerRow: size * 4, space: color,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let w = CGFloat(size)
        if decoy {
            ctx.setFillColor(red: 0.86, green: 0.23, blue: 0.12, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: w))
            ctx.setFillColor(red: 0.15, green: 0.05, blue: 0.12, alpha: 1)
            ctx.fill(CGRect(x: w / 2, y: 0, width: w / 2, height: w))
        } else {
            ctx.setFillColor(red: 0.16, green: 0.57, blue: 0.9, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: w))
            ctx.setFillColor(red: 0.96, green: 0.86, blue: 0.22, alpha: 1)
            ctx.fillEllipse(in: CGRect(x: w / 2, y: w / 2, width: w / 4, height: w / 4))
            ctx.setFillColor(red: 0.13, green: 0.45, blue: 0.34, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: w / 4))
        }
        return try XCTUnwrap(ctx.makeImage())
    }

    private func write(_ image: CGImage, url: URL, type: UTType) throws {
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }
}
