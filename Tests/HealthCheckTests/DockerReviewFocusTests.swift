import XCTest
@testable import HealthCheck

final class DockerReviewFocusTests: XCTestCase {
    func testPicksLargestMeasuredLowerRiskCandidateOnly() {
        let items = [
            candidate("cache", .buildCache, 100),
            candidate("orphan", .danglingImages, 200),
            candidate("volume", .unusedVolumes, 900),
            candidate("container", .stoppedContainers, 800),
            candidate("tagged", .unusedImages, 600),
        ]
        XCTAssertEqual(DockerReviewFocus.choose(from: items)?.id, "orphan")
    }

    func testNoSuggestionForUnmeasuredOrZeroItems() {
        XCTAssertNil(DockerReviewFocus.choose(from: [candidate("zero", .buildCache, 0),
                                                      candidate("unknown", .danglingImages, nil)]))
    }

    private func candidate(_ id: String, _ kind: DockerCleanup, _ size: Int64?) -> DockerCleanupCandidate {
        .init(id: id, name: id, detail: "", size: size, kind: kind)
    }
}
