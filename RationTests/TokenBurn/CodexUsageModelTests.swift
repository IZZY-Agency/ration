import XCTest
@testable import Ration

@MainActor
final class CodexUsageModelTests: XCTestCase {
    private var base: URL!
    private var codexFolder: URL { base.appending(path: ".codex", directoryHint: .isDirectory) }
    private var databaseURL: URL { base.appending(path: "codex-usage.sqlite") }
    private let access = FakeFolderAccess()

    override func setUp() async throws {
        base = try makeTempDirectory()
        try write([CodexUsageFixtures.turn(), CodexUsageFixtures.usage(id: "1")], to: "sessions/2026/12/29/rollout-a.jsonl")
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: base) }

    private func write(_ lines: [String], to path: String) throws {
        let url = codexFolder.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
    }

    private func makeModel() -> CodexUsageModel {
        CodexUsageModel(dependencies: .init(
            folderAccess: access,
            settings: JSONFileStore(fileURL: base.appending(path: "codex-usage.json"), defaultValue: TokenBurnSettings()),
            databaseURL: databaseURL, scanInterval: .infinity))
    }

    private func rows(_ model: CodexUsageModel) async -> [StatisticsRow] {
        (try? await model.statisticsRows(from: .distantPast, to: .distantFuture, byAccount: false)) ?? []
    }

    func testOffUntilTheFolderIsGrantedAndNothingIsOpened() async {
        let model = makeModel()
        await model.start()
        XCTAssertEqual(model.phase, .off)
        XCTAssertFalse(model.isEnabled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: databaseURL.path(percentEncoded: false)))
        XCTAssertEqual(access.accessing, [])
        let none = await rows(model)
        XCTAssertEqual(none, [])
    }

    func testEnablingCountsAndHandsOutRowsOnNoAccount() async throws {
        let model = makeModel()
        var changes = 0
        let watching = model.statisticsDidChange.sink { changes += 1 }
        defer { watching.cancel() }
        let enabled = await model.enable(folder: codexFolder)
        XCTAssertTrue(enabled)
        await model.scanNow()
        XCTAssertEqual(model.phase, .ready)
        XCTAssertNotNil(model.countedThrough)
        XCTAssertEqual(model.folderName, ".codex")
        XCTAssertGreaterThan(changes, 0)
        let counted = await rows(model)
        XCTAssertEqual(counted.map(\.total.priceClass.model), ["gpt-6.2-sol"])
        XCTAssertEqual(counted.map(\.source), [.codex])
        XCTAssertEqual(counted.map(\.account), [nil], "the log says who began a session, not who used it")
        await model.stop()
        XCTAssertEqual(access.accessing, [], "the grant is released")
    }

    /// The window learns of every change of state after it is made.
    func testAStoreThatDoesNotOpenIsToldToTheWindow() async throws {
        try Data(repeating: 0x5A, count: 8_192).write(to: databaseURL)
        let model = makeModel()
        var seen: [TokenBurnModel.Phase] = []
        let watching = model.statisticsDidChange.sink { seen.append(model.phase) }
        defer { watching.cancel() }
        let enabled = await model.enable(folder: codexFolder)
        XCTAssertFalse(enabled)
        XCTAssertEqual(seen, [.failed])
    }

    func testAFolderWithoutSessionsIsRefusedAndNotKept() async {
        let model = makeModel()
        let enabled = await model.enable(folder: base)
        XCTAssertFalse(enabled)
        XCTAssertEqual(model.enableProblem, .noSessions)
        XCTAssertEqual(model.phase, .off)
        XCTAssertEqual(access.accessing, [])
        await model.start()
        XCTAssertEqual(model.phase, .off, "nothing was saved")
    }

    func testAFolderWithOnlyArchivedSessionsIsCodexs() async throws {
        try FileManager.default.moveItem(at: codexFolder.appending(path: "sessions"), to: codexFolder.appending(path: "archived_sessions"))
        let model = makeModel()
        let enabled = await model.enable(folder: codexFolder)
        XCTAssertTrue(enabled)
        await model.scanNow()
        XCTAssertEqual(model.summary?.replies, 1)
        try FileManager.default.removeItem(at: codexFolder.appending(path: "archived_sessions"))
        await model.scanNow()
        XCTAssertEqual(model.phase, .ready, "Codex makes the folders when it needs them")
        try FileManager.default.removeItem(at: codexFolder)
        await model.scanNow()
        XCTAssertEqual(model.phase, .grantLost)
        await model.stop()
    }

    /// The launch can reach this model after the user has turned it on.
    func testStartAfterEnableChangesNothing() async {
        let model = makeModel()
        _ = await model.enable(folder: codexFolder)
        await model.start()
        XCTAssertEqual(access.accessing.count, 1)
        await model.stop()
        XCTAssertEqual(access.accessing, [])
    }

    /// The folder is held until every pass over it has ended.
    func testPassesAskedForTogetherEndBeforeTheFolderIsReleased() async {
        let model = makeModel()
        _ = await model.enable(folder: codexFolder)
        let asked = (1...4).map { _ in Task { await model.scanNow() } }
        await Task.yield()
        let again = await model.enable(folder: codexFolder)
        XCTAssertTrue(again)
        XCTAssertEqual(access.accessing.count, 1)
        for pass in asked { await pass.value }
        await model.scanNow()
        XCTAssertEqual(model.summary?.replies, 1)
        await model.stop()
        XCTAssertEqual(access.accessing, [])
    }

    private var settings: JSONFileStore<TokenBurnSettings> {
        JSONFileStore(fileURL: base.appending(path: "codex-usage.json"), defaultValue: TokenBurnSettings())
    }
    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) }

    /// Quit at any point after Stop and forget was asked for: the next launch
    /// deletes the counts, and does not count again.
    func testAForgetCutShortIsFinishedAtLaunch() async throws {
        let first = makeModel()
        _ = await first.enable(folder: codexFolder)
        await first.scanNow()
        await first.stop()
        try UsageForgetting(settings: settings, databaseURL: databaseURL).begin()
        let second = makeModel()
        await second.start()
        XCTAssertEqual(second.phase, .off)
        XCTAssertFalse(exists(databaseURL))
        let left = try await settings.load()
        XCTAssertEqual(left, TokenBurnSettings())
        let enabled = await second.enable(folder: codexFolder)
        XCTAssertTrue(enabled)
        await second.scanNow()
        XCTAssertEqual(second.summary?.replies, 1)
        await second.stop()
    }

    /// What could not be deleted is not passed off as gone: it can be tried again.
    func testADeletionThatFailsAtLaunchIsShownAndCanBeRetried() async throws {
        try UsageForgetting(settings: settings, databaseURL: databaseURL).begin()
        try Data().write(to: databaseURL)
        let path = base.path(percentEncoded: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path) }
        let model = makeModel()
        await model.start()
        XCTAssertTrue(model.forgetFailed)
        XCTAssertTrue(model.isEnabled, "the switch stays on, to turn off again")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        let forgotten = await model.stopAndForget()
        XCTAssertTrue(forgotten)
        XCTAssertFalse(model.forgetFailed)
        XCTAssertFalse(exists(databaseURL))
        XCTAssertEqual(model.phase, .off)
    }

    /// Asked for while something else holds the queue: already on record, and
    /// what was queued before it does not count again.
    func testAForgetIsOnRecordBeforeItsTurnComes() async throws {
        let model = makeModel()
        _ = await model.enable(folder: codexFolder)
        let marker = databaseURL.appendingPathExtension("forget")
        let again = Task { await model.enable(folder: codexFolder) }
        let forget = Task { await model.stopAndForget() }
        for _ in 0..<1_000 where !model.isErasing { await Task.yield() }
        XCTAssertTrue(model.isErasing)
        XCTAssertFalse(model.isShown)
        _ = await again.value
        let forgotten = await forget.value
        XCTAssertTrue(forgotten)
        XCTAssertEqual(model.phase, .off)
        XCTAssertFalse(model.isErasing)
        for url in [marker, databaseURL] { XCTAssertFalse(FileManager.default.fileExists(atPath: url.path(percentEncoded: false))) }
        XCTAssertEqual(access.accessing, [])
    }

    /// Turning it on finishes an old deletion; a new request made meanwhile
    /// keeps its own mark, at every point enabling can wait.
    func testAForgetAskedForWhileTurningOnAlwaysWins() async throws {
        for yields in 0..<40 {
            try UsageForgetting(settings: settings, databaseURL: databaseURL).begin()
            let model = makeModel()
            var asked = false
            let enable = Task {
                asked = true
                return await model.enable(folder: codexFolder)
            }
            while !asked { await Task.yield() }
            for _ in 0..<yields { await Task.yield() }
            let forgotten = await model.stopAndForget()
            _ = await enable.value
            XCTAssertTrue(forgotten)
            XCTAssertEqual(model.phase, .off, "\(yields)")
            XCTAssertFalse(model.isErasing, "\(yields)")
            let left = try await settings.load()
            XCTAssertFalse(left.enabled, "\(yields)")
            XCTAssertFalse(exists(databaseURL), "\(yields)")
            XCTAssertFalse(exists(databaseURL.appendingPathExtension("forget")), "\(yields)")
            XCTAssertEqual(access.accessing, [], "\(yields)")
        }
    }

    /// Fresh consent replaces settings that can't be read.
    func testDamagedSettingsDoNotBlockTurningItOn() async throws {
        try Data("not json".utf8).write(to: base.appending(path: "codex-usage.json"))
        let model = makeModel()
        await model.start()
        XCTAssertEqual(model.phase, .off)
        let enabled = await model.enable(folder: codexFolder)
        XCTAssertTrue(enabled)
        await model.stop()
    }

    /// The window starts following the first count when it begins.
    func testTheStartOfTheFirstCountIsTold() async throws {
        for index in 0..<40 {
            try write([CodexUsageFixtures.turn(), CodexUsageFixtures.usage(id: "n\(index)")], to: "sessions/rollout-\(index).jsonl")
        }
        let model = makeModel()
        var kinds: [TokenBurnModel.Phase.Kind] = []
        let watching = model.statisticsDidChange.sink { kinds.append(model.phase.kind) }
        defer { watching.cancel() }
        _ = await model.enable(folder: codexFolder)
        await model.scanNow()
        XCTAssertEqual(kinds.filter { $0 == .counting }.count, 1, "\(kinds)")
        await model.stop()
    }

    func testAPassThatCannotSaveSaysSoAndTheNextRecovers() async throws {
        let model = makeModel()
        _ = await model.enable(folder: codexFolder)
        await model.scanNow()
        let other = try SQLiteDatabase(url: databaseURL)
        try other.execute("CREATE TRIGGER refuse BEFORE INSERT ON usage BEGIN SELECT RAISE(ABORT, 'no'); END")
        try write([CodexUsageFixtures.turn(), CodexUsageFixtures.usage(id: "2")], to: "sessions/rollout-b.jsonl")
        var told = 0
        let watching = model.statisticsDidChange.sink { told += 1 }
        defer { watching.cancel() }
        await model.scanNow()
        XCTAssertEqual(model.phase, .failed)
        XCTAssertEqual(model.summary?.replies, 1, "what was counted stays")
        XCTAssertEqual(told, 1)
        try other.execute("DROP TRIGGER refuse")
        other.close()
        await model.scanNow()
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(model.summary?.replies, 2)
        await model.stop()
    }

    func testARelaunchCarriesOn() async {
        let first = makeModel()
        _ = await first.enable(folder: codexFolder)
        await first.scanNow()
        await first.stop()
        let second = makeModel()
        await second.start()
        await second.scanNow()
        XCTAssertEqual(second.phase, .ready)
        XCTAssertEqual(second.summary?.replies, 1)
        await second.stop()
    }

    func testALostGrantKeepsTheCounts() async {
        let first = makeModel()
        _ = await first.enable(folder: codexFolder)
        await first.scanNow()
        await first.stop()
        access.resolveFails = true
        let second = makeModel()
        await second.start()
        XCTAssertEqual(second.phase, .grantLost)
        let kept = await rows(second)
        XCTAssertEqual(kept.count, 1)
        access.resolveFails = false
        let enabled = await second.enable(folder: codexFolder)
        XCTAssertTrue(enabled)
        await second.scanNow()
        XCTAssertEqual(second.phase, .ready)
        XCTAssertEqual(second.summary?.replies, 1, "nothing counted twice")
        await second.stop()
    }

    func testStopAndForgetLeavesNothing() async {
        let model = makeModel()
        _ = await model.enable(folder: codexFolder)
        await model.scanNow()
        let forgotten = await model.stopAndForget()
        XCTAssertTrue(forgotten)
        XCTAssertEqual(model.phase, .off)
        XCTAssertNil(model.summary)
        XCTAssertFalse(FileManager.default.fileExists(atPath: databaseURL.path(percentEncoded: false)))
        XCTAssertEqual(access.accessing, [])
        let again = makeModel()
        await again.start()
        XCTAssertEqual(again.phase, .off)
    }
}
