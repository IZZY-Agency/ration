import XCTest
@testable import Ration

/// What the Statistics window sums, per model and per day. Pure.
final class UsageStatisticsTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return calendar
    }

    private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text + "+02:00")! }
    private var now: Date { date("2026-09-30T14:00:00") }
    private let work = UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!

    private func row(_ at: Date, _ model: String = "claude-opus-5-5", source: UsageSource = .claudeCode, account: UUID? = nil,
                     tokens: TokenCounts = TokenCounts(input: 1_000_000), speed: String = "standard") -> StatisticsRow {
        StatisticsRow(minute: Int64(at.timeIntervalSince1970 / 60), source: source, account: account, total: .init(
            priceClass: PriceClass(model: model, speed: speed, geo: "global", tier: "standard", longContext: false),
            tokens: tokens, webSearches: 0, replies: 1))
    }

    private func compute(_ rows: [StatisticsRow], _ filter: StatisticsFilter = .all, choice: TokenBurnPeriod.Choice = .last7Days,
                         renewalDay: Int? = nil) -> UsageStatistics {
        UsageStatistics.compute(rows: rows, filter: filter, choice: choice, renewalDay: renewalDay, now: now, calendar: calendar)
    }

    func testEachModelHasItsTokensAndPriceLargestFirst() {
        let result = compute([
            row(date("2026-09-29T10:00:00"), "claude-sonnet-5-5", tokens: TokenCounts(input: 10, output: 20)),
            row(date("2026-09-29T10:00:00"), tokens: TokenCounts(input: 1_000_000, output: 1_000_000, cacheRead: 1_000_000,
                                                          cacheWrite5m: 1_000_000, cacheWrite1h: 1_000_000)),
            row(date("2026-09-30T10:00:00"), tokens: TokenCounts(output: 1_000_000)),
        ])
        XCTAssertEqual(result.models.map(\.model), ["claude-opus-5-5", "claude-sonnet-5-5"])
        let opus = result.models[0]
        XCTAssertEqual(opus.value.cents, 3_720 + 2_000)
        XCTAssertEqual(opus.tokens.output, 2_000_000)
        XCTAssertEqual(opus.cacheWrite, 2_000_000)
        XCTAssertEqual(result.tokens.output, 2_000_020)
        XCTAssertEqual(result.total.cents, result.models.map(\.value.cents).reduce(0, +))
        XCTAssertEqual(result.total.replies, 3)
    }

    /// Codex rows are priced from OpenAI's table, not Anthropic's.
    func testEachSourceIsPricedFromItsOwnTable() {
        let result = compute([row(date("2026-09-29T10:00:00"), "gpt-6.2-sol", source: .codex, tokens: TokenCounts(output: 1_000_000))])
        XCTAssertEqual(result.models.first?.value.cents, 1_000)
        XCTAssertTrue(result.total.isComplete)
    }

    /// A model without a list price is never shown as $0.
    func testAnUnpricedModelIsMarkedAndMakesTheTotalALowerBound() {
        let result = compute([row(date("2026-09-29T10:00:00"), "claude-future-9"), row(date("2026-09-29T10:00:00"))])
        XCTAssertEqual(result.models.map(\.hasNoListPrice), [false, true])
        XCTAssertFalse(result.total.isComplete)
        XCTAssertFalse(result.total.hasNoListPrice, "part of it has a price")
        XCTAssertTrue(compute([row(date("2026-09-29T10:00:00"), "claude-future-9")]).total.hasNoListPrice)
    }

    func testDaysCoverThePeriodWithNoGaps() {
        let result = compute([row(date("2026-09-24T00:00:00")), row(date("2026-09-30T13:59:00")),
                              row(date("2026-09-23T23:59:00"))])
        XCTAssertEqual(result.days.count, 7)
        XCTAssertEqual(result.days.first?.day, date("2026-09-24T00:00:00"))
        XCTAssertEqual(result.days.map { $0.total.replies }, [1, 0, 0, 0, 0, 0, 1], "local midnights bound a day")
        XCTAssertEqual(result.total.replies, 2, "the day before the period is out")
    }

    /// 2026-10-25 has 25 hours in Paris.
    func testADaylightSavingDayIsOneDay() {
        let after = ISO8601DateFormatter().date(from: "2026-10-26T12:00:00+01:00")!
        let late = ISO8601DateFormatter().date(from: "2026-10-25T23:30:00+01:00")!
        let result = UsageStatistics.compute(rows: [row(late)], filter: .all, choice: .last7Days, renewalDay: nil, now: after, calendar: calendar)
        XCTAssertEqual(result.days.count, 7)
        XCTAssertEqual(result.days.map { $0.total.replies }, [0, 0, 0, 0, 0, 1, 0])
    }

    /// In Santiago September 6, 2026 starts at 01:00: midnight is skipped.
    func testADayWithoutAMidnightEndsAtTheNextOne() {
        var santiago = Calendar(identifier: .gregorian)
        santiago.timeZone = TimeZone(identifier: "America/Santiago")!
        func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            santiago.date(from: DateComponents(year: 2026, month: 9, day: day, hour: hour, minute: minute))!
        }
        for now in [at(6, 12), at(8, 12)] {
            let today = santiago.component(.day, from: now)
            let rows = [row(at(5, 23, 30)), row(at(6, 1, 30))] + (today == 8 ? [row(at(7, 0, 30))] : [])
            let result = UsageStatistics.compute(rows: rows, filter: .all, choice: .last7Days, renewalDay: nil, now: now, calendar: santiago)
            XCTAssertEqual(result.days.count, 7)
            XCTAssertEqual(result.days.map { santiago.startOfDay(for: $0.day) }, result.days.map(\.day))
            let used = result.days.filter { $0.total.replies > 0 }.map { santiago.component(.day, from: $0.day) }
            XCTAssertEqual(used, today == 8 ? [5, 6, 7] : [5, 6])
        }
    }

    func testThisMonthEndsTonight() {
        XCTAssertEqual(compute([], choice: .thisMonth).days.count, 30)
        XCTAssertEqual(compute([], .account(work), choice: .billingCycle, renewalDay: 28).days.count, 3)
    }

    func testAllIsSplitBySourceAndASingleSourceByFamily() {
        let rows = [
            row(date("2026-09-29T10:00:00")), row(date("2026-09-29T10:00:00"), "claude-haiku-5-5"),
            row(date("2026-09-29T10:00:00"), "claude-future"),
            row(date("2026-09-29T10:00:00"), "gpt-6-astra", source: .codex),
        ]
        XCTAssertEqual(compute(rows).series, [.source(.claudeCode), .source(.codex)])
        let claude = compute(rows, .source(.claudeCode))
        XCTAssertEqual(claude.series, [.family(.opus), .family(.haiku), .family(.other)], "fixed order, only those present")
        XCTAssertEqual(claude.models.count, 3)
        XCTAssertEqual(compute(rows, .source(.codex)).series, [.family(.astra)])
    }

    func testAnAccountFilterKeepsOnlyItsRows() {
        let result = compute([row(date("2026-09-29T10:00:00"), account: work), row(date("2026-09-29T10:00:00")),
                              row(date("2026-09-29T10:00:00"), "gpt-6-astra", source: .codex)], .account(work))
        XCTAssertEqual(result.total.replies, 1)
        XCTAssertEqual(result.series, [.family(.opus)])
    }

    func testFamilies() {
        XCTAssertEqual(ModelFamily(model: "claude-haiku-4-5-20251001"), .haiku)
        XCTAssertEqual(ModelFamily(model: "gpt-6.1-terra"), .terra)
        XCTAssertEqual(ModelFamily(model: "claude-solar-1"), .other, "whole words only")
    }

    func testModelNames() {
        XCTAssertEqual(StatisticsCopy.modelName("claude-opus-5-6"), "Opus 5.6")
        XCTAssertEqual(StatisticsCopy.modelName("gpt-6.2-sol"), "GPT-6.2 Sol")
        XCTAssertEqual(StatisticsCopy.modelName("gpt-6-astra"), "GPT-6 Astra")
        XCTAssertEqual(StatisticsCopy.modelName("o9"), "o9", "another shape is shown as is")
    }

    func testTheHeadlineNamesTheToolsItCovers() {
        XCTAssertEqual(StatisticsCopy.scope(.all, series: [.source(.claudeCode), .source(.codex)], accounts: []), "Claude Code + Codex")
        XCTAssertEqual(StatisticsCopy.scope(.source(.codex), series: [.family(.sol)], accounts: []), "Codex")
        XCTAssertEqual(StatisticsCopy.scope(.account(work), series: [], accounts: [.init(id: work, label: "Work", renewalDay: nil)]), "Work")
    }

    func testPriceText() {
        let en = Locale(identifier: "en_US")
        var value = PlanValue(cents: 123_456, pricedTokens: 10)
        XCTAssertEqual(StatisticsCopy.price(value, locale: en), "$1,234.56")
        value.unpricedTokens = 1
        XCTAssertEqual(StatisticsCopy.price(value, locale: en), "≥\u{00A0}$1,234.56")
        XCTAssertEqual(StatisticsCopy.price(PlanValue(unpricedTokens: 5), locale: en), "price unknown")
        XCTAssertEqual(StatisticsCopy.price(PlanValue(unpricedTokens: 5), locale: Locale(identifier: "uk")), "ціна невідома")
    }
}
