import XCTest
@testable import HealthCheck

final class DiskTreemapTests: XCTestCase {
    func testTilesProportionalAndContainedAtDifferentWidths() {
        let weights: [DiskTreemapLayout.Weight] = [.init(id: "data", value: 75), .init(id: "system", value: 15),
                                                  .init(id: "free", value: 7), .init(id: "other", value: 3)]
        for bounds in [CGRect(x: 3, y: 9, width: 440, height: 178), CGRect(x: 0, y: 0, width: 120, height: 220)] {
            let tiles = DiskTreemapLayout.tiles(weights, in: bounds)
            XCTAssertEqual(tiles.count, weights.count)
            for tile in tiles {
                XCTAssertTrue(bounds.insetBy(dx: -0.00001, dy: -0.00001).contains(tile.rect))
                XCTAssertEqual(tile.rect.width * tile.rect.height / (bounds.width * bounds.height),
                               (weights.first { $0.id == tile.id }?.value ?? 0) / 100, accuracy: 0.00001)
                for other in tiles where other.id != tile.id {
                    let overlap = tile.rect.intersection(other.rect)
                    XCTAssertTrue(overlap.isNull || overlap.width * overlap.height < 0.00001)
                }
            }
        }
    }

    func testDoesNotDrawMissingOrZeroValues() {
        let weights: [DiskTreemapLayout.Weight] = [.init(id: "nan", value: .nan), .init(id: "zero", value: 0), .init(id: "one", value: 1)]
        let bounds = CGRect(x: 0, y: 0, width: 110, height: 60)
        XCTAssertEqual(DiskTreemapLayout.tiles(weights, in: bounds), [.init(id: "one", rect: bounds)])
        XCTAssertTrue(DiskTreemapLayout.tiles(weights, in: .zero).isEmpty)
    }
}
