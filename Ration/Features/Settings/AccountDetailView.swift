import Combine
import SwiftUI

/// Pure derivation of the pause controls' copy and enablement, kept out of
/// the view body so it is directly testable.
struct AccountDetailPauseState {
    let isPaused: Bool

    var buttonTitle: String { buttonTitle(locale: .current) }
    var disablesAutomationAndBilling: Bool { isPaused }
    var explanation: String? { explanation(locale: .current) }

    func buttonTitle(locale: Locale) -> String {
        isPaused
            ? LocalizedStringResource.accountPauseResume.string(in: locale)
            : LocalizedStringResource.accountPausePause.string(in: locale)
    }

    func explanation(locale: Locale) -> String? {
        guard isPaused else { return nil }
        return LocalizedStringResource.accountPauseExplanation.string(in: locale)
    }
}

/// Detail pane for a single account: header + read-only usage strip, then the
/// Identity / Automation / Billing / Session sections.
/// What the account pane's Alerts section needs from the model.
struct AccountAlertsInput {
    let settings: AppSettings
    let onSetOwnThresholds: (Bool) -> Void
    let onSetThresholds: SettingsEditors.AccountThresholdsSave
    let onError: (Error) -> Void
}

struct AccountDetailView: View {
    let presentation: AccountPresentation
    var activeUsage: ActiveUsage? = nil
    /// Global feature switches: Claude warm-up off locks the Auto-start
    /// toggle (its stored value is kept).
    var features: FeatureSwitches = .allOn
    /// This provider's show switches: Credits, Resets and Token burn hide
    /// their sections.
    var providerShow: ProviderShow = .allOn
    var now: Date = .now
    /// The accounts the popover header judges with this one, so an account
    /// the header counts as OFFLINE gets connection guidance.
    var attentionContext: [AccountPresentation] = []
    /// Plan value: its section on Claude accounts while the feature is on.
    var tokenBurn: TokenBurnModel? = nil
    /// Claude's expiry-warning lead time (the Resets one): grant rows inside
    /// it are drawn in the warning colour.
    var usageCreditsLeadDays: Int = 1
    /// The account's own alert thresholds: its Alerts section, on providers
    /// with a percent window. nil — previews, snapshots — hides it.
    var alerts: AccountAlertsInput? = nil
    private let pendingEdits: PendingEditRegistry?
    let onReauthenticate: () -> Void
    /// The attention banner's "Refresh now": `refreshAll(reason: .manual)`.
    let onRefreshNow: () -> Void
    let onRemove: () -> Void
    let onSetAutoStart: (Bool) -> Void
    let onSetBillingRenewalDay: (Int?) -> Void
    let onSetPlan: (PlanTier?) -> Void
    let onSetPaused: (Bool) -> Void
    let onDebugSend: () -> Void

    @FocusState private var labelFocused: Bool
    @Environment(\.openURL) private var openURL
    /// The live clock for the attention banner, ticked every minute: an
    /// account ages out with time alone, which publishes nothing. `now`
    /// (snapshots pin it) wins while it is later.
    @State private var tick: Date = .distantPast
    @StateObject private var labelAutosave: LabelAutosave

    init(
        presentation: AccountPresentation,
        activeUsage: ActiveUsage? = nil,
        features: FeatureSwitches = .allOn,
        providerShow: ProviderShow = .allOn,
        now: Date = .now,
        attentionContext: [AccountPresentation] = [],
        tokenBurn: TokenBurnModel? = nil,
        usageCreditsLeadDays: Int = 1,
        alerts: AccountAlertsInput? = nil,
        onRename: @escaping @MainActor (String) async throws -> Void,
        onRenameError: @escaping @MainActor (Error?) -> Void,
        pendingEdits: PendingEditRegistry? = nil,
        onReauthenticate: @escaping () -> Void,
        onRefreshNow: @escaping () -> Void = {},
        onRemove: @escaping () -> Void,
        onSetAutoStart: @escaping (Bool) -> Void,
        onSetBillingRenewalDay: @escaping (Int?) -> Void,
        onSetPlan: @escaping (PlanTier?) -> Void,
        onSetPaused: @escaping (Bool) -> Void,
        onDebugSend: @escaping () -> Void
    ) {
        self.presentation = presentation
        self.activeUsage = activeUsage
        self.features = features
        self.providerShow = providerShow
        self.now = now
        self.attentionContext = attentionContext
        self.tokenBurn = tokenBurn
        self.usageCreditsLeadDays = usageCreditsLeadDays
        self.alerts = alerts
        self.pendingEdits = pendingEdits
        self.onReauthenticate = onReauthenticate
        self.onRefreshNow = onRefreshNow
        self.onRemove = onRemove
        self.onSetAutoStart = onSetAutoStart
        self.onSetBillingRenewalDay = onSetBillingRenewalDay
        self.onSetPlan = onSetPlan
        self.onSetPaused = onSetPaused
        self.onDebugSend = onDebugSend
        // Created once per account: `SettingsView` gives this view `.id(id)`,
        // so the captured rename closure always targets this account.
        _labelAutosave = StateObject(
            wrappedValue: LabelAutosave.editor(
                accountID: presentation.account.id,
                stored: presentation.account.label,
                in: pendingEdits,
                save: onRename,
                onError: onRenameError
            )
        )
    }

    private var account: AccountRecord { presentation.account }

    private var pauseState: AccountDetailPauseState {
        AccountDetailPauseState(isPaused: account.isPaused)
    }

    private static let minuteTicks = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    private var bannerNow: Date { max(now, tick) }

    /// Derived from the presentation, never stored: it disappears by itself
    /// once the account is healthy again.
    private var attentionGuidance: AttentionGuidance? {
        AttentionGuidance.make(presentation: presentation, among: attentionContext, now: bannerNow)
    }

    var body: some View {
        Form {
            // The banner is the first section's HEADER, not a row: a grouped
            // form draws a panel behind every row, which boxed the amber card
            // inside a second card.
            Section {
                header
            } header: {
                if let attentionGuidance {
                    AttentionBannerView(guidance: attentionGuidance, onAction: perform)
                        .padding(.bottom, 8)
                }
            } footer: {
                usageStrip
            }

            Section(SettingsSectionTitle.identity) {
                HStack {
                    TextField("Account label", text: $labelAutosave.text)
                        .focused($labelFocused)
                        .onSubmit { labelFocused = false }
                        .onChange(of: labelFocused) { _, focused in
                            labelAutosave.focusChanged(focused)
                        }
                }
                LabeledContent("Provider", value: account.provider.displayName)
            }

            if account.provider == .claude {
                Section(SettingsSectionTitle.automation) {
                    Toggle(
                        "Auto-start 5h window",
                        isOn: Binding(
                            get: { account.autoStartFiveHour },
                            set: { onSetAutoStart($0) }
                        )
                    )
                    .accessibilityIdentifier("autoStartToggle")
                    .disabled(pauseState.disablesAutomationAndBilling || !features.warmUp)
                    Text("Sends a short message when the 5h window resets, so its countdown starts right away.")
                        .font(Theme.mono(12))
                        .foregroundStyle(Theme.creamDim)
                    if presentation.snapshot?.hasNoFiveHourLimit == true {
                        Text(LocalizedStringResource.accountWarmUpNoFiveHourLimit)
                            .font(Theme.mono(12))
                            .foregroundStyle(Theme.warn)
                            .accessibilityIdentifier("autoStartNoFiveHourLimitNote")
                    }
                    if !features.warmUp {
                        Text(FeatureSwitch.warmUpOffNote)
                            .font(Theme.mono(12))
                            .foregroundStyle(Theme.warn)
                            .accessibilityIdentifier("autoStartWarmUpOffNote")
                    }
                    recentWarmUps
                    #if DEBUG
                    // Developer-only (never in release builds): verbatim.
                    Button(action: onDebugSend) { Text(verbatim: "Send test keep-alive now (debug)") }
                        .font(Theme.mono(12))
                        .disabled(pauseState.disablesAutomationAndBilling)
                    #endif
                }
            }

            if let alerts, !account.provider.alertWindows.isEmpty {
                AccountAlertsSection(
                    settings: alerts.settings,
                    account: account,
                    pendingEdits: pendingEdits,
                    onSetOwnThresholds: alerts.onSetOwnThresholds,
                    onSetThresholds: alerts.onSetThresholds,
                    onError: alerts.onError
                )
            }

            if providerShow.shows(.resets, for: account.provider),
               account.provider != .cursor,
               let items = presentation.snapshot?.resetCredits?.unexpired(at: now), !items.isEmpty {
                Section(SettingsSectionTitle.resets) {
                    ForEach(items, id: \.id) { credit in
                        LabeledContent(SettingsCopy.resetCreditTitle(credit.title)) {
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(SettingsCopy.resetCreditLine(count: credit.count, expiresAt: credit.expiresAt))
                                    .font(Theme.mono(12))
                                    .monospacedDigit()
                                if let usable = credit.usableNow {
                                    Text(SettingsCopy.resetCreditUsability(usable))
                                        .font(Theme.mono(11))
                                        .foregroundStyle(Theme.creamDim)
                                }
                            }
                        }
                    }
                    Text("Use a reset on the provider's usage page. Ration only shows them.")
                        .font(Theme.mono(12))
                        .foregroundStyle(Theme.creamDim)
                }
            }

            if providerShow.shows(.credits, for: account.provider),
               account.provider == .claude || account.provider == .typeSafe,
               let credits = presentation.snapshot?.usageCredits {
                usageCreditsSection(credits, enabled: presentation.snapshot?.usageCreditsEnabled)
            }

            if account.provider == .typeSafe,
               presentation.snapshot?.typeSafeSpend != nil || presentation.snapshot?.typeSafeDailyUsage != nil {
                typeSafeSpendSection(presentation.snapshot?.typeSafeSpend, usage: presentation.snapshot?.typeSafeDailyUsage)
            }

            if providerShow.shows(.credits, for: account.provider),
               account.provider == .chatGPT,
               let codex = presentation.snapshot?.codexCredits {
                Section(SettingsSectionTitle.usageCredits) {
                    LabeledContent(SettingsCopy.usageCreditsBalanceLabel()) {
                        Text(CodexCreditsCopy.settingsValue(codex))
                            .font(Theme.mono(12))
                            .monospacedDigit()
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(CodexCreditsCopy.footnote())
                        Text(SettingsCopy.usageCreditsRead(codex.fetchedAt, now: bannerNow))
                    }
                    .font(Theme.mono(12))
                    .foregroundStyle(Theme.creamDim)
                }
            }

            // Hidden for providers the Billing-cycle window excludes: Cursor
            // reports its cycle natively on the account card, so a renewal day
            // entered here would feed nothing. Any value already stored on such
            // an account is retained untouched — it is simply not consulted.
            if BillingCycleEligibility.supports(account.provider) {
            Section(SettingsSectionTitle.billing) {
                if !PlanTier.options(for: account.provider).isEmpty {
                    Picker(
                        "Plan",
                        selection: Binding(
                            get: { PlanChoice.selection(for: account) },
                            set: { onSetPlan(PlanChoice.plan(forSelection: $0)) }
                        )
                    ) {
                        Text(PlanChoice.automaticTitle(for: account)).tag(PlanChoice.automatic)
                        ForEach(PlanTier.options(for: account.provider), id: \.self) { tier in
                            Text(tier.displayName).tag(tier.rawValue)
                        }
                    }
                    .accessibilityIdentifier("planPicker")
                    Text("Plans differ in size, so switch advice compares what's left in absolute terms, not just percentages.")
                        .font(Theme.mono(12))
                        .foregroundStyle(Theme.creamDim)
                }
                Picker(
                    "Renewal day",
                    selection: Binding(
                        get: { account.billingRenewalDay ?? 0 },     // 0 = "Not set"
                        set: { onSetBillingRenewalDay($0 == 0 ? nil : $0) }
                    )
                ) {
                    Text("Not set").tag(0)
                    ForEach(1...31, id: \.self) { day in
                        Text(verbatim: String(day)).tag(day)
                    }
                }
                .accessibilityIdentifier("billingRenewalDayPicker")
                .disabled(pauseState.disablesAutomationAndBilling)
                Text("The day your plan renews each month. Used for per-cycle utilisation in History. Days 29–31 fall back to the month's last day.")
                    .font(Theme.mono(12))
                    .foregroundStyle(Theme.creamDim)
            }
            }

            if account.provider == .claude, providerShow.shows(.tokenBurn, for: .claude), let tokenBurn {
                TokenBurnPlanValueSection(model: tokenBurn, accountID: account.id,
                                          planName: account.effectivePlan?.displayName)
            }

            Section(SettingsSectionTitle.session) {
                Button(pauseState.buttonTitle) { onSetPaused(!account.isPaused) }
                    .accessibilityIdentifier("pauseResumeButton")
                if let explanation = pauseState.explanation {
                    Text(explanation)
                        .font(Theme.mono(12))
                        .foregroundStyle(Theme.creamDim)
                }
                Button("Sign in again", action: onReauthenticate)
                Button("Remove from this Mac", role: .destructive, action: onRemove)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(Theme.ink)
        .onChange(of: account.label) { _, newValue in
            labelAutosave.storeDidChange(newValue)
        }
        .onDisappear { labelAutosave.focusChanged(false) }
        .onReceive(Self.minuteTicks) { date in
            tick = date
        }
    }

    /// The banner's buttons, through the paths the rest of the pane uses.
    private func perform(_ action: AttentionGuidance.Action) {
        switch action {
        case .signInAgain:
            onReauthenticate()
        case .refreshNow:
            onRefreshNow()
        case .checkForUpdates, .reportIssue:
            guard let url = action.url else { return }
            openURL(url)
        }
    }

    /// The account's last warm-up outcomes, newest first — the only
    /// place a refused keep-alive stays visible after the popover row goes.
    /// Usage Credits (Claude): the balance, whether claude.ai spends it past a
    /// plan limit, and one row per grant with money left.
    /// TypeSafe's Spend section: this cycle, auto-recharge, the last 30 days.
    private func typeSafeSpendSection(_ spend: TypeSafeSpend?, usage: TypeSafeDailyUsage?) -> some View {
        Section(TypeSafeSettingsCopy.sectionTitle()) {
            if let spend {
                LabeledContent(TypeSafeSettingsCopy.thisCycleLabel()) {
                    Text(TypeSafeSettingsCopy.thisCycle(spend, now: bannerNow))
                        .font(Theme.mono(12))
                        .monospacedDigit()
                }
            }
            if let autoRecharge = spend?.autoRecharge {
                LabeledContent(TypeSafeSettingsCopy.autoRechargeLabel()) {
                    Text(TypeSafeSettingsCopy.autoRecharge(autoRecharge))
                        .font(Theme.mono(12))
                }
            }
            if let days = usage?.days, !days.isEmpty {
                LabeledContent(TypeSafeSettingsCopy.last30DaysLabel()) {
                    Text(TypeSafeSettingsCopy.last30Days(days))
                        .font(Theme.mono(12))
                        .monospacedDigit()
                }
            }
            Text(TypeSafeSettingsCopy.estimateNote())
                .font(Theme.mono(12))
                .foregroundStyle(Theme.creamDim)
        }
    }

    private func usageCreditsSection(_ credits: UsageCredits, enabled: Bool?) -> some View {
        Section(SettingsSectionTitle.usageCredits) {
            LabeledContent(SettingsCopy.usageCreditsBalanceLabel()) {
                Text(UsageFormatters.money(credits.balance))
                    .font(Theme.mono(12))
                    .monospacedDigit()
            }
            if let enabled {
                LabeledContent(SettingsCopy.usageCreditsSwitchLabel()) {
                    Text(SettingsCopy.usageCreditsSwitch(enabled))
                        .font(Theme.mono(12))
                        .foregroundStyle(enabled ? Theme.cream : Theme.creamDim)
                }
            }
            ForEach(credits.grants(unexpiredAt: bannerNow), id: \.id) { grant in
                LabeledContent(SettingsCopy.usageCreditsKind(grant.kind)) {
                    Text(SettingsCopy.usageCreditsGrantLine(grant))
                        .font(Theme.mono(12))
                        .monospacedDigit()
                        .foregroundStyle(
                            presentation.snapshot?.usageCreditsVerified == true
                                && UsageCreditPolicy.isWithinLeadWindow(grant, leadDays: usageCreditsLeadDays, now: bannerNow)
                                ? Theme.warn : Theme.cream
                        )
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(account.provider == .typeSafe ? TypeSafeSettingsCopy.creditsFootnote() : SettingsCopy.usageCreditsFootnote())
                if !credits.complete {
                    Text(SettingsCopy.usageCreditsPartial())
                }
                Text(SettingsCopy.usageCreditsRead(credits.fetchedAt, now: bannerNow))
            }
            .font(Theme.mono(12))
            .foregroundStyle(Theme.creamDim)
        }
    }

    private var recentWarmUps: some View {
        let lines = WarmUpOutcomeCopy.lines(account.warmUpOutcomes, now: bannerNow)
        return VStack(alignment: .leading, spacing: 3) {
            Text(WarmUpOutcomeCopy.title())
                .font(Theme.mono(12, bold: true))
                .foregroundStyle(Theme.creamDim)
            if lines.isEmpty {
                Text(WarmUpOutcomeCopy.empty())
                    .font(Theme.mono(12))
                    .foregroundStyle(Theme.creamFaint)
            } else {
                ForEach(Array(lines.enumerated()), id: \.offset) { entry in
                    Text(entry.element)
                        .font(Theme.mono(12))
                        .foregroundStyle(Theme.cream)
                        .monospacedDigit()
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("recentWarmUps")
    }

    private var header: some View {
        AccountDetailHeader(
            account: account,
            state: presentation.state,
            activeUsage: activeUsage,
            now: now
        )
    }

    @ViewBuilder
    private var usageStrip: some View {
        let kinds = AccountLimitLayout.kinds(
            for: account.provider,
            snapshot: presentation.snapshot
        )
        if presentation.snapshot != nil {
            TimelineView(.periodic(from: now, by: 60)) { context in
                // Cursor has no rolling windows, so `kinds` is empty for it and a
                // window strip would render as an empty row. Its usage is the
                // dollar-spend card instead — the same content the menu-bar card
                // shows, so a refreshed Cursor account is never blank here.
                if account.provider == .cursor {
                    CursorSpendRowView(
                        spend: presentation.snapshot?.cursorSpend,
                        now: context.date
                    )
                    .padding(.top, 6)
                } else if account.provider == .typeSafe {
                    TypeSafeCardView(card: TypeSafeCard.make(
                        snapshot: presentation.snapshot,
                        leadDays: usageCreditsLeadDays,
                        showsExpiry: providerShow.shows(.credits, for: account.provider),
                        now: context.date
                    ))
                    .padding(.top, 6)
                } else {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(kinds, id: \.self) { kind in
                            LimitRowView(
                                title: AccountLimitLayout.title(for: kind, snapshot: presentation.snapshot),
                                window: presentation.snapshot?.window(for: kind),
                                now: context.date,
                                kind: kind
                            )
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.top, 6)
                }
            }
        } else {
            Text("No usage yet — it appears after the first refresh.")
                .font(Theme.mono(12))
                .foregroundStyle(Theme.creamDim)
                .padding(.top, 6)
        }
    }
}

/// The account detail pane's header: provider mark; the label with the IN USE
/// pill and the state badge on one row; under it one line carrying when the
/// account was added and how recently it was used.
///
/// The age used to sit beside the pill (`InUseMarker(style: .full)`), which at
/// the +2 pt type left the label column so little room at the default 720 pt
/// window that "· 1 minute ago" broke over three lines. The age line now spans
/// the full width under the name (≈ 345 pt; the longest English form,
/// "Added Sep 13, 2026 · last used 59 minutes ago", is 330 pt).
struct AccountDetailHeader: View {
    let account: AccountRecord
    let state: AccountViewState
    var activeUsage: ActiveUsage? = nil
    var now: Date = .now

    @Environment(\.colorScheme) private var colorScheme

    private var accent: Color { account.provider.markAccent }

    /// "Added Jul 13, 2026", plus " · used 1 minute ago" while in use or
    /// " · last used 2 hours ago" in the tail; nothing more when idle.
    static func subtitle(createdAt: Date, phase: InUsePhase, now: Date, locale: Locale = .current) -> String {
        let style = Date.FormatStyle(date: .abbreviated, time: .omitted)
            .locale(LocalizedCopy.shippedLocale(for: locale))
        let date: String = createdAt.formatted(style)
        let added: String = LocalizedStringResource.accountHeaderAdded(date).string(in: locale)
        switch phase {
        case let .inUse(age):
            let when: String = relative(age, at: now, locale: locale)
            return LocalizedStringResource.accountHeaderInUse(added, when).string(in: locale)
        case let .lastUsed(age):
            let when: String = relative(age, at: now, locale: locale)
            return LocalizedStringResource.accountHeaderLastUsed(added, when).string(in: locale)
        case .none:
            return added
        }
    }

    private static func relative(_ age: TimeInterval, at date: Date, locale: Locale) -> String {
        UsageFormatters.relativeReset(
            date.addingTimeInterval(-age),
            relativeTo: date,
            locale: LocalizedCopy.shippedLocale(for: locale)
        )
    }

    var body: some View {
        // One tick drives both the pill and the age line, so they can never
        // disagree about the phase.
        TimelineView(.periodic(from: now, by: 60)) { context in
            content(at: context.date)
        }
    }

    /// The header at one tick. Exposed (rather than inlined into `body`) so
    /// tests can lay it out: a `TimelineView` measures as zero off-screen.
    func content(at date: Date) -> some View {
        let phase = InUsePhase.classify(activeUsage, now: date)
        return HStack(spacing: 11) {
            RoundedRectangle(cornerRadius: 8)
                .fill(accent.opacity(Theme.markFillOpacity(colorScheme)))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(accent.opacity(0.4)))
                .frame(width: 34, height: 34)
                .overlay(
                    Text(account.provider.markLetter)
                        .font(Theme.mono(16, bold: true))
                        .foregroundStyle(accent)
                )
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(account.label)
                        .font(Theme.display(18, .semibold))
                        .foregroundStyle(Theme.cream)
                        .lineLimit(1)
                    InUseMarkerContent(phase: phase, date: date, style: .pillOnly)
                    Spacer(minLength: 8)
                    // A long name truncates before the status badge does.
                    AccountStateBadge(state: state, style: .detailed, now: date)
                        .layoutPriority(1)
                }
                // One line in English at the minimum window; the longer
                // French and Ukrainian "last used" forms take a second line
                // rather than losing the age to an ellipsis.
                Text(Self.subtitle(createdAt: account.createdAt, phase: phase, now: date))
                    .font(Theme.mono(12))
                    .foregroundStyle(Theme.creamFaint)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
    }
}
