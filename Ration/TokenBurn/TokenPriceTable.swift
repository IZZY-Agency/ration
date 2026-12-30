import Foundation

/// Where counted usage came from: whose logs, and so whose list prices.
enum UsageSource: String, CaseIterable, Sendable {
    case claudeCode, codex

    var priceTable: any TokenPriceTable {
        switch self {
        case .claudeCode: ClaudePriceTable.current
        case .codex: OpenAIPriceTable.current
        }
    }
}

/// One vendor's API list prices, bundled per release. Exact model ids only: a
/// model, speed, tier or region that is not listed is never guessed.
protocol TokenPriceTable: Sendable {
    /// When the prices were read from the vendor's page.
    static var listedOn: Date { get }
    var source: URL { get }
    var webSearchCentsEach: Decimal { get }
    /// Cache writes whose lifetime the log does not say: priced at the
    /// shortest one's rate, the lowest, as assumed; or left unpriced.
    var pricesUnsplitWrites: Bool { get }
    func rates(for priceClass: PriceClass) -> ClaudePriceTable.Resolution
}

extension ClaudePriceTable: TokenPriceTable {
    var pricesUnsplitWrites: Bool { false }
}
