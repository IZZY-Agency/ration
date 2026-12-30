import Combine
import Foundation

/// One minute of usage on one model, as the Statistics window sums it.
struct StatisticsRow: Equatable, Sendable {
    let minute: Int64
    let source: UsageSource
    /// The Ration account it is proven to belong to; nil when it is on none,
    /// or the source does not split usage by account.
    let account: UUID?
    let total: TokenBurnStore.UsageTotal
}

/// What the Statistics window needs from a counting engine (`TokenBurnModel`
/// for Claude Code, `CodexUsageModel` for Codex).
@MainActor
protocol StatisticsSource: AnyObject {
    var source: UsageSource { get }
    /// Consented and granted, and not being forgotten.
    var isShown: Bool { get }
    var phase: TokenBurnModel.Phase { get }
    var countedThrough: Date? { get }
    /// Logs and folders the last pass could not read: usage may be missing.
    var unreadableFiles: Int { get }
    /// Fires after a pass published new figures, and when the source is
    /// turned on or off.
    var statisticsDidChange: AnyPublisher<Void, Never> { get }
    func statisticsRows(from start: Date, to end: Date, byAccount: Bool) async throws -> [StatisticsRow]
}
