import Foundation
import XCTest
@testable import HealthCheck

final class DockerStoreTests: XCTestCase {
    func testSizeAndLineFormats() throws {
        XCTAssertEqual(DockerStore.parseSize("16.43 MB (70%)"), 16_430_000)
        XCTAssertEqual(DockerStore.parseSize("12.3MB (virtual 1.2GB)"), 12_300_000)
        XCTAssertEqual(DockerStore.parseSize("2 MiB"), 2_097_152)
        XCTAssertEqual(DockerStore.parseSize("999999999999999999999 TB"), 0)
        XCTAssertEqual(DockerStore.parseSize("N/A"), 0)
        XCTAssertNil(DockerStore.parseMeasuredSize("N/A"))
        XCTAssertNil(DockerStore.parseMeasuredSize("42 bananas"))
        XCTAssertEqual(DockerStore.parseMeasuredSize("0 B"), 0)
        XCTAssertEqual(DockerStore.decodedLines("{\"TotalCount\":3}\n{\"TotalCount\":\"4\"}")?.map { $0.string("TotalCount") }, ["3", "4"])
        XCTAssertEqual(DockerStore.decodedLines("[{\"TotalCount\":3}]")?.count, 1)
        XCTAssertNil(DockerStore.decodedLines("invalid"))
    }

    @MainActor func testDockerCLIInventoryAndUsage() async throws {
        let (directory, cli) = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DockerStore(executableOverride: cli.path)
        await store.refresh()

        XCTAssertEqual(store.status, .running(version: "27.4.0"))
        XCTAssertNil(store.inventoryWarning)
        XCTAssertNil(store.usageWarning)
        XCTAssertTrue(store.hasUsageDetails)
        XCTAssertEqual(store.containers.first?.size, 12_300_000)
        XCTAssertEqual(store.volumes.first?.size, 126_000_000)
        XCTAssertEqual(store.projects.first?.name, "demo")
        XCTAssertEqual(store.containers.first?.configFiles, ["/tmp/demo/compose.yaml", "/tmp/demo/dev.yaml"])
        XCTAssertEqual(store.containers.first?.hostPorts, [15432, 8080, 8081, 5300])
        XCTAssertEqual(Set(store.portMap.keys), [15432, 8080, 8081])
        XCTAssertEqual(store.images.count, 1)
        XCTAssertEqual(store.images.first?.containers, 1)
        XCTAssertEqual(store.summary.first?.reclaimable, 11_630_000)
        XCTAssertEqual(store.count(.unusedVolumes), 0)
    }

    @MainActor func testPartialAndOfflineAreDistinctFromEmpty() async throws {
        let (directory, cli) = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DockerStore(executableOverride: cli.path)
        try Data().write(to: directory.appendingPathComponent("partial"))
        await store.refresh()
        XCTAssertNotNil(store.inventoryWarning)
        XCTAssertNotNil(store.usageWarning)
        XCTAssertFalse(store.hasUsageDetails)
        XCTAssertFalse(store.volumes.first?.isUnused ?? true)
        XCTAssertFalse(store.images.first?.isUnused ?? true)
        XCTAssertEqual(store.images.count, 1, "multiple tags must not duplicate an image card")

        try Data().write(to: directory.appendingPathComponent("offline"))
        await store.refresh()
        if case .notResponding = store.status {} else { XCTFail("Offline engine shown as online") }
        XCTAssertTrue(store.portMap.isEmpty)
        XCTAssertTrue(store.summary.isEmpty)
        XCTAssertNil(store.lastUpdate)
        XCTAssertNil(store.candidates(.danglingImages), "offline is not a confirmed empty category")
    }

    @MainActor func testCleanupReviewClassifiesWithoutCountingActiveObjectsOrDuplicates() async throws {
        let (directory, cli) = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data().write(to: directory.appendingPathComponent("review"))
        let store = DockerStore(executableOverride: cli.path)
        await store.refresh()
        XCTAssertTrue(store.hasUsageDetails)
        XCTAssertEqual(store.candidates(.danglingImages)?.map(\.name), ["<sem nome> 987654abcdef"])
        XCTAssertEqual(store.candidates(.unusedImages)?.map(\.name), ["spare:latest"])
        XCTAssertEqual(store.candidates(.stoppedContainers)?.map(\.name), ["demo-old-1"])
        XCTAssertEqual(store.candidates(.unusedVolumes)?.map(\.name), ["unattached"])
        XCTAssertNil(store.candidates(.unusedVolumes)?.first?.size, "a missing measurement is not a zero")
        XCTAssertNil(store.candidates(.stoppedContainers)?.first?.size)
        XCTAssertEqual(store.candidates(.buildCache)?.map(\.id), ["discardable"])
        XCTAssertEqual(store.candidates(.buildCache)?.first?.size, 1_500_000)
    }

    private func fixture() throws -> (URL, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let cli = folder.appendingPathComponent("docker-fixture")
        try Self.fixtureScript.write(to: cli, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
        return (folder, cli)
    }

    // Synthetic Docker CLI 27-shaped payloads; never connects to a real daemon.
    private static let fixtureScript = #"""
    #!/bin/sh
    cd -- "$(dirname -- "$0")" || exit 1
    case "$1" in
      version)
        if [ -e offline ]; then echo 'Error: engine unavailable' >&2; exit 1; fi
        echo 27.4.0 ;;
      ps)
        if [ -e partial ]; then echo 'Error: cannot list containers' >&2; exit 1; fi
        cat <<'JSON'
    {"ID":"123456abcdef","Names":"demo-db-1","Image":"postgres:16","State":"running","Status":"Up 1 minute","Ports":"0.0.0.0:15432->5432/tcp, [::]:15432->5432/tcp, 127.0.0.1:8080-8081->80-81/tcp, 127.0.0.1:5300->53/udp, 5432/tcp","Labels":"com.docker.compose.project=demo,com.docker.compose.service=db,com.docker.compose.project.config_files=/tmp/demo/compose.yaml,/tmp/demo/dev.yaml,com.docker.compose.project.working_dir=/tmp/demo"}
    JSON
        if [ -e review ]; then
          cat <<'JSON'
    {"ID":"111111aaaaaa","Names":"demo-old-1","Image":"postgres:16","State":"exited","Status":"Exited","Labels":"com.docker.compose.project=demo"}
    {"ID":"222222bbbbbb","Names":"demo-pause-1","Image":"postgres:16","State":"paused","Status":"Paused","Labels":"com.docker.compose.project=demo"}
    {"ID":"333333cccccc","Names":"demo-restart-1","Image":"postgres:16","State":"restarting","Status":"Restarting","Labels":"com.docker.compose.project=demo"}
    JSON
        fi
        ;;
      volume)
        echo '{"Name":"demo_db","Labels":"com.docker.compose.project=demo"}'
        if [ -e review ]; then echo '{"Name":"unattached","Labels":"com.docker.compose.project=demo"}'; fi ;;
      images)
        cat <<'JSON'
    {"ID":"abcdef123456","Repository":"postgres","Tag":"16","Size":"425MB"}
    {"ID":"abcdef123456","Repository":"postgres","Tag":"latest","Size":"425MB"}
    JSON
        ;;
      system)
        if [ "$3" = "-v" ]; then
          if [ -e partial ]; then echo 'detailed output unavailable' >&2; exit 1; fi
          if [ -e review ]; then
            cat <<'JSON'
    {"Images":[{"ID":"987654abcdef0000","Repository":"<none>","Tag":"<none>","UniqueSize":"2 MB","Containers":"0"},{"ID":"111111bbbbbb0000","Repository":"spare","Tag":"latest","UniqueSize":"7 MB","Containers":"0"},{"ID":"222222aaaaaa0000","Repository":"<none>","Tag":"<none>","UniqueSize":"12 MB","Containers":"1"}],"Containers":[],"Volumes":[{"Name":"demo_db","Links":"1","Size":"126 MB"},{"Name":"unattached","Links":"0","Size":"N/A"}],"BuildCache":[{"ID":"discardable","CacheType":"regular","Shared":"true","InUse":"false","Size":"1.5 MB"},{"ID":"building*","CacheType":"regular","Shared":"false","InUse":"true","Size":"13 MB"}]}
    JSON
          else
            cat <<'JSON'
    {"Images":[{"ID":"sha256:abcdef1234569999","Repository":"postgres","Tag":"16","Size":"425MB","UniqueSize":"110MB","Containers":"1"}],"Containers":[{"ID":"123456abcdef9999","Size":"12.3MB"}],"Volumes":[{"Name":"demo_db","Links":"1","Size":"126MB"}],"BuildCache":[]}
    JSON
          fi
        else
          echo '{"Type":"Images","TotalCount":"1","Active":"1","Size":"16.43 MB","Reclaimable":"11.63 MB (70%)"}'
        fi ;;
      *) exit 127 ;;
    esac
    """#
}
