import Combine
import XCTest
@testable import Ration

@MainActor
final class FakeStatisticsSource: StatisticsSource {
    let source: UsageSource
    var phase: TokenBurnModel.Phase
    var isErasing = false
    var isShown: Bool { phase != .off && !isErasing }
    var countedThrough: Date?
    var unreadableFiles = 0
    var rows: [StatisticsRow] = []
    private(set) var loads = 0
    private(set) var ranges: [(start: Date, end: Date)] = []
    let changed = PassthroughSubject<Void, Never>()
    var statisticsDidChange: AnyPublisher<Void, Never> { changed.eraseToAnyPublisher() }
    /// Loads wait here, by number (from 1), until released.
    var held: Set<Int> = []
    private var waiting: [Int: CheckedContinuation<Void, Never>] = [:]

    init(_ source: UsageSource, phase: TokenBurnModel.Phase = .ready) {
        self.source = source
        self.phase = phase
    }

    var fails = false

    func statisticsRows(from start: Date, to end: Date, byAccount: Bool) async throws -> [StatisticsRow] {
        loads += 1
        let load = loads, answer = rows
        ranges.append((start, end))
        if held.contains(load) { await withCheckedContinuation { waiting[load] = $0 } }
        if fails { throw CocoaError(.fileReadUnknown) }
        return answer
    }

    func release(_ load: Int) { waiting.removeValue(forKey: load)?.resume() }
}

@MainActor
final class StatisticsModelTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_100_000)
    private let window = UUID()
    private let work = StatisticsAccount(id: UUID(), label: "Work", renewalDay: 12)
    private let home = StatisticsAccount(id: UUID(), label: "Home", renewalDay: nil)
    private var claude: FakeStatisticsSource!
    private var codex: FakeStatisticsSource!
    private var accounts: CurrentValueSubject<[StatisticsAccount], Never>!

    override func setUp() async throws {
        claude = FakeStatisticsSource(.claudeCode)
        codex = FakeStatisticsSource(.codex)
        accounts = CurrentValueSubject([work, home])
    }

    private func makeModel() -> StatisticsModel {
        StatisticsModel(sources: [claude, codex], accounts: accounts.eraseToAnyPublisher(), now: { [now] in now })
    }

    private func row(_ output: Int, source: UsageSource = .claudeCode) -> StatisticsRow {
        StatisticsRow(minute: Int64(now.timeIntervalSince1970 / 60) - 5, source: source, account: nil, total: .init(
            priceClass: PriceClass(model: source == .codex ? "gpt-6.2-sol" : "claude-opus-5-5", speed: "standard", geo: "global",
                                   tier: "standard", longContext: false),
            tokens: TokenCounts(output: output), webSearches: 0, replies: 1))
    }

    private func wait(_ what: String, _ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<400 where !condition() { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(condition(), what)
    }

    /// Counts that can't be read are said to be unreadable, not "no use".
    func testAFailedReadIsShownAndTheOtherToolStillIs() async throws {
        claude.fails = true
        codex.rows = [row(7, source: .codex)]
        let model = makeModel()
        model.open(window)
        try await wait("codex loads") { model.statistics?.tokens.output == 7 }
        XCTAssertEqual(model.notices, [.failed(.claudeCode)])
        claude.fails = false
        claude.rows = [row(10)]
        claude.changed.send()
        try await wait("claude is back") { model.statistics?.tokens.output == 17 }
        XCTAssertEqual(model.notices, [])
    }

    func testNothingIsReadUntilTheWindowOpensAndNothingAfterItCloses() async throws {
        let model = makeModel()
        claude.changed.send()
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(claude.loads, 0)
        claude.rows = [row(10)]
        model.open(window)
        try await wait("first load") { model.statistics?.tokens.output == 10 }
        claude.rows = [row(10), row(5)]
        claude.changed.send()
        try await wait("a pass reloads") { model.statistics?.tokens.output == 15 }
        model.close(window)
        let loads = claude.loads
        claude.changed.send()
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(claude.loads, loads)
    }

    func testFiltersListOnlyWhatIsTurnedOn() {
        XCTAssertEqual(makeModel().filters, [.all, .source(.claudeCode), .source(.codex), .account(work.id), .account(home.id)])
        codex.phase = .off
        XCTAssertEqual(makeModel().filters, [.source(.claudeCode), .account(work.id), .account(home.id)])
        XCTAssertEqual(makeModel().filter, .source(.claudeCode), "one source needs no All")
        claude.phase = .off
        XCTAssertEqual(makeModel().filters, [])
        XCTAssertFalse(makeModel().isAnySourceEnabled)
        codex.phase = .ready
        XCTAssertEqual(makeModel().filters, [.source(.codex)], "accounts are Claude Code's")
    }

    func testOnlyTheFilteredSourceIsRead() async throws {
        codex.rows = [row(7, source: .codex)]
        let model = makeModel()
        model.setFilter(.source(.codex))
        model.open(window)
        try await wait("loaded") { model.statistics?.tokens.output == 7 }
        XCTAssertEqual(claude.loads, 0)
        model.close(window)
    }

    func testTheCycleIsOfferedOnlyForAnAccountWithARenewalDay() {
        let model = makeModel()
        XCTAssertEqual(model.periods, [.last7Days, .last30Days, .thisMonth])
        model.setFilter(.account(work.id))
        XCTAssertEqual(model.periods.last, .billingCycle)
        model.setPeriod(.billingCycle)
        XCTAssertEqual(model.period, .billingCycle)
        model.setFilter(.account(home.id))
        XCTAssertEqual(model.period, .last30Days, "no renewal day: back to the default")
    }

    func testARemovedAccountFallsBackToEverything() async throws {
        let model = makeModel()
        model.setFilter(.account(home.id))
        accounts.send([work])
        try await wait("fallback") { model.filter == .all }
    }

    /// A slow load that ends after a newer one must not replace it.
    func testAStaleLoadNeverOverwritesANewerOne() async throws {
        claude.rows = [row(1)]
        claude.held = [1]
        let model = makeModel()
        model.open(window)
        try await wait("first load is waiting") { self.claude.loads == 1 }
        claude.rows = [row(2)]
        model.setPeriod(.last7Days)
        try await wait("newer load shown") { model.statistics?.tokens.output == 2 }
        claude.release(1)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(model.statistics?.tokens.output, 2)
        XCTAssertEqual(model.statistics?.days.count, 7)
        model.close(window)
    }

    /// A closed window's view can say goodbye after the next one has opened.
    func testAnOldWindowClosingLateDoesNotStopTheNewOne() async throws {
        let model = makeModel()
        let old = UUID(), new = UUID()
        model.open(old)
        model.open(new)
        model.close(old)
        claude.rows = [row(4)]
        claude.changed.send()
        try await wait("still reading") { model.statistics?.tokens.output == 4 }
        model.close(new)
        XCTAssertNil(model.statistics, "the last one closed")
    }

    /// Turning a source off clears what it had counted from the window.
    func testTurningEverythingOffClearsTheFigures() async throws {
        claude.rows = [row(1)]
        codex.phase = .off
        let model = makeModel()
        model.open(window)
        try await wait("loaded") { model.statistics != nil }
        claude.phase = .off
        claude.changed.send()
        try await wait("cleared") { model.statistics == nil }
        XCTAssertFalse(model.isAnySourceEnabled)
        model.close(window)
    }

    /// Another account's name never stands beside this one's figures, and a
    /// closed window keeps none for the next.
    func testFiguresAreShownOnlyForTheChoiceTheyWereLoadedFor() async throws {
        claude.rows = [row(1)]
        let model = makeModel()
        model.open(window)
        try await wait("loaded") { model.statistics != nil }
        claude.held = [2]
        model.setFilter(.source(.claudeCode))
        XCTAssertNil(model.statistics)
        try await wait("waiting") { self.claude.loads == 2 }
        claude.release(2)
        try await wait("the new choice") { model.statistics?.tokens.output == 1 }
        model.close(window)
        XCTAssertNil(model.statistics)
    }

    /// Asked to forget: gone from the window at once, though the deletion waits.
    func testASourceBeingForgottenIsNotShown() async throws {
        claude.rows = [row(1)]
        codex.rows = [row(2, source: .codex)]
        let model = makeModel()
        model.open(window)
        try await wait("loaded") { model.statistics?.tokens.output == 3 }
        claude.held = [2]
        codex.isErasing = true
        codex.changed.send()
        XCTAssertNil(model.statistics)
        XCTAssertEqual(model.filters.first, .source(.claudeCode))
        try await wait("waiting") { self.claude.loads == 2 }
        claude.release(2)
        try await wait("without it") { model.statistics?.tokens.output == 1 }
        model.close(window)
    }

    /// Logs that could not be read are said to be missing, never "no use".
    func testUnreadableLogsAreShownAndAreNotNoUse() {
        codex.unreadableFiles = 2
        let model = makeModel()
        XCTAssertEqual(model.notices, [.unreadable(.codex, 2)])
        XCTAssertFalse(model.isComplete)
        model.setFilter(.source(.claudeCode))
        XCTAssertTrue(model.isComplete)
    }

    func testNotices() {
        claude.phase = .counting(done: 3, total: 9)
        codex.phase = .grantLost
        let model = makeModel()
        XCTAssertEqual(model.notices, [.counting(.claudeCode, done: 3, total: 9), .grantLost(.codex)])
        model.setFilter(.source(.codex))
        XCTAssertEqual(model.notices, [.grantLost(.codex)], "only what is shown")
    }
}
