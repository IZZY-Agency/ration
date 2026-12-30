import Combine
import Foundation

/// A Claude account as the Statistics filter lists it.
struct StatisticsAccount: Equatable, Sendable, Identifiable {
    let id: UUID
    let label: String
    let renewalDay: Int?
}

/// The Statistics window: its filter and period, and the figures for them,
/// read from the counting engines only while the window is open.
@MainActor
final class StatisticsModel: ObservableObject {
    enum Notice: Hashable, Sendable {
        case counting(UsageSource, done: Int, total: Int)
        case grantLost(UsageSource)
        case failed(UsageSource)
        /// The last pass could not read that many logs.
        case unreadable(UsageSource, Int)
    }

    /// What a load was for. Figures are shown only beside the same choice.
    private struct Selection: Equatable {
        let filter: StatisticsFilter
        let period: TokenBurnPeriod.Choice
        let renewalDay: Int?
        let sources: [UsageSource]
    }

    private var selection: Selection { Selection(filter: filter, period: period, renewalDay: renewalDay, sources: shown.map(\.source)) }
    @Published private var loaded: (selection: Selection, statistics: UsageStatistics)?

    /// Nil until the choice in effect is loaded, and while nothing is on.
    var statistics: UsageStatistics? { loaded.flatMap { $0.selection == selection ? $0.statistics : nil } }
    @Published private var requestedFilter: StatisticsFilter = .all
    @Published private var requestedPeriod: TokenBurnPeriod.Choice = .last30Days
    @Published private(set) var accounts: [StatisticsAccount] = []

    /// Tools whose counts the last load could not read.
    @Published private var unreadable: Set<UsageSource> = []

    private let sources: [any StatisticsSource]
    private let now: () -> Date
    private let calendar: () -> Calendar
    /// The windows reading now.
    private var viewers: Set<UUID> = []
    /// The latest load; an older one that ends later shows nothing.
    private var latestLoad = 0
    private var loading: Task<Void, Never>?
    private var watching: Set<AnyCancellable> = []

    init(sources: [any StatisticsSource], accounts: AnyPublisher<[StatisticsAccount], Never>,
         now: @escaping () -> Date = { .now }, calendar: @escaping () -> Calendar = { .current }) {
        self.sources = sources
        self.now = now
        self.calendar = calendar
        accounts.removeDuplicates().sink { [weak self] in
            guard let self else { return }
            self.accounts = $0
            reload()
        }.store(in: &watching)
        for source in sources {
            source.statisticsDidChange.sink { [weak self] in
                self?.objectWillChange.send()
                self?.reload()
            }.store(in: &watching)
        }
    }

    // MARK: What can be chosen

    private var enabled: [UsageSource] { sources.filter(\.isShown).map(\.source) }
    var isAnySourceEnabled: Bool { !enabled.isEmpty }

    var filters: [StatisticsFilter] {
        let enabled = enabled
        return (enabled.count > 1 ? [.all] : []) + enabled.map(StatisticsFilter.source)
            + (enabled.contains(.claudeCode) ? accounts.map { .account($0.id) } : [])
    }

    /// The choice in effect: one that is gone (an account removed, a tool
    /// turned off) falls back to the first there is.
    var filter: StatisticsFilter {
        let filters = filters
        return filters.contains(requestedFilter) ? requestedFilter : filters.first ?? .all
    }

    private var renewalDay: Int? {
        guard case .account(let id) = filter else { return nil }
        return accounts.first { $0.id == id }?.renewalDay
    }

    /// Billing cycles start on different days, so one is offered only for an
    /// account whose renewal day is known.
    var periods: [TokenBurnPeriod.Choice] {
        [.last7Days, .last30Days, .thisMonth] + (renewalDay == nil ? [] : [.billingCycle])
    }

    var period: TokenBurnPeriod.Choice { periods.contains(requestedPeriod) ? requestedPeriod : .last30Days }

    func setFilter(_ filter: StatisticsFilter) {
        requestedFilter = filter
        reload()
    }

    func setPeriod(_ period: TokenBurnPeriod.Choice) {
        requestedPeriod = period
        reload()
    }

    // MARK: What is shown beside the figures

    /// The enabled tools the filter reads.
    private var shown: [any StatisticsSource] {
        let filter = filter
        return sources.filter { $0.isShown && filter.reads($0.source) }
    }

    /// Read again on every draw: a pass moves its progress without telling.
    var notices: [Notice] {
        shown.flatMap { source -> [Notice] in
            let missing: [Notice] = source.unreadableFiles > 0 ? [.unreadable(source.source, source.unreadableFiles)] : []
            return switch source.phase {
            case .counting(let done, let total): [.counting(source.source, done: done, total: total)] + missing
            case .grantLost: [.grantLost(source.source)]
            case .failed: [.failed(source.source)]
            case .ready, .off: unreadable.contains(source.source) ? [.failed(source.source)] : missing
            }
        }
    }

    /// Everything the choice covers was read: no figures means no use.
    var isComplete: Bool { notices.isEmpty }

    var isCounting: Bool { shown.contains { $0.phase.kind == .counting } }

    /// When each tool's logs were last read to the end.
    var countedThrough: [(source: UsageSource, date: Date)] {
        shown.compactMap { source in source.countedThrough.map { (source.source, $0) } }
    }

    // MARK: Loading

    func open(_ viewer: UUID = UUID()) {
        viewers.insert(viewer)
        reload()
    }

    /// Reading stops, and the figures go, with the last window.
    func close(_ viewer: UUID) {
        guard viewers.remove(viewer) != nil, viewers.isEmpty else { return }
        loaded = nil
        unreadable = []
        latestLoad += 1
        loading?.cancel()
        loading = nil
    }

    private func reload() {
        guard !viewers.isEmpty else { return }
        latestLoad += 1
        loading?.cancel()
        let shown = shown
        let selection = selection
        if let loaded, loaded.selection != selection { self.loaded = nil }
        guard !shown.isEmpty else { return }
        let load = latestLoad, filter = filter, choice = period, renewalDay = renewalDay
        let now = now(), calendar = calendar()
        let period = UsageStatistics.period(choice: choice, renewalDay: renewalDay, now: now, calendar: calendar)
        loading = Task { [weak self] in
            var rows: [StatisticsRow] = []
            var unreadable: Set<UsageSource> = []
            for source in shown {
                do {
                    rows += try await source.statisticsRows(from: period.start, to: now.addingTimeInterval(60),
                                                            byAccount: filter.isAccount)
                } catch {
                    unreadable.insert(source.source)
                }
                if Task.isCancelled { return }
            }
            let all = rows
            let result = await Task.detached(priority: .userInitiated) {
                UsageStatistics.compute(rows: all, filter: filter, choice: choice, renewalDay: renewalDay, now: now, calendar: calendar)
            }.value
            guard let self, load == latestLoad else { return }
            self.unreadable = unreadable
            loaded = (selection, result)
        }
    }
}
