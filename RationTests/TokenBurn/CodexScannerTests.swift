import XCTest
@testable import Ration

final class CodexScannerTests: XCTestCase {
    private var root: URL!
    private var dbURL: URL!

    override func setUpWithError() throws {
        let base = try makeTempDirectory()
        root = base.appending(path: ".codex", directoryHint: .isDirectory)
        dbURL = base.appending(path: "codex-usage.sqlite")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }

    private func text(_ lines: [String]) -> Data { Data((lines.joined(separator: "\n") + "\n").utf8) }

    @discardableResult
    private func write(_ data: Data, _ path: String) throws -> URL {
        let url = root.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }

    private func scanner(batchSize: Int = 5_000) throws -> TokenBurnScanner {
        try TokenBurnScanner(databaseURL: dbURL, format: .codex, batchSize: batchSize)
    }

    private let turn = CodexUsageFixtures.turn(), usage = CodexUsageFixtures.usage(id: "1")

    func testReadsPlainAndCompressedRolloutsInBothFoldersOnly() async throws {
        try write(text([turn, usage]), "sessions/2026/12/29/rollout-a.jsonl")
        try write(CodexUsageFixtures.zstd(text([turn, CodexUsageFixtures.usage(id: "2")])), "archived_sessions/rollout-b.jsonl.zst")
        try write(text([turn, CodexUsageFixtures.usage(id: "3")]), "history.jsonl")
        try write(text([turn, CodexUsageFixtures.usage(id: "4")]), "sessions/2026/12/29/notes.jsonl")
        try write(Data("half written".utf8), "sessions/rollout-compress-locked-x.tmp")
        let report = try await scanner().scan(LogFolder(root)!)
        XCTAssertEqual(report.filesSeen, 2)
        XCTAssertEqual(report.repliesCounted, 2)
        XCTAssertEqual(report.filesUnreadable, 0)
    }

    /// Codex compresses a cold log, and unpacks it again on resume: the same
    /// replies in a new file each time.
    func testCompressingAndUnpackingALogCountsNothingTwice() async throws {
        let scanner = try scanner()
        let plain = try write(text([turn, usage]), "sessions/rollout-a.jsonl")
        _ = try await scanner.scan(LogFolder(root)!)
        try FileManager.default.removeItem(at: plain)
        let packed = try write(CodexUsageFixtures.zstd(text([turn, usage])), "sessions/rollout-a.jsonl.zst")
        var report = try await scanner.scan(LogFolder(root)!)
        XCTAssertEqual([report.repliesCounted, report.duplicatesIgnored], [0, 1])
        report = try await scanner.scan(LogFolder(root)!)
        XCTAssertEqual(report.filesUnchanged, 1)
        try FileManager.default.removeItem(at: packed)
        try write(text([turn, usage, CodexUsageFixtures.usage(id: "2")]), "sessions/rollout-a.jsonl")
        report = try await scanner.scan(LogFolder(root)!)
        XCTAssertEqual([report.repliesCounted, report.duplicatesIgnored], [1, 1])
    }

    func testAnAppendedReplyKeepsItsTurnsModelAcrossPassesAndBatches() async throws {
        let url = try write(text([CodexUsageFixtures.turn(model: "gpt-6.1-sol"), usage]), "sessions/rollout-a.jsonl")
        _ = try await scanner().scan(LogFolder(root)!)
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: text([CodexUsageFixtures.usage(id: "2"), CodexUsageFixtures.usage(id: "3"), CodexUsageFixtures.usage(id: "4")]))
        try handle.close()
        let again = try scanner(batchSize: 1)
        let report = try await again.scan(LogFolder(root)!)
        XCTAssertEqual([report.repliesCounted, report.duplicatesIgnored, report.malformedLines], [3, 0, 0], "read on from the checkpoint")
        let totals = try await again.totals(from: .distantPast, to: .distantFuture)
        XCTAssertEqual(totals.map(\.priceClass.model), ["gpt-6.1-sol"])
        XCTAssertEqual(totals.map(\.replies), [4])
    }

    /// Batches of a compressed log are kept together or not at all.
    func testACompressedLogInBatchesIsAllOrNothing() async throws {
        let lines = [turn] + (1...7).map { CodexUsageFixtures.usage(id: "\($0)") } + [CodexUsageFixtures.usage(id: "7")]
        let whole = CodexUsageFixtures.zstd(text(lines))
        let url = try write(whole.dropLast(3), "sessions/rollout-a.jsonl.zst")
        let scanner = try scanner(batchSize: 2)
        var report = try await scanner.scan(LogFolder(root)!)
        XCTAssertEqual([report.filesUnreadable, report.repliesCounted, report.duplicatesIgnored], [1, 0, 0])
        var summary = try await scanner.summary()
        XCTAssertEqual([summary.replies, summary.files], [0, 0])
        try whole.write(to: url)
        report = try await scanner.scan(LogFolder(root)!)
        XCTAssertEqual([report.filesUnreadable, report.repliesCounted, report.duplicatesIgnored], [0, 7, 1])
        summary = try await scanner.summary()
        XCTAssertEqual(summary.replies, 7)
        report = try await scanner.scan(LogFolder(root)!)
        XCTAssertEqual(report.filesUnchanged, 1)
    }

    /// Nothing outside the two folders is read, whatever a link points at.
    func testLinkedFoldersAndFilesAreNotFollowed() async throws {
        try write(text([turn, usage]), "elsewhere/rollout-a.jsonl")
        try write(text([turn, CodexUsageFixtures.usage(id: "2")]), "archived_sessions/rollout-b.jsonl")
        let manager = FileManager.default
        try manager.createSymbolicLink(at: root.appending(path: "sessions"), withDestinationURL: root.appending(path: "elsewhere"))
        try manager.createSymbolicLink(at: root.appending(path: "archived_sessions/2026"), withDestinationURL: root.appending(path: "elsewhere"))
        try manager.createSymbolicLink(at: root.appending(path: "archived_sessions/rollout-c.jsonl"),
                                       withDestinationURL: root.appending(path: "elsewhere/rollout-a.jsonl"))
        let report = try await scanner().scan(LogFolder(root)!)
        XCTAssertEqual(report.repliesCounted, 1)
    }

    /// Only the folder that was granted is read: not a link to another in its
    /// place or on its path, nor another folder.
    func testAnotherFolderInItsPlaceIsRefused() async throws {
        try write(text([turn, usage]), "sessions/rollout-a.jsonl")
        let manager = FileManager.default, base = root.deletingLastPathComponent()
        let parent = base.appending(path: "home"), granted = parent.appending(path: ".codex")
        try manager.createDirectory(at: parent, withIntermediateDirectories: true)
        try manager.moveItem(at: root, to: granted)
        let folder = try XCTUnwrap(LogFolder(granted)), scanner = try scanner()
        func refused(_ what: String) async {
            do {
                _ = try await scanner.scan(folder)
                XCTFail("read \(what)")
            } catch { XCTAssertTrue(error is LogFolder.Replaced, "\(what): \(error)") }
        }
        let moved = base.appending(path: "moved")
        try manager.moveItem(at: granted, to: moved)
        try manager.createSymbolicLink(at: granted, withDestinationURL: moved)
        await refused("through a link in its place")
        try manager.removeItem(at: granted)
        try manager.copyItem(at: moved, to: granted)
        await refused("another folder")
        try manager.removeItem(at: granted)
        try manager.moveItem(at: moved, to: granted)
        try manager.moveItem(at: parent, to: base.appending(path: "home2"))
        try manager.createSymbolicLink(at: parent, withDestinationURL: base.appending(path: "home2"))
        await refused("through a link on its path")
        try manager.removeItem(at: parent)
        try manager.moveItem(at: base.appending(path: "home2"), to: parent)
        let report = try await scanner.scan(folder)
        XCTAssertEqual(report.repliesCounted, 1)
    }

    func testALogThatCannotBeOpenedIsNotGone() async throws {
        let url = try write(text([turn, usage]), "sessions/rollout-a.jsonl")
        let scanner = try scanner()
        _ = try await scanner.scan(LogFolder(root)!)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path(percentEncoded: false))
        let report = try await scanner.scan(LogFolder(root)!)
        XCTAssertEqual(report.filesUnreadable, 1)
        let summary = try await scanner.summary()
        XCTAssertEqual(summary.goneFiles, 0)
    }

    /// What is in a folder that can't be listed is unknown, not gone.
    func testAFolderThatCannotBeListedIsReportedAndItsLogsAreNotGone() async throws {
        try write(text([turn, usage]), "sessions/2026/rollout-a.jsonl")
        let scanner = try scanner()
        _ = try await scanner.scan(LogFolder(root)!)
        let closed = root.appending(path: "sessions/2026").path(percentEncoded: false)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: closed)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: closed) }
        let report = try await scanner.scan(LogFolder(root)!)
        XCTAssertEqual(report.filesUnreadable, 1)
        let summary = try await scanner.summary()
        XCTAssertEqual(summary.goneFiles, 0)
    }

    func testOlderLogsAreCountedAsSuchUntilTheyAreGone() async throws {
        let url = try write(text([turn, CodexUsageFixtures.tokenCount]), "sessions/rollout-a.jsonl")
        try write(text([turn, usage, CodexUsageFixtures.tokenCount]), "sessions/rollout-b.jsonl")
        let scanner = try scanner()
        _ = try await scanner.scan(LogFolder(root)!)
        var summary = try await scanner.summary()
        XCTAssertEqual([summary.olderLogs, summary.replies], [1, 1])
        try FileManager.default.removeItem(at: url)
        _ = try await scanner.scan(LogFolder(root)!)
        summary = try await scanner.summary()
        XCTAssertEqual(summary.olderLogs, 0)
    }

    func testADamagedCompressedLogIsUnreadableAndTheRestAreCounted() async throws {
        try write(CodexUsageFixtures.zstd(text([turn, usage])).dropLast(8), "sessions/rollout-a.jsonl.zst")
        try write(text([turn, CodexUsageFixtures.usage(id: "2")]), "sessions/rollout-b.jsonl")
        let report = try await scanner().scan(LogFolder(root)!)
        XCTAssertEqual(report.filesUnreadable, 1)
        XCTAssertEqual(report.repliesCounted, 1)
    }
}
