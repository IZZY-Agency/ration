import Combine
import Foundation

extension TokenBurnModel: StatisticsSource {
    var source: UsageSource { .claudeCode }
    var unreadableFiles: Int { lastReport?.filesUnreadable ?? 0 }

    /// `trackingSince` is the last figure every publish sets. Phase changes
    /// count by kind only: a pass reports its progress once per file.
    /// Delivered after the change, so a reader sees the new state.
    var statisticsDidChange: AnyPublisher<Void, Never> {
        Publishers.Merge3(
            $isErasing.removeDuplicates().dropFirst().map { _ in () },
            $trackingSince.dropFirst().map { _ in () },
            $phase.map(\.kind).removeDuplicates().dropFirst().map { _ in () }
        )
        .receive(on: DispatchQueue.main)
        .eraseToAnyPublisher()
    }
}

extension TokenBurnModel.Phase {
    enum Kind: Equatable, Sendable { case off, counting, ready, grantLost, failed }

    /// The phase without its progress.
    var kind: Kind {
        switch self {
        case .off: .off
        case .counting: .counting
        case .ready: .ready
        case .grantLost: .grantLost
        case .failed: .failed
        }
    }
}
