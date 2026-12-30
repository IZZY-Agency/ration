import Foundation

/// OpenAI's API list prices for the models Codex runs, bundled per release.
/// `PriceClass.speed` is Codex's service tier; `cacheWrite5m` holds the
/// 30-minute cache write and `cacheWrite1h` the 12-hour one.
struct OpenAIPriceTable: TokenPriceTable {
    static let listedOn: Date = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 12))!
    }()

    /// Over this many input tokens, cached ones included, the whole request is
    /// billed at the long-context rates.
    static let longContextThreshold = 272_000

    let source = URL(string: "https://developers.openai.com/api/docs/pricing")!
    /// Codex's logs record no web searches.
    let webSearchCentsEach: Decimal = 0
    let pricesUnsplitWrites = true
    let short: [String: ModelRates]
    let long: [String: ModelRates]
    /// Flex processing is half the standard price on each of these.
    let flexModels: Set<String>
    /// Ultrafast's multiple of the standard price, where it is offered.
    let ultrafast: [String: Decimal]
    /// The same while GPT-6.2's promotion runs (`CodexLineDecoder`).
    let ultrafastPromotion: [String: Decimal]

    func rates(for priceClass: PriceClass) -> ClaudePriceTable.Resolution {
        guard let rates = (priceClass.longContext ? long : short)[priceClass.model] else { return .unpriced(.unknownModel) }
        switch priceClass.speed {
        case "standard": return .priced(rates, multiplier: 1)
        // Not said: the lowest it could be, as the figure reads "at least".
        case "": return .priced(rates, multiplier: flexModels.contains(priceClass.model) ? Self.decimal("0.5") : 1)
        // Twice the standard price on every model here.
        case "fast": return .priced(rates, multiplier: 2)
        case "flex" where flexModels.contains(priceClass.model): return .priced(rates, multiplier: Self.decimal("0.5"))
        case "ultrafast", "ultrafast-promo":
            let multiples = priceClass.speed == "ultrafast" ? ultrafast : ultrafastPromotion
            return multiples[priceClass.model].map { .priced(rates, multiplier: $0) } ?? .unpriced(.unknownSpeed)
        default: return .unpriced(.unknownSpeed)
        }
    }

    private static func decimal(_ text: String) -> Decimal { Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))! }

    private static func rates(_ input: String, _ output: String, _ cached: String, _ write30m: String, _ write12h: String) -> ModelRates {
        ModelRates(input: decimal(input), cacheWrite5m: decimal(write30m), cacheWrite1h: decimal(write12h),
                   cacheRead: decimal(cached), output: decimal(output))
    }

    /// Read from the pricing page on 2026-12-30.
    static let current: OpenAIPriceTable = {
        let astra = rates("8", "40", "0.40", "10", "20"), astraLong = rates("16", "60", "0.80", "20", "40")
        let sol = rates("2", "10", "0.10", "2.50", "5"), solLong = rates("4", "15", "0.20", "5", "10")
        return OpenAIPriceTable(
            short: [
                "gpt-6.3-astra": astra, "gpt-6.2-astra": astra, "gpt-6-astra": rates("10", "50", "1", "12.50", "25"),
                "gpt-6.2-sol": sol, "gpt-6.1-sol": sol, "gpt-6-sol": rates("2", "10", "0.20", "2.50", "5"),
                "gpt-6.1-terra": rates("1", "5", "0.05", "1.25", "2.50"),
                "gpt-6-luna": rates("0.10", "0.50", "0.01", "0.125", "0.25"),
                "gpt-5.6-sol": rates("5", "30", "0.50", "6.25", "12.50"), "gpt-5.6-terra": rates("2", "12", "0.20", "2.50", "5"),
                "gpt-5.6-luna": rates("0.20", "1.20", "0.02", "0.25", "0.50"),
            ],
            long: [
                "gpt-6.3-astra": astraLong, "gpt-6.2-astra": astraLong, "gpt-6-astra": rates("20", "75", "2", "25", "50"),
                "gpt-6.2-sol": solLong, "gpt-6.1-sol": solLong, "gpt-6-sol": rates("4", "15", "0.40", "5", "10"),
                "gpt-6.1-terra": rates("2", "7.50", "0.10", "2.50", "5"),
                "gpt-6-luna": rates("0.20", "0.75", "0.02", "0.25", "0.50"),
                "gpt-5.6-sol": rates("10", "45", "1", "12.50", "25"), "gpt-5.6-terra": rates("4", "18", "0.40", "5", "10"),
                "gpt-5.6-luna": rates("0.40", "1.80", "0.04", "0.50", "1"),
            ],
            flexModels: ["gpt-6-astra", "gpt-6.1-sol", "gpt-6-sol", "gpt-6.1-terra", "gpt-6-luna",
                         "gpt-5.6-sol", "gpt-5.6-terra", "gpt-5.6-luna"],
            ultrafast: ["gpt-6.2-astra": 6, "gpt-6.2-sol": 6, "gpt-6-astra": 6, "gpt-6.1-sol": 6],
            ultrafastPromotion: ["gpt-6.2-astra": 3, "gpt-6.2-sol": 3, "gpt-6-astra": 6, "gpt-6.1-sol": 6])
    }()
}
