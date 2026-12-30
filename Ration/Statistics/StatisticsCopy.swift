import AppKit
import SwiftUI

/// The Statistics window's words. Pure: each takes the locale.
enum StatisticsCopy {
    /// "Claude Code", "Codex": product names, never translated.
    static func source(_ source: UsageSource) -> String {
        switch source {
        case .claudeCode: "Claude Code"
        case .codex: "Codex"
        }
    }

    static func vendor(_ source: UsageSource) -> String {
        switch source {
        case .claudeCode: "Anthropic"
        case .codex: "OpenAI"
        }
    }

    static func filter(_ filter: StatisticsFilter, accounts: [StatisticsAccount], locale: Locale = .current) -> String {
        switch filter {
        case .all: LocalizedStringResource.statisticsFilterAll.string(in: locale)
        case .source(let source): Self.source(source)
        case .account(let id): accounts.first { $0.id == id }?.label ?? ""
        }
    }

    /// What the headline covers: the tools with use in it by name, not "All".
    static func scope(_ filter: StatisticsFilter, series: [StatisticsSeries], accounts: [StatisticsAccount],
                      locale: Locale = .current) -> String {
        guard filter == .all, !series.isEmpty else { return Self.filter(filter, accounts: accounts, locale: locale) }
        return series.map { Self.series($0, locale: locale) }.joined(separator: " + ")
    }

    static func period(_ choice: TokenBurnPeriod.Choice, locale: Locale = .current) -> String {
        switch choice {
        case .last7Days: LocalizedStringResource.statisticsPeriodLast7Days.string(in: locale)
        case .last30Days: LocalizedStringResource.statisticsPeriodLast30Days.string(in: locale)
        case .thisMonth: LocalizedStringResource.statisticsPeriodThisMonth.string(in: locale)
        case .billingCycle: LocalizedStringResource.statisticsPeriodCycle.string(in: locale)
        }
    }

    static func series(_ series: StatisticsSeries, locale: Locale = .current) -> String {
        switch series {
        case .source(let source): Self.source(source)
        case .family(.other): LocalizedStringResource.statisticsFamilyOther.string(in: locale)
        case .family(let family): family.rawValue.capitalized
        }
    }

    /// "Opus 5.6", "GPT-6.2 Sol"; an id of another shape is shown as is, and
    /// one the log does not name properly as "Other".
    static func modelName(_ id: String, locale: Locale = .current) -> String {
        if id == "unknown" { return LocalizedStringResource.statisticsFamilyOther.string(in: locale) }
        let parts = id.split(separator: "-").map(String.init)
        guard parts.count == 3, parts[0] == "gpt", parts[1].allSatisfy({ $0.isNumber || $0 == "." }),
              parts[2].allSatisfy(\.isLetter)
        else { return TokenBurnCopy.modelName(id) }
        return "GPT-\(parts[1]) \(parts[2].capitalized)"
    }

    /// "$1,234.56", "≥ $1,234.56", or "price unknown".
    static func price(_ value: PlanValue, locale: Locale = .current) -> String {
        guard !value.hasNoListPrice else { return LocalizedStringResource.statisticsNoListPrice.string(in: locale) }
        return TokenBurnCopy.amount(cents: value.cents, atLeast: !value.isComplete, locale: locale)
    }

    /// The language's digits, as the tokens and money beside them use.
    private static func digits(_ locale: Locale) -> Locale {
        Locale(identifier: LocalizedCopy.shippedLocale(for: locale).language.languageCode?.identifier ?? "en")
    }

    static func notice(_ notice: StatisticsModel.Notice, locale: Locale = .current) -> String {
        switch notice {
        case .counting(let source, let done, let total):
            LocalizedStringResource.statisticsCounting(Self.source(source), done, total).string(in: digits(locale))
        case .unreadable(let source, let count):
            LocalizedStringResource.statisticsUnreadable(Self.source(source), count).string(in: digits(locale))
        case .grantLost(let source): LocalizedStringResource.statisticsGrantLost(Self.source(source)).string(in: locale)
        case .failed(let source): LocalizedStringResource.statisticsFailed(Self.source(source)).string(in: locale)
        }
    }

    static func estimate(_ source: UsageSource, locale: Locale = .current) -> String {
        let listed = type(of: source.priceTable).listedOn
        return LocalizedStringResource.statisticsFootnoteEstimate(
            vendor(source), listed.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale))
        ).string(in: locale)
    }
}

/// The chart's colours. A tool wears its own; families take four slots in a
/// fixed order (one tool shows at a time), checked for colour-blind readers.
enum StatisticsPalette {
    static let families: [NSColor] = [
        Theme.dynamic(dark: 0xB8902A, light: 0x8F6A12),
        Theme.dynamic(dark: 0x8779D6, light: 0x6A5BCB),
        Theme.dynamic(dark: 0xD0668F, light: 0xB8466F),
        Theme.dynamic(dark: 0x3F9BD0, light: 0x2577AD),
    ]

    static func color(_ series: StatisticsSeries) -> Color {
        switch series {
        case .source(.claudeCode): return Theme.gold
        case .source(.codex): return Theme.codex
        case .family(let family):
            switch family {
            case .opus, .astra: return Color(nsColor: families[0])
            case .fable, .sol: return Color(nsColor: families[1])
            case .sonnet, .terra: return Color(nsColor: families[2])
            case .haiku, .luna: return Color(nsColor: families[3])
            case .other: return Theme.creamFaint
            }
        }
    }
}
