import Foundation
import Testing
@testable import HorizontalNative

/// The built-in clone, judged by git itself: a history git packs is read,
/// written out and checked out, and the result passes `git fsck`, has
/// nothing for `git status` to report and is on the same commit.
@Suite(.serialized(on: .poolRegistry, .standardDefaults)) final class HorizontalGitCloneTests {
    private var root: URL!

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("HorizontalGitCloneTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    @discardableResult
    private func git(_ arguments: [String], in directory: URL, input: Data? = nil) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", directory.path] + arguments
        process.environment = ["GIT_AUTHOR_NAME": "Test", "GIT_AUTHOR_EMAIL": "test@example.com",
                               "GIT_COMMITTER_NAME": "Test", "GIT_COMMITTER_EMAIL": "test@example.com",
                               "HOME": root.path, "PATH": "/usr/bin:/bin"]
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        let stdin = Pipe()
        process.standardInput = stdin
        try process.run()
        if let input { stdin.fileHandleForWriting.write(input) }
        try stdin.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let errorText = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw NSError(domain: "git", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: "git \(arguments.joined(separator: " ")): \(errorText)"])
        }
        return data
    }

    private func text(_ data: Data) -> String {
        String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A history with nested folders, an executable, a symlink, an empty
    /// file and a file edited many times, so the pack holds deltas.
    private func makeSource() throws -> URL {
        let source = root.appendingPathComponent("source", isDirectory: true)
        try FileManager.default.createDirectory(at: source.appendingPathComponent("parts/passive", isDirectory: true), withIntermediateDirectories: true)
        try git(["init", "-q", "-b", "master"], in: source)
        var long = (0..<400).map { "line \($0) of a pool item that changes a little each commit" }
        for commit in 0..<12 {
            long[commit * 7] = "edited in commit \(commit)"
            try Data(long.joined(separator: "\n").utf8).write(to: source.appendingPathComponent("parts/passive/resistor.json"))
            try Data("{\"commit\": \(commit)}\n".utf8).write(to: source.appendingPathComponent("pool.json"))
            if commit == 0 {
                try Data("#!/bin/sh\necho update\n".utf8).write(to: source.appendingPathComponent("update.sh"))
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: source.appendingPathComponent("update.sh").path)
                try FileManager.default.createSymbolicLink(atPath: source.appendingPathComponent("latest").path, withDestinationPath: "parts/passive/resistor.json")
                try Data().write(to: source.appendingPathComponent("parts/empty.json"))
                try Data((0..<4096).map { UInt8($0 % 251) }).write(to: source.appendingPathComponent("parts/model.step"))
            }
            try git(["add", "-A"], in: source)
            try git(["commit", "-q", "-m", "commit \(commit)"], in: source)
        }
        try git(["repack", "-adq", "--depth=50", "--window=50"], in: source)
        return source
    }

    private func clone(pack packData: Data, branch: String = "refs/heads/master", head: String, into destination: URL) throws -> HorizontalGitPack {
        let pack = try HorizontalGitPack(packData)
        try pack.index()
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        try HorizontalGitRepository.writeRepository(pack: packData, packObjects: pack, branch: branch, commit: head,
                                                    remote: URL(string: "https://example.com/pool.git")!, into: destination)
        try HorizontalGitRepository.checkOut(commit: HorizontalGitPack.id(hex: head)!, from: pack, into: destination)
        return pack
    }

    @Test func testAPackGitWritesIsClonedIntoARepositoryGitAccepts() throws {
        let source = try makeSource()
        let head = text(try git(["rev-parse", "HEAD"], in: source))
        for offsets in [true, false] {
            // Deltas on a base by its offset, and by its name.
            let packData = try git(["pack-objects", "--stdout", "--revs", "-q"] + (offsets ? ["--delta-base-offset"] : []),
                                   in: source, input: Data("HEAD\n".utf8))
            let destination = root.appendingPathComponent(offsets ? "clone-ofs" : "clone-ref", isDirectory: true)
            let pack = try clone(pack: packData, head: head, into: destination)

            #expect(pack.objectCount > 30)
            #expect(text(try git(["rev-parse", "HEAD"], in: destination)) == head)
            #expect(text(try git(["rev-parse", "--abbrev-ref", "HEAD"], in: destination)) == "master")
            try git(["fsck", "--full", "--strict"], in: destination)
            #expect(text(try git(["status", "--porcelain", "--untracked-files=all"], in: destination)) == "",
                    "the index and the files agree with the commit")
            #expect(text(try git(["rev-list", "--count", "HEAD"], in: destination)) == "12", "the whole history came")
            #expect(text(try git(["config", "remote.origin.url"], in: destination)) == "https://example.com/pool.git")
            #expect(text(try git(["rev-parse", "origin/master"], in: destination)) == head)
            // What the files are, not only that git agrees.
            #expect(try String(contentsOf: destination.appendingPathComponent("pool.json"), encoding: .utf8) == "{\"commit\": 11}\n")
            #expect(FileManager.default.isExecutableFile(atPath: destination.appendingPathComponent("update.sh").path))
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: destination.appendingPathComponent("latest").path)
                    == "parts/passive/resistor.json")
            #expect(try Data(contentsOf: destination.appendingPathComponent("parts/empty.json")).count == 0)
            #expect(try Data(contentsOf: destination.appendingPathComponent("parts/model.step"))
                    == Data(contentsOf: source.appendingPathComponent("parts/model.step")))
        }
    }

    @Test func testTheIndexOfThePackIsTheOneGitWrites() throws {
        let source = try makeSource()
        let packData = try git(["pack-objects", "--stdout", "--revs", "-q", "--delta-base-offset"], in: source, input: Data("HEAD\n".utf8))
        let pack = try HorizontalGitPack(packData)
        try pack.index()
        let packURL = root.appendingPathComponent("check.pack")
        try packData.write(to: packURL)
        // git index-pack writes the index from the pack alone.
        try git(["index-pack", packURL.path], in: source)
        #expect(try pack.indexFile() == Data(contentsOf: root.appendingPathComponent("check.idx")), "byte for byte")
    }

    @Test func testACorruptPackIsRefused() throws {
        let source = try makeSource()
        var packData = try git(["pack-objects", "--stdout", "--revs", "-q"], in: source, input: Data("HEAD\n".utf8))
        packData[packData.count / 2] ^= 0xFF
        if let error = #expect(throws: (any Error).self, performing: { try HorizontalGitPack(packData) }) {
            #expect((error as? HorizontalGitCloneError) == .corruptPack("its checksum doesn't match"))
        }
    }

    // MARK: - Protocol

    @Test func testTheAdvertisementNamesTheRefsAndHeadsBranch() throws {
        var reply = HorizontalGitProtocol.pktLine("# service=git-upload-pack\n")
        reply.append(HorizontalGitProtocol.flush)
        let head = String(repeating: "a", count: 40)
        let tag = String(repeating: "b", count: 40)
        reply.append(HorizontalGitProtocol.pktLine("\(head) HEAD\0multi_ack side-band-64k ofs-delta symref=HEAD:refs/heads/master agent=git/github\n"))
        reply.append(HorizontalGitProtocol.pktLine("\(head) refs/heads/master\n"))
        reply.append(HorizontalGitProtocol.pktLine("\(tag) refs/tags/v1\n"))
        reply.append(HorizontalGitProtocol.pktLine("\(head) refs/tags/v1^{}\n"))
        reply.append(HorizontalGitProtocol.flush)
        let advertisement = try HorizontalGitProtocol.advertisement(from: reply)
        #expect(advertisement.headBranch == "refs/heads/master")
        #expect(advertisement.id(of: "refs/heads/master") == head)
        #expect(advertisement.refs.map(\.name) == ["HEAD", "refs/heads/master", "refs/tags/v1"], "a peeled tag isn't a ref")
        #expect(HorizontalGitProtocol.SideBand(advertisement.capabilities) == .large)

        let request = String(decoding: HorizontalGitProtocol.uploadPackRequest(want: head, capabilities: advertisement.capabilities), as: UTF8.self)
        #expect(request == "005dwant \(head) side-band-64k ofs-delta agent=horizontal/1\n00000009done\n")

        #expect(throws: (any Error).self, "a dumb server's plain list") { try HorizontalGitProtocol.advertisement(from: Data("\(head)\trefs/heads/master\n".utf8)) }
    }

    @Test func testThePackComesOutOfTheSideBandAndAServerErrorIsReported() throws {
        var reply = HorizontalGitProtocol.pktLine("NAK\n")
        reply.append(HorizontalGitProtocol.pktLine(Data([2]) + Data("Counting objects: 3\n".utf8)))
        reply.append(HorizontalGitProtocol.pktLine(Data([1]) + Data("PACK".utf8)))
        reply.append(HorizontalGitProtocol.pktLine(Data([1]) + Data([0, 0, 0, 2])))
        reply.append(HorizontalGitProtocol.flush)
        #expect(try HorizontalGitProtocol.pack(fromUploadPackResponse: reply, sideBand: .large) == Data("PACK".utf8) + Data([0, 0, 0, 2]))

        var failed = HorizontalGitProtocol.pktLine("NAK\n")
        failed.append(HorizontalGitProtocol.pktLine(Data([3]) + Data("upload-pack: not our ref\n".utf8)))
        if let error = #expect(throws: (any Error).self, performing: { try HorizontalGitProtocol.pack(fromUploadPackResponse: failed, sideBand: .large) }) {
            #expect((error as? HorizontalGitCloneError) == .server("upload-pack: not our ref"))
        }
        #expect(try HorizontalGitProtocol.pack(fromUploadPackResponse: HorizontalGitProtocol.pktLine("NAK\n") + Data("PACK".utf8), sideBand: .none)
                == Data("PACK".utf8))
    }

    @Test func testEndpointsFollowTheRemote() {
        let remote = URL(string: "https://github.com/horizon-eda/horizon-pool.git/")!
        #expect(HorizontalGitClone.endpoint(remote, "info/refs?service=git-upload-pack").absoluteString
                == "https://github.com/horizon-eda/horizon-pool.git/info/refs?service=git-upload-pack")
    }

    /// Over the network, when asked: HORIZONTAL_NETWORK_TESTS=1.
    @Test(.requiresNetwork) func testCloningAPublicRepositoryOverHTTPS() async throws {
        if !(ProcessInfo.processInfo.environment["HORIZONTAL_NETWORK_TESTS"] == "1") { try Test.cancel("set HORIZONTAL_NETWORK_TESTS=1") }
        let remote = URL(string: ProcessInfo.processInfo.environment["HORIZONTAL_CLONE_URL"] ?? "https://github.com/octocat/Hello-World.git")!
        let destination = root.appendingPathComponent("network-clone", isDirectory: true)
        let result = try await HorizontalGitClone.clone(remote, into: destination)
        #expect(text(try git(["rev-parse", "HEAD"], in: destination)) == result.commit)
        try git(["fsck", "--full"], in: destination)
        #expect(text(try git(["status", "--porcelain"], in: destination)) == "")
    }

    @Test func testAFolderWithFilesInItIsRefused() async throws {
        let destination = root.appendingPathComponent("occupied", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: destination.appendingPathComponent("notes.txt"))
        do {
            _ = try await HorizontalGitClone.clone(URL(string: "https://example.invalid/pool.git")!, into: destination)
            Issue.record("it cloned into a folder with files in it")
        } catch {
            #expect((error as? HorizontalGitCloneError) == .destinationNotEmpty(destination.path))
        }
        #expect(FileManager.default.fileExists(atPath: destination.appendingPathComponent("notes.txt").path), "and left the folder alone")
    }
}

/// The offer's clone: where it goes, and that what it leaves is registered.
@MainActor
@Suite(.serialized(on: .poolRegistry, .standardDefaults)) final class HorizontalDefaultPoolCloneTests {
    private var root: URL!

    init() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("HorizontalDefaultPoolCloneTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        HorizontalPoolRegistryStore.defaults = try #require(UserDefaults(suiteName: "HorizontalDefaultPoolCloneTests-\(UUID().uuidString)"))
        HorizontalDefaultPool.defaults = try #require(UserDefaults(suiteName: "HorizontalDefaultPoolCloneTests-offer-\(UUID().uuidString)"))
        // The offer waits while the app is read-only, as a new install is.
        HorizontalDefaultPool.defaults.set(false, forKey: HorizontalOperationDefaults.readOnlyOperationKey)
        HorizontalDefaultPool.offeredThisLaunch = false
        HorizontalPoolLibrary.invalidateCache()
    }

    isolated deinit {
        for url in HorizontalPoolRegistryStore.poolURLs() {
            HorizontalPoolRegistryStore.removePool(at: url)
        }
        HorizontalPoolRegistryStore.defaults = .standard
        HorizontalDefaultPool.defaults = .standard
        HorizontalDefaultPool.offeredThisLaunch = false
        HorizontalPoolLibrary.invalidateCache()
        try? FileManager.default.removeItem(at: root)
    }

    private func writeDefaultPool(in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{\"type\": \"pool\", \"uuid\": \"\(HorizontalDefaultPool.uuid)\", \"name\": \"Default pool\"}\n".utf8)
            .write(to: folder.appendingPathComponent("pool.json"))
    }

    private func settle(_ clone: HorizontalDefaultPoolClone, timeout: TimeInterval = 120) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while case .cloning = clone.state {
            guard Date() < deadline else { Issue.record("the clone didn't finish"); return }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    @Test func testTheCloneGoesIntoAnEmptyFolderOrANewFolderInIt() throws {
        let empty = root.appendingPathComponent("empty", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        #expect(HorizontalDefaultPool.destination(in: empty) == empty)

        let documents = root.appendingPathComponent("documents", isDirectory: true)
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: documents.appendingPathComponent("notes.txt"))
        #expect(HorizontalDefaultPool.destination(in: documents) == documents.appendingPathComponent("horizon-pool", isDirectory: true))

        // The clone itself, picked again, isn't cloned into.
        let pool = root.appendingPathComponent("pool", isDirectory: true)
        try writeDefaultPool(in: pool)
        #expect(HorizontalDefaultPool.destination(in: pool) == pool)
    }

    @Test func testAFolderHoldingTheDefaultPoolIsRegisteredAsItIs() async throws {
        try writeDefaultPool(in: root.appendingPathComponent("horizon-pool", isDirectory: true))
        try Data("mine".utf8).write(to: root.appendingPathComponent("notes.txt"))
        #expect(!HorizontalDefaultPool.isRegistered)

        let clone = HorizontalDefaultPoolClone()
        clone.start(in: root)
        try await settle(clone)
        let pool = root.appendingPathComponent("horizon-pool", isDirectory: true)
        #expect(clone.state == .finished(pool))
        #expect(HorizontalDefaultPool.isRegistered)
        #expect(HorizontalPoolRegistryStore.poolURLs().map(\.standardizedFileURL) == [pool.standardizedFileURL])
        #expect(!HorizontalDefaultPool.shouldOfferAtLaunch, "not offered to someone who has it")
    }

    private func writePool(in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{\"type\": \"pool\", \"uuid\": \"11111111-2222-3333-4444-555555555555\", \"name\": \"Mine\"}\n".utf8)
            .write(to: folder.appendingPathComponent("pool.json"))
    }

    @Test func testTheOfferComesBackAtEachLaunchWhileNoPoolIsRegistered() throws {
        #expect(HorizontalDefaultPool.shouldOfferAtLaunch, "no pool registered yet")
        try writePool(in: root.appendingPathComponent("mine", isDirectory: true))
        #expect(HorizontalPoolRegistry.shared.addPool(at: root.appendingPathComponent("mine", isDirectory: true)))
        #expect(!HorizontalDefaultPool.shouldOfferAtLaunch, "any registered pool stops it, not only the default")
        for url in HorizontalPoolRegistryStore.poolURLs() {
            HorizontalPoolRegistryStore.removePool(at: url)
        }
        #expect(HorizontalDefaultPool.shouldOfferAtLaunch, "offered again once no pool is registered")
    }

    @Test func testAReadOnlyAppHoldsTheOfferUntilReadOnlyIsTurnedOff() {
        HorizontalDefaultPool.defaults.removeObject(forKey: HorizontalOperationDefaults.readOnlyOperationKey)
        #expect(!HorizontalDefaultPool.takeLaunchOffer(), "a new install is read-only and isn't asked")
        HorizontalDefaultPool.defaults.set(true, forKey: HorizontalOperationDefaults.readOnlyOperationKey)
        #expect(!HorizontalDefaultPool.takeLaunchOffer(), "nor one set read-only")
        #expect(!HorizontalDefaultPool.offeredThisLaunch, "the offer is held, not spent")
        HorizontalDefaultPool.defaults.set(false, forKey: HorizontalOperationDefaults.readOnlyOperationKey)
        #expect(HorizontalDefaultPool.takeLaunchOffer(), "asked once read-only is off")
        #expect(!HorizontalDefaultPool.takeLaunchOffer(), "and only once")
    }

    @Test func testTheOfferIsTakenOncePerLaunch() {
        #expect(HorizontalDefaultPool.takeLaunchOffer(), "the launch's offer")
        #expect(!HorizontalDefaultPool.takeLaunchOffer(), "not again for the next project or a reopen")
        #expect(!HorizontalDefaultPool.shouldOfferAtLaunch)
        HorizontalDefaultPool.offeredThisLaunch = false
        #expect(HorizontalDefaultPool.shouldOfferAtLaunch, "the next launch offers it again")
    }

    @Test func testDontAskStopsTheOfferAtLaunchUntilItIsUnticked() {
        HorizontalDefaultPool.dontAsk = true
        #expect(!HorizontalDefaultPool.shouldOfferAtLaunch, "no pool, but asked not to be offered")
        HorizontalDefaultPool.dontAsk = false
        #expect(HorizontalDefaultPool.shouldOfferAtLaunch, "offered again once unticked")
    }

    @Test func testAPoolOnDiskIsAddedAsItIs() throws {
        let pool = root.appendingPathComponent("my-pool", isDirectory: true)
        try writePool(in: pool)
        let clone = HorizontalDefaultPoolClone()
        clone.addExisting(at: pool)
        #expect(clone.state == .finished(pool))
        #expect(clone.notAPool == nil)
        #expect(HorizontalPoolRegistryStore.poolURLs().map(\.standardizedFileURL) == [pool.standardizedFileURL])
        #expect(!HorizontalDefaultPool.shouldOfferAtLaunch)
    }

    @Test func testAFolderWithoutAPoolJSONIsTurnedAwayAndNotRegistered() throws {
        let folder = root.appendingPathComponent("notes", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let clone = HorizontalDefaultPoolClone()
        clone.addExisting(at: folder)
        #expect(clone.state == .offer, "the offer stays up to pick again")
        #expect(clone.notAPool == "notes")
        #expect(HorizontalPoolRegistryStore.poolURLs().isEmpty)
    }

    /// Over the network, when asked: HORIZONTAL_NETWORK_TESTS=1. The whole
    /// default pool, about 15 s.
    @Test(.requiresNetwork) func testTheDefaultPoolIsClonedAndRegistered() async throws {
        if !(ProcessInfo.processInfo.environment["HORIZONTAL_NETWORK_TESTS"] == "1") { try Test.cancel("set HORIZONTAL_NETWORK_TESTS=1") }
        let clone = HorizontalDefaultPoolClone()
        clone.start(in: root)
        try await settle(clone, timeout: 600)
        #expect(clone.state == .finished(root))
        #expect(HorizontalDefaultPool.isDefaultPool(root))
        #expect(HorizontalDefaultPool.isRegistered)
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent(".git/config").path))
    }

    @Test(.requiresNetwork) func testCancellingTheCloneTakesBackWhatItWrote() async throws {
        if !(ProcessInfo.processInfo.environment["HORIZONTAL_NETWORK_TESTS"] == "1") { try Test.cancel("set HORIZONTAL_NETWORK_TESTS=1") }
        let clone = HorizontalDefaultPoolClone()
        clone.start(in: root)
        // Partway through the download.
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline {
            if case .cloning(let progress) = clone.state, progress.phase == .receiving { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        clone.cancel()
        try await settle(clone)
        #expect(clone.state == .offer)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == [], "the folder is as it was")
        #expect(!HorizontalDefaultPool.isRegistered)
    }
}
