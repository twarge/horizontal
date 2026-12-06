import Foundation
import Testing
import HorizontalProjectIO
@testable import HorizontalNative

/// Block instances kept laid out alike through MCP: a batch's edit of one
/// instance made in the others as only those changes in the board file,
/// previewed by a dry run and written by its commit; sync: false and a
/// batch that disagrees with itself; and sync_block_layout.
@Suite(.serialized(on: .dispatchSessions)) final class HorizontalBlockLayoutSyncMCPTests {
    private var fixture: BlockLayoutFixture!
    private var client: BlockLayoutDispatchClient!
    private let mm = 1_000_000.0

    init() throws {
        fixture = try BlockLayoutFixture(instances: 3)
        try fixture.saveToDisk()
        client = try BlockLayoutDispatchClient(path: fixture.url.path)
    }

    deinit {
        client?.close()
        fixture?.remove()
    }

    private func boardOnDisk() throws -> JSONDictionary {
        let project = try HorizontalProject.load(from: fixture.url)
        let url = project.baseURL.appendingPathComponent(try #require(project.boardFilename))
        return try JSONHelper.loadDictionary(from: url)
    }

    private func position(_ instance: Int, _ refdes: String, in board: JSONDictionary) throws -> HorizontalPoint {
        let package = try #require(board.dictionaryMap("packages").values.first {
            $0.string("component")?.lowercased() == fixture.flat(fixture.instances[instance], refdes)
        })
        let shift = try #require(package.dictionary("placement")?["shift"] as? [Any])
        return HorizontalPoint(x: JSONHelper.doubleValue(shift[0]), y: JSONHelper.doubleValue(shift[1]))
    }

    private func move(_ instance: Int, _ refdes: String, x: Double, y: Double) -> JSONDictionary {
        ["op": "place_component", "component": fixture.flat(fixture.instances[instance], refdes), "x_mm": x, "y_mm": y]
    }

    @Test func testABatchsEditOfOneInstanceIsMadeInTheOthers() throws {
        let before = try boardOnDisk()
        let result = try #require(try client.result("apply", ["ops": [move(0, "R2", x: 5, y: 3)]]) as? JSONDictionary)
        #expect((result.dictionary("synced")?["instances"] as? [String]) == ["I2", "I3"])
        let after = try boardOnDisk()
        #expect(try position(0, "R2", in: after) == HorizontalPoint(x: 5 * mm, y: 3 * mm))
        #expect(try position(1, "R2", in: after) == HorizontalPoint(x: 25 * mm, y: 3 * mm))
        #expect(try position(2, "R2", in: after) == HorizontalPoint(x: 45 * mm, y: 3 * mm))
        // Nothing else in the file changed.
        for key in Set(before.keys).union(after.keys) where key != "packages" {
            #expect((before[key] as? NSObject)?.isEqual(after[key]) ?? (before[key] == nil && after[key] == nil), Comment(rawValue: key))
        }
        let changed = after.dictionaryMap("packages").filter { key, value in
            !((before.dictionaryMap("packages")[key] as NSDictionary?)?.isEqual(to: value) ?? false)
        }
        #expect(changed.count == 3, "the three R2s")
    }

    @Test func testSyncFalseEditsOnlyWhatTheBatchNames() throws {
        let result = try #require(try client.result("apply", ["ops": [move(0, "R2", x: 5, y: 3)], "sync": false]) as? JSONDictionary)
        #expect(result["synced"] == nil)
        #expect(try position(1, "R2", in: try boardOnDisk()) == HorizontalPoint(x: 25 * mm, y: 0))
    }

    @Test func testADryRunShowsTheSyncAndItsCommitWritesIt() throws {
        let dry = try #require(try client.result("apply", ["ops": [move(0, "R3", x: 10, y: -2)], "dry_run": true]) as? JSONDictionary)
        #expect((dry.dictionary("synced")?["instances"] as? [String]) == ["I2", "I3"])
        #expect(try position(1, "R3", in: try boardOnDisk()) == HorizontalPoint(x: 30 * mm, y: 0), "a dry run writes nothing")
        let digest = try #require(dry.string("plan_digest"))
        let revision = try #require(dry.string("before_revision"))
        let commit = try #require(try client.result("apply", [
            "plan_digest": digest, "expected_revision": revision, "operation_id": UUID().uuidString,
        ]) as? JSONDictionary)
        #expect(commit.string("status") == "committed")
        #expect(try position(1, "R3", in: try boardOnDisk()) == HorizontalPoint(x: 30 * mm, y: -2 * mm))
        #expect(try position(2, "R3", in: try boardOnDisk()) == HorizontalPoint(x: 50 * mm, y: -2 * mm))
    }

    @Test func testABatchThatDisagreesWithItselfIsRefused() throws {
        let response = try client.call("apply", ["ops": [move(0, "R2", x: 5, y: 3), move(1, "R2", x: 25, y: -3)]])
        let error = try #require(response["error"] as? JSONDictionary)
        #expect((error.dictionary("data")?.dictionary("details")?.string("reason") ?? error.dictionary("data")?.string("reason"))
                == "block_sync_conflict", "\(error)")
        #expect(try position(0, "R2", in: try boardOnDisk()) == HorizontalPoint(x: 5 * mm, y: 0), "nothing was written")
    }

    @Test func testSyncBlockLayoutLaysAnInstanceOutAsAnotherIs() throws {
        // I2's parts moved apart, on their own.
        _ = try client.result("apply", ["ops": [move(1, "R2", x: 25, y: 6), move(1, "R3", x: 30, y: 9)], "sync": false])
        let listed = try #require(try client.result("list_block_instances") as? [JSONDictionary])
        #expect((listed.first { $0.string("refdes") == "I1" }?.dictionary("board")?["in_sync_with"] as? [String]) == ["I3"])

        let result = try #require(try client.result("sync_block_layout", ["source": "I1", "targets": ["I2"]]) as? JSONDictionary)
        #expect((result["instances"] as? [String]) == ["I2"])
        let board = try boardOnDisk()
        #expect(try position(1, "R2", in: board) == HorizontalPoint(x: 25 * mm, y: 0))
        #expect(try position(1, "R3", in: board) == HorizontalPoint(x: 30 * mm, y: 0))
        let again = try #require(try client.result("list_block_instances") as? [JSONDictionary])
        #expect((again.first { $0.string("refdes") == "I1" }?.dictionary("board")?["in_sync_with"] as? [String]) == ["I2", "I3"])
    }
}
