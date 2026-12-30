import XCTest
@testable import Ration

final class OpenAIPriceTableTests: XCTestCase {
    private let table = OpenAIPriceTable.current
    private func cls(_ model: String, speed: String = "standard", long: Bool = false) -> PriceClass {
        PriceClass(model: model, speed: speed, geo: "global", tier: "standard", longContext: long)
    }
    private func usd(_ text: String) -> Decimal { Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))! }

    /// The models seen in real Codex logs on 2026-12-30, and GPT-5.6, at the published price.
    func testModelsSeenInTheLogs() {
        let published: [(String, input: String, cached: String, output: String, longInput: String, longCached: String, longOutput: String)] = [
            ("gpt-6-astra", "10", "1", "50", "20", "2", "75"), ("gpt-6.2-astra", "8", "0.40", "40", "16", "0.80", "60"),
            ("gpt-6.1-sol", "2", "0.10", "10", "4", "0.20", "15"), ("gpt-6.2-sol", "2", "0.10", "10", "4", "0.20", "15"),
            ("gpt-6.1-terra", "1", "0.05", "5", "2", "0.10", "7.50"),
            ("gpt-5.6-sol", "5", "0.50", "30", "10", "1", "45"), ("gpt-5.6-terra", "2", "0.20", "12", "4", "0.40", "18"),
            ("gpt-5.6-luna", "0.20", "0.02", "1.20", "0.40", "0.04", "1.80"),
        ]
        for row in published {
            guard case .priced(let short, 1) = table.rates(for: cls(row.0)), case .priced(let long, 1) = table.rates(for: cls(row.0, long: true))
            else { XCTFail(row.0); continue }
            XCTAssertEqual([short.input, short.cacheRead, short.output], [row.input, row.cached, row.output].map(usd), row.0)
            XCTAssertEqual([long.input, long.cacheRead, long.output], [row.longInput, row.longCached, row.longOutput].map(usd), row.0)
        }
    }

    /// Every tier OpenAI lists, by its multiple of the standard price.
    func testTiers() {
        func multiple(_ model: String, _ speed: String) -> Decimal? {
            if case .priced(_, let multiplier) = table.rates(for: cls(model, speed: speed)) { multiplier } else { nil }
        }
        let half = usd("0.5")
        let published: [(String, flex: Decimal?, promo: Decimal?, ultrafast: Decimal?)] = [
            ("gpt-6.3-astra", nil, nil, nil), ("gpt-6.2-astra", nil, 3, 6), ("gpt-6-astra", half, 6, 6), ("gpt-6.2-sol", nil, 3, 6),
            ("gpt-6.1-sol", half, 6, 6), ("gpt-6-sol", half, nil, nil), ("gpt-6.1-terra", half, nil, nil), ("gpt-6-luna", half, nil, nil),
            ("gpt-5.6-sol", half, nil, nil), ("gpt-5.6-terra", half, nil, nil), ("gpt-5.6-luna", half, nil, nil),
        ]
        XCTAssertEqual(Set(published.map(\.0)), Set(table.short.keys))
        for row in published {
            XCTAssertEqual(multiple(row.0, "fast"), 2, row.0)
            XCTAssertEqual(multiple(row.0, "flex"), row.flex, row.0)
            XCTAssertEqual(multiple(row.0, "ultrafast-promo"), row.promo, row.0)
            XCTAssertEqual(multiple(row.0, "ultrafast"), row.ultrafast, row.0)
            XCTAssertEqual(multiple(row.0, ""), row.flex ?? 1, "an unsaid tier is the cheapest it could be: \(row.0)")
        }
        XCTAssertEqual(table.rates(for: cls("gpt-6.2-sol", speed: "turbo")), .unpriced(.unknownSpeed))
        XCTAssertEqual(table.rates(for: cls("gpt-7")), .unpriced(.unknownModel))
    }

    /// The log does not say how long a write is kept: the 30-minute price, as
    /// "at least".
    func testACacheWriteIsPricedAtLeast() {
        let total = TokenBurnStore.UsageTotal(priceClass: cls("gpt-6.2-sol"), tokens: TokenCounts(input: 1_000_000, cacheWriteUnsplit: 1_000_000),
                                              webSearches: 0, replies: 1)
        let value = TokenBurnPricing.value(of: [total], table: table)
        XCTAssertEqual(value.cents, 450)
        XCTAssertEqual([value.pricedTokens, value.assumedTokens, value.unpricedTokens], [2_000_000, 1_000_000, 0])
        XCTAssertFalse(value.isComplete)
    }

    /// 1M new input + 1M cached + 1M output on Sol: $2 + $0.10 + $10.
    func testPricesAReplyThroughTheSharedFormula() {
        let total = TokenBurnStore.UsageTotal(priceClass: cls("gpt-6.2-sol"),
                                              tokens: TokenCounts(input: 1_000_000, output: 1_000_000, cacheRead: 1_000_000), webSearches: 0, replies: 1)
        let value = TokenBurnPricing.value(of: [total], table: table)
        XCTAssertEqual(value.cents, 1_210)
        XCTAssertTrue(value.isComplete)
    }
}
