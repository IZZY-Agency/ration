import SwiftUI

struct MenuBarView: View {
    let presentations: [AccountPresentation]
    let isRefreshing: Bool
    /// Non-nil while the cleanup queue holds work the user can actually retry — NOT
    /// simply while it is non-empty: entries owned by an in-flight removal, or
    /// referenced by a live account, are filtered out model-side (`isStuckCleanup`).
    /// So nil does not imply an empty queue. Carries the copy AND gates the retry
    /// control, so those two can never disagree.
    let profileCleanupBanner: String?
    /// Non-nil only while the sign-in sessions that actually turned a quit away are
    /// still running, so it cannot contradict the cleanup row above it.
    var signInQuitPauseBanner: String?
    let errorMessage: String?
    /// Warm-up's own row, derived model-side from live accounts, snapshots and
    /// recorded failures — so unlike `errorMessage` it retracts itself when what
    /// it describes stops being true, and cannot be overwritten by an unrelated
    /// failure.
    /// Asked for the banner AS OF a moment, and driven by a `TimelineView`
    /// below: the failure TTL and the reset countdown both move with the clock,
    /// which publishes nothing, so a value captured at render time would freeze.
    var warmUpBanner: (Date) -> WarmUpBanner? = { _ in nil }
    let activeAccounts: [UUID: ActiveUsage]
    /// Each provider's show switches (Settings → General → Features): a
    /// card's reset and credit lines, the plan-value line and total.
    var providerShow: ProviderShow = .allOn
    var pausedCount: Int = 0
    let onOpen: () -> Void
    let onAddAccount: () -> Void
    let onRefresh: () -> Void
    let onSettings: () -> Void
    let onAbout: () -> Void
    let onHistory: () -> Void
    let onRetryProfileCleanup: () -> Void
    let onQuit: () -> Void
    let onReauthenticate: (UUID) -> Void
    var samples: (UUID, UsageWindowKind) -> [UsageHistorySample] = { _, _ in [] }
    var projection: (UUID, UsageWindowKind) -> Date? = { _, _ in nil }
    /// A Cursor account's stored closed cycles (`AppModel.cursorSpendCycles`).
    var cursorHistory: (UUID) -> [CursorSpendCycle] = { _ in [] }
    var orderingPinByProvider: [Provider: UUID] = [:]
    /// Per-provider lead-days setting for the reset-credits card line
    /// (`AppSettingsData.resetExpiryLeadDays`). Keyed by provider rather than
    /// threaded through as a plain `AppSettings` reference, mirroring
    /// `orderingPinByProvider` — this view stays a pure presentation type with
    /// no direct model dependency.
    var resetLeadDaysByProvider: [Provider: Int] = [:]
    /// Low-balance thresholds (TypeSafe), for the card's warning colour.
    var lowBalanceCentsByProvider: [Provider: Int] = [:]
    /// Declared last and defaulted so the existing `MenuBarView(...)` call
    /// sites in tests keep compiling; app code always supplies a real action.
    var onOpenSetupGuide: () -> Void = {}
    /// `NotificationAccess.problem` — alerts are on but can't notify: macOS
    /// refuses (→ System Settings) or was never asked (→ ask). The drop still
    /// works, so the row says only that alerts cannot NOTIFY.
    var notificationProblem: NotificationAccess.Problem? = nil
    var onOpenNotificationSettings: () -> Void = {}
    /// The footer's Statistics button.
    var onStatistics: () -> Void = {}
    var onAllowNotifications: () -> Void = {}
    /// The attention drop is on screen. The panel never takes focus, so its ✕
    /// is mouse-only; this offers the same dismissal from the keyboard.
    var attentionDropShowing: Bool = false
    /// A ✕ is holding the drop back until a limit resets: the popover says so,
    /// with "Show now" (`onShowAttentionDrop`).
    var attentionDropSnoozed: Bool = false
    var onShowAttentionDrop: () -> Void = {}
    var onDismissAttentionDrop: () -> Void = {}
    /// `AppModel.switchAdvice`. While non-empty, the NEXT RESET line gives
    /// way to one "→ SWITCH … TO …" line per advice (provider order).
    var switchAdvice: [SwitchAdvice] = []
    /// `AppSettingsData.popoverLayout`. Focus replaces the card list with
    /// `FocusView`; header, banners and footer are shared.
    var layout: PopoverLayout = .standard
    /// `AppModel.keepAwakeStatus`: the banner and the footer glyph's fill.
    var keepAwake: KeepAwakeStatus = .off
    /// The footer's Keep awake menu: start an override of that length.
    var onStartKeepAwake: (KeepAwakeDuration) -> Void = { _ in }
    var onStopKeepAwake: () -> Void = {}
    /// `FeatureSwitches.keepAwakeEffective`: off in Settings, the footer's
    /// eye is disabled — faint, no menu — and its tooltip says why.
    var keepAwakeAvailable: Bool = true
    /// Focus content AS OF a moment — driven by a `TimelineView`, since IN
    /// USE ages with the clock, which publishes nothing.
    var focusModel: (Date) -> FocusModel = { date in
        FocusModel.make(presentations: [], phases: [:], advice: [], fableCounts: { _ in false }, now: date)
    }
    /// The header's STANDARD | FOCUS switch (both layouts) — writes the
    /// same setting as the Settings picker.
    var onSetLayout: (PopoverLayout) -> Void = { _ in }
    /// Focus: show this account as the hero (nil → back to automatic) until
    /// the surface is presented again.
    var onShowFocusHero: (UUID?) -> Void = { _ in }
    /// Test seam: every timeline in the popover (and its cards) reads this
    /// instant instead of the live clock, so a snapshot's fixture and its
    /// render agree on "now". Nil — the app — is the live clock.
    var pinnedNow: Date? = nil
    /// API spend: its cards join the list (after the provider groups, or in
    /// the saved Settings order once the user has dragged it).
    var apiSpend: APISpendModel? = nil
    /// Claude Code switching (`withClaudeCode`).
    var claudeCode: ClaudeCodeModel? = nil
    /// Plan value: the line on Claude cards.
    var tokenBurn: TokenBurnModel? = nil
    var onClaudeCodeStatus: () -> Void = {}
    /// Codex switching (`withCodex`): the CODEX tag and SWITCH on ChatGPT
    /// cards, the Focus line, and the status line whose click opens Settings.
    var codex: CodexModel? = nil
    var onCodexStatus: () -> Void = {}
    /// A click on the header's STALE / OFFLINE word: open Settings on the
    /// account to fix, or refresh everything.
    var onFreshnessAction: (FreshnessHelp.Target) -> Void = { _ in }
    /// Test seam: draw the header's hover card as if the pointer rested on
    /// the status word.
    var showsFreshnessHelp: Bool = false
    /// Test seam: draw every banner's message expanded, as after a click on
    /// its Details.
    var bannersStartExpanded: Bool = false
    /// Test seam: receives the drawn frames (window coordinates) of the
    /// popover, its header row and the hover card.
    var layoutProbe: PopoverLayoutProbe? = nil
    /// Settings › Display › Popover › Fold accounts not in use: each
    /// subscription row that is not in use folds to one line
    /// (`AccountRowMode`). Off by default here; the app passes the setting.
    var foldsAccountsNotInUse: Bool = false
    /// The In-use detection switch. Off: nothing is in use, so nothing folds.
    var inUseDetection: Bool = true
    /// Accounts whose folded row the user expanded (remembered in Settings).
    var expandedAccountIDs: Set<UUID> = []
    /// A row's chevron (or a click on it): remember the account expanded or
    /// folded.
    var onSetAccountExpanded: (UUID, Bool) -> Void = { _, _ in }

    /// The pointer is over the status word (its hover highlight).
    @State private var freshnessHovered = false
    /// The hover card is up — set only after `freshnessHelpDelay`.
    @State private var freshnessHelpShown = false
    @State private var freshnessHoverTask: Task<Void, Never>?
    /// Where the header row ends, measured; the hover card hangs below it.
    @State private var headerRowBottom: CGFloat = MenuBarView.freshnessHelpFallbackTop

    /// Problem badges' hover hint (`BadgeHintState`).
    @State private var badgeHintState = BadgeHintState()
    @State private var badgeHoverTask: Task<Void, Never>?
    /// Measured, to flip the badge hint above a badge near the bottom edge.
    @State private var popoverHeight: CGFloat = 0
    @State private var badgeHintHeight: CGFloat = 30
    /// How tall the popover may be on the screen it opens on
    /// (`MenuBarController` → `MenuBarContent`).
    @Environment(\.popoverAvailableHeight) private var availableHeight
    /// The rows above the list (header, switch lines, banners, status strip)
    /// and below it (footer), as drawn — the popover's chrome, which the list
    /// makes room for. Nil until measured.
    @State private var chromeAboveList: CGFloat?
    @State private var chromeBelowList: CGFloat?

    static let popoverWidth: CGFloat = 540

    /// How long the pointer rests on the status word before the card shows:
    /// long enough that passing over it on the way to the switch shows
    /// nothing.
    static let freshnessHelpDelay: Duration = .milliseconds(350)
    /// The card's top edge until the header row has been measured.
    static let freshnessHelpFallbackTop: CGFloat = 40
    /// The gap between the header row and the card.
    static let freshnessHelpGap: CGFloat = 4

    var body: some View {
        VStack(spacing: 0) {
            // Everything above the list, measured as one block: the list's
            // room is what the screen leaves once these rows are drawn, so a
            // banner that appears or expands takes its height from the list.
            // None of these rows depends on the list, so pinning the list can
            // never change this measurement.
            VStack(spacing: 0) {
                header

                Divider().overlay(Theme.line)

                // Its own row, never folded into `errorMessage`: this one carries an
                // action, and an unrelated failure must not be able to hide it.
                if let profileCleanupBanner {
                    HStack(spacing: 10) {
                        bannerLabel(profileCleanupBanner)

                        Button("Retry Cleanup", action: onRetryProfileCleanup)
                            .font(Theme.mono(12))
                            .buttonStyle(.plain)
                            .foregroundStyle(Theme.gold)
                            .help("Delete the leftover profile from the cancelled sign-in")
                    }
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8)
                    Divider().overlay(Theme.line)
                }

                if let signInQuitPauseBanner {
                    bannerLabel(signInQuitPauseBanner)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                    Divider().overlay(Theme.line)
                }

                TimelineView(PopoverClock(pinned: pinnedNow)) { context in
                    if let banner = warmUpBanner(context.date) {
                        VStack(spacing: 0) {
                            bannerLabel(
                                banner.message,
                                symbol: banner.severity == .critical
                                    ? "exclamationmark.triangle.fill"
                                    : "pause.circle.fill",
                                tint: banner.severity == .critical ? Theme.crit : Theme.gold
                            )
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            Divider().overlay(Theme.line)
                        }
                    } else {
                        EmptyView()
                    }
                }

                // One strip for the Mac being kept awake (gold for the user's
                // override, quiet for the automatic hold) and the snoozed drop
                // with its "Show now" — a row each, only what applies.
                if let strip = PopoverStatusStrip.make(
                    keepAwake: keepAwake,
                    dropSnoozed: attentionDropSnoozed,
                    dropShowing: attentionDropShowing
                ) {
                    PopoverStatusStripView(strip: strip, onShowAttentionDrop: onShowAttentionDrop)
                    Divider().overlay(Theme.line)
                }

                if let notificationProblem {
                    HStack(spacing: 10) {
                        bannerLabel(
                            notificationProblem.popoverBanner,
                            symbol: "bell.slash.fill",
                            tint: Theme.warn
                        )

                        switch notificationProblem {
                        case .blocked:
                            Button("Notification Settings", action: onOpenNotificationSettings)
                                .font(Theme.mono(12))
                                .buttonStyle(.plain)
                                .foregroundStyle(Theme.gold)
                                .help(NotificationAccess.openSettingsTitle)
                        case .needsPermission:
                            Button(NotificationAccess.allowTitle, action: onAllowNotifications)
                                .font(Theme.mono(12))
                                .buttonStyle(.plain)
                                .foregroundStyle(Theme.gold)
                                .help(NotificationAccess.allowHelp)
                                .accessibilityIdentifier("popoverAllowNotificationsButton")
                        }
                    }
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8)
                    Divider().overlay(Theme.line)
                }

                if let errorMessage {
                    bannerLabel(errorMessage)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                    Divider().overlay(Theme.line)
                }
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { height in
                chromeAboveList = height
                layoutProbe?.chromeAboveList = height
            }

            if layout == .focus {
                focusBody
            } else if presentations.isEmpty {
                emptyState
            } else {
                accountList
            }

            VStack(spacing: 0) {
                Divider().overlay(Theme.line)
                footer
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { height in
                chromeBelowList = height
                layoutProbe?.chromeBelowList = height
            }
        }
        .frame(width: Self.popoverWidth)
        .background(Theme.ink)
        .coordinateSpace(.named(Self.popoverSpace))
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { frame in
            layoutProbe?.popover = frame
            popoverHeight = frame.height
        }
        .overlay(alignment: .topTrailing) { freshnessHelpOverlay }
        .overlay(alignment: .topTrailing) { badgeHintOverlay }
        .onAppear(perform: onOpen)
    }

    /// The header's hover card, floating over the content below the header.
    /// Custom rather than `.help`: tooltips do not display on macOS 27.
    /// Visual only — VoiceOver hears the same text as the status word's hint.
    @ViewBuilder
    private var freshnessHelpOverlay: some View {
        if (freshnessHelpShown || showsFreshnessHelp) && !isRefreshing {
            TimelineView(PopoverClock(pinned: pinnedNow)) { context in
                if let help = FreshnessHelp.make(presentations: presentations, now: context.date) {
                    FreshnessHelpCard(help: help)
                        .onGeometryChange(for: CGRect.self) { proxy in
                            proxy.frame(in: .global)
                        } action: { frame in
                            layoutProbe?.freshnessHelp = frame
                        }
                        .padding(.top, headerRowBottom + Self.freshnessHelpGap)
                        .padding(.trailing, 10)
                } else {
                    EmptyView()
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    static let popoverSpace = "popover"

    /// A problem badge's hover hint — the header card's last line, "Click to
    /// see what to do." Same approach as `freshnessHelpOverlay`: custom, since
    /// `.help` tooltips do not display on macOS 27; visual only (VoiceOver
    /// hears the badge's own label). Hangs below the badge, right-aligned to
    /// it, or above it when below would leave the popover.
    @ViewBuilder
    private var badgeHintOverlay: some View {
        if let badgeHint = badgeHintState.shown {
            let below: CGFloat = badgeHint.frame.maxY + Self.freshnessHelpGap
            let fitsBelow: Bool = popoverHeight <= 0 || below + badgeHintHeight <= popoverHeight
            let top: CGFloat = fitsBelow
                ? below
                : max(0, badgeHint.frame.minY - Self.freshnessHelpGap - badgeHintHeight)
            BadgeHintCard(text: LocalizedStringResource.freshnessHelpHintStale.string(in: .current))
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { height in
                    badgeHintHeight = height
                }
                .padding(.top, top)
                .padding(.trailing, max(0, Self.popoverWidth - badgeHint.frame.maxX - 5))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// A problem badge's hover: the hint shows after the header card's own
    /// delay, and goes when the pointer leaves or the badge moves (scroll).
    private func badgeHoverChanged(_ id: UUID, event: BadgeHoverEvent) {
        badgeHintState.handle(event, for: id)
        guard case .entered = event else {
            if badgeHintState.hoveredID == nil {
                badgeHoverTask?.cancel()
                badgeHoverTask = nil
            }
            return
        }
        badgeHoverTask?.cancel()
        badgeHoverTask = Task { @MainActor in
            try? await Task.sleep(for: Self.freshnessHelpDelay)
            guard !Task.isCancelled else { return }
            badgeHintState.delayElapsed(for: id)
        }
    }

    private func freshnessHoverChanged(_ inside: Bool) {
        freshnessHovered = inside
        freshnessHoverTask?.cancel()
        freshnessHoverTask = nil
        guard inside else {
            freshnessHelpShown = false
            return
        }
        freshnessHoverTask = Task { @MainActor in
            try? await Task.sleep(for: Self.freshnessHelpDelay)
            guard !Task.isCancelled else { return }
            freshnessHelpShown = true
        }
    }

    private func bannerLabel(
        _ message: String,
        symbol: String = "exclamationmark.triangle.fill",
        tint: Color = Theme.crit
    ) -> some View {
        BannerMessage(message: message, symbol: symbol, tint: tint, startsExpanded: bannersStartExpanded)
    }

    private var header: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                HStack(spacing: 6) {
                    RationMark(size: 17)
                    Text(verbatim: "Ration")
                        .foregroundStyle(Theme.cream)
                        .font(Theme.mono(16, bold: true))
                        .tracking(0.5)
                        .textCase(.uppercase)
                }

                Spacer()

                if attentionDropShowing {
                    Button(action: onDismissAttentionDrop) {
                        // Short in French and Ukrainian ("MASQUER"): the full
                        // label wrapped the header. The tooltip and VoiceOver
                        // keep the full wording.
                        Label {
                            Text(LocalizedStringResource.headerDismissAlerts)
                        } icon: {
                            Image(systemName: "xmark")
                        }
                        .font(Theme.mono(11))
                        .tracking(0.6)
                        .textCase(.uppercase)
                        .foregroundStyle(Theme.creamDim)
                    }
                    .buttonStyle(.plain)
                    // Same action as the drop's ✕ — the panel itself can
                    // never be focused, so the keyboard route lives here.
                    .keyboardShortcut("d", modifiers: .command)
                    .help("Dismiss the alerts drop until these limits reset (⌘D)")
                    .accessibilityLabel("Dismiss alerts")
                    .padding(.trailing, 12)
                }

                LayoutSwitch(selection: Self.layoutBinding(layout: layout, onSet: onSetLayout))
                    .padding(.trailing, 12)

                if isRefreshing {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Refreshing")
                } else {
                    // Evidence ages with the clock, which publishes nothing —
                    // re-derive periodically so LIVE turns STALE on its own.
                    TimelineView(PopoverClock(pinned: pinnedNow)) { context in
                        if let freshness = HeaderFreshness.make(
                            presentations: presentations,
                            now: context.date
                        ) {
                            freshnessIndicator(
                                freshness,
                                help: FreshnessHelp.make(presentations: presentations, now: context.date)
                            )
                        } else {
                            EmptyView()
                        }
                    }
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 9)
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .named(Self.popoverSpace))
            } action: { frame in
                headerRowBottom = frame.maxY
            }
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { frame in
                layoutProbe?.headerRow = frame
            }

            // Focus: no header line at all — each account's reset sits with
            // that account, and the "Next …" lines are in the body.
            if layout == .standard {
                if switchAdvice.isEmpty {
                    soonestResetLine
                } else {
                    switchAdviceLines
                }
            }
        }
    }

    /// The NEXT RESET line's three drawn pieces.
    static func resetLineParts(_ next: SoonestReset, now: Date) -> (account: String, tag: String, countdown: String) {
        (
            next.accountLabel,
            WindowTag.text(kind: next.kind, label: next.label),
            UsageFormatters.remainingUntilReset(next.resetsAt, relativeTo: now)
        )
    }

    /// The header switch's selection: reads the current layout, writes only
    /// through the callback (which persists via `AppModel`).
    static func layoutBinding(
        layout: PopoverLayout,
        onSet: @escaping (PopoverLayout) -> Void
    ) -> Binding<PopoverLayout> {
        Binding(get: { layout }, set: { onSet($0) })
    }

    /// Same fonts and padding as the NEXT RESET line it replaces, so one
    /// advice costs no height; a second stacks below it.
    private var switchAdviceLines: some View {
        VStack(spacing: 4) {
            ForEach(switchAdvice, id: \.fromAccountID) { advice in
                let parts = SwitchAdviceCopy.headerParts(advice)
                SwitchAdviceLineLayout(spacing: 6) {
                    Image(systemName: "arrow.right")
                        .font(.system(size: 11, weight: .medium))
                    Text(parts.lead)
                        .font(Theme.mono(11))
                        .tracking(1.2)
                    Text(parts.target)
                        .font(Theme.mono(12, bold: true))
                        .foregroundStyle(Theme.cream)
                    Text(parts.tail)
                        .font(Theme.mono(11))
                        .tracking(1.2)
                }
                .foregroundStyle(Theme.active)
                .lineLimit(1)
                .truncationMode(.tail)
                .clipped()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(SwitchAdviceCopy.spokenHeader(advice))
                .accessibilityIdentifier(SwitchAdviceCopy.headerIdentifier(advice))
            }
        }
        .padding(.horizontal, 13)
        .padding(.top, Self.headerLineTopPadding)
        .padding(.bottom, Self.headerLineBottomPadding)
    }

    /// Above / below the header line (NEXT RESET or a switch line). Optical,
    /// not geometric: the bordered STANDARD | FOCUS control right above the
    /// line makes an equal gap read tight, so the ink gap from the control to
    /// the line is ~3pt LARGER than the one from the line to the divider
    /// (snapshot-measured, `FocusSnapshotTests`). Total height is unchanged
    /// from the original 0 + 9.
    static let headerLineTopPadding: CGFloat = 1
    static let headerLineBottomPadding: CGFloat = 8

    /// LIVE: a plain status word. STALE / OFFLINE: a button — hover shows
    /// the card, a click goes to the fix (`help.target`).
    @ViewBuilder
    private func freshnessIndicator(_ freshness: HeaderFreshness, help: FreshnessHelp?) -> some View {
        if let help {
            Button {
                freshnessHoverChanged(false)
                onFreshnessAction(help.target)
            } label: {
                freshnessWord(freshness)
                    .background {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(freshnessHovered ? Theme.hover : Color.clear)
                            .padding(.horizontal, -5)
                            .padding(.vertical, -3)
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .onHover(perform: freshnessHoverChanged)
            .onDisappear {
                freshnessHoverChanged(false)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(freshness.accessibilityLabel)
            .accessibilityHint(help.spokenText)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("headerFreshness")
        } else {
            freshnessWord(freshness)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(freshness.accessibilityLabel)
                .accessibilityIdentifier("headerFreshness")
        }
    }

    private func freshnessWord(_ freshness: HeaderFreshness) -> some View {
        let (dot, label): (Color, Color) = switch freshness {
            case .live: (Theme.calm, Theme.creamFaint)
            case .stale: (Theme.warn, Theme.warn)
            case .offline: (Theme.crit, Theme.crit)
        }
        return HStack(spacing: 6) {
            Circle().fill(dot).frame(width: 6, height: 6)
            Text(freshness.text)
                .font(Theme.mono(12))
                .tracking(1.4)
                .foregroundStyle(label)
        }
    }

    private var soonestResetLine: some View {
        TimelineView(PopoverClock(pinned: pinnedNow)) { context in
            let next = SoonestResetSummary.next(from: presentations, now: context.date)
            if let next {
                let parts = Self.resetLineParts(next, now: context.date)

                HStack(spacing: 6) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.creamFaint)
                    Text("NEXT RESET")
                        .font(Theme.mono(11))
                        .tracking(1.2)
                        .textCase(.uppercase)
                        .foregroundStyle(Theme.creamFaint)
                    // "Personal [5H] 22m": the account, the window as a tag, then
                    // the countdown alone in reset blue — never read as "5h 22m".
                    Text(parts.account)
                        .font(Theme.mono(12))
                        .foregroundStyle(Theme.cream)
                    WindowTag(parts.tag)
                    Text(parts.countdown)
                        .font(Theme.mono(12))
                        .foregroundStyle(Theme.resetAccent)
                        .fixedSize()
                }
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 13)
                .padding(.top, Self.headerLineTopPadding)
                .padding(.bottom, Self.headerLineBottomPadding)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(next.accessibilityLabel(now: context.date))
            } else {
                EmptyView()
            }
        }
    }

    /// Observes the Claude Code model when there is one, for its Focus line.
    @ViewBuilder
    private var focusBody: some View {
        if let claudeCode {
            ClaudeCodeReader(model: claudeCode) { codexAwareFocus }
        } else {
            codexAwareFocus
        }
    }

    /// Observes the Codex model when there is one, for its Focus line.
    @ViewBuilder
    private var codexAwareFocus: some View {
        if let codex {
            CodexReader(model: codex) { focusTimeline }
        } else {
            focusTimeline
        }
    }

    private var focusTimeline: some View {
        TimelineView(PopoverClock(pinned: pinnedNow)) { context in
            let focus: FocusModel = focusModel(context.date)
            if focus.emptyState == .noAccounts {
                emptyState
            } else {
                // No scroll view: Focus is compact by design (one hero, a
                // line per in-use/advised account, the rest wrapped).
                FocusView(
                    model: focus,
                    now: context.date,
                    onShowHero: onShowFocusHero,
                    onReauthenticate: onReauthenticate,
                    onProblem: onFreshnessAction,
                    onProblemHover: { id, event in
                        badgeHoverChanged(id, event: event)
                    },
                    claudeCode: claudeCode?.focusLine(now: context.date),
                    claudeCodeBusy: claudeCode?.isSwitching ?? false,
                    onClaudeCodeSwitch: { [claudeCode] accountID in
                        Task { await claudeCode?.useInClaudeCode(accountID: accountID) }
                    },
                    codex: codex?.focusLine(now: context.date),
                    codexBusy: codex?.isSwitching ?? false,
                    onCodexSwitch: { [codex] accountID in
                        Task { await codex?.useInCodex(accountID: accountID) }
                    },
                    // Whether or not Codex has a login to name.
                    codexStatus: codexStatus(now: context.date),
                    onCodexStatus: onCodexStatus
                )
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 11) {
            Image(systemName: "circle.dotted.circle")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(Theme.gold)
            Text("No accounts connected")
                .font(Theme.display(17, .semibold))
                .foregroundStyle(Theme.cream)
            Text("Add an account to track real limits.")
                .font(Theme.mono(13))
                .foregroundStyle(Theme.creamDim)
                .multilineTextAlignment(.center)
            if pausedCount > 0 {
                Text("\(pausedCount) paused — manage in Settings")
                    .font(Theme.mono(12))
                    .foregroundStyle(Theme.creamFaint)
            }
            Button(action: onAddAccount) {
                Text("Add Account")
                    .font(Theme.mono(12.5, bold: true))
                    .textCase(.uppercase)
                    .tracking(0.5)
                    .foregroundStyle(Theme.onGold)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Theme.gold, in: RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(.plain)

            Button(action: onOpenSetupGuide) {
                Text("New here? Open the setup guide")
                    .font(Theme.mono(12))
                    .foregroundStyle(Theme.creamDim)
                    .underline()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open the setup guide")
        }
        .frame(maxWidth: .infinity, minHeight: 180)
        .padding(20)
    }

    /// Where each account card ENDS inside the scroll content.
    ///
    /// Complete and current: the stack is eager, so this is replaced wholesale
    /// on each layout pass rather than accumulated.
    ///
    /// The list takes its natural height and is pinned only when that would
    /// run the popover past its room on the screen — then to the bottom of
    /// the last card that fits in what the room leaves once the chrome is
    /// drawn (`AccountListMetrics.cappedHeight`). A fixed pixel cap could
    /// not do that: a Claude row carries three gauges and a sparkline while a
    /// folded row is one line, so any constant cuts some row mid-gauge.
    ///
    /// Bottom EDGE rather than height, because the list is not just cards —
    /// provider section headers, status lines and dividers sit between them.
    /// Summing card heights left the cap short by exactly those, which showed
    /// a sliver of the next card. An offset already includes everything above
    /// it, so nothing has to be enumerated.
    @State private var cardBottoms: [UUID: CGFloat] = [:]
    /// Where the scroll content ends — past the last card when a section
    /// footer (Claude's plan values) follows it. Nil until measured.
    @State private var listContentHeight: CGFloat?

    /// The height to pin the list to, or nil to let it size to its content.
    /// `ordered`: every card, top to bottom.
    private func cappedListHeight(_ ordered: [UUID]) -> CGFloat? {
        AccountListMetrics.cappedHeight(
            cardBottoms: ordered.map { cardBottoms[$0] },
            contentBottom: listContentHeight,
            available: AccountListMetrics.listAvailableHeight(room: availableHeight, chrome: chrome)
        )
    }

    /// The popover's chrome as drawn, once both blocks have measured.
    private var chrome: CGFloat? {
        guard let chromeAboveList, let chromeBelowList else { return nil }
        return chromeAboveList + chromeBelowList
    }

    /// Observes the API model when there is one, so a Settings drag, a new
    /// API account or a fresh report redraws the list.
    @ViewBuilder
    private var accountList: some View {
        if let tokenBurn {
            TokenBurnReader(model: tokenBurn) { claudeCodeAwareList }
        } else {
            claudeCodeAwareList
        }
    }

    @ViewBuilder
    private var claudeCodeAwareList: some View {
        if let claudeCode {
            ClaudeCodeReader(model: claudeCode) { codexAwareList }
        } else {
            codexAwareList
        }
    }

    @ViewBuilder
    private var codexAwareList: some View {
        if let codex {
            CodexReader(model: codex) { apiAwareList }
        } else {
            apiAwareList
        }
    }

    @ViewBuilder
    private var apiAwareList: some View {
        if let apiSpend {
            APISpendReader(model: apiSpend) { cardList(api: $0) }
        } else {
            cardList(api: nil)
        }
    }

    /// Eager `VStack`, not `LazyVStack`.
    ///
    /// Laziness is worth nothing here — this list is a handful of accounts, not
    /// a feed — and it actively breaks the sizing: a lazy stack builds only
    /// what is on screen, so a card below the fold might never report where it
    /// ends and the popover would sit at its fallback height until the user
    /// scrolled. Eager layout makes every card measure itself every pass.
    ///
    /// Sections come from `PopoverRuns`: provider-grouped with API last until
    /// the user drags the Settings list, then that exact order.
    private func cardList(api: APISpendModel?) -> some View {
        let now = pinnedNow ?? .now
        let apiPresentations = api?.presentations(now: now) ?? []
        let order = api?.savedAccountOrder(subscriptions: presentations.map(\.account.id),
                                           apiAccounts: SidebarAccountOrder.apiAccountIDs(presentations))
        let runs = PopoverRuns.make(order: order, presentations: presentations,
                                    apiIDs: apiPresentations.map(\.id), orderingPinByProvider: orderingPinByProvider)
        // Every card counts, API ones included: the question is whether the
        // whole list fits the screen.
        let ordered = PopoverRuns.cardIDs(runs)
        return ScrollView {
            VStack(spacing: 0) {
                ForEach(runs) { run in
                    switch run.kind {
                    case .provider(let provider):
                        sectionHeader(provider)
                        if provider == .claude, run.id == runs.first(where: { $0.kind == .provider(.claude) })?.id {
                            if let tokenBurn, tokenBurn.isEnabled, providerShow.shows(.tokenBurn, for: .claude),
                               tokenBurn.phase != .grantLost, let total = tokenBurn.total {
                                TokenBurnTotalLineView(text: TokenBurnCopy.totalLine(total, choice: tokenBurn.period))
                            }
                            claudeCodeStatusLine(now: now)
                        }
                        if provider == .chatGPT, run.id == runs.first(where: { $0.kind == .provider(.chatGPT) })?.id {
                            codexStatusLine(now: now)
                        }
                        ForEach(Array(run.subscriptions.enumerated()), id: \.element.id) { index, presentation in
                            accountCard(presentation)
                            if index < run.subscriptions.count - 1 { cardDivider }
                        }
                        if provider == .claude {
                            let footer = claudeFooterLines(run.subscriptions)
                            if !footer.isEmpty {
                                cardDivider
                                TokenBurnSectionFooterView(lines: footer)
                            }
                        }
                    case .api:
                        // TypeSafe cards (`.account`) need no API spend model.
                        APISpendSectionHeader()
                        ForEach(Array(run.apiEntries.enumerated()), id: \.element.id) { index, entry in
                            switch entry {
                            case .org(let id):
                                if let api, let presentation = apiPresentations.first(where: { $0.id == id }) {
                                    APISpendCardView(presentation: presentation, thresholds: api.state.thresholds, now: now)
                                        .background(bottomReporter(id))
                                }
                            case .account(let presentation):
                                accountCard(presentation)
                            }
                            if index < run.apiEntries.count - 1 { cardDivider }
                        }
                    }
                }
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { height in
                if listContentHeight != height { listContentHeight = height }
            }
            .padding(.horizontal, AccountListMetrics.listInset)
            .coordinateSpace(name: AccountListMetrics.coordinateSpace)
        }
        .onPreferenceChange(AccountCardBottomKey.self) { bottoms in
            // REPLACE, never merge. The stack is eager (see `cardList`), so
            // every card reports on every layout pass and this dictionary is a
            // complete picture. Merging kept entries for accounts that had been
            // removed, and — worse — kept a stale position for an account whose
            // place in the list had changed, so reordering or pinning sized the
            // popover from where a card USED to end.
            if cardBottoms != bottoms { cardBottoms = bottoms }
        }
        .modifier(AccountListSizing(cappedHeight: cappedListHeight(ordered)))
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { frame in
            layoutProbe?.list = frame
        }
    }

    private func accountCard(_ presentation: AccountPresentation) -> some View {
        AccountCardView(
            presentation: presentation,
            onReauthenticate: { onReauthenticate(presentation.id) },
            samples: { kind in samples(presentation.id, kind) },
            projection: { kind in projection(presentation.id, kind) },
            activeUsage: activeAccounts[presentation.id],
            showsResetCredits: providerShow.shows(.resets, for: presentation.account.provider),
            showsUsageCredits: providerShow.shows(.credits, for: presentation.account.provider),
            now: pinnedNow ?? .now,
            resetLeadDays: resetLeadDaysByProvider[presentation.account.provider] ?? 1,
            lowBalanceCents: lowBalanceCentsByProvider[presentation.account.provider],
            cursorHistory: cursorHistory(presentation.id),
            onProblem: onFreshnessAction,
            onProblemHover: { event in
                badgeHoverChanged(presentation.id, event: event)
            },
            claudeCode: claudeCode?.cardState(for: presentation.id) ?? .none,
            claudeCodeBusy: claudeCode?.isSwitching ?? false,
            onUseInClaudeCode: { [claudeCode] in
                Task { await claudeCode?.useInClaudeCode(accountID: presentation.id) }
            },
            codex: codex?.cardState(for: presentation.id) ?? .none,
            codexBusy: codex?.isSwitching ?? false,
            onUseInCodex: { [codex] in
                Task { await codex?.useInCodex(accountID: presentation.id) }
            },
            inUseDetection: inUseDetection,
            foldsAccountsNotInUse: foldsAccountsNotInUse,
            isExpanded: expandedAccountIDs.contains(presentation.id),
            onSetExpanded: { [onSetAccountExpanded] expanded in
                onSetAccountExpanded(presentation.id, expanded)
            }
        )
        .background(bottomReporter(presentation.id))
    }

    /// The Claude section's footer: the rows' plan values gathered in one
    /// place (`TokenBurnSectionFooter`), while plan value is on — the same
    /// gate the cards' own lines had.
    private func claudeFooterLines(_ rows: [AccountPresentation]) -> [String] {
        guard let tokenBurn, tokenBurn.isEnabled, providerShow.shows(.tokenBurn, for: .claude) else { return [] }
        return TokenBurnSectionFooter.lines(
            rows.map { TokenBurnSectionFooter.Entry(label: $0.account.label, value: tokenBurn.values[$0.id]?.current) },
            trackingSince: tokenBurn.trackingSince,
            grantLost: tokenBurn.phase == .grantLost
        )
    }

    @ViewBuilder
    private func claudeCodeStatusLine(now: Date) -> some View {
        if let claudeCode,
           let line = ClaudeCodeStatusLine.make(
               state: claudeCode.state,
               rememberPrompt: claudeCode.rememberPrompt.map { $0.organizationName ?? $0.uuid },
               label: claudeCode.displayLabel(forSignIn:),
               now: now
           ) {
            ClaudeCodeStatusLineView(line: line, action: onClaudeCodeStatus)
        }
    }

    /// Under the first ChatGPT section header, as Claude Code's sits under
    /// Claude's. A login without an email is named by its id, never dropped.
    @ViewBuilder
    private func codexStatusLine(now: Date) -> some View {
        if let line = codexStatus(now: now) {
            CodexStatusLineView(line: line, action: onCodexStatus)
        }
    }

    /// The one Codex status line, for the list and for Focus.
    private func codexStatus(now: Date) -> CodexStatusLine? {
        guard let codex else { return nil }
        return CodexStatusLine.make(
            state: codex.state,
            rememberPrompt: codex.rememberPrompt.map { $0.email ?? $0.id },
            label: codex.displayLabel(forSignIn:),
            now: now
        )
    }

    /// Where a card ends, for the list's height (`cappedListHeight`).
    private func bottomReporter(_ id: UUID) -> some View {
        GeometryReader { proxy in
            Color.clear.preference(
                key: AccountCardBottomKey.self,
                value: [id: proxy.frame(in: .named(AccountListMetrics.coordinateSpace)).maxY]
            )
        }
    }

    private var cardDivider: some View {
        Divider()
            .overlay(Theme.line)
            .padding(.horizontal, AccountListMetrics.cardInset)
    }

    @ViewBuilder
    private func sectionHeader(_ provider: Provider) -> some View {
        HStack(spacing: 8) {
            Text(provider.displayName)
                .font(Theme.mono(11))
                .tracking(1.4)
                .textCase(.uppercase)          // visual only — a11y label stays normal-cased
                .foregroundStyle(Theme.creamFaint)
            Rectangle()
                .fill(Theme.line)
                .frame(height: 1)
        }
        .padding(.horizontal, AccountListMetrics.cardInset)
        .padding(.top, 12)
        .padding(.bottom, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(provider.displayName)
        .accessibilityAddTraits(.isHeader)
    }

    private var footer: some View {
        HStack(spacing: 15) {
            footerButton("Add Account", systemImage: "plus", action: onAddAccount)
            footerButton("Refresh", systemImage: "arrow.clockwise", shortcut: "r", action: onRefresh)
            keepAwakeButton
            footerButton("History", systemImage: "chart.xyaxis.line", action: onHistory)
            footerButton(.statisticsTitle, systemImage: "chart.bar.xaxis", action: onStatistics)
            footerButton("Settings", systemImage: "gearshape", shortcut: ",", action: onSettings)
            footerButton("About", systemImage: "info.circle", action: onAbout)
            Spacer()
            footerButton("Quit", systemImage: "power", shortcut: "q", action: onQuit)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 9)
    }

    /// `shortcut` is a ⌘ key equivalent, live while the popover is key — it
    /// sits on the button itself, so it runs exactly what a click runs.
    private func footerButton(
        _ resource: LocalizedStringResource,
        systemImage: String,
        shortcut: KeyEquivalent? = nil,
        action: @escaping () -> Void
    ) -> some View {
        let label: String = resource.string(in: .current)
        return Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Theme.creamDim)
                // 22: the widest footer glyph at 16pt (chart.xyaxis.line)
                // measures 22×18, so a 20pt box let it spill past its own
                // hit target.
                .frame(width: 22, height: 22)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(Self.footerHelp(label, shortcut: shortcut?.character))
        .modifier(CommandShortcut(key: shortcut))
    }

    /// A footer button's tooltip: its (localized) name, plus its ⌘ key when
    /// it has one — "Refresh (⌘R)".
    static func footerHelp(_ label: String, shortcut: Character?) -> String {
        guard let shortcut else { return label }
        return "\(label) (⌘\(String(shortcut).uppercased()))"
    }

    /// The footer's eye: open outline while off, filled while a hold is live,
    /// whatever backs it.
    static func keepAwakeGlyph(_ status: KeepAwakeStatus) -> String {
        status == .off ? "eye" : "eye.fill"
    }

    /// The footer eye's colour: faint while the switch is off in Settings,
    /// dim at rest, gold while a hold is live.
    static func keepAwakeTint(_ status: KeepAwakeStatus, available: Bool) -> Color {
        guard available else { return Theme.creamFaint }
        return status == .off ? Theme.creamDim : Theme.gold
    }

    /// Keep awake: a menu of durations behind a footer glyph. While an
    /// override runs the menu leads with its time left and Stop. The time
    /// left is read when the menu opens (its content is built then), from
    /// the pinned instant in snapshots.
    private var keepAwakeButton: some View {
        let label: String = KeepAwakeCopy.buttonLabel()
        return Menu {
            if case let .manual(until) = keepAwake {
                if let until {
                    Text(KeepAwakeCopy.timeLeft(until: until, now: pinnedNow ?? .now))
                }
                Button(KeepAwakeCopy.stopTitle(), action: onStopKeepAwake)
                    .accessibilityIdentifier("popoverKeepAwakeStop")
                Divider()
            }
            ForEach(KeepAwakeDuration.allCases) { duration in
                Button(duration.title()) { onStartKeepAwake(duration) }
                    .accessibilityIdentifier("popoverKeepAwake-\(duration.rawValue)")
            }
        } label: {
            Image(systemName: Self.keepAwakeGlyph(keepAwake))
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Self.keepAwakeTint(keepAwake, available: keepAwakeAvailable))
                .frame(width: 22, height: 22)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(!keepAwakeAvailable)
        .accessibilityLabel(label)
        .accessibilityIdentifier("popoverKeepAwakeButton")
        .help(keepAwakeAvailable ? label : KeepAwakeCopy.offInSettings())
    }
}

/// The header's STANDARD | FOCUS segmented switch, drawn in the header's mono
/// type. Two buttons (keyboard-focusable, each with the Selected trait) in a
/// container VoiceOver reads as "Layout". The selected segment is cream on
/// `panel`, the other `creamFaint` on `ink` — both ≥ 4.5 : 1.
struct LayoutSwitch: View {
    @Binding var selection: PopoverLayout

    var body: some View {
        HStack(spacing: 0) {
            ForEach(PopoverLayout.allCases) { layout in
                let isOn: Bool = layout == selection
                Button {
                    selection = layout
                } label: {
                    Text(layout.title)
                        .font(Theme.mono(10.5, bold: isOn))
                        .tracking(0.8)
                        .textCase(.uppercase)
                        .foregroundStyle(isOn ? Theme.cream : Theme.creamFaint)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(isOn ? Theme.panel : Color.clear)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(layout.title)
                .accessibilityAddTraits(isOn ? .isSelected : [])
                .accessibilityIdentifier("layoutSwitch.\(layout.rawValue)")
                .help(Self.help(for: layout))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.line2, lineWidth: 1))
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Layout")
        .accessibilityIdentifier("layoutSwitch")
    }

    /// A segment's tooltip — "Focus layout", the whole phrase one catalog
    /// entry so each language orders it.
    static func help(for layout: PopoverLayout, locale: Locale = .current) -> String {
        LocalizedStringResource.popoverLayoutHelp(layout.title(locale: locale)).string(in: locale)
    }
}

/// `.keyboardShortcut(key, modifiers: .command)` when there is a key.
private struct CommandShortcut: ViewModifier {
    let key: KeyEquivalent?

    func body(content: Content) -> some View {
        if let key {
            content.keyboardShortcut(key, modifiers: .command)
        } else {
            content
        }
    }
}

/// Whether a capped banner actually lost text — the Details toggle shows only
/// then. Half a point of slack absorbs layout rounding.
enum BannerDisclosure {
    static func isTruncated(fullHeight: CGFloat, cappedHeight: CGFloat) -> Bool {
        fullHeight > cappedHeight + 0.5
    }
}

/// One banner row's message.
///
/// Up to five banners can coexist above the account list, and the generic
/// one carries arbitrary `localizedDescription` text. Only the list scrolls,
/// and the 540 pt frame constrains WIDTH; the list gives the banners its room
/// (they are measured as chrome), but an unbounded message could still
/// outgrow a short display — hence the three-line cap.
///
/// The cap would otherwise LOSE text (a filesystem error carrying a path, a
/// cause and a recovery hint runs past three lines), and tooltips do not
/// render on macOS 27, so the `.help` alone left it unreachable. A hidden,
/// unconstrained copy measures the full height; when it exceeds the capped
/// one, a Details toggle expands the message inline.
private struct BannerMessage: View {
    let message: String
    let symbol: String
    let tint: Color

    @State private var isExpanded: Bool
    @State private var fullHeight: CGFloat = 0
    @State private var cappedHeight: CGFloat = 0

    private static let lineCap = 3

    init(message: String, symbol: String, tint: Color, startsExpanded: Bool = false) {
        self.message = message
        self.symbol = symbol
        self.tint = tint
        _isExpanded = State(initialValue: startsExpanded)
    }

    private var label: some View {
        Label(message, systemImage: symbol)
            .font(Theme.mono(12))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            label
                .foregroundStyle(tint)
                .textSelection(.enabled)
                .lineLimit(isExpanded ? nil : Self.lineCap)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                    cappedHeight = $0
                }
                .background(alignment: .topLeading) {
                    // Same width, no line cap: how tall the message REALLY is.
                    label
                        .fixedSize(horizontal: false, vertical: true)
                        .hidden()
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                            fullHeight = $0
                        }
                        .accessibilityHidden(true)
                }
                .help(message)

            if isExpanded || BannerDisclosure.isTruncated(fullHeight: fullHeight, cappedHeight: cappedHeight) {
                Button(isExpanded ? LocalizedStringKey("Hide Details") : LocalizedStringKey("Details")) {
                    isExpanded.toggle()
                }
                .font(Theme.mono(11))
                .buttonStyle(.plain)
                .foregroundStyle(Theme.gold)
                .accessibilityHint(isExpanded ? Text("Collapses the message") : Text("Shows the whole message"))
            }
        }
    }
}


/// Where each card ends inside the scroll content, so a list that must be
/// pinned stops at a whole card. Keyed by account so a card scrolled out of
/// view keeps its last known position.
private struct AccountCardBottomKey: PreferenceKey {
    static let defaultValue: [UUID: CGFloat] = [:]

    static func reduce(value: inout [UUID: CGFloat], nextValue: () -> [UUID: CGFloat]) {
        value.merge(nextValue()) { _, new in new }
    }
}


/// Sizes the account list.
///
/// Two genuinely different modes, which is why this is a modifier rather than
/// one `frame` call. While the list fits the screen it takes its natural
/// height — `fixedSize` makes the popover shrink-wrap the content. When it
/// would not, it is PINNED to a height, and `fixedSize` must not be applied:
/// it makes a `ScrollView` adopt its content's height, which leaves no
/// scrollable region at all — the cards past the pin would be clipped and
/// unreachable rather than merely scrolled to.
private struct AccountListSizing: ViewModifier {
    let cappedHeight: CGFloat?

    func body(content: Content) -> some View {
        if let cappedHeight {
            content.frame(height: cappedHeight)
        } else {
            content.fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The popover's timeline schedule: a tick a minute from when the view was
/// built (the live app), or — `MenuBarView.pinnedNow`, for snapshots — the
/// one pinned instant, forever.
struct PopoverClock: TimelineSchedule {
    let pinned: Date?
    private let start: Date

    init(pinned: Date?) {
        self.pinned = pinned
        start = .now
    }

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        if let pinned {
            var emitted = false
            return AnyIterator {
                guard !emitted else { return nil }
                emitted = true
                return pinned
            }
        }
        var live = PeriodicTimelineSchedule(from: start, by: 60).entries(from: startDate, mode: mode).makeIterator()
        return AnyIterator { live.next() }
    }
}

/// The header's hover card: which accounts are not up to date and why, then
/// what a click does. Drawn inside the popover (see `freshnessHelpOverlay`).
struct FreshnessHelpCard: View {
    let help: FreshnessHelp

    static let width: CGFloat = 340

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(help.title)
                .font(Theme.display(13.5, .semibold))
                .foregroundStyle(Theme.cream)
                .fixedSize(horizontal: false, vertical: true)
            if !help.lines.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(help.lines.enumerated()), id: \.offset) { _, line in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(verbatim: "•")
                                .foregroundStyle(Theme.warn)
                            Text(line)
                                .foregroundStyle(Theme.cream)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .font(Theme.mono(12))
                    }
                }
            }
            Text(help.hint)
                .font(Theme.mono(11))
                .foregroundStyle(Theme.creamDim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(width: Self.width, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Theme.panel)
                .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Theme.line2, lineWidth: 1)
        }
        .accessibilityIdentifier("headerFreshnessHelp")
    }
}

/// A problem badge's one-line hover hint, styled as `FreshnessHelpCard`.
struct BadgeHintCard: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Theme.mono(11))
            .foregroundStyle(Theme.creamDim)
            .fixedSize()
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Theme.panel)
                    .shadow(color: .black.opacity(0.35), radius: 10, y: 5)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Theme.line2, lineWidth: 1)
            }
            .accessibilityIdentifier("accountStateBadgeHint")
    }
}

/// Test seam: where the popover drew itself, its header row, its list and the
/// header's hover card, in window coordinates, and the chrome it measured.
@MainActor
final class PopoverLayoutProbe {
    var popover: CGRect = .zero
    var headerRow: CGRect = .zero
    /// The account list's scroll view, as sized (`AccountListSizing`).
    var list: CGRect = .zero
    var freshnessHelp: CGRect = .zero
    /// The rows above and below the list, as the popover measured them.
    var chromeAboveList: CGFloat = 0
    var chromeBelowList: CGFloat = 0
    var chrome: CGFloat { chromeAboveList + chromeBelowList }
}

extension MenuBarView {
    /// Order-independent setter for the API spend group (the memberwise init is long).
    func withAPISpend(_ model: APISpendModel?) -> MenuBarView {
        var copy = self
        copy.apiSpend = model
        return copy
    }

    /// Claude Code switching: the card controls, the Focus line, and the
    /// status line whose click opens Settings.
    func withClaudeCode(_ model: ClaudeCodeModel?, onStatus: @escaping () -> Void) -> MenuBarView {
        var copy = self
        copy.claudeCode = model
        copy.onClaudeCodeStatus = onStatus
        return copy
    }

    /// Codex switching: the card controls, the Focus line, and the status
    /// line whose click opens Settings.
    func withCodex(_ model: CodexModel?, onStatus: @escaping () -> Void) -> MenuBarView {
        var copy = self
        copy.codex = model
        copy.onCodexStatus = onStatus
        return copy
    }

    func withTokenBurn(_ model: TokenBurnModel?) -> MenuBarView {
        var copy = self
        copy.tokenBurn = model
        return copy
    }
}

/// Re-renders its content whenever the Claude Code model publishes.
private struct ClaudeCodeReader<Content: View>: View {
    @ObservedObject var model: ClaudeCodeModel
    @ViewBuilder let content: () -> Content

    var body: some View { content() }
}

/// Re-renders its content whenever the Codex model publishes.
private struct CodexReader<Content: View>: View {
    @ObservedObject var model: CodexModel
    @ViewBuilder let content: () -> Content

    var body: some View { content() }
}

/// Re-renders its content whenever plan value publishes.
private struct TokenBurnReader<Content: View>: View {
    @ObservedObject var model: TokenBurnModel
    @ViewBuilder let content: () -> Content

    var body: some View { content() }
}

/// Re-renders its content whenever the API model publishes.
private struct APISpendReader<Content: View>: View {
    @ObservedObject var model: APISpendModel
    @ViewBuilder let content: (APISpendModel) -> Content

    var body: some View { content(model) }
}
