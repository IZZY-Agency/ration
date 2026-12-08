import Combine
import Foundation

/// How the popover (and the ⌥⌘U window, which shares its content) lays out
/// accounts. `standard` = the card list; `focus` = one hero number, next-account
/// lines and a quiet row of the rest.
enum PopoverLayout: String, Codable, CaseIterable, Identifiable, Sendable {
    case standard
    case focus

    var id: String { rawValue }

    /// Display name only; the persisted value is `rawValue`.
    var title: String { title(locale: .current) }

    func title(locale: Locale) -> String {
        let resource: LocalizedStringResource = switch self {
        case .standard: .popoverLayoutStandard
        case .focus: .popoverLayoutFocus
        }
        return resource.string(in: locale)
    }
}

struct AppSettingsData: Codable, Equatable, Sendable {
    var sortByWeeklyReset: Bool
    var usageAlertsEnabled: Bool
    /// Whether the attention drop is snoozed.
    ///
    /// Runtime state rather than a preference, but it lives here because it is
    /// GLOBAL — `AlertStateStore` is keyed per account and has no slot for
    /// something that belongs to the panel as a whole — and because it has to
    /// survive a relaunch, or quitting the app would become a way to
    /// un-dismiss the drop. Cleared when any window on any account resets.
    var dropSnoozed: Bool
    /// When true, usage-alert notifications use generic, label-free copy so an
    /// account label (which may be an email/employer) and exact usage never
    /// appear on the lock screen.
    var redactNotifications: Bool
    /// Quiet cells as `(weekday - 1) * 24 + hour`. Canonical: filtered to
    /// `cellRange`, deduplicated, sorted — so the persisted JSON is stable
    /// across saves and a hand-edited/corrupt entry can never crash or block
    /// warm-up forever.
    var quietHours: [Int]
    var holidays: [HolidayRange]
    /// Set on ANY dismissal of the first-run wizard — Done, Skip, or closing
    /// the window — so the wizard is shown-once by construction rather than by
    /// the user reaching one particular button.
    var hasCompletedOnboarding: Bool
    /// When true, the status item shows a usage ring per visible account,
    /// with a green center dot on accounts in the bright IN USE phase.
    /// (Key name predates the always-on rings; kept for persistence compat.)
    var showInUseInMenuBar: Bool
    /// Which usage window each provider's menu bar ring displays, stored as
    /// `Provider.rawValue → UsageWindowKind.rawValue`. Missing or unknown
    /// entries fall back to `defaultMenuBarWindow(for:)` — a hand-edited kind
    /// can never crash or stick.
    var menuBarWindows: [String: String]
    /// When true the ring (and tooltip) show remaining %, otherwise used % —
    /// used is the app's native language everywhere else.
    var menuBarDisplaysRemaining: Bool
    /// Per provider × window thresholds, keyed `"<provider>.<window>"` (e.g.
    /// "claude.fiveHour"). Missing or unknown entries fall back to
    /// `ThresholdPair.default` — a hand-edited or future key can never crash
    /// or stick. Mirrors the `menuBarWindows` pattern.
    var alertThresholds: [String: ThresholdPair]
    /// One account's own thresholds, keyed `"<account UUID>.<window>"`
    /// (Settings › the account › Alerts). An entry replaces the provider's
    /// pair for that account and window everywhere thresholds are read; a
    /// window without one follows the provider. Malformed entries drop alone.
    var accountAlertThresholds: [String: ThresholdPair]
    /// Delivery channels per threshold key, plus `cursorSpendKey`. Missing →
    /// `AlertChannels.default`, which includes the drop: an upgrading user who
    /// never configured channels gains the panel rather than never seeing it.
    var alertChannels: [String: AlertChannels]
    /// Cursor's spend thresholds. Cursor has no rate window, so it is keyed
    /// by nothing — there is one Cursor spend ladder.
    var cursorSpend: SpendThresholds
    /// Days before a reset expires to warn, keyed by `Provider.rawValue`.
    /// Missing → 1; clamped so a hand-edited value can never disable or flood
    /// the alert.
    var resetExpiryLeadDays: [String: Int]
    /// Show per provider (Settings → General → Features), keyed
    /// `ProviderShowItem.key` ("claude.resets"). Missing → the global switch
    /// it replaced, see `ProviderShow`; malformed entries drop alone.
    var providerShow: [String: Bool]
    /// Low-balance alert thresholds in cents, keyed by `Provider.rawValue`
    /// (TypeSafe only today). Missing or non-positive → off: a prepaid
    /// balance has no honest default to warn at, so the alert is opt-in.
    var lowBalanceCents: [String: Int]
    /// Popover layout. Missing, unknown or malformed → `.standard`.
    var popoverLayout: PopoverLayout
    /// Global feature switches (Settings → General → Features). All default ON;
    /// missing or malformed → ON. Presentation/gating only — see
    /// `FeatureSwitches` for what each one hides.
    var featureResetsEnabled: Bool
    var featureSwitchAdviceEnabled: Bool
    var featureWarmUpEnabled: Bool
    var featureInUseEnabled: Bool
    var featureUsageCreditsEnabled: Bool
    /// Keep awake while in use. The one switch that starts OFF; missing or
    /// malformed → OFF.
    var featureKeepAwakeEnabled: Bool
    /// The ring bar (Settings › General › Ring Bar): the menu bar's gauges in
    /// a glass bar at a screen edge. Off by default; independent of the
    /// menu-bar rings. Missing or malformed → the defaults below, one field at
    /// a time.
    var ringBarEnabled: Bool
    var ringBarStyle: RingBarStyle
    var ringBarEdge: RingBarEdge
    /// Hide the bar until the pointer reaches its edge.
    var ringBarHidesAtEdge: Bool
    /// Per account or API org (UUID string): which surfaces show its gauge
    /// (Settings › Display › Rings). Missing → both; malformed entries drop
    /// alone (`lossyDecode`).
    var gaugeVisibility: [String: GaugeVisibility]
    /// The ring bar's size, dragged on the bar or set with the Size slider.
    /// Clamped to `ringBarScaleRange`; unreadable → 1.
    var ringBarScale: Double
    /// Settings › Display › Popover › Fold accounts not in use: the
    /// Standard popover folds each subscription row that is not in use to
    /// one line (`AccountRowMode`). On by default; missing or malformed → ON.
    var popoverFoldsAccountsNotInUse: Bool
    /// Accounts (UUID strings) whose folded row the user expanded, remembered
    /// across launches; an in-use row ignores it. Canonical — valid ids,
    /// uppercase, deduplicated, sorted — so the file is stable whatever order
    /// rows were expanded in. Missing → none; an entry that is not an id
    /// drops alone.
    var popoverExpandedAccounts: [String]

    var popoverExpandedAccountIDs: Set<UUID> {
        Set(popoverExpandedAccounts.compactMap(UUID.init(uuidString:)))
    }

    static func canonicalAccountIDs(_ raw: [String]) -> [String] {
        Array(Set(raw.compactMap { UUID(uuidString: $0)?.uuidString })).sorted()
    }

    static let ringBarScaleRange: ClosedRange<Double> = 0.8...1.8

    static func clampedScale(_ value: Double) -> Double {
        guard value.isFinite else { return 1 }
        return min(max(value, ringBarScaleRange.lowerBound), ringBarScaleRange.upperBound)
    }

    func shows(_ surface: GaugeSurface, id: UUID) -> Bool {
        gaugeVisibility[id.uuidString]?.shows(surface) ?? true
    }

    /// The global switches as one value, for pure gating code.
    var features: FeatureSwitches {
        FeatureSwitches(
            resets: featureResetsEnabled,
            switchAdvice: featureSwitchAdviceEnabled,
            warmUp: featureWarmUpEnabled,
            inUse: featureInUseEnabled,
            usageCredits: featureUsageCreditsEnabled,
            keepAwake: featureKeepAwakeEnabled
        )
    }

    /// Delivery-channel cell for a provider's usage-credit expiry warnings
    /// (the Settings → Alerts "Usage credits" row). Claude only today.
    static func usageCreditsKey(provider: Provider) -> String {
        "\(provider.rawValue).usageCredits"
    }

    static let cellRange = 0...167

    static func defaultMenuBarWindow(for provider: Provider) -> UsageWindowKind {
        provider == .chatGPT ? .weekly : .fiveHour
    }

    func menuBarWindow(for provider: Provider) -> UsageWindowKind {
        menuBarWindows[provider.rawValue]
            .flatMap(UsageWindowKind.init(rawValue:))
            ?? Self.defaultMenuBarWindow(for: provider)
    }

    static func thresholdKey(provider: Provider, window: UsageWindowKind) -> String {
        "\(provider.rawValue).\(window.rawValue)"
    }

    static let cursorSpendKey = "cursor.spend"

    /// Delivery-channel cell for API org budget alerts (Settings → Alerts → API budgets).
    static let apiBudgetsKey = "api.budgets"

    /// Delivery-channel cell for a provider's reset-credit alerts (the
    /// Settings → Alerts "Resets" row). Mirrors `thresholdKey`'s pattern.
    static func resetCreditsKey(provider: Provider) -> String {
        "\(provider.rawValue).resetCredits"
    }

    static let resetExpiryLeadDaysRange = 1...7

    /// Delivery-channel cell for a provider's low-balance alert (the
    /// Settings → Alerts "Low balance" row).
    static func lowBalanceKey(provider: Provider) -> String {
        "\(provider.rawValue).lowBalance"
    }

    /// Every provider's show switches as one value.
    var providerShowSwitches: ProviderShow {
        ProviderShow(choices: providerShow, legacyCredits: featureUsageCreditsEnabled, legacyResets: featureResetsEnabled)
    }

    func shows(_ item: ProviderShowItem, for provider: Provider) -> Bool {
        providerShowSwitches.shows(item, for: provider)
    }

    /// The low-balance threshold in cents, nil when off.
    func lowBalanceCents(provider: Provider) -> Int? {
        lowBalanceCents[provider.rawValue].flatMap { $0 > 0 ? $0 : nil }
    }

    /// Days before a reset expires to warn. Missing → 1; clamped so a
    /// hand-edited value can never disable or flood the alert.
    func resetExpiryLeadDays(provider: Provider) -> Int {
        let raw = resetExpiryLeadDays[provider.rawValue] ?? 1
        return min(max(raw, Self.resetExpiryLeadDaysRange.lowerBound), Self.resetExpiryLeadDaysRange.upperBound)
    }

    func thresholds(provider: Provider, window: UsageWindowKind) -> ThresholdPair {
        alertThresholds[Self.thresholdKey(provider: provider, window: window)] ?? .default
    }

    static func accountThresholdKey(accountID: UUID, window: UsageWindowKind) -> String {
        "\(accountID.uuidString).\(window.rawValue)"
    }

    /// The pair that judges ONE account's window: its own if it has one,
    /// otherwise its provider's. Every surface that asks whether an account
    /// has crossed a threshold — notifications, the drop, Focus, the switch
    /// advice — resolves through here, so they cannot disagree.
    func thresholds(accountID: UUID, provider: Provider, window: UsageWindowKind) -> ThresholdPair {
        accountAlertThresholds[Self.accountThresholdKey(accountID: accountID, window: window)]
            ?? thresholds(provider: provider, window: window)
    }

    func thresholds(for account: AccountRecord, window: UsageWindowKind) -> ThresholdPair {
        thresholds(accountID: account.id, provider: account.provider, window: window)
    }

    /// Whether the account has a pair of its own (its "Own thresholds"
    /// switch): one for a window its provider alerts on. A key with any
    /// other ending — a hand edit, a window from a newer build — judges
    /// nothing, so it does not switch the account on.
    func hasOwnThresholds(accountID: UUID, provider: Provider) -> Bool {
        provider.alertWindows.contains { window in
            accountAlertThresholds[Self.accountThresholdKey(accountID: accountID, window: window)] != nil
        }
    }

    func channels(forKey key: String) -> AlertChannels {
        alertChannels[key] ?? .default
    }

    init(
        sortByWeeklyReset: Bool = true,
        usageAlertsEnabled: Bool = false,
        dropSnoozed: Bool = false,
        redactNotifications: Bool = false,
        quietHours: [Int] = [],
        holidays: [HolidayRange] = [],
        hasCompletedOnboarding: Bool = false,
        showInUseInMenuBar: Bool = true,
        menuBarWindows: [String: String] = [:],
        menuBarDisplaysRemaining: Bool = false,
        alertThresholds: [String: ThresholdPair] = [:],
        accountAlertThresholds: [String: ThresholdPair] = [:],
        alertChannels: [String: AlertChannels] = [:],
        cursorSpend: SpendThresholds = .off,
        resetExpiryLeadDays: [String: Int] = [:],
        lowBalanceCents: [String: Int] = [:],
        providerShow: [String: Bool] = [:],
        popoverLayout: PopoverLayout = .standard,
        featureResetsEnabled: Bool = true,
        featureSwitchAdviceEnabled: Bool = true,
        featureWarmUpEnabled: Bool = true,
        featureInUseEnabled: Bool = true,
        featureUsageCreditsEnabled: Bool = true,
        featureKeepAwakeEnabled: Bool = false,
        ringBarEnabled: Bool = false,
        ringBarStyle: RingBarStyle = .rail,
        ringBarEdge: RingBarEdge = .left,
        ringBarHidesAtEdge: Bool = false,
        gaugeVisibility: [String: GaugeVisibility] = [:],
        ringBarScale: Double = 1,
        popoverFoldsAccountsNotInUse: Bool = true,
        popoverExpandedAccounts: [String] = []
    ) {
        self.sortByWeeklyReset = sortByWeeklyReset
        self.usageAlertsEnabled = usageAlertsEnabled
        self.dropSnoozed = dropSnoozed
        self.redactNotifications = redactNotifications
        self.quietHours = Self.canonical(quietHours)
        self.holidays = holidays
        self.hasCompletedOnboarding = hasCompletedOnboarding
        self.showInUseInMenuBar = showInUseInMenuBar
        self.menuBarWindows = menuBarWindows
        self.menuBarDisplaysRemaining = menuBarDisplaysRemaining
        self.alertThresholds = alertThresholds
        self.accountAlertThresholds = accountAlertThresholds
        self.alertChannels = alertChannels
        self.cursorSpend = cursorSpend
        self.resetExpiryLeadDays = resetExpiryLeadDays
        self.lowBalanceCents = lowBalanceCents
        self.providerShow = providerShow
        self.popoverLayout = popoverLayout
        self.featureResetsEnabled = featureResetsEnabled
        self.featureSwitchAdviceEnabled = featureSwitchAdviceEnabled
        self.featureWarmUpEnabled = featureWarmUpEnabled
        self.featureInUseEnabled = featureInUseEnabled
        self.featureUsageCreditsEnabled = featureUsageCreditsEnabled
        self.featureKeepAwakeEnabled = featureKeepAwakeEnabled
        self.ringBarEnabled = ringBarEnabled
        self.ringBarStyle = ringBarStyle
        self.ringBarEdge = ringBarEdge
        self.ringBarHidesAtEdge = ringBarHidesAtEdge
        self.gaugeVisibility = gaugeVisibility
        self.ringBarScale = Self.clampedScale(ringBarScale)
        self.popoverFoldsAccountsNotInUse = popoverFoldsAccountsNotInUse
        self.popoverExpandedAccounts = Self.canonicalAccountIDs(popoverExpandedAccounts)
    }

    /// Removes every pair the account has of its own.
    mutating func removeAccountThresholds(accountID: UUID) {
        let prefix = accountID.uuidString + "."
        accountAlertThresholds = accountAlertThresholds.filter { !$0.key.hasPrefix(prefix) }
    }

    static func canonical(_ cells: [Int]) -> [Int] {
        Array(Set(cells.filter { cellRange.contains($0) })).sorted()
    }

    private enum CodingKeys: String, CodingKey {
        case sortByWeeklyReset
        case usageAlertsEnabled
        case dropSnoozed
        case redactNotifications
        case quietHours
        case holidays
        case hasCompletedOnboarding
        case showInUseInMenuBar
        case menuBarWindows
        case menuBarDisplaysRemaining
        case alertThresholds
        case accountAlertThresholds
        case alertChannels
        case cursorSpend
        case resetExpiryLeadDays
        case lowBalanceCents
        case providerShow
        case popoverLayout
        case featureResetsEnabled
        case featureSwitchAdviceEnabled
        case featureWarmUpEnabled
        case featureInUseEnabled
        case featureUsageCreditsEnabled
        case featureKeepAwakeEnabled
        case ringBarEnabled
        case ringBarStyle
        case ringBarEdge
        case ringBarHidesAtEdge
        case gaugeVisibility
        case ringBarScale
        case popoverFoldsAccountsNotInUse
        case popoverExpandedAccounts
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sortByWeeklyReset = try container.decodeIfPresent(
            Bool.self,
            forKey: .sortByWeeklyReset
        ) ?? true
        usageAlertsEnabled = try container.decodeIfPresent(
            Bool.self,
            forKey: .usageAlertsEnabled
        ) ?? false
        // Absent in every pre-0.28.0 file — default to not snoozed.
        dropSnoozed = try container.decodeIfPresent(Bool.self, forKey: .dropSnoozed) ?? false
        redactNotifications = try container.decodeIfPresent(
            Bool.self,
            forKey: .redactNotifications
        ) ?? false
        quietHours = Self.canonical(
            try container.decodeIfPresent([Int].self, forKey: .quietHours) ?? []
        )
        holidays = try container.decodeIfPresent(
            [HolidayRange].self,
            forKey: .holidays
        ) ?? []
        hasCompletedOnboarding = try container.decodeIfPresent(
            Bool.self,
            forKey: .hasCompletedOnboarding
        ) ?? false
        showInUseInMenuBar = try container.decodeIfPresent(
            Bool.self,
            forKey: .showInUseInMenuBar
        ) ?? true
        menuBarWindows = try container.decodeIfPresent(
            [String: String].self,
            forKey: .menuBarWindows
        ) ?? [:]
        menuBarDisplaysRemaining = try container.decodeIfPresent(
            Bool.self,
            forKey: .menuBarDisplaysRemaining
        ) ?? false
        alertThresholds = Self.lossyDecode(container, forKey: .alertThresholds)
        // Entry by entry with the caller's decoder: `lossyDecode` reads the
        // whole dictionary through `AnyCodable` first, so one value it cannot
        // represent would drop every account's pairs.
        let ownPairs: [String: FailableDecodable<ThresholdPair>]? = (try? container.decodeIfPresent(
            [String: FailableDecodable<ThresholdPair>].self,
            forKey: .accountAlertThresholds
        )) ?? nil
        accountAlertThresholds = (ownPairs ?? [:]).compactMapValues(\.value)
        alertChannels = Self.lossyDecode(container, forKey: .alertChannels)
        cursorSpend = (try? container.decodeIfPresent(SpendThresholds.self, forKey: .cursorSpend))
            ?? .off
        resetExpiryLeadDays = Self.lossyDecode(container, forKey: .resetExpiryLeadDays)
        lowBalanceCents = Self.lossyDecode(container, forKey: .lowBalanceCents)
        providerShow = Self.lossyDecode(container, forKey: .providerShow)
        // Lenient: a value from a newer build (or a hand edit) must not cost
        // the user every other setting — `load()` defaults ALL fields on a throw.
        let layout: PopoverLayout? = try? container.decodeIfPresent(PopoverLayout.self, forKey: .popoverLayout)
        popoverLayout = layout ?? .standard
        // Lenient like `popoverLayout`: missing or malformed → ON.
        func feature(_ key: CodingKeys) -> Bool {
            ((try? container.decodeIfPresent(Bool.self, forKey: key)) ?? nil) ?? true
        }
        featureResetsEnabled = feature(.featureResetsEnabled)
        featureSwitchAdviceEnabled = feature(.featureSwitchAdviceEnabled)
        featureWarmUpEnabled = feature(.featureWarmUpEnabled)
        featureInUseEnabled = feature(.featureInUseEnabled)
        featureUsageCreditsEnabled = feature(.featureUsageCreditsEnabled)
        // Starts OFF, unlike the others: it changes the Mac's behaviour
        // beyond the app. Lenient like them.
        featureKeepAwakeEnabled = ((try? container.decodeIfPresent(Bool.self, forKey: .featureKeepAwakeEnabled)) ?? nil) ?? false
        // Lenient like `popoverLayout`: one unknown value (a newer build, a
        // hand edit) falls back alone instead of resetting every setting.
        ringBarEnabled = ((try? container.decodeIfPresent(Bool.self, forKey: .ringBarEnabled)) ?? nil) ?? false
        ringBarStyle = ((try? container.decodeIfPresent(RingBarStyle.self, forKey: .ringBarStyle)) ?? nil) ?? .rail
        ringBarEdge = ((try? container.decodeIfPresent(RingBarEdge.self, forKey: .ringBarEdge)) ?? nil) ?? .left
        ringBarHidesAtEdge = ((try? container.decodeIfPresent(Bool.self, forKey: .ringBarHidesAtEdge)) ?? nil) ?? false
        gaugeVisibility = Self.lossyDecode(container, forKey: .gaugeVisibility)
        ringBarScale = Self.clampedScale(((try? container.decodeIfPresent(Double.self, forKey: .ringBarScale)) ?? nil) ?? 1)
        popoverFoldsAccountsNotInUse = feature(.popoverFoldsAccountsNotInUse)
        let expanded: [FailableDecodable<String>]? = (try? container.decodeIfPresent([FailableDecodable<String>].self,
                                                                                        forKey: .popoverExpandedAccounts)) ?? nil
        popoverExpandedAccounts = Self.canonicalAccountIDs((expanded ?? []).compactMap(\.value))
    }

    /// Decodes a `[String: Value]` entry by entry, DROPPING malformed entries
    /// instead of failing the whole dictionary.
    ///
    /// This matters because `AppSettings.load()` substitutes defaults for
    /// EVERY setting on any `DecodingError` — without per-entry tolerance, one
    /// hand-edited threshold would silently reset the user's quiet hours,
    /// holidays, and menu-bar preferences too.
    private static func lossyDecode<Value: Decodable>(
        _ container: KeyedDecodingContainer<CodingKeys>,
        forKey key: CodingKeys
    ) -> [String: Value] {
        guard
            let raw = try? container.decodeIfPresent([String: AnyCodable].self, forKey: key)
        else { return [:] }
        var result: [String: Value] = [:]
        for (entryKey, wrapped) in raw {
            guard let value = wrapped.decode(as: Value.self) else { continue }
            result[entryKey] = value
        }
        return result
    }
}

@MainActor
final class AppSettings: ObservableObject {
    typealias SaveSettings = @MainActor (AppSettingsData) async throws -> Void

    @Published private(set) var sortByWeeklyReset: Bool = true
    @Published private(set) var usageAlertsEnabled: Bool = false
    /// See `AppSettingsData.dropSnoozed`.
    @Published private(set) var dropSnoozed: Bool = false
    @Published private(set) var redactNotifications: Bool = false
    @Published private(set) var quietHours: [Int] = []
    @Published private(set) var holidays: [HolidayRange] = []
    @Published private(set) var hasCompletedOnboarding: Bool = false
    @Published private(set) var showInUseInMenuBar: Bool = true
    @Published private(set) var menuBarWindows: [String: String] = [:]
    @Published private(set) var menuBarDisplaysRemaining: Bool = false
    @Published private(set) var alertThresholds: [String: ThresholdPair] = [:]
    @Published private(set) var accountAlertThresholds: [String: ThresholdPair] = [:]
    private var ownThresholdsCycles: [UUID: Int] = [:]
    @Published private(set) var alertChannels: [String: AlertChannels] = [:]
    @Published private(set) var cursorSpend: SpendThresholds = .off
    @Published private(set) var resetExpiryLeadDays: [String: Int] = [:]
    @Published private(set) var lowBalanceCents: [String: Int] = [:]
    @Published private(set) var providerShow: [String: Bool] = [:]
    @Published private(set) var popoverLayout: PopoverLayout = .standard
    @Published private(set) var featureResetsEnabled: Bool = true
    @Published private(set) var featureSwitchAdviceEnabled: Bool = true
    @Published private(set) var featureWarmUpEnabled: Bool = true
    @Published private(set) var featureInUseEnabled: Bool = true
    @Published private(set) var featureUsageCreditsEnabled: Bool = true
    @Published private(set) var featureKeepAwakeEnabled: Bool = false
    @Published private(set) var ringBarEnabled: Bool = false
    @Published private(set) var ringBarStyle: RingBarStyle = .rail
    @Published private(set) var ringBarEdge: RingBarEdge = .left
    @Published private(set) var ringBarHidesAtEdge: Bool = false
    @Published private(set) var gaugeVisibility: [String: GaugeVisibility] = [:]
    @Published private(set) var ringBarScale: Double = 1
    @Published private(set) var popoverFoldsAccountsNotInUse: Bool = true
    @Published private(set) var popoverExpandedAccounts: [String] = []

    /// See `AppSettingsData.popoverExpandedAccounts`.
    var popoverExpandedAccountIDs: Set<UUID> { data.popoverExpandedAccountIDs }

    var features: FeatureSwitches { data.features }

    /// Gauges are worth computing when either surface shows them.
    var wantsGauges: Bool { showInUseInMenuBar || ringBarEnabled }

    func shows(_ surface: GaugeSurface, id: UUID) -> Bool {
        gaugeVisibility[id.uuidString]?.shows(surface) ?? true
    }

    /// The switches as they change (current value first). For views that
    /// hold `AppModel` rather than observing `AppSettings` directly — values
    /// come from the `@Published` projections, so they are the NEW values even
    /// though `@Published` emits from `willSet`.
    var featuresPublisher: AnyPublisher<FeatureSwitches, Never> {
        Publishers.CombineLatest3(
            Publishers.CombineLatest4($featureResetsEnabled, $featureSwitchAdviceEnabled, $featureWarmUpEnabled, $featureInUseEnabled),
            $featureUsageCreditsEnabled,
            $featureKeepAwakeEnabled
        )
            .map { FeatureSwitches(resets: $0.0, switchAdvice: $0.1, warmUp: $0.2, inUse: $0.3, usageCredits: $1, keepAwake: $2) }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }
    var providerShowSwitches: ProviderShow { data.providerShowSwitches }

    /// The show-per-provider switches as they change (current value first),
    /// NEW values like `featuresPublisher`.
    var providerShowPublisher: AnyPublisher<ProviderShow, Never> {
        Publishers.CombineLatest3($providerShow, $featureUsageCreditsEnabled, $featureResetsEnabled)
            .map { ProviderShow(choices: $0, legacyCredits: $1, legacyResets: $2) }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    /// `true` when the persisted settings file failed to decode and defaults
    /// were substituted. Consumers that fail *closed* on unknown config (the
    /// warm-up inhibition schedule) read this to avoid trusting the empty
    /// defaults as if the user had chosen them. Cleared by the next successful
    /// save, which re-persists valid, complete JSON.
    @Published private(set) var loadFailed: Bool = false

    /// The current settings as a value — used by pure policy code that needs
    /// several fields at once (threshold resolution) rather than one binding.
    var data: AppSettingsData {
        AppSettingsData(
            sortByWeeklyReset: sortByWeeklyReset,
            usageAlertsEnabled: usageAlertsEnabled,
            dropSnoozed: dropSnoozed,
            redactNotifications: redactNotifications,
            quietHours: quietHours,
            holidays: holidays,
            hasCompletedOnboarding: hasCompletedOnboarding,
            showInUseInMenuBar: showInUseInMenuBar,
            menuBarWindows: menuBarWindows,
            menuBarDisplaysRemaining: menuBarDisplaysRemaining,
            alertThresholds: alertThresholds,
            accountAlertThresholds: accountAlertThresholds,
            alertChannels: alertChannels,
            cursorSpend: cursorSpend,
            resetExpiryLeadDays: resetExpiryLeadDays,
            lowBalanceCents: lowBalanceCents,
            providerShow: providerShow,
            popoverLayout: popoverLayout,
            featureResetsEnabled: featureResetsEnabled,
            featureSwitchAdviceEnabled: featureSwitchAdviceEnabled,
            featureWarmUpEnabled: featureWarmUpEnabled,
            featureInUseEnabled: featureInUseEnabled,
            featureUsageCreditsEnabled: featureUsageCreditsEnabled,
            featureKeepAwakeEnabled: featureKeepAwakeEnabled,
            ringBarEnabled: ringBarEnabled,
            ringBarStyle: ringBarStyle,
            ringBarEdge: ringBarEdge,
            ringBarHidesAtEdge: ringBarHidesAtEdge,
            gaugeVisibility: gaugeVisibility,
            ringBarScale: ringBarScale,
            popoverFoldsAccountsNotInUse: popoverFoldsAccountsNotInUse,
            popoverExpandedAccounts: popoverExpandedAccounts
        )
    }

    private let fileStore: JSONFileStore<AppSettingsData>
    private let saveSettings: SaveSettings
    private let mutations = SerializedMutationQueue()

    init(fileURL: URL, saveSettings: SaveSettings? = nil) {
        let fileStore = JSONFileStore<AppSettingsData>(
            fileURL: fileURL,
            defaultValue: AppSettingsData(sortByWeeklyReset: true)
        )
        self.fileStore = fileStore
        self.saveSettings = saveSettings ?? { settings in
            try await fileStore.save(settings)
        }
    }

    func load() async throws {
        try await mutations.run { [self] in
            do {
                let loaded = try await fileStore.load()
                apply(loaded)
                hydrateDropSnoozed(loaded.dropSnoozed)
                loadFailed = false
            } catch is DecodingError {
                // Corrupt JSON defaults to ON (sort) / OFF (alerts) / no quiet
                // hours, without throwing. `loadFailed` records that these are
                // substituted defaults, not user choices — the warm-up schedule
                // fails closed while it is set (see `AppModel.warmUpSchedule`).
                apply(AppSettingsData())
                hydrateDropSnoozed(false)
                loadFailed = true
            }
        }
    }

    func setSortByWeeklyReset(_ value: Bool) async throws {
        try await mutate { $0.sortByWeeklyReset = value }
    }

    func setPopoverLayout(_ value: PopoverLayout) async throws {
        try await mutate { $0.popoverLayout = value }
    }

    func setPopoverFoldsAccountsNotInUse(_ value: Bool) async throws {
        try await mutate { $0.popoverFoldsAccountsNotInUse = value }
    }

    /// One account's row, expanded or folded. Field-level: the set is read
    /// INSIDE the serialized mutation, so two quick clicks on two rows
    /// compose instead of the second writing back a set without the first.
    func setPopoverAccountExpanded(_ id: UUID, _ expanded: Bool) async throws {
        try await mutate { data in
            var ids = data.popoverExpandedAccountIDs
            if expanded { ids.insert(id) } else { ids.remove(id) }
            data.popoverExpandedAccounts = AppSettingsData.canonicalAccountIDs(ids.map(\.uuidString))
        }
    }

    func setFeature(_ feature: FeatureSwitch, enabled value: Bool) async throws {
        switch feature {
        case .switchAdvice: try await setFeatureSwitchAdviceEnabled(value)
        case .warmUp: try await setFeatureWarmUpEnabled(value)
        case .inUse: try await setFeatureInUseEnabled(value)
        case .keepAwake: try await setFeatureKeepAwakeEnabled(value)
        }
    }

    func setFeatureResetsEnabled(_ value: Bool) async throws {
        try await mutate { $0.featureResetsEnabled = value }
    }

    func setFeatureSwitchAdviceEnabled(_ value: Bool) async throws {
        try await mutate { $0.featureSwitchAdviceEnabled = value }
    }

    func setFeatureWarmUpEnabled(_ value: Bool) async throws {
        try await mutate { $0.featureWarmUpEnabled = value }
    }

    func setFeatureInUseEnabled(_ value: Bool) async throws {
        try await mutate { $0.featureInUseEnabled = value }
    }

    func setFeatureUsageCreditsEnabled(_ value: Bool) async throws {
        try await mutate { $0.featureUsageCreditsEnabled = value }
    }

    func setFeatureKeepAwakeEnabled(_ value: Bool) async throws {
        try await mutate { $0.featureKeepAwakeEnabled = value }
    }

    func setUsageAlertsEnabled(_ value: Bool) async throws {
        try await mutate { $0.usageAlertsEnabled = value }
    }

    func setRedactNotifications(_ value: Bool) async throws {
        try await mutate { $0.redactNotifications = value }
    }

    func setQuietHours(_ value: [Int]) async throws {
        try await mutate { $0.quietHours = AppSettingsData.canonical(value) }
    }

    func setHolidays(_ value: [HolidayRange]) async throws {
        try await mutate { $0.holidays = value }
    }

    func setHasCompletedOnboarding(_ value: Bool) async throws {
        try await mutate { $0.hasCompletedOnboarding = value }
    }

    func setShowInUseInMenuBar(_ value: Bool) async throws {
        try await mutate { $0.showInUseInMenuBar = value }
    }

    func setMenuBarWindow(_ kind: UsageWindowKind, for provider: Provider) async throws {
        try await mutate { $0.menuBarWindows[provider.rawValue] = kind.rawValue }
    }

    func setMenuBarDisplaysRemaining(_ value: Bool) async throws {
        try await mutate { $0.menuBarDisplaysRemaining = value }
    }

    func setRingBarEnabled(_ value: Bool) async throws {
        try await mutate { $0.ringBarEnabled = value }
    }

    func setRingBarStyle(_ value: RingBarStyle) async throws {
        try await mutate { $0.ringBarStyle = value }
    }

    func setRingBarEdge(_ value: RingBarEdge) async throws {
        try await mutate { $0.ringBarEdge = value }
    }

    func setRingBarHidesAtEdge(_ value: Bool) async throws {
        try await mutate { $0.ringBarHidesAtEdge = value }
    }

    /// One account's one surface; an entry back to both shown is removed.
    func setShows(_ surface: GaugeSurface, id: UUID, _ shown: Bool) async throws {
        try await mutate { data in
            var entry = data.gaugeVisibility[id.uuidString] ?? GaugeVisibility()
            entry.set(surface, shown)
            data.gaugeVisibility[id.uuidString] = entry.showsEverywhere ? nil : entry
        }
    }

    func setRingBarScale(_ value: Double) async throws {
        try await mutate { $0.ringBarScale = AppSettingsData.clampedScale(value) }
    }

    func setThresholds(
        _ value: ThresholdPair,
        provider: Provider,
        window: UsageWindowKind
    ) async throws {
        let key = AppSettingsData.thresholdKey(provider: provider, window: window)
        try await mutate { $0.alertThresholds[key] = value }
    }

    /// Commits a row's draft — both fields at once — against the freshest
    /// stored pair inside `mutate`, and returns the pair as saved.
    ///
    /// ONE canonicalisation, from both values the user typed: committing the
    /// fields one at a time made the result depend on their order (from 75/90,
    /// warning 95 then critical 99 gave 89/99, the other order 95/99). A
    /// `.keep` field is read from the stored pair inside the serialized
    /// mutation, never from a copy the caller held, so a commit cannot carry a
    /// stale sibling back over an edit that has not round-tripped yet.
    ///
    /// The returned pair is what the editor shows: `ThresholdPair` may have
    /// changed either field, and a canonical result equal to what is already
    /// stored publishes nothing.
    @discardableResult
    func setThresholds(
        warning: FieldEdit<Int>,
        critical: FieldEdit<Int>,
        provider: Provider,
        window: UsageWindowKind
    ) async throws -> ThresholdPair {
        let key = AppSettingsData.thresholdKey(provider: provider, window: window)
        return try await mutate(returning: { data in
            let current = data.alertThresholds[key] ?? .default
            let pair = ThresholdPair(
                warningPercent: warning.applied(to: current.warningPercent),
                criticalPercent: critical.applied(to: current.criticalPercent)
            )
            data.alertThresholds[key] = pair
            return pair
        })
    }

    /// The account's "Own thresholds" switch. On: every window its provider
    /// alerts on gets a pair, copied from the provider's as it stands now —
    /// so switching on changes nothing until a number is typed. A pair the
    /// account already has is kept. Off: the account's pairs are removed and
    /// it follows its provider again.
    func setOwnThresholds(_ enabled: Bool, accountID: UUID, provider: Provider) async throws {
        // A new turn of the switch (see `ownThresholdsCycle`) starts only
        // when it really goes from off to on, and is counted once the save
        // has succeeded, right before the pairs are published: the rows
        // drawn for them carry it, and a save that fails starts no turn, so
        // the rows still on screen keep saving. Nothing is ever taken back,
        // so a retry queued behind a failed save cannot be undercut.
        let startsTurn = MutationResult<Bool>()
        try await mutate({ data in
            let wasOn: Bool = data.hasOwnThresholds(accountID: accountID, provider: provider)
            Self.applyOwnThresholds(enabled, accountID: accountID, provider: provider, to: &data)
            startsTurn.value = enabled && !wasOn
        }, beforePublishing: { [weak self] in
            guard startsTurn.value == true else { return }
            self?.ownThresholdsCycles[accountID, default: 0] += 1
        })
    }

    private static func applyOwnThresholds(
        _ enabled: Bool,
        accountID: UUID,
        provider: Provider,
        to data: inout AppSettingsData
    ) {
        guard enabled else {
            data.removeAccountThresholds(accountID: accountID)
            return
        }
        for window in provider.alertWindows {
            let key = AppSettingsData.accountThresholdKey(accountID: accountID, window: window)
            guard data.accountAlertThresholds[key] == nil else { continue }
            data.accountAlertThresholds[key] = data.thresholds(provider: provider, window: window)
        }
    }

    /// Drops a removed account's pairs. Always queued, and decided inside
    /// the serialized mutation: the published pairs do not show a switch
    /// whose save is still ahead in the queue, and that save would otherwise
    /// write pairs for an account that no longer exists.
    func removeAccountThresholds(accountID: UUID) async throws {
        try await mutate { $0.removeAccountThresholds(accountID: accountID) }
    }

    /// Which turn of the account's switch is current: it goes up each time
    /// the switch goes from off to on. A row keeps the turn it was drawn in, so a
    /// draft typed before the switch went off cannot land after it came back
    /// on, over the pairs that turn started with. In memory only.
    func ownThresholdsCycle(accountID: UUID) -> Int {
        ownThresholdsCycles[accountID, default: 0]
    }

    /// One account row's draft, both fields at once — see
    /// `setThresholds(warning:critical:provider:window:)`. A `.keep` field
    /// is read inside the serialized mutation from the pair that judges the
    /// account today: its own, or its provider's.
    ///
    /// An account that follows its provider is left alone, and the pair that
    /// judges it is returned: a row's draft still in flight when the switch
    /// goes off (the row saves as it disappears) must not switch it back on.
    @discardableResult
    func setAccountThresholds(
        warning: FieldEdit<Int>,
        critical: FieldEdit<Int>,
        accountID: UUID,
        provider: Provider,
        window: UsageWindowKind,
        cycle: Int? = nil
    ) async throws -> ThresholdPair {
        let key = AppSettingsData.accountThresholdKey(accountID: accountID, window: window)
        return try await mutate(returning: { [weak self] data in
            let current = data.thresholds(accountID: accountID, provider: provider, window: window)
            guard data.hasOwnThresholds(accountID: accountID, provider: provider) else { return current }
            // A draft from an earlier turn of the switch (see
            // `ownThresholdsCycle`) is dropped the same way.
            if let cycle, let self, cycle != self.ownThresholdsCycle(accountID: accountID) { return current }
            let pair = ThresholdPair(
                warningPercent: warning.applied(to: current.warningPercent),
                criticalPercent: critical.applied(to: current.criticalPercent)
            )
            data.accountAlertThresholds[key] = pair
            return pair
        })
    }

    /// One field of `setThresholds(warning:critical:…)`.
    @discardableResult
    func setWarningPercent(_ value: Int, provider: Provider, window: UsageWindowKind) async throws -> ThresholdPair {
        try await setThresholds(warning: .set(value), critical: .keep, provider: provider, window: window)
    }

    /// One field of `setThresholds(warning:critical:…)`.
    @discardableResult
    func setCriticalPercent(_ value: Int, provider: Provider, window: UsageWindowKind) async throws -> ThresholdPair {
        try await setThresholds(warning: .keep, critical: .set(value), provider: provider, window: window)
    }

    func setChannels(_ value: AlertChannels, forKey key: String) async throws {
        try await mutate { $0.alertChannels[key] = value }
    }

    /// Field-level equivalent of `setChannels` — same reasoning as
    /// `setWarningPercent`. `notification` and `drop` are two fields of ONE
    /// stored value, so the sibling is read INSIDE the serialized mutation;
    /// composing a whole `AlertChannels` from a locally-held copy would let
    /// one checkbox's commit carry a stale sibling back over the other's.
    /// Sibling of `setDropEnabled`, same field-level reasoning.
    func setNotificationEnabled(_ enabled: Bool, forKey key: String) async throws {
        try await mutate { data in
            let current = data.channels(forKey: key)
            data.alertChannels[key] = AlertChannels(
                notification: enabled,
                drop: current.drop
            )
        }
    }

    /// Commits the snooze flag to the published snapshot WITHOUT waiting for
    /// the save. The drop is derived synchronously from `data`, so an async-only
    /// setter would leave the panel on screen until the write landed.
    func setDropSnoozedInMemory(_ snoozed: Bool) {
        dropSnoozed = snoozed
    }

    /// Persists the snooze flag.
    ///
    /// Takes NO value: it writes whatever `dropSnoozed` is when the mutation
    /// actually runs, read inside the serialized closure. Capturing the value
    /// at call time made the write order-dependent — the ✕ and a reset each
    /// spawn an unstructured task, and Swift makes no promise about which
    /// reaches the queue first, so a stale `true` could land after a newer
    /// `false` and resurrect a dismissed panel on the next launch. Reading the
    /// live value makes the last writer correct regardless of order; the
    /// in-memory flag is the authority, this is only its durable copy.
    func setDropSnoozed() async throws {
        try await mutate { [weak self] data in
            data.dropSnoozed = self?.dropSnoozed ?? data.dropSnoozed
        }
    }

    func setDropEnabled(_ enabled: Bool, forKey key: String) async throws {
        try await mutate { data in
            let current = data.channels(forKey: key)
            data.alertChannels[key] = AlertChannels(
                notification: current.notification,
                drop: enabled
            )
        }
    }

    func setResetExpiryLeadDays(_ days: Int, provider: Provider) async throws {
        let clamped = min(max(days, AppSettingsData.resetExpiryLeadDaysRange.lowerBound), AppSettingsData.resetExpiryLeadDaysRange.upperBound)
        try await mutate { $0.resetExpiryLeadDays[provider.rawValue] = clamped }
    }

    /// One provider's show switch. Stored explicitly, so it no longer follows
    /// the legacy global switch.
    func setShows(_ item: ProviderShowItem, for provider: Provider, _ value: Bool) async throws {
        try await mutate { $0.providerShow[ProviderShowItem.key(item, provider)] = value }
    }

    /// nil or a non-positive amount turns the alert off.
    func setLowBalanceCents(_ cents: Int?, provider: Provider) async throws {
        try await mutate { data in
            if let cents, cents > 0 {
                data.lowBalanceCents[provider.rawValue] = cents
            } else {
                data.lowBalanceCents[provider.rawValue] = nil
            }
        }
    }

    func setCursorSpend(_ value: SpendThresholds) async throws {
        try await mutate { $0.cursorSpend = value }
    }

    /// Cursor's spend draft, both fields at once — see
    /// `setThresholds(warning:critical:…)`. From $50/$80, warning $90 then
    /// critical $100 one at a time lost the warning (90 ≥ 80 turns it off);
    /// as one draft it is $90/$100 whichever field was typed first.
    @discardableResult
    func setCursorSpend(
        warning: FieldEdit<Int?>,
        critical: FieldEdit<Int?>
    ) async throws -> SpendThresholds {
        try await mutate(returning: { data in
            let current = data.cursorSpend
            let spend = SpendThresholds(
                warningCents: warning.applied(to: current.warningCents),
                criticalCents: critical.applied(to: current.criticalCents)
            )
            data.cursorSpend = spend
            return spend
        })
    }

    /// One field of `setCursorSpend(warning:critical:)`.
    @discardableResult
    func setSpendWarningCents(_ value: Int?) async throws -> SpendThresholds {
        try await setCursorSpend(warning: .set(value), critical: .keep)
    }

    /// One field of `setCursorSpend(warning:critical:)`.
    @discardableResult
    func setSpendCriticalCents(_ value: Int?) async throws -> SpendThresholds {
        try await setCursorSpend(warning: .keep, critical: .set(value))
    }

    func menuBarWindow(for provider: Provider) -> UsageWindowKind {
        menuBarWindows[provider.rawValue]
            .flatMap(UsageWindowKind.init(rawValue:))
            ?? AppSettingsData.defaultMenuBarWindow(for: provider)
    }

    /// Atomic, id-addressed, FIELD-SPECIFIC holiday deltas. Callers must NOT
    /// read the published array, mutate it, and write the whole thing back: the
    /// published value lags an in-flight save, so two quick whole-record edits
    /// would both start from the same stale record and the second would discard
    /// the first field. These each touch ONE field of the freshest record
    /// INSIDE the serialized mutation, so a label commit and a date change (or
    /// two date changes) compose instead of clobbering. Clamping lives here so
    /// it always applies to current data, never a stale prop.
    func addHoliday(_ holiday: HolidayRange) async throws {
        try await mutate { data in
            guard !data.holidays.contains(where: { $0.id == holiday.id }) else { return }
            data.holidays.append(holiday)
        }
    }

    func setHolidayLabel(id: UUID, _ label: String) async throws {
        try await mutateHoliday(id) { $0.label = label }
    }

    func setHolidayStart(id: UUID, _ start: LocalDate) async throws {
        try await mutateHoliday(id) {
            $0.start = start
            if $0.end < start { $0.end = start }
        }
    }

    func setHolidayEnd(id: UUID, _ end: LocalDate) async throws {
        try await mutateHoliday(id) {
            $0.end = end
            if end < $0.start { $0.start = end }
        }
    }

    func removeHoliday(id: UUID) async throws {
        try await mutate { data in
            data.holidays.removeAll { $0.id == id }
        }
    }

    private func mutateHoliday(
        _ id: UUID,
        _ change: @escaping (inout HolidayRange) -> Void
    ) async throws {
        try await mutate { data in
            guard let index = data.holidays.firstIndex(where: { $0.id == id }) else { return }
            change(&data.holidays[index])
        }
    }

    /// Read the current snapshot, apply `change` to a copy, save, and only then
    /// publish. Each setter touches only its own field, so adding a field can
    /// never silently revert another (the previous per-setter re-enumeration of
    /// every field was a footgun that grew with each new setting).
    ///
    /// Two orderings here are load-bearing:
    /// 1. the snapshot is read INSIDE `mutations.run`, so a setter suspended in
    ///    `saveSettings` cannot make a later setter clobber its field; and
    /// 2. the published values are updated only AFTER a successful save — the
    ///    alerts lifecycle depends on that (see `AppModel.setUsageAlertsEnabled`).
    ///
    /// `beforePublishing` runs once the save has succeeded, right before the
    /// values are published and inside the same queued operation: state that
    /// must change together with what views are about to read, and only if
    /// the save went through.
    private func mutate(
        _ change: @escaping (inout AppSettingsData) -> Void,
        beforePublishing: (@MainActor () -> Void)? = nil
    ) async throws {
        try await mutations.run { [self] in
            var candidate = currentData
            change(&candidate)
            try await saveSettings(candidate)
            beforePublishing?()
            apply(candidate)
            // A successful save re-persisted valid, complete JSON — the file is
            // no longer corrupt, so consumers may trust it again.
            loadFailed = false
        }
    }

    private var currentData: AppSettingsData { data }

    /// Mutations queued or running, so a test can order two of them.
    var queuedMutationCountForTesting: Int { mutations.pendingCount }

    /// `mutate`, returning what `change` computed from the freshest data —
    /// only once that data has been saved and published.
    private func mutate<Value>(
        returning change: @escaping (inout AppSettingsData) -> Value
    ) async throws -> Value {
        let result = MutationResult<Value>()
        try await mutate { data in
            result.value = change(&data)
        }
        guard let value = result.value else {
            preconditionFailure("a saved mutation always ran its change")
        }
        return value
    }

    /// Seeds the snooze from disk, ONCE, at load.
    ///
    /// It is excluded from `apply` on purpose. `mutate` captures a candidate,
    /// awaits the save, then republishes that candidate — so a snooze write
    /// still in flight would overwrite a newer in-memory value set while it was
    /// suspended, resurrecting a panel the user had just seen dismissed (or the
    /// reverse). Every other field is only ever changed THROUGH `mutate`, so
    /// republishing is safe for them; this one is set synchronously from the ✕
    /// and from reset detection, which is why it needs a different rule:
    /// memory is the authority, disk is its durable copy, and disk is read only
    /// here.
    private func hydrateDropSnoozed(_ value: Bool) {
        if dropSnoozed != value { dropSnoozed = value }
    }

    /// Assign only what actually changed. `@Published` emits on every
    /// assignment, even of an identical value, so a blanket re-assign would
    /// make (say) a quiet-hours edit needlessly drive the `sortByWeeklyReset`
    /// presentation pipeline that `AppModel` subscribes to.
    private func apply(_ data: AppSettingsData) {
        if sortByWeeklyReset != data.sortByWeeklyReset {
            sortByWeeklyReset = data.sortByWeeklyReset
        }
        if usageAlertsEnabled != data.usageAlertsEnabled {
            usageAlertsEnabled = data.usageAlertsEnabled
        }
        // `dropSnoozed` is deliberately NOT applied here — see `hydrate`.
        if redactNotifications != data.redactNotifications {
            redactNotifications = data.redactNotifications
        }
        if quietHours != data.quietHours {
            quietHours = data.quietHours
        }
        if holidays != data.holidays {
            holidays = data.holidays
        }
        if hasCompletedOnboarding != data.hasCompletedOnboarding {
            hasCompletedOnboarding = data.hasCompletedOnboarding
        }
        if showInUseInMenuBar != data.showInUseInMenuBar {
            showInUseInMenuBar = data.showInUseInMenuBar
        }
        if menuBarWindows != data.menuBarWindows {
            menuBarWindows = data.menuBarWindows
        }
        if menuBarDisplaysRemaining != data.menuBarDisplaysRemaining {
            menuBarDisplaysRemaining = data.menuBarDisplaysRemaining
        }
        if alertThresholds != data.alertThresholds {
            alertThresholds = data.alertThresholds
        }
        if accountAlertThresholds != data.accountAlertThresholds {
            accountAlertThresholds = data.accountAlertThresholds
        }
        if alertChannels != data.alertChannels {
            alertChannels = data.alertChannels
        }
        if cursorSpend != data.cursorSpend {
            cursorSpend = data.cursorSpend
        }
        if resetExpiryLeadDays != data.resetExpiryLeadDays {
            resetExpiryLeadDays = data.resetExpiryLeadDays
        }
        if lowBalanceCents != data.lowBalanceCents {
            lowBalanceCents = data.lowBalanceCents
        }
        if providerShow != data.providerShow {
            providerShow = data.providerShow
        }
        if popoverLayout != data.popoverLayout {
            popoverLayout = data.popoverLayout
        }
        if featureResetsEnabled != data.featureResetsEnabled {
            featureResetsEnabled = data.featureResetsEnabled
        }
        if featureSwitchAdviceEnabled != data.featureSwitchAdviceEnabled {
            featureSwitchAdviceEnabled = data.featureSwitchAdviceEnabled
        }
        if featureWarmUpEnabled != data.featureWarmUpEnabled {
            featureWarmUpEnabled = data.featureWarmUpEnabled
        }
        if featureInUseEnabled != data.featureInUseEnabled {
            featureInUseEnabled = data.featureInUseEnabled
        }
        if featureUsageCreditsEnabled != data.featureUsageCreditsEnabled {
            featureUsageCreditsEnabled = data.featureUsageCreditsEnabled
        }
        if featureKeepAwakeEnabled != data.featureKeepAwakeEnabled {
            featureKeepAwakeEnabled = data.featureKeepAwakeEnabled
        }
        if ringBarEnabled != data.ringBarEnabled {
            ringBarEnabled = data.ringBarEnabled
        }
        if ringBarStyle != data.ringBarStyle {
            ringBarStyle = data.ringBarStyle
        }
        if ringBarEdge != data.ringBarEdge {
            ringBarEdge = data.ringBarEdge
        }
        if ringBarHidesAtEdge != data.ringBarHidesAtEdge {
            ringBarHidesAtEdge = data.ringBarHidesAtEdge
        }
        if gaugeVisibility != data.gaugeVisibility {
            gaugeVisibility = data.gaugeVisibility
        }
        if ringBarScale != data.ringBarScale {
            ringBarScale = data.ringBarScale
        }
        if popoverFoldsAccountsNotInUse != data.popoverFoldsAccountsNotInUse {
            popoverFoldsAccountsNotInUse = data.popoverFoldsAccountsNotInUse
        }
        if popoverExpandedAccounts != data.popoverExpandedAccounts {
            popoverExpandedAccounts = data.popoverExpandedAccounts
        }
    }
}

/// Carries a value out of `AppSettings.mutate`'s serialized closure.
@MainActor
private final class MutationResult<Value> {
    var value: Value?
}
