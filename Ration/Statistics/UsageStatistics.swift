import Foundation

/// What the Statistics window shows: everything, one tool's logs, or one
/// Claude account.
enum StatisticsFilter: Hashable, Sendable {
    case all
    case source(UsageSource)
    case account(UUID)

    var isAccount: Bool { if case .account = self { true } else { false } }

    /// The logs it needs. Only Claude Code's usage is split by account.
    func reads(_ source: UsageSource) -> Bool {
        switch self {
        case .all: true
        case .source(let mine): mine == source
        case .account: source == .claudeCode
        }
    }
}

/// A model's line, whatever its version: what the chart splits one tool by.
enum ModelFamily: String, CaseIterable, Sendable {
    case opus, fable, sonnet, haiku
    case astra, sol, terra, luna
    case other

    init(model: String) {
        self = model.split(separator: "-").lazy.compactMap { ModelFamily(rawValue: String($0)) }.first ?? .other
    }
}

/// One colour in the chart.
enum StatisticsSeries: Hashable, Sendable {
    case source(UsageSource)
    case family(ModelFamily)

    /// The fixed order series stack and are listed in.
    static let order: [StatisticsSeries] = UsageSource.allCases.map(Self.source) + ModelFamily.allCases.map(Self.family)
}

/// One period's usage by model and by local day. Pure.
struct UsageStatistics: Equatable, Sendable {
    struct Model: Equatable, Sendable, Identifiable {
        struct ID: Hashable, Sendable {
            let source: UsageSource
            let model: String
        }

        let id: ID
        let series: StatisticsSeries
        let tokens: TokenCounts
        let value: PlanValue
        var model: String { id.model }
        var cacheWrite: Int { tokens.cacheWrite }
        var hasNoListPrice: Bool { value.hasNoListPrice }
    }

    struct Day: Equatable, Sendable {
        let day: Date
        let values: [StatisticsSeries: PlanValue]
        var total: PlanValue { values.values.reduce(into: PlanValue()) { $0 += $1 } }
    }

    let period: TokenBurnPeriod
    /// Largest price first.
    let models: [Model]
    let tokens: TokenCounts
    let total: PlanValue
    /// Every local day of the period up to today, days with no use included.
    let days: [Day]
    /// The series present, in `StatisticsSeries.order`.
    let series: [StatisticsSeries]

    static func period(choice: TokenBurnPeriod.Choice, renewalDay: Int?, now: Date, calendar: Calendar) -> TokenBurnPeriod {
        TokenBurnPeriod.current(choice: choice, renewalDay: renewalDay, now: now, calendar: calendar)
    }

    static func compute(rows: [StatisticsRow], filter: StatisticsFilter, choice: TokenBurnPeriod.Choice, renewalDay: Int?,
                        now: Date, calendar: Calendar) -> UsageStatistics {
        let period = period(choice: choice, renewalDay: renewalDay, now: now, calendar: calendar)
        let tonight = calendar.endOfDay(now)
        var starts: [Date] = []
        var day = period.start
        while day < min(period.end, tonight) {
            starts.append(day)
            day = calendar.endOfDay(day)
        }
        // `bounds[i]..<bounds[i + 1]` is day i, in minutes.
        let bounds = (starts + [day]).map(minute)

        // Token counts first, prices once per group: a month has tens of
        // thousands of minutes.
        struct Group: Hashable { let day: Int; let source: UsageSource; let priceClass: PriceClass }
        var groups: [Group: TokenBurnStore.UsageTotal] = [:]
        for row in rows where includes(row, filter) {
            guard let first = bounds.first, let last = bounds.last, row.minute >= first, row.minute < last else { continue }
            let group = Group(day: index(of: row.minute, in: bounds), source: row.source, priceClass: row.total.priceClass)
            if var sum = groups[group] {
                sum.tokens += row.total.tokens
                sum.webSearches += row.total.webSearches
                sum.replies += row.total.replies
                groups[group] = sum
            } else {
                groups[group] = row.total
            }
        }

        var models: [Model.ID: (tokens: TokenCounts, value: PlanValue)] = [:]
        var days = [[StatisticsSeries: PlanValue]](repeating: [:], count: starts.count)
        for (group, sum) in groups {
            let value = TokenBurnPricing.value(of: [sum], table: group.source.priceTable)
            let id = Model.ID(source: group.source, model: group.priceClass.model)
            models[id, default: (TokenCounts(), PlanValue())].tokens += sum.tokens
            models[id]!.value += value
            days[group.day][series(of: id, filter), default: PlanValue()] += value
        }
        let present = Set(days.flatMap(\.keys))
        return UsageStatistics(
            period: period,
            models: models.map { Model(id: $0.key, series: series(of: $0.key, filter), tokens: $0.value.tokens, value: $0.value.value) }
                .sorted { $0.value.cents != $1.value.cents ? $0.value.cents > $1.value.cents : $0.model < $1.model },
            tokens: models.values.reduce(into: TokenCounts()) { $0 += $1.tokens },
            total: models.values.reduce(into: PlanValue()) { $0 += $1.value },
            days: zip(starts, days).map { Day(day: $0, values: $1) },
            series: StatisticsSeries.order.filter(present.contains))
    }

    private static func includes(_ row: StatisticsRow, _ filter: StatisticsFilter) -> Bool {
        if case .account(let id) = filter { return row.account == id }
        return filter.reads(row.source)
    }

    /// By tool while both can show, by model family within one.
    private static func series(of model: Model.ID, _ filter: StatisticsFilter) -> StatisticsSeries {
        filter == .all ? .source(model.source) : .family(ModelFamily(model: model.model))
    }

    private static func index(of minute: Int64, in bounds: [Int64]) -> Int {
        var low = 0, high = bounds.count - 1
        while high - low > 1 {
            let middle = (low + high) / 2
            if bounds[middle] <= minute { low = middle } else { high = middle }
        }
        return low
    }

    private static func minute(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 / 60).rounded(.down)) }
}

extension TokenCounts {
    var cacheWrite: Int { cacheWrite5m + cacheWrite1h + cacheWriteUnsplit }
}

extension PlanValue {
    static func += (lhs: inout PlanValue, rhs: PlanValue) {
        lhs.cents += rhs.cents
        lhs.pricedTokens += rhs.pricedTokens
        lhs.unpricedTokens += rhs.unpricedTokens
        lhs.assumedTokens += rhs.assumedTokens
        lhs.replies += rhs.replies
        lhs.webSearches += rhs.webSearches
    }

    /// Nothing in it has a price: "$0" would be wrong.
    var hasNoListPrice: Bool { cents == 0 && pricedTokens == 0 && unpricedTokens > 0 }
}
