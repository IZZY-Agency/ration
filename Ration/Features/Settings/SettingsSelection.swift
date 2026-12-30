import Foundation

/// Which item the Settings split view has selected.
enum SettingsSelection: Hashable {
    case account(UUID)
    /// An API org (API spend).
    case apiOrg(UUID)
    case general
    /// How gauges look and where they show (menu bar, ring bar).
    case display
    /// The feature switches.
    case features
    case warmUp
    case alerts
    /// Claude Code account switching.
    case claudeCode
    /// Codex account switching.
    case codex

    /// The item to select when the window opens, and after the selected
    /// account is removed: always the General pane.
    static let defaultSelection: SettingsSelection = .general

    /// The selection to keep after the account list changes. Non-account items
    /// are always preserved; an account item survives only while its account
    /// exists. Exhaustive on purpose: a new case must not silently fall through
    /// to the default and yank the user to another pane when an account is
    /// added or removed.
    static func normalized(
        _ selection: SettingsSelection?,
        accounts: [AccountRecord],
        apiOrgIDs: [UUID] = []
    ) -> SettingsSelection {
        switch selection {
        case .general:
            return .general
        case .display:
            return .display
        case .features:
            return .features
        case .warmUp:
            return .warmUp
        case .alerts:
            return .alerts
        case .claudeCode:
            return .claudeCode
        case .codex:
            return .codex
        case let .account(id) where accounts.contains(where: { $0.id == id }):
            return .account(id)
        case let .apiOrg(id) where apiOrgIDs.contains(id):
            return .apiOrg(id)
        case .account, .apiOrg, nil:
            return defaultSelection
        }
    }
}

/// A selection asked for from OUTSIDE the Settings window — the popover
/// header's STALE click opens Settings on the account to fix. The window's
/// own sidebar clicks never go through here.
///
/// One per Settings window, owned by whoever opened it. Each request carries
/// a serial, so the window applies every request exactly once: a re-render or
/// a re-subscription replays the latest value, and must not yank the user
/// back after they moved to another pane.
@MainActor
final class SettingsSelectionRequest: ObservableObject {
    struct Request: Equatable, Sendable {
        let serial: Int
        let selection: SettingsSelection
    }

    @Published private(set) var latest: Request?
    private var lastSerial = 0

    /// `initial` nil → nothing requested, and the window opens on its default
    /// pane (General).
    init(initial: SettingsSelection? = nil) {
        if let initial {
            request(initial)
        }
    }

    func request(_ selection: SettingsSelection) {
        lastSerial += 1
        latest = Request(serial: lastSerial, selection: selection)
    }

    /// Applied: a window opened later does not follow it again.
    func consume(_ serial: Int) {
        if latest?.serial == serial { latest = nil }
    }

    /// What the window should select for `request`, or nil when there is
    /// nothing new to apply (no request, or one already applied). An account
    /// that no longer exists falls back like any other stale selection.
    static func resolve(
        _ request: Request?,
        appliedSerial: Int,
        accounts: [AccountRecord],
        apiOrgIDs: [UUID] = []
    ) -> (selection: SettingsSelection, serial: Int)? {
        guard let request, request.serial > appliedSerial else { return nil }
        let selection = SettingsSelection.normalized(request.selection, accounts: accounts, apiOrgIDs: apiOrgIDs)
        return (selection, request.serial)
    }
}
