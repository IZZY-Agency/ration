import AppKit
import Combine
import SwiftUI
import Vision
import XCTest
@testable import Ration

/// Every surface of the app rendered in the run's language, dark and light,
/// at the window's MINIMUM width, for a human to check French and Ukrainian
/// (and the accented pseudolanguage) for clipped or leaked copy.
///
/// Env-gated: runs only with `RATION_L10N_SNAPSHOT_DIR` set (xcodebuild:
/// `TEST_RUNNER_RATION_L10N_SNAPSHOT_DIR=…`) and writes its PNGs there, e.g.
///
///     TEST_RUNNER_RATION_L10N_SNAPSHOT_DIR=/tmp/shots/fr make l10n-test L10N_LANG=fr
///
/// Everywhere else (CI, `make unit-test`) every test here is skipped. The
/// font check (`testRunLanguageDrawsItsOwnFace`) is not gated: the faces are
/// the one thing a picture cannot prove at a glance.
@MainActor
final class LocalizedLayoutSnapshotTests: XCTestCase {
    /// One instant for the fixture AND the views: taken when each test
    /// starts (not when XCTest builds the suite), and handed to every view —
    /// the popover's timelines through `MenuBarView.pinnedNow`.
    private var now = Date()
    private var order = 0

    override func setUp() {
        super.setUp()
        now = Date()
    }

    private var directory: URL {
        get throws {
            guard let path = ProcessInfo.processInfo.environment["RATION_L10N_SNAPSHOT_DIR"], !path.isEmpty else {
                throw XCTSkip("set RATION_L10N_SNAPSHOT_DIR (TEST_RUNNER_RATION_L10N_SNAPSHOT_DIR) to render")
            }
            let url = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
    }

    private static let schemes: [(ColorScheme, String)] = [(.dark, "dark"), (.light, "light")]

    // MARK: Faces

    /// The run language's faces are the ones actually drawn: a sample set in
    /// `Theme.display` / `Theme.mono` renders pixel-identical to the same
    /// sample in the named face, and differently from the other family.
    func testRunLanguageDrawsItsOwnFace() throws {
        AppFonts.register(in: .main)
        let ukrainian: Bool = AppLanguage.current == .ukrainian
        let display: String = ukrainian ? "Manrope-SemiBold" : "SpaceGrotesk-SemiBold"
        let otherDisplay: String = ukrainian ? "SpaceGrotesk-SemiBold" : "Manrope-SemiBold"
        let mono: String = ukrainian ? "JetBrainsMonoNL-Regular" : "SpaceMono-Regular"
        let otherMono: String = ukrainian ? "SpaceMono-Regular" : "JetBrainsMonoNL-Regular"
        let sample = "Réglages 42% limite"
        // Draw every face once first: the first render of a freshly
        // registered font can still come out in a fallback face, which made
        // this comparison fail depending on test order.
        for name in [display, otherDisplay, mono, otherMono] {
            _ = try pixels(Text(verbatim: sample).font(.custom(name, size: 16)))
        }
        _ = try pixels(Text(verbatim: sample).font(Theme.display(16, .semibold)))
        _ = try pixels(Text(verbatim: sample).font(Theme.mono(13)))

        let drawnDisplay = try pixels(Text(verbatim: sample).font(Theme.display(16, .semibold)))
        XCTAssertEqual(drawnDisplay, try pixels(Text(verbatim: sample).font(.custom(display, size: 16))), display)
        XCTAssertNotEqual(drawnDisplay, try pixels(Text(verbatim: sample).font(.custom(otherDisplay, size: 16))), otherDisplay)

        let drawnMono = try pixels(Text(verbatim: sample).font(Theme.mono(13)))
        XCTAssertEqual(drawnMono, try pixels(Text(verbatim: sample).font(.custom(mono, size: 13))), mono)
        XCTAssertNotEqual(drawnMono, try pixels(Text(verbatim: sample).font(.custom(otherMono, size: 13))), otherMono)
    }

    private func pixels(_ text: some View) throws -> Data {
        let renderer = ImageRenderer(content: text.fixedSize().padding(2).background(Color.white))
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.cgImage)
        // Compare decoded pixels, not an encoded file: encoders may differ in
        // bytes for identical images.
        let bitmap = NSBitmapImageRep(cgImage: image)
        let bytes = try XCTUnwrap(bitmap.bitmapData)
        let count: Int = bitmap.bytesPerRow * bitmap.pixelsHigh
        return Data(bytes: bytes, count: count)
    }

    // MARK: Popover

    func testPopoverStandard() async throws {
        let dir = try directory
        let accounts = sampleAccounts()
        let advice = switchAdvice(accounts)
        for (scheme, suffix) in Self.schemes {
            // NEXT RESET line, drop showing (DISMISS ALERTS), a notification banner.
            try write(render(popover(accounts, layout: .standard, dropShowing: true, problem: .needsPermission), scheme), dir, "popover-standard-\(suffix).png")
            // Two switch lines in place of NEXT RESET.
            try write(render(popover(accounts, layout: .standard, advice: advice, problem: .blocked), scheme), dir, "popover-standard-switch-\(suffix).png")
            // Empty state with paused accounts.
            try write(render(popover(accounts.filter(\.account.isPaused), layout: .standard), scheme), dir, "popover-empty-\(suffix).png")
            // The cards alone (the popover's list is a scroll view).
            let cards = VStack(spacing: 0) {
                ForEach(accounts.filter { !$0.account.isPaused }) { presentation in
                    AccountCardView(presentation: presentation, onReauthenticate: {}, now: self.now)
                }
            }
            .frame(width: 540)
            .background(Theme.ink)
            try write(render(cards, scheme), dir, "popover-cards-\(suffix).png")
            // Hosted, so the scrolling card list draws too — every card: the
            // popover fits the default room (`popoverAvailableHeight`).
            try write(await renderHosted(popover(accounts, layout: .standard), width: 540, height: 1150, scheme),
                      dir, "popover-standard-hosted-\(suffix).png")
        }
    }

    /// The keep-awake banner (an override with an end, and the automatic
    /// hold) above the cards, and the filled footer glyph.
    func testPopoverKeepAwake() throws {
        let dir = try directory
        let accounts = sampleAccounts()
        for (scheme, suffix) in Self.schemes {
            let timed: KeepAwakeStatus = .manual(until: now.addingTimeInterval(3_600 + 12 * 60))
            try write(render(popover(accounts, layout: .standard, keepAwake: timed), scheme), dir, "popover-keep-awake-\(suffix).png")
            try write(render(popover(accounts, layout: .standard, keepAwake: .automatic), scheme), dir, "popover-keep-awake-auto-\(suffix).png")
            try write(render(popover(accounts, layout: .standard, keepAwakeAvailable: false), scheme), dir, "popover-keep-awake-off-in-settings-\(suffix).png")
        }
    }

    // MARK: Compact rows and folding

    /// Compact rows (in use with Claude Code's tag; expanded by the user with
    /// SWITCH), folded rows (the tightest gauge, a sign-in badge), ChatGPT
    /// with CODEX and SWITCH, Cursor's borderless row, the status strip in
    /// its three forms, the Claude footer, and the hosted popover with all
    /// of it at once.
    func testPopoverCompactRows() async throws {
        let dir = try directory
        let accounts = sampleAccounts()
        let byLabel = Dictionary(uniqueKeysWithValues: accounts.map { ($0.account.label, $0) })
        let client = byLabel["Client"]!
        let personal = byLabel["Personal"]!
        let gpt20 = byLabel["20x"]!
        let fiveHourInUse = ActiveUsage(lastUsedAt: now.addingTimeInterval(-3 * 60), source: .fiveHour)
        let weeklyInUse = ActiveUsage(lastUsedAt: now.addingTimeInterval(-9 * 60), source: .weekly)
        let rows = VStack(spacing: 0) {
            AccountCardView(presentation: client, onReauthenticate: {}, activeUsage: fiveHourInUse, now: now,
                            claudeCode: .current, foldsAccountsNotInUse: true)
            AccountCardView(presentation: personal, onReauthenticate: {}, now: now, claudeCode: .canSwitch,
                            foldsAccountsNotInUse: true, isExpanded: true)
            AccountCardView(presentation: personal, onReauthenticate: {}, now: now, claudeCode: .canSwitch,
                            foldsAccountsNotInUse: true)
            AccountCardView(presentation: byLabel["Work"]!, onReauthenticate: {}, now: now, foldsAccountsNotInUse: true)
            AccountCardView(presentation: gpt20, onReauthenticate: {}, activeUsage: weeklyInUse, now: now,
                            codex: .current, foldsAccountsNotInUse: true)
            AccountCardView(presentation: byLabel["5x"]!, onReauthenticate: {}, now: now,
                            codex: .canSwitch(sameWorkspace: false), foldsAccountsNotInUse: true)
            AccountCardView(presentation: byLabel["Cursor"]!, onReauthenticate: {}, now: now, foldsAccountsNotInUse: true)
        }
        .padding(.horizontal, AccountListMetrics.listInset)
        .frame(width: 540)
        .background(Theme.ink)
        let strips = VStack(spacing: 12) {
            PopoverStatusStripView(strip: PopoverStatusStrip.make(keepAwake: .automatic, dropSnoozed: true, dropShowing: false)!,
                                   onShowAttentionDrop: {})
            PopoverStatusStripView(strip: PopoverStatusStrip.make(keepAwake: .manual(until: now.addingTimeInterval(3_600)),
                                                                  dropSnoozed: false, dropShowing: false)!,
                                   onShowAttentionDrop: {})
            PopoverStatusStripView(strip: PopoverStatusStrip.make(keepAwake: .off, dropSnoozed: true, dropShowing: false)!,
                                   onShowAttentionDrop: {})
        }
        .padding(.vertical, 8)
        .frame(width: 540)
        .background(Theme.ink)
        for (scheme, suffix) in Self.schemes {
            try write(render(rows, scheme), dir, "popover-rows-\(suffix).png")
            try write(render(strips, scheme), dir, "popover-status-strip-\(suffix).png")
            try write(await renderHosted(
                popover(accounts, layout: .standard, keepAwake: .automatic, dropSnoozed: true,
                        active: [client.id: fiveHourInUse, gpt20.id: weeklyInUse], folds: true, expanded: [personal.id]),
                width: 540, height: 1000, scheme
            ), dir, "popover-folded-hosted-\(suffix).png")
        }
    }

    /// Rendered height at the popover's width, in points, in the run's
    /// language (dark).
    private func renderedHeight(_ view: some View) throws -> CGFloat {
        AppFonts.register(in: .main)
        let renderer = ImageRenderer(content: view.frame(width: 540).background(Theme.ink).environment(\.colorScheme, .dark))
        renderer.scale = 1
        return CGFloat(try XCTUnwrap(renderer.cgImage).height)
    }

    /// Not gated: every run checks its own language. Folded, a row is ONE
    /// line — name, plan, tightest gauge, reset and chevron never wrap — and
    /// expanding it brings every gauge back.
    func testFoldedRowIsOneLineInTheRunLanguage() throws {
        let client = sampleAccounts()[0]
        let folded = try renderedHeight(AccountCardView(presentation: client, onReauthenticate: {}, now: now,
                                                        foldsAccountsNotInUse: true))
        XCTAssertLessThanOrEqual(folded, 44, "the folded row wrapped, or did not fold")
        let expanded = try renderedHeight(AccountCardView(presentation: client, onReauthenticate: {}, now: now,
                                                          foldsAccountsNotInUse: true, isExpanded: true))
        XCTAssertGreaterThan(expanded, folded + 20, "an expanded row shows every gauge")
    }

    /// Not gated. A folded row carrying the widest things it can — a plan
    /// tag, FABLE as its tightest gauge with a long countdown, a rate-limit
    /// badge with its retry time and a click target — still fits the list's
    /// width in the run's language: its smallest width is within it.
    func testFoldedRowWithAProblemFitsThePopover() throws {
        AppFonts.register(in: .main)
        for state: AccountViewState in [.rateLimited(retryAt: now.addingTimeInterval(12 * 60)), .integrationChanged,
                                        .reauthenticationRequired, .stale(lastError: .offline)] {
            let presentation = presentation("Client", .claude, plan: .claudeUltra, fiveHour: 0.2, weekly: 0.5, fable: 0.95,
                                            weeklyResetsIn: 98 * 60, state: state)
            let row = AccountCardView(presentation: presentation, onReauthenticate: {}, now: now,
                                      onProblem: { _ in }, foldsAccountsNotInUse: true)
            let host = NSHostingController(rootView: row.environment(\.colorScheme, .dark))
            let smallest: CGFloat = host.sizeThatFits(in: CGSize(width: 1, height: 1_000)).width
            XCTAssertLessThanOrEqual(smallest, MenuBarView.popoverWidth - 2 * AccountListMetrics.listInset, "\(state)")
        }
    }

    /// Not gated. A click on a compact gauge's countdown shows the exact
    /// reset time; beside FABLE, a percent and the countdown (which stays
    /// for the next click) there is no room for it, so it takes its own
    /// line — the column's last, read alone — drawn in full at a Claude
    /// column's width.
    func testExactResetTimeIsDrawnInFullInANarrowColumn() throws {
        AppFonts.register(in: .main)
        let resetsAt = now.addingTimeInterval(3 * 86_400 + 4 * 3600)
        let window = UsageWindow(kind: .modelWeekly, remainingFraction: 0.05, resetsAt: resetsAt, label: "Fable")
        let column = CompactLimitView(title: "Fable", window: window, kind: .modelWeekly, now: now, showsExactReset: true)
        // The 16 pt padding, the exact time's line and the gap above it:
        // not the bar, nor the tag, percent and countdown over it.
        let lines = try recognizedLines(column, width: 160, lastPoints: 40)
        let wanted = Self.letters(UsageFormatters.shortReset(resetsAt))
        XCTAssertTrue(Self.linesAndAdjacentPairs(lines).contains { Self.editDistance(Self.letters($0), wanted) <= 1 },
                      "exact time “\(UsageFormatters.shortReset(resetsAt))” not drawn in full; read: \(lines)")
    }

    /// Not gated. The compact row's first line holds the name, the plan,
    /// IN USE · age and Claude Code's tag without wrapping: in use and
    /// tagged, the row is exactly as tall as the same row idle and untagged.
    func testCompactRowNameLineHoldsInUseAndTheTag() throws {
        let client = sampleAccounts()[0]
        let inUse = ActiveUsage(lastUsedAt: now.addingTimeInterval(-3 * 60), source: .fiveHour)
        let busy = try renderedHeight(AccountCardView(presentation: client, onReauthenticate: {}, activeUsage: inUse,
                                                      now: now, claudeCode: .current))
        let idle = try renderedHeight(AccountCardView(presentation: client, onReauthenticate: {}, now: now))
        XCTAssertEqual(busy, idle, "IN USE · age or the tag pushed the row onto a second line")
    }

    /// Not gated. Keep-awake and the snoozed drop share ONE band: together
    /// they are the two rows plus one band's padding, not two banners.
    func testStatusStripIsOneBand() throws {
        func height(_ keepAwake: KeepAwakeStatus, snoozed: Bool) throws -> CGFloat {
            let strip = try XCTUnwrap(PopoverStatusStrip.make(keepAwake: keepAwake, dropSnoozed: snoozed, dropShowing: false))
            return try renderedHeight(PopoverStatusStripView(strip: strip, onShowAttentionDrop: {}))
        }
        let keep = try height(.automatic, snoozed: false)
        let drop = try height(.off, snoozed: true)
        let both = try height(.automatic, snoozed: true)
        XCTAssertEqual(both, keep + drop - 2 * 8 + 4, accuracy: 1)
    }

    func testPopoverFocus() throws {
        let dir = try directory
        let accounts = sampleAccounts()
        let advice = switchAdvice(accounts)
        let byLabel = Dictionary(uniqueKeysWithValues: accounts.map { ($0.account.label, $0.id) })
        let phases: [UUID: InUsePhase] = [
            byLabel["Personal"]!: .inUse(age: 60),
            byLabel["20x"]!: .inUse(age: 600),
            byLabel["Client"]!: .lastUsed(age: 7200),
        ]
        let auto = FocusModel.make(presentations: accounts, phases: phases, advice: advice,
                                   fableCounts: { _ in false }, now: now)
        // Pinned to the last-used account: DERNIÈRE UTILISATION next to × AUTO.
        let pinned = FocusModel.make(presentations: accounts, phases: phases, advice: advice,
                                     fableCounts: { _ in false }, pinnedHeroID: byLabel["Client"], now: now)
        for (scheme, suffix) in Self.schemes {
            try write(render(popover(accounts, layout: .focus, advice: advice, focus: auto, dropShowing: true), scheme),
                      dir, "popover-focus-\(suffix).png")
            try write(render(popover(accounts, layout: .focus, advice: advice, focus: pinned), scheme),
                      dir, "popover-focus-pinned-\(suffix).png")
        }
    }

    // MARK: Drop

    func testDrop() throws {
        let dir = try directory
        let client = UUID(), personal = UUID(), gptFrom = UUID(), gptTo = UUID()
        let advice = [
            SwitchAdvice(provider: .claude, fromAccountID: client, fromLabel: "Client",
                         toAccountID: personal, toLabel: "Personal", toHeadroom: 0.85, toBinding: .weekly),
            SwitchAdvice(provider: .chatGPT, fromAccountID: gptFrom, fromLabel: "ChatGPT 20x",
                         toAccountID: gptTo, toLabel: "Agency Team", toHeadroom: 0.62, toBinding: .fiveHour),
        ]
        func row(_ id: UUID, _ label: String, _ provider: Provider, _ subject: AttentionRow.Subject, _ tier: AlertTier,
                 percent: Int? = nil, cents: Int? = nil, resets: TimeInterval, count: Int? = nil) -> AttentionRow {
            AttentionRow(
                accountID: id, accountLabel: label, provider: provider, subject: subject, tier: tier,
                usedPercent: percent, spentCents: cents,
                thresholdPercent: percent == nil ? nil : 80, thresholdCents: cents == nil ? nil : 10_000,
                resetsAt: now.addingTimeInterval(resets), resetCount: count,
                resetCreditIDs: count == nil ? [] : ["credit-1"]
            )
        }
        let model = AttentionDropModelObject()
        model.rows = [
            // The two advised rows.
            row(client, "Client", .claude, .window(.weekly), .critical, percent: 97, resets: 12 * 3600 + 30 * 60),
            row(gptFrom, "ChatGPT 20x", .chatGPT, .window(.fiveHour), .critical, percent: 96, resets: 2 * 3600 + 5 * 60),
            // The countdown column's widest values: now (a reset just due), 2 h 5 min, 12 h 30 min, 3 d 4 h.
            row(UUID(), "Agency Cursor Team", .claude, .window(.fiveHour), .warning, percent: 82, resets: -5),
            row(UUID(), "Max", .claude, .window(.modelWeekly), .critical, percent: 100, resets: 3 * 86_400 + 4 * 3600),
            row(UUID(), "Agency Cursor Team", .cursor, .cursorSpend, .warning, cents: 12_345, resets: 12 * 3600 + 30 * 60),
            row(UUID(), "Agency Team", .chatGPT, .resetCredit(id: "credit-1", kind: .available), .warning,
                resets: 29 * 86_400, count: 2),
            row(UUID(), "Personal", .claude, .resetCredit(id: "credit-2", kind: .expiring), .warning,
                resets: 23 * 3600, count: 1),
        ]
        model.switchAdvice = advice
        model.now = now
        model.showsTicker = true
        let resetsOnly = AttentionDropModelObject()
        resetsOnly.rows = Array(model.rows.suffix(2))
        resetsOnly.now = now
        for (scheme, suffix) in Self.schemes {
            let view = AttentionDropView(model: model).frame(width: AttentionDropPanel.width)
            try write(render(view, scheme), dir, "drop-\(suffix).png")
            let resets = AttentionDropView(model: resetsOnly).frame(width: AttentionDropPanel.width)
            try write(render(resets, scheme), dir, "drop-resets-\(suffix).png")
        }
    }

    // MARK: Settings

    func testSettingsPanes() async throws {
        let dir = try directory
        let fixture = try await makeModel()
        let model = fixture.model
        let accounts = model.presentations
        let claude = try XCTUnwrap(accounts.first { $0.account.label == "Personal" })
        let paused = try XCTUnwrap(accounts.first { $0.account.isPaused })
        let cursor = try XCTUnwrap(accounts.first { $0.account.provider == .cursor })
        let client = try XCTUnwrap(accounts.first { $0.account.label == "Client" })
        let activeUsage: [UUID: ActiveUsage] = [
            claude.id: ActiveUsage(lastUsedAt: now.addingTimeInterval(-120), source: .fiveHour),
            client.id: ActiveUsage(lastUsedAt: now.addingTimeInterval(-2 * 3600 - 59 * 60), source: .fiveHour),
        ]
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "LocalizedLayoutSnapshotTests-\(UUID())"))
        let launchAtLogin = LaunchAtLoginController(service: SnapshotLaunchAtLoginService())
        let appearance = AppearanceController(defaults: defaults)
        try await model.settings.addHoliday(HolidayRange(
            start: LocalDate(year: 2026, month: 12, day: 24), end: LocalDate(year: 2027, month: 1, day: 2), label: "Noël"
        ))
        try await model.settings.setQuietHours([1, 2, 3, 4, 5, 6, 7, 8])
        // The Ring Bar rows (Style, Position, Hide at edge, both notes) only
        // draw while it is on.
        try await model.settings.setRingBarEnabled(true)
        // The account's own thresholds: its rows and note on the account
        // pane, and the Alerts pane's line naming it.
        try await model.settings.setOwnThresholds(true, accountID: claude.id, provider: .claude)

        func split(_ selection: SettingsSelection, _ detail: some View) -> some View {
            NavigationSplitView {
                SettingsSidebar(
                    presentations: accounts, activeUsage: activeUsage, selection: .constant(selection),
                    canReorder: true, onMove: { _, _ in }, onAddAccount: {}
                )
                .navigationSplitViewColumnWidth(
                    min: SettingsSidebar.minColumnWidth,
                    ideal: SettingsSidebar.idealColumnWidth,
                    max: SettingsSidebar.maxColumnWidth
                )
            } detail: {
                detail
            }
            .tint(Theme.gold)
            .background(Theme.ink)
        }
        func account(_ presentation: AccountPresentation) -> some View {
            AccountDetailView(
                presentation: presentation, activeUsage: activeUsage[presentation.id], now: now,
                alerts: AccountAlertsInput(
                    settings: model.settings, onSetOwnThresholds: { _ in },
                    onSetThresholds: { _, _, _, _, _, _ in .default }, onError: { _ in }
                ),
                onRename: { _ in }, onRenameError: { _ in }, onReauthenticate: {}, onRemove: {},
                onSetAutoStart: { _ in }, onSetBillingRenewalDay: { _ in }, onSetPlan: { _ in },
                onSetPaused: { _ in }, onDebugSend: {}
            )
        }
        let general = GeneralDetailView(
            launchAtLogin: launchAtLogin, appearance: appearance, settings: model.settings,
            notificationPermission: .denied,
            onSetUsageAlertsEnabled: { _ in }, onSetRedactNotifications: { _ in },
            onOpenSetupGuide: {}, onAllowNotifications: {}
        )
        let display = DisplayDetailView(
            settings: model.settings, accounts: accounts.map(\.account),
            apiOrgs: [APIOrgRecord(id: UUID(), vendor: .anthropic, vendorOrgID: nil, label: "Agency API", monthlyBudgetCents: 20_000,
                                   isPaused: false, displayOrder: 0, createdAt: now),
                      APIOrgRecord(id: UUID(), vendor: .openAI, vendorOrgID: nil, label: "Lab", monthlyBudgetCents: nil,
                                   isPaused: false, displayOrder: 1, createdAt: now)],
            onSetPopoverLayout: { _ in }, onSetSortByWeeklyReset: { _ in }, onSetShowInUseInMenuBar: { _ in },
            onSetMenuBarWindow: { _, _ in }, onSetMenuBarDisplaysRemaining: { _ in }
        )
        let features = FeaturesDetailView(settings: model.settings)
        let alerts = AlertsDetailView(
            settings: model.settings, providers: [.claude, .chatGPT, .cursor], accounts: accounts.map(\.account),
            notificationPermission: .denied,
            onSetThresholds: { _, _, _, _ in .default }, onSetCursorSpend: { _, _ in .off },
            onSetDropEnabled: { _, _ in }, onSetNotificationEnabled: { _, _ in },
            onSetResetLeadDays: { _, _ in }, onError: { _ in }
        )
        let warmUp = WarmUpDetailView(
            settings: model.settings, autoStartEnabledCount: 1,
            onSetQuietHours: { _ in }, onAddHoliday: { _ in }, onSetHolidayLabel: { _, _ in },
            onSetHolidayStart: { _, _ in }, onSetHolidayEnd: { _, _ in }, onRemoveHoliday: { _ in },
            onError: { _ in }
        )
        let width = SettingsView.minimumWindowWidth
        for (scheme, suffix) in Self.schemes {
            // Tall enough for every row of the longest pane: horizontal fit is
            // what these check; the window itself scrolls vertically.
            try write(await renderHosted(split(.general, general), width: width, height: 1400, scheme), dir, "settings-general-\(suffix).png")
            try write(await renderHosted(split(.display, display), width: width, height: 2600, scheme), dir, "settings-display-\(suffix).png")
            try write(await renderHosted(split(.features, features), width: width, height: 1600, scheme), dir, "settings-features-\(suffix).png")
            try write(await renderHosted(split(.alerts, alerts), width: width, height: 1500, scheme), dir, "settings-alerts-\(suffix).png")
            try write(await renderHosted(split(.warmUp, warmUp), width: width, height: 1100, scheme), dir, "settings-warmup-\(suffix).png")
            try write(await renderHosted(split(.account(claude.id), account(claude)), width: width, height: 1300, scheme), dir, "settings-account-inuse-\(suffix).png")
            try write(await renderHosted(split(.account(client.id), account(client)), width: width, height: 1300, scheme), dir, "settings-account-lastused-\(suffix).png")
            try write(await renderHosted(split(.account(paused.id), account(paused)), width: width, height: 1300, scheme), dir, "settings-account-paused-\(suffix).png")
            try write(await renderHosted(split(.account(cursor.id), account(cursor)), width: width, height: 1000, scheme), dir, "settings-account-cursor-\(suffix).png")
            // The real window at its minimum size, opening pane.
            let window = SettingsView(
                model: model, launchAtLogin: launchAtLogin, appearance: appearance, history: model.history,
                onAddAccount: {}, onOpenSignIn: { _ in }, onOpenSetupGuide: {}
            )
            try write(await renderHosted(window, width: width, height: 470, scheme), dir, "settings-window-min-\(suffix).png")
        }
        fixture.removeFiles()
    }

    // MARK: Stale help

    /// The "Needs attention" banner for every cause, alone and on the
    /// account's page (at the detail pane's width in the minimum window).
    func testAttentionBanner() async throws {
        let dir = try directory
        let old: TimeInterval = 3 * 3600
        func problem(_ label: String, _ provider: Provider, _ state: AccountViewState, age: TimeInterval?) -> AccountPresentation {
            let base = presentation(label, provider, fiveHour: 0.4, weekly: 0.3, spentCents: provider == .cursor ? 12_345 : nil, state: state)
            let snapshot: UsageSnapshot? = age.map { age in
                UsageSnapshot(
                    accountID: base.id, fetchedAt: now.addingTimeInterval(-age),
                    fiveHour: base.snapshot?.fiveHour, weekly: base.snapshot?.weekly,
                    cursorSpend: base.snapshot?.cursorSpend
                )
            }
            return AccountPresentation(account: base.account, snapshot: snapshot, state: state)
        }
        let cases: [AccountPresentation] = [
            problem("Team", .cursor, .stale(lastError: .transport), age: old),
            problem("Work", .claude, .reauthenticationRequired, age: 600),
            problem("Personal", .claude, .current, age: old),
            problem("Client", .chatGPT, .rateLimited(retryAt: now.addingTimeInterval(40 * 60)), age: 600),
            problem("20x", .chatGPT, .integrationChanged, age: 600),
            problem("5x", .chatGPT, .unavailable, age: nil),
            problem("Max", .claude, .stale(lastError: .server(statusCode: 503)), age: old),
            problem("Plus", .chatGPT, .stale(lastError: .offline), age: old),
        ]
        let banners = VStack(alignment: .leading, spacing: 12) {
            ForEach(cases) { presentation in
                if let guidance = AttentionGuidance.make(presentation: presentation, now: self.now) {
                    AttentionBannerView(guidance: guidance, onAction: { _ in })
                }
            }
        }
        .padding(16)
        .frame(width: SettingsView.minimumWindowWidth - SettingsSidebar.idealColumnWidth)
        .background(Theme.ink)
        for (scheme, suffix) in Self.schemes {
            try write(render(banners, scheme), dir, "attention-banners-\(suffix).png")
            let page = AccountDetailView(
                presentation: cases[0], now: now,
                onRename: { _ in }, onRenameError: { _ in }, onReauthenticate: {}, onRemove: {},
                onSetAutoStart: { _ in }, onSetBillingRenewalDay: { _ in }, onSetPlan: { _ in },
                onSetPaused: { _ in }, onDebugSend: {}
            )
            try write(
                await renderHosted(page, width: SettingsView.minimumWindowWidth - SettingsSidebar.idealColumnWidth, height: 900, scheme),
                dir, "attention-account-page-\(suffix).png"
            )
        }
    }

    /// The popover header's hover card: one account, five (four lines and
    /// "and 1 more"), and OFFLINE.
    func testFreshnessHelpCard() throws {
        let dir = try directory
        let old: TimeInterval = 3 * 3600
        func aged(_ p: AccountPresentation, _ age: TimeInterval) -> AccountPresentation {
            let snapshot = UsageSnapshot(
                accountID: p.id, fetchedAt: now.addingTimeInterval(-age),
                fiveHour: p.snapshot?.fiveHour, weekly: p.snapshot?.weekly, cursorSpend: p.snapshot?.cursorSpend
            )
            return AccountPresentation(account: p.account, snapshot: snapshot, state: p.state)
        }
        let one: [AccountPresentation] = [
            presentation("Work", .claude, fiveHour: 0.4, weekly: 0.3),
            aged(presentation("Team", .cursor, spentCents: 12_345, state: .stale(lastError: .transport)), old),
        ]
        let five: [AccountPresentation] = [
            aged(presentation("Personal", .claude, fiveHour: 0.4, weekly: 0.3), old),
            presentation("Work", .claude, fiveHour: 0.4, weekly: 0.3, state: .reauthenticationRequired),
            presentation("Client", .chatGPT, weekly: 0.5, state: .rateLimited(retryAt: now.addingTimeInterval(2400))),
            presentation("20x", .chatGPT, weekly: 0.5, state: .integrationChanged),
            aged(presentation("Team", .cursor, spentCents: 12_345, state: .stale(lastError: .transport)), old),
        ]
        let offline: [AccountPresentation] = [
            aged(presentation("Work", .claude, fiveHour: 0.4, weekly: 0.3), old),
            aged(presentation("Client", .chatGPT, weekly: 0.5, state: .stale(lastError: .offline)), old),
        ]
        for (scheme, suffix) in Self.schemes {
            try write(render(popover(one, layout: .standard, showsFreshnessHelp: true), scheme), dir, "freshness-help-one-\(suffix).png")
            try write(render(popover(five, layout: .standard, showsFreshnessHelp: true), scheme), dir, "freshness-help-five-\(suffix).png")
            try write(render(popover(offline, layout: .standard, showsFreshnessHelp: true), scheme), dir, "freshness-help-offline-\(suffix).png")
        }
    }

    /// Not gated: the banner's title and its primary button are actually
    /// drawn, for every cause, in the run's language (text recognition, as
    /// for the billing-cycle captions).
    func testAttentionBannerTextIsDrawn() throws {
        AppFonts.register(in: .main)
        let old: TimeInterval = 3 * 3600
        let cases: [(String, AccountViewState, TimeInterval?)] = [
            ("sign-in", .reauthenticationRequired, 600),
            ("page", .stale(lastError: .transport), old),
            ("server", .stale(lastError: .server(statusCode: 503)), old),
            ("connection", .stale(lastError: .offline), old),
            ("aged", .current, old),
            ("rate", .rateLimited(retryAt: now.addingTimeInterval(2400)), 600),
            ("changed", .integrationChanged, 600),
            ("unavailable", .unavailable, nil),
        ]
        for (name, state, age) in cases {
            let id = UUID()
            let account = AccountRecord(
                id: id, provider: .chatGPT, label: "Client", webProfileID: UUID(), displayOrder: 0,
                createdAt: now.addingTimeInterval(-40 * 86_400)
            )
            let snapshot: UsageSnapshot? = age.map {
                UsageSnapshot(accountID: id, fetchedAt: now.addingTimeInterval(-$0), fiveHour: nil, weekly: nil)
            }
            let presentation = AccountPresentation(account: account, snapshot: snapshot, state: state)
            let guidance = try XCTUnwrap(AttentionGuidance.make(presentation: presentation, now: now), name)
            let lines = try recognizedLines(AttentionBannerView(guidance: guidance, onAction: { _ in }), width: 450)
            let drawn = Self.letters(lines.joined(separator: " "))
            XCTAssertTrue(drawn.contains(Self.letters(guidance.title)), "\(name): title “\(guidance.title)” not drawn; read: \(lines)")
            if let primary = guidance.actions.first {
                let title: String = primary.title()
                // Its own line; one misread glyph is tolerated (small bold
                // mono on gold: "now" has read as "nom").
                let wanted = Self.letters(title)
                let found: Bool = drawn.contains(wanted)
                    || lines.contains { Self.editDistance(Self.letters($0), wanted) <= 1 }
                XCTAssertTrue(found, "\(name): button “\(title)” not drawn; read: \(lines)")
            }
        }
    }

    /// Not gated: the hover card hangs below the header row and inside the
    /// popover, with one account and with five (the tallest card).
    func testFreshnessHelpCardLayout() async throws {
        let old: TimeInterval = 3 * 3600
        func aged(_ p: AccountPresentation) -> AccountPresentation {
            let snapshot = UsageSnapshot(
                accountID: p.id, fetchedAt: now.addingTimeInterval(-old),
                fiveHour: p.snapshot?.fiveHour, weekly: p.snapshot?.weekly, cursorSpend: p.snapshot?.cursorSpend
            )
            return AccountPresentation(account: p.account, snapshot: snapshot, state: p.state)
        }
        let one: [AccountPresentation] = [
            aged(presentation("Team", .cursor, spentCents: 12_345, state: .stale(lastError: .transport))),
        ]
        let five: [AccountPresentation] = [
            aged(presentation("Personal", .claude, fiveHour: 0.4, weekly: 0.3)),
            presentation("Work", .claude, fiveHour: 0.4, weekly: 0.3, state: .reauthenticationRequired),
            presentation("Client", .chatGPT, weekly: 0.5, state: .rateLimited(retryAt: now.addingTimeInterval(2400))),
            presentation("20x", .chatGPT, weekly: 0.5, state: .integrationChanged),
            aged(presentation("Team", .cursor, spentCents: 12_345, state: .stale(lastError: .transport))),
        ]
        for (name, accounts) in [("one", one), ("five", five)] {
            let probe = PopoverLayoutProbe()
            _ = try await renderHosted(
                popover(accounts, layout: .standard, showsFreshnessHelp: true, layoutProbe: probe),
                width: 540, height: 900, .dark
            )
            let card = probe.freshnessHelp
            let header = probe.headerRow
            let popover = probe.popover
            XCTAssertFalse(card.isEmpty, "\(name): the card is drawn")
            XCTAssertFalse(header.isEmpty, "\(name): the header row is measured")
            // Global (flipped) coordinates: y grows downwards.
            XCTAssertGreaterThanOrEqual(card.minY, header.maxY, "\(name): card \(card) below header row \(header)")
            XCTAssertTrue(popover.contains(card), "\(name): card \(card) inside popover \(popover)")
        }
    }

    /// Every banner the popover can carry above its list, in the run's
    /// language: profile cleanup, the sign-in quit pause, a warm-up hold,
    /// notifications blocked, an error (`AccountCommitError`'s own copy).
    private func banners() throws -> (cleanup: String, signInPause: String, warmUp: WarmUpBanner, error: String) {
        // Warm-up on, weekly allowance spent: the hold banner.
        let id = UUID()
        let account = AccountRecord(
            id: id, provider: .claude, label: "AI", webProfileID: UUID(),
            displayOrder: 0, createdAt: .distantPast, autoStartFiveHour: true,
            keepAliveConversationID: nil, lastAutoStartedAt: nil, isPaused: false
        )
        let held = AccountPresentation(
            account: account,
            snapshot: UsageSnapshot(accountID: id, fetchedAt: now.addingTimeInterval(-60),
                                    fiveHour: UsageWindow(kind: .fiveHour, remainingFraction: 1, resetsAt: nil),
                                    weekly: UsageWindow(kind: .weekly, remainingFraction: 0, resetsAt: now.addingTimeInterval(6 * 3600))),
            state: .current
        )
        let warmUp = try XCTUnwrap(WarmUpBannerModel.banner(presentations: [held], failures: [:], schedule: .allowAll, now: now))
        return (ProfileCleanupCopy.pending, ProfileCleanupCopy.blockingQuitOnSignIn, warmUp,
                AccountCommitError.rollbackFailed.localizedDescription)
    }

    /// Not gated: what the popover measures as its chrome — every row that
    /// is not the scrolling list — is exactly its height less the list's,
    /// plain, at its fullest without banners, and with every banner
    /// expanded, in the run's language.
    func testTheMeasuredChromeIsEverythingButTheList() async throws {
        let accounts = sampleAccounts()
        let banners = try banners()
        let configurations: [(String, (PopoverLayoutProbe) -> MenuBarView)] = [
            ("plain", { self.popover(accounts, layout: .standard, layoutProbe: $0) }),
            ("fullest", { self.popover(accounts, layout: .standard, advice: self.switchAdvice(accounts), layoutProbe: $0,
                                       keepAwake: .manual(until: self.now.addingTimeInterval(3_600)), dropSnoozed: true) }),
            ("banners", { self.popover(accounts, layout: .standard, advice: self.switchAdvice(accounts), problem: .blocked,
                                       layoutProbe: $0, keepAwake: .manual(until: self.now.addingTimeInterval(3_600)),
                                       dropSnoozed: true, cleanup: banners.cleanup, signInPause: banners.signInPause,
                                       warmUp: banners.warmUp, error: banners.error, bannersExpanded: true) }),
        ]
        for (name, view) in configurations {
            let probe = PopoverLayoutProbe()
            _ = try await renderHosted(view(probe).environment(\.popoverAvailableHeight, 10_000), width: 540, height: 2_400, .dark)
            XCTAssertFalse(probe.list.isEmpty, "\(name): the list is measured")
            XCTAssertGreaterThan(probe.chrome, 0, "\(name): the chrome is measured")
            XCTAssertEqual(probe.chrome, probe.popover.height - probe.list.height, accuracy: 0.5,
                           "\(name): popover \(probe.popover.height), list \(probe.list.height)")
        }
    }

    /// Not gated: a list that nearly fills the popover's room, then every
    /// banner on top of it — some expanded — in the run's language: the
    /// list gives way and the popover still fits its room.
    func testANearlyFullListWithBannersStillFitsTheRoom() async throws {
        let accounts = sampleAccounts()
        let banners = try banners()
        let plain = PopoverLayoutProbe()
        _ = try await renderHosted(popover(accounts, layout: .standard, layoutProbe: plain)
                                       .environment(\.popoverAvailableHeight, 10_000), width: 540, height: 2_400, .dark)
        // Ten points to spare without banners.
        let room: CGFloat = plain.popover.height + 10
        let crowded = PopoverLayoutProbe()
        let view = popover(accounts, layout: .standard, advice: switchAdvice(accounts), problem: .blocked, layoutProbe: crowded,
                           keepAwake: .manual(until: now.addingTimeInterval(3_600)), dropSnoozed: true,
                           cleanup: banners.cleanup, signInPause: banners.signInPause, warmUp: banners.warmUp,
                           error: banners.error, bannersExpanded: true)
        _ = try await renderHosted(view.environment(\.popoverAvailableHeight, room), width: 540, height: 2_400, .dark)
        XCTAssertGreaterThan(crowded.chrome, plain.chrome + 100, "the banners are drawn")
        XCTAssertLessThan(crowded.list.height, plain.list.height, "the list gives way")
        XCTAssertLessThanOrEqual(crowded.popover.height, room + 0.5,
                                 "popover \(crowded.popover.height), chrome \(crowded.chrome), list \(crowded.list.height)")
    }

    // MARK: History

    func testHistory() async throws {
        let dir = try directory
        let fixture = try await makeModel(history: true)
        for (scheme, suffix) in Self.schemes {
            try write(await renderHosted(HistoryView(model: fixture.model), width: 680, height: 480, scheme, settle: 2.5),
                      dir, "history-patterns-\(suffix).png")
            // Six cards, one per billing state (see `recordHistory`).
            try write(await renderHosted(BillingCycleView(model: fixture.model).background(Theme.ink), width: 680, height: 1250, scheme, settle: 3),
                      dir, "history-billing-\(suffix).png")
        }
        fixture.removeFiles()
    }

    /// The Billing-cycle cards in both framings at the History window's
    /// minimum width (680 pt): v2 rolling (weekly, 5h), v2 fixed with the
    /// widest caption, a v2 Fable line, and the legacy 1.4.0 framing.
    func testBillingCycleCards() async throws {
        let dir = try directory
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let cycle = BillingCycle.current(renewalDay: 14, now: now, calendar: calendar)
        func summary(
            _ kind: UsageWindowKind, _ family: WindowFamily, _ value: Double, legacy: Bool = false
        ) -> CycleUtilizationSummary {
            CycleUtilizationSummary(
                windowKind: kind, family: family, capacityUtilization: value, isLegacyLowerBound: legacy,
                consumedAllowances: 1.46, daysUsed: 21, atCapDays: 11, observedHours: 312, elapsedHours: 330,
                observedSeconds: 312.4 * 3600, elapsedSeconds: 330 * 3600
            )
        }
        func card(_ label: String, _ provider: Provider, _ s: CycleUtilizationSummary, fable: FableSecondary? = nil) -> BillingCycleCard {
            .tracked(id: UUID(), label: label, provider: provider, cycle: cycle, summary: s, fable: fable)
        }
        let cards: [BillingCycleCard] = [
            card("Client", .claude, summary(.weekly, .rolling, 0.62),
                 fable: FableSecondary(label: "Fable", summary: summary(.modelWeekly, .rolling, 0.31))),
            card("Personal", .claude, summary(.fiveHour, .rolling, 0.47)),
            card("20x", .chatGPT, summary(.weekly, .fixed, 0.88)),
            card("5x", .chatGPT, summary(.fiveHour, .fixed, 0.35)),
            card("Legacy", .claude, summary(.weekly, .rolling, 0.424, legacy: true),
                 fable: FableSecondary(label: "Fable", summary: summary(.modelWeekly, .rolling, 0.2, legacy: true))),
        ]
        let list = VStack(alignment: .leading, spacing: 12) {
            ForEach(cards) { BillingCycleCardView(card: $0) }
        }
        .padding(16)
        .frame(width: 680, alignment: .topLeading)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.ink)
        for (scheme, suffix) in Self.schemes {
            try write(await renderHosted(list, width: 680, height: 1000, scheme), dir, "history-billing-cards-\(suffix).png")
        }
    }

    /// Not gated: the caption under each figure is actually
    /// drawn. Each card state with a figure (v2 rolling, v2 fixed, legacy) is
    /// rendered at the History window's minimum width and read back with
    /// on-device text recognition; the caption (drawn uppercase) must be
    /// found. The copy itself is pinned line by line in
    /// `HistoryCopyLocalizationTests.testCardTextForEveryStateInEveryLanguage`
    /// — the view draws exactly `BillingCycleCopy.cardText`. Runs in every
    /// language suite, in the run's language.
    func testBillingCycleCardCaptionsAreDrawn() async throws {
        AppFonts.register(in: .main)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let cycle = BillingCycle.current(renewalDay: 14, now: now, calendar: calendar)
        func summary(_ family: WindowFamily, _ value: Double, legacy: Bool = false,
                     kind: UsageWindowKind = .weekly) -> CycleUtilizationSummary {
            CycleUtilizationSummary(
                windowKind: kind, family: family, capacityUtilization: value, isLegacyLowerBound: legacy,
                consumedAllowances: 1.46, daysUsed: 21, atCapDays: 11, observedHours: 312, elapsedHours: 330,
                observedSeconds: 312 * 3600, elapsedSeconds: 330 * 3600
            )
        }
        let cards: [(String, BillingCycleCard)] = [
            ("v2 rolling", .tracked(id: UUID(), label: "Client", provider: .claude, cycle: cycle,
                                    summary: summary(.rolling, 0.62),
                                    fable: FableSecondary(label: "Fable", summary: summary(.rolling, 0.31, kind: .modelWeekly)))),
            ("v2 fixed", .tracked(id: UUID(), label: "20x", provider: .chatGPT, cycle: cycle,
                                  summary: summary(.fixed, 0.88, kind: .fiveHour), fable: nil)),
            ("legacy", .tracked(id: UUID(), label: "Legacy", provider: .claude, cycle: cycle,
                                summary: summary(.rolling, 0.424, legacy: true), fable: nil)),
        ]
        for (name, card) in cards {
            guard case let .figure(_, caption, _, _) = BillingCycleCopy.cardText(card).body else {
                return XCTFail("\(name): expected a figure")
            }
            let lines = try recognizedLines(BillingCycleCardView(card: card), width: 680)
            let wanted = Self.letters(caption)
            XCTAssertFalse(wanted.isEmpty, name)
            // Its own line: the v2 Fable line repeats the rolling caption.
            XCTAssertTrue(lines.contains { Self.letters($0) == wanted },
                          "\(name): caption “\(caption)” is not drawn; read: \(lines)")
        }
    }

    /// What text recognition read as lines, plus each pair of neighbours
    /// joined: one drawn line with a coloured run (the Cursor trend line's
    /// orange "+38%") can come back as two observations.
    private static func linesAndAdjacentPairs(_ lines: [String]) -> [String] {
        lines + zip(lines, lines.dropFirst()).map { "\($0) \($1)" }
    }

    /// Letters and digits only, uppercased, accents folded: text recognition
    /// may read the spacing, punctuation and accents of tracked uppercase
    /// text differently.
    private static func letters(_ text: String) -> String {
        var folded: String = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).uppercased()
        // Text recognition reads some Cyrillic letters as their Latin twins.
        for (cyrillic, latin) in zip("АВЕІКМНОРСТХ", "ABEIKMHOPCTX") {
            folded = folded.replacingOccurrences(of: String(cyrillic), with: String(latin))
        }
        return String(folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    /// Levenshtein distance between two strings.
    private static func editDistance(_ a: String, _ b: String) -> Int {
        let x = Array(a)
        let y = Array(b)
        guard !x.isEmpty else { return y.count }
        guard !y.isEmpty else { return x.count }
        var previous = Array(0...y.count)
        for i in 1...x.count {
            var current = [i] + Array(repeating: 0, count: y.count)
            for j in 1...y.count {
                let substitution: Int = previous[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1)
                current[j] = min(previous[j] + 1, current[j - 1] + 1, substitution)
            }
            previous = current
        }
        return previous[y.count]
    }

    /// Renders `view` at 3× on the dark ink and returns the recognised lines.
    /// `lastPoints`: read only that many points at the bottom (padding
    /// included) — a card's last line alone, where lines above it that start
    /// with the same words would be read as columns.
    private func recognizedLines(_ view: some View, width: CGFloat, lastPoints: CGFloat? = nil) throws -> [String] {
        let content = view
            .frame(width: width)
            .padding(16)
            .background(Theme.ink)
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 3
        var image = try XCTUnwrap(renderer.cgImage)
        if let lastPoints {
            let height = min(image.height, Int(lastPoints * renderer.scale))
            image = try XCTUnwrap(image.cropping(to: CGRect(x: 0, y: image.height - height, width: image.width, height: height)))
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        switch AppLanguage.current {
        case .english, .system: request.recognitionLanguages = ["en-US"]
        case .french: request.recognitionLanguages = ["fr-FR"]
        case .ukrainian: request.recognitionLanguages = ["uk-UA"]
        }
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        var lines: [String] = []
        for observation in request.results ?? [] {
            if let best = observation.topCandidates(1).first { lines.append(best.string) }
        }
        return lines
    }

    // MARK: Cursor spend history

    /// The popover card's width: the 540 pt popover less the list's insets.
    private static let cursorCardWidth: CGFloat = 534

    /// The UTC month `now` falls in — the open Cursor cycle's start.
    private var cursorCycleStart: Date {
        let calendar = CursorSpendHistoryPlanner.utcCalendar
        return calendar.date(from: calendar.dateComponents([.year, .month], from: now))!
    }

    /// Closed cycles before the open one, oldest first.
    private func cursorCycles(_ cents: [Int]) -> [CursorSpendCycle] {
        let calendar = CursorSpendHistoryPlanner.utcCalendar
        var cycles: [CursorSpendCycle] = []
        for (index, value) in cents.enumerated() {
            let start = calendar.date(byAdding: .month, value: index - cents.count, to: cursorCycleStart)!
            let end = calendar.date(byAdding: .month, value: 1, to: start)!
            cycles.append(CursorSpendCycle(periodStart: start, periodEnd: end, spentCents: value, isClosed: true))
        }
        return cycles
    }

    private func cursorPresentation(_ label: String, spentCents: Int) -> AccountPresentation {
        let id = UUID()
        let record = AccountRecord(
            id: id, provider: .cursor, label: label, webProfileID: UUID(), displayOrder: 0,
            createdAt: now.addingTimeInterval(-400 * 86_400)
        )
        let spend = CursorSpend(
            spentCents: spentCents, periodStart: cursorCycleStart,
            resetsAt: now.addingTimeInterval(12 * 86_400 + 4 * 3600), planLabel: "Pro"
        )
        let snapshot = UsageSnapshot(
            accountID: id, fetchedAt: now.addingTimeInterval(-60), fiveHour: nil, weekly: nil, cursorSpend: spend
        )
        return AccountPresentation(account: record, snapshot: snapshot, state: .current)
    }

    /// Six closed cycles averaging $29.80 and $41.20 this cycle (+38%): the
    /// widest "vs average" line. Twelve for History.
    private var cursorSixCycles: [Int] { [2980, 2410, 3410, 2980, 3550, 2550] }
    private var cursorTwelveCycles: [Int] { [1520, 2210, 3890, 2750, 1980, 3120] + cursorSixCycles }

    /// Gated: the Cursor card (bars + the "vs average" line, and the all-$0
    /// form) at the popover's width, and the History section, dark and light.
    func testCursorSpendHistory() async throws {
        let dir = try directory
        let busy = cursorPresentation("Agency Cursor Team", spentCents: 4120)
        let idle = cursorPresentation("Personal", spentCents: 0)
        let cards = VStack(spacing: 0) {
            AccountCardView(presentation: busy, onReauthenticate: {}, now: now, cursorHistory: cursorCycles(cursorSixCycles))
            AccountCardView(presentation: idle, onReauthenticate: {}, now: now, cursorHistory: cursorCycles([0, 0, 0, 0, 0, 0]))
            AccountCardView(presentation: idle, onReauthenticate: {}, now: now, cursorHistory: cursorCycles([1200]))
        }
        .frame(width: Self.cursorCardWidth)
        .background(Theme.ink)
        let history = CursorSpendHistory(cycles: cursorCycles(cursorTwelveCycles), syncedThrough: cursorCycleStart)
        let zeroHistory = CursorSpendHistory(cycles: cursorCycles([0, 0, 0]), syncedThrough: cursorCycleStart)
        let sections = VStack(alignment: .leading, spacing: 22) {
            CursorSpendHistorySection(label: "Agency Cursor Team", history: history, current: busy.snapshot?.cursorSpend)
            CursorSpendHistorySection(label: "Personal", history: zeroHistory, current: idle.snapshot?.cursorSpend)
            CursorSpendHistorySection(label: "New", history: CursorSpendHistory(), current: idle.snapshot?.cursorSpend)
        }
        .padding(16)
        .frame(width: 680, alignment: .topLeading)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.ink)
        for (scheme, suffix) in Self.schemes {
            try write(render(cards, scheme), dir, "cursor-cards-\(suffix).png")
            try write(await renderHosted(sections, width: 680, height: 1060, scheme, settle: 1),
                      dir, "history-cursor-\(suffix).png")
        }
    }

    /// Not gated: the line under the Cursor card is drawn in full on one line
    /// at the popover's card width, and the History table's "so far" row and
    /// column titles are drawn, in the run's language.
    func testCursorSpendHistoryTextIsDrawn() throws {
        AppFonts.register(in: .main)
        let busy = cursorPresentation("Agency Cursor Team", spentCents: 4120)
        let closed = cursorCycles(cursorSixCycles)
        let trend = CursorSpendTrend.card(closed: closed, current: busy.snapshot?.cursorSpend)
        let line = try XCTUnwrap(CursorSpendHistoryCopy.cardLine(trend))
        // The trend line is the card's last: read it alone.
        let lastLine: CGFloat = 52
        let cardLines = try recognizedLines(
            AccountCardView(presentation: busy, onReauthenticate: {}, now: now, cursorHistory: closed),
            width: Self.cursorCardWidth, lastPoints: lastLine
        )
        let wanted = Self.letters(line)
        XCTAssertTrue(Self.linesAndAdjacentPairs(cardLines).contains { Self.editDistance(Self.letters($0), wanted) <= 1 },
                      "card line “\(line)” not drawn in full; read: \(cardLines)")

        let zeroClosed = cursorCycles([0, 0, 0])
        let idle = cursorPresentation("Personal", spentCents: 0)
        let zeroTrend = CursorSpendTrend.card(closed: zeroClosed, current: idle.snapshot?.cursorSpend)
        let zeroLine = try XCTUnwrap(CursorSpendHistoryCopy.cardLine(zeroTrend))
        let zeroLines = try recognizedLines(
            AccountCardView(presentation: idle, onReauthenticate: {}, now: now, cursorHistory: zeroClosed),
            width: Self.cursorCardWidth, lastPoints: lastLine
        )
        XCTAssertTrue(Self.linesAndAdjacentPairs(zeroLines).contains { Self.editDistance(Self.letters($0), Self.letters(zeroLine)) <= 1 },
                      "zero line “\(zeroLine)” not drawn in full; read: \(zeroLines)")

        let history = CursorSpendHistory(cycles: closed, syncedThrough: cursorCycleStart)
        let sectionLines = try recognizedLines(
            CursorSpendHistorySection(label: "Team", history: history, current: busy.snapshot?.cursorSpend),
            width: 648
        )
        let drawn = Self.letters(sectionLines.joined(separator: " "))
        let historyTrend = CursorSpendTrend.history(closed: closed, current: busy.snapshot?.cursorSpend)
        let currentRow = CursorSpendHistoryCopy.rowRange(try XCTUnwrap(historyTrend.currentBar))
        XCTAssertTrue(drawn.contains(Self.letters(currentRow)), "row “\(currentRow)” not drawn; read: \(sectionLines)")
        let titles = CursorSpendHistoryCopy.columnTitles()
        for title in [titles.cycle, titles.spend, titles.versusAverage, CursorSpendHistoryCopy.sectionSubtitle()] {
            XCTAssertTrue(drawn.contains(Self.letters(title)), "“\(title)” not drawn; read: \(sectionLines)")
        }
    }

    // MARK: Onboarding, plan step, About, sign-in

    func testOnboardingSteps() async throws {
        let dir = try directory
        let fixture = try await makeModel(seed: false)
        let launchAtLogin = LaunchAtLoginController(service: SnapshotLaunchAtLoginService())
        func step(_ body: some View) -> some View {
            ScrollView { body.padding(22).frame(maxWidth: .infinity, alignment: .leading) }
                .background(Theme.ink)
                .tint(Theme.gold)
        }
        let plan = AccountRecord(
            id: UUID(), provider: .claude, label: "Personal", webProfileID: UUID(),
            displayOrder: 0, createdAt: now
        )
        for (scheme, suffix) in Self.schemes {
            let wizard = OnboardingView(model: fixture.model, launchAtLogin: launchAtLogin, onOpenSignIn: { _ in }, onFinish: {})
            try write(await renderHosted(wizard, width: 520, height: 480, scheme), dir, "onboarding-welcome-window-\(suffix).png")
            try write(await renderHosted(step(OnboardingWelcomeStep()), width: 520, height: 700, scheme), dir, "onboarding-1-welcome-\(suffix).png")
            try write(await renderHosted(step(OnboardingConnectStep(onSelect: { _ in }, isWaitingForSignIn: true, signInError: nil)), width: 520, height: 700, scheme),
                      dir, "onboarding-2-connect-\(suffix).png")
            try write(await renderHosted(step(OnboardingLaunchAtLoginStep(launchAtLogin: launchAtLogin)), width: 520, height: 600, scheme),
                      dir, "onboarding-3-login-\(suffix).png")
            try write(await renderHosted(step(OnboardingDoneStep(hasAccounts: true)), width: 520, height: 700, scheme), dir, "onboarding-4-done-\(suffix).png")
            try write(await renderHosted(step(OnboardingDoneStep(hasAccounts: false)), width: 520, height: 700, scheme), dir, "onboarding-4-done-empty-\(suffix).png")
            let planStep = PlanStepView(account: plan, onSave: { _, _ in }, onSkip: {})
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.ink)
            try write(await renderHosted(planStep, width: 700, height: 620, scheme), dir, "plan-step-\(suffix).png")
        }
        fixture.removeFiles()
    }

    func testAboutAndSignIn() async throws {
        let dir = try directory
        let fixture = try await makeModel(seed: false)
        let claudeID = try fixture.model.beginSignIn(provider: .claude)
        let gptID = try fixture.model.beginSignIn(provider: .chatGPT)
        let claude = try XCTUnwrap(fixture.model.signInSession(for: claudeID))
        let gpt = try XCTUnwrap(fixture.model.signInSession(for: gptID))
        for (scheme, suffix) in Self.schemes {
            try write(await renderHosted(AboutView(), width: 360, height: 286, scheme), dir, "about-\(suffix).png")
            try write(await renderHosted(SignInSessionView(model: fixture.model, session: claude), width: 700, height: 620, scheme),
                      dir, "signin-claude-\(suffix).png")
            try write(await renderHosted(SignInSessionView(model: fixture.model, session: gpt), width: 700, height: 620, scheme),
                      dir, "signin-chatgpt-\(suffix).png")
            try write(await renderHosted(AddAccountView(model: fixture.model, onOpenSignIn: { _ in }, onDismiss: {}), width: 420, height: 530, scheme),
                      dir, "add-account-\(suffix).png")
        }
        await fixture.model.cancelSignIn(sessionID: claudeID)
        await fixture.model.cancelSignIn(sessionID: gptID)
        fixture.removeFiles()
    }

    // MARK: Fixtures

    private func presentation(
        _ label: String, _ provider: Provider, paused: Bool = false, plan: PlanTier? = nil,
        fiveHour: Double? = nil, weekly: Double? = nil, fable: Double? = nil,
        fiveHourResetsIn: TimeInterval = 2 * 3600 + 5 * 60, weeklyResetsIn: TimeInterval = 3 * 86_400 + 4 * 3600,
        spentCents: Int? = nil, credits: Bool = false, state: AccountViewState = .current
    ) -> AccountPresentation {
        order += 1
        let id = UUID()
        let record = AccountRecord(
            id: id, provider: provider, label: label, webProfileID: UUID(), displayOrder: order,
            createdAt: now.addingTimeInterval(-40 * 86_400), billingRenewalDay: provider == .cursor ? nil : 14,
            isPaused: paused, plan: plan, planSource: plan == nil ? nil : .detected
        )
        return AccountPresentation(
            account: record,
            snapshot: snapshot(id, provider, fiveHour: fiveHour, weekly: weekly, fable: fable,
                               fiveHourResetsIn: fiveHourResetsIn, weeklyResetsIn: weeklyResetsIn,
                               spentCents: spentCents, credits: credits),
            state: state
        )
    }

    private func snapshot(
        _ id: UUID, _ provider: Provider, fiveHour: Double?, weekly: Double?, fable: Double?,
        fiveHourResetsIn: TimeInterval, weeklyResetsIn: TimeInterval, spentCents: Int?, credits: Bool
    ) -> UsageSnapshot {
        let fetched = now.addingTimeInterval(-60)
        let five: UsageWindow? = fiveHour.map {
            UsageWindow(kind: .fiveHour, remainingFraction: 1 - $0, resetsAt: now.addingTimeInterval(fiveHourResetsIn))
        }
        let week: UsageWindow? = weekly.map {
            UsageWindow(kind: .weekly, remainingFraction: 1 - $0, resetsAt: now.addingTimeInterval(weeklyResetsIn))
        }
        let model: UsageWindow? = fable.map {
            UsageWindow(kind: .modelWeekly, remainingFraction: 1 - $0, resetsAt: now.addingTimeInterval(weeklyResetsIn), label: "Fable")
        }
        let spend: CursorSpend? = spentCents.map {
            CursorSpend(spentCents: $0, periodStart: now.addingTimeInterval(-10 * 86_400),
                        resetsAt: now.addingTimeInterval(20 * 86_400), planLabel: "Pro")
        }
        let resetCredits: ResetCredits? = credits ? ResetCredits(
            fetchedAt: fetched,
            items: [ResetCredit(id: "c1", title: nil, count: 2, expiresAt: now.addingTimeInterval(20 * 3600), usableNow: true)],
            complete: true
        ) : nil
        return UsageSnapshot(
            accountID: id, fetchedAt: fetched, fiveHour: five, weekly: week, modelWeekly: model,
            cursorSpend: spend, resetCredits: resetCredits
        )
    }

    private func sampleAccounts() -> [AccountPresentation] {
        [
            presentation("Client", .claude, plan: .claudeUltra, fiveHour: 0.20, weekly: 0.99, fable: 0.40,
                         weeklyResetsIn: 12 * 3600 + 30 * 60, credits: true),
            // Half a second from its reset: still current evidence, and the
            // countdown is already the due state ("maintenant" / "зараз") —
            // deterministic because the views share the pinned `now`.
            presentation("Personal", .claude, plan: .claudePro, fiveHour: 0.70, weekly: 0.15,
                         fiveHourResetsIn: 0.5),
            presentation("Claude", .claude, paused: true, fiveHour: 0.10, weekly: 0.10),
            presentation("20x", .chatGPT, plan: .chatGPTPro20x, weekly: 0.75, weeklyResetsIn: 2 * 86_400 + 2 * 3600),
            presentation("5x", .chatGPT, weekly: 0.0, state: .stale(lastError: .offline)),
            presentation("Work", .claude, fiveHour: 0.40, weekly: 0.30, state: .reauthenticationRequired),
            presentation("Cursor", .cursor, spentCents: 12_345),
        ]
    }

    private func switchAdvice(_ accounts: [AccountPresentation]) -> [SwitchAdvice] {
        let byLabel = Dictionary(uniqueKeysWithValues: accounts.map { ($0.account.label, $0.id) })
        return [
            SwitchAdvice(provider: .claude, fromAccountID: byLabel["Client"]!, fromLabel: "Client",
                         toAccountID: byLabel["Personal"]!, toLabel: "Personal", toHeadroom: 0.85, toBinding: .weekly),
            SwitchAdvice(provider: .chatGPT, fromAccountID: byLabel["20x"]!, fromLabel: "20x",
                         toAccountID: byLabel["5x"]!, toLabel: "5x", toHeadroom: 1.0, toBinding: .weekly),
        ]
    }

    private func popover(
        _ presentations: [AccountPresentation], layout: PopoverLayout, advice: [SwitchAdvice] = [],
        focus: FocusModel? = nil, dropShowing: Bool = false, problem: NotificationAccess.Problem? = nil,
        showsFreshnessHelp: Bool = false, layoutProbe: PopoverLayoutProbe? = nil,
        keepAwake: KeepAwakeStatus = .off, keepAwakeAvailable: Bool = true,
        dropSnoozed: Bool = false, active: [UUID: ActiveUsage] = [:], folds: Bool = false, expanded: Set<UUID> = [],
        cleanup: String? = nil, signInPause: String? = nil, warmUp: WarmUpBanner? = nil, error: String? = nil,
        bannersExpanded: Bool = false
    ) -> MenuBarView {
        MenuBarView(
            presentations: AccountVisibility.visible(presentations),
            isRefreshing: false,
            profileCleanupBanner: cleanup,
            signInQuitPauseBanner: signInPause,
            errorMessage: error,
            warmUpBanner: { _ in warmUp },
            activeAccounts: active,
            pausedCount: presentations.filter(\.account.isPaused).count,
            onOpen: {}, onAddAccount: {}, onRefresh: {}, onSettings: {}, onAbout: {},
            onHistory: {}, onRetryProfileCleanup: {}, onQuit: {}, onReauthenticate: { _ in },
            notificationProblem: problem,
            attentionDropShowing: dropShowing,
            attentionDropSnoozed: dropSnoozed,
            switchAdvice: advice,
            layout: layout,
            keepAwake: keepAwake,
            keepAwakeAvailable: keepAwakeAvailable,
            focusModel: { [focus] date in
                focus ?? FocusModel.make(presentations: [], phases: [:], advice: [],
                                         fableCounts: { _ in false }, now: date)
            },
            pinnedNow: now,
            showsFreshnessHelp: showsFreshnessHelp,
            bannersStartExpanded: bannersExpanded,
            layoutProbe: layoutProbe,
            foldsAccountsNotInUse: folds,
            expandedAccountIDs: expanded
        )
    }

    private struct ModelFixture {
        let directory: URL
        let model: AppModel

        func removeFiles() {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    /// A real `AppModel` over temp stores, seeded with `sampleAccounts()`
    /// (and, with `history`, five days of 5-hour burn per account).
    private func makeModel(seed: Bool = true, history: Bool = false) async throws -> ModelFixture {
        let directory = try makeTempDirectory()
        let accountStore = AccountStore(fileURL: directory.appending(path: "accounts.json"))
        let snapshotStore = UsageSnapshotStore(fileURL: directory.appending(path: "snapshots.json"))
        let historyStore = UsageHistoryStore(
            rootDirectory: directory.appending(path: "history", directoryHint: .isDirectory)
        )
        let seeded: [AccountPresentation] = seed ? sampleAccounts() : []
        // With history, the billing cycle starts a few days back whatever the
        // run date, so every card state below is reachable.
        let renewalDay: Int = historyRenewalDay()
        for presentation in seeded {
            var account = presentation.account
            if history, account.provider != .cursor {
                account.billingRenewalDay = renewalDay
            }
            try await accountStore.add(account)
            if let snapshot = presentation.snapshot {
                try await snapshotStore.save(snapshot)
            }
            if history, account.provider != .cursor {
                recordHistory(account, into: historyStore)
            }
        }
        let model = AppModel(
            accountStore: accountStore,
            snapshotStore: snapshotStore,
            pendingProfileDeletionStore: PendingProfileDeletionStore(
                fileURL: directory.appending(path: "pending-profile-deletions.json")
            ),
            historyStore: historyStore,
            appSettings: AppSettings(fileURL: directory.appending(path: "app-settings.json")),
            alertStateStore: AlertStateStore(fileURL: directory.appending(path: "alert-state.json")),
            profileManager: AlertsWebProfileManagerSpy(),
            adapterRegistry: ProviderAdapterRegistry(adapters: [
                AlertsProviderAdapterSpy(provider: .claude),
                AlertsProviderAdapterSpy(provider: .chatGPT),
                AlertsProviderAdapterSpy(provider: .cursor),
            ])
        )
        // Let the presentations pipeline publish.
        try await Task.sleep(for: .milliseconds(200))
        return ModelFixture(directory: directory, model: model)
    }

    /// A renewal day at least four days back (and ≤ 28, so no month clamps
    /// it): the cycle then has ≥ 96 elapsed hours on any run date.
    private func historyRenewalDay() -> Int {
        let calendar = Calendar.current
        var back = 4
        while true {
            let day: Int = calendar.component(.day, from: now.addingTimeInterval(-Double(back) * 86_400))
            if day <= 28 { return day }
            back += 1
        }
    }

    /// Real history shapes, one billing-card state per account (by label):
    /// - Client, Work (Claude): polled every 10 min for the last 50 h — v2
    ///   rolling figures ("average weekly load"; Client's Fable line too).
    /// - Personal (Claude): hourly since the cycle start — too sparse for v2
    ///   (every interval is over the gap limit), so the legacy "≥ N%".
    /// - 20x (ChatGPT): hourly since the cycle start, the weekly meter
    ///   refilling every 48 h — v2 fixed ("average peak per week").
    /// - Claude (paused), 5x (ChatGPT): hourly for the last 24 h only —
    ///   "Not enough data yet".
    private func recordHistory(_ account: AccountRecord, into store: UsageHistoryStore) {
        var calendar = Calendar.current
        calendar.timeZone = .current
        let cycleStart: Date = BillingCycle.current(
            renewalDay: account.billingRenewalDay ?? 1, now: now, calendar: calendar
        ).start
        let sinceStart: TimeInterval = now.timeIntervalSince(cycleStart)
        let span: TimeInterval
        let step: TimeInterval
        switch account.label {
        case "Client", "Work":
            span = 50 * 3600
            step = 600
        case "Personal", "20x":
            span = sinceStart - 60
            step = 3600
        default:
            span = 24 * 3600
            step = 3600
        }
        let count = Int(span / step)
        for index in 0...count {
            let at: Date = now.addingTimeInterval(-span + Double(index) * step - 30)
            let hours: Double = at.timeIntervalSince(cycleStart) / 3600
            // 5-hour sawtooth, refilled every 5 h.
            let fivePhase: Double = hours.truncatingRemainder(dividingBy: 5)
            let fiveRemaining: Double = 1.0 - fivePhase * 0.17
            let fiveResets: Date = at.addingTimeInterval((5 - fivePhase) * 3600)
            let weekly: UsageWindow
            if account.provider == .chatGPT {
                // Fixed weekly meter: climbs to ~80% over 48 h, then refills.
                let phase: Double = hours.truncatingRemainder(dividingBy: 48)
                weekly = UsageWindow(kind: .weekly, remainingFraction: 1.0 - phase / 48 * 0.8,
                                     resetsAt: at.addingTimeInterval((48 - phase) * 3600))
            } else {
                // Rolling weekly load swinging around 45%.
                let load: Double = 0.45 + 0.15 * sin(hours / 9)
                weekly = UsageWindow(kind: .weekly, remainingFraction: 1.0 - load,
                                     resetsAt: at.addingTimeInterval(2 * 86_400))
            }
            let fable: UsageWindow? = account.label == "Client"
                ? UsageWindow(kind: .modelWeekly, remainingFraction: 0.7 - 0.05 * sin(hours / 7),
                              resetsAt: at.addingTimeInterval(2 * 86_400), label: "Fable")
                : nil
            store.record(
                account: account,
                snapshot: UsageSnapshot(
                    accountID: account.id, fetchedAt: at,
                    fiveHour: account.provider == .claude
                        ? UsageWindow(kind: .fiveHour, remainingFraction: fiveRemaining, resetsAt: fiveResets)
                        : nil,
                    weekly: weekly,
                    modelWeekly: fable
                )
            )
        }
    }

    // MARK: API spend

    /// The API spend surfaces: drop rows (lower-bound over-budget
    /// and a warning), the popover's API group, the org pane, the add and
    /// replace sheets, and the Alerts pane's API budgets row.
    func testAPISpend() async throws {
        let dir = try directory
        let api = try await makeAPISpendModel()
        defer { api.remove() }
        let model = api.model
        let nextMonth = UTCMonth(containing: now).nextStart

        let drop = AttentionDropModelObject()
        drop.rows = [
            AttentionRow(owner: .apiOrg(api.anthropicID), accountLabel: "Agency API", source: .api(.anthropic),
                         subject: .apiBudget, tier: .critical, usedPercent: 112, spentCents: 67_218,
                         thresholdPercent: 90, thresholdCents: nil, resetsAt: nextMonth, resetCount: nil,
                         resetCreditIDs: [], budgetCents: 60_000, isLowerBound: true),
            AttentionRow(owner: .apiOrg(api.openAIID), accountLabel: "Personal", source: .api(.openAI),
                         subject: .apiBudget, tier: .warning, usedPercent: 81, spentCents: 8_137,
                         thresholdPercent: 75, thresholdCents: nil, resetsAt: nextMonth, resetCount: nil,
                         resetCreditIDs: [], budgetCents: 10_000, isLowerBound: false),
        ]
        drop.now = now

        let fixture = try await makeModel()
        defer { fixture.removeFiles() }
        let accounts = fixture.model.presentations
        func split(_ selection: SettingsSelection, _ detail: some View) -> some View {
            NavigationSplitView {
                SettingsSidebar(
                    presentations: accounts, activeUsage: [:], selection: .constant(selection),
                    canReorder: true, onMove: { _, _ in }, onAddAccount: {}, apiSpend: model
                )
                .navigationSplitViewColumnWidth(
                    min: SettingsSidebar.minColumnWidth,
                    ideal: SettingsSidebar.idealColumnWidth,
                    max: SettingsSidebar.maxColumnWidth
                )
            } detail: {
                detail
            }
            .tint(Theme.gold)
            .background(Theme.ink)
        }
        let alerts = AlertsDetailView(
            settings: fixture.model.settings, providers: [.claude], notificationPermission: .denied,
            onSetThresholds: { _, _, _, _ in .default }, onSetCursorSpend: { _, _ in .off },
            onSetDropEnabled: { _, _ in }, onSetNotificationEnabled: { _, _ in },
            onSetResetLeadDays: { _, _ in }, onError: { _ in }, apiSpend: model
        )
        // A single saved order: an API account first, subscriptions mixed across providers, the other API account last.
        let orderedAccounts = sampleAccounts()
        let accountsForOrder = AccountVisibility.visible(orderedAccounts)
        var mixed: [SidebarAccountOrder.Item] = [.api(api.anthropicID)]
        mixed += accountsForOrder.reversed().map { .subscription($0.account.id) }
        mixed.append(.api(api.openAIID))
        model.setSidebarOrder(mixed)
        let width = SettingsView.minimumWindowWidth
        for (scheme, suffix) in Self.schemes {
            try write(await renderHosted(popover(orderedAccounts, layout: .standard).withAPISpend(model), width: 540, height: 1700, scheme),
                      dir, "popover-api-ordered-\(suffix).png")
            // The ✕ is holding the drop back: the banner offers "Show now".
            var snoozed = popover(orderedAccounts, layout: .standard)
            snoozed.attentionDropSnoozed = true
            try write(render(snoozed.frame(width: 540).background(Theme.ink), scheme), dir, "popover-drop-snoozed-\(suffix).png")
            try write(render(AttentionDropView(model: drop).frame(width: AttentionDropPanel.width), scheme),
                      dir, "drop-api-\(suffix).png")
            let group = APISpendGroupView(model: model, now: now).frame(width: 540).background(Theme.ink)
            try write(await renderHosted(group, width: 540, height: 420, scheme), dir, "popover-api-\(suffix).png")
            try write(await renderHosted(split(.apiOrg(api.anthropicID), APIOrgDetailView(model: model, orgID: api.anthropicID)),
                                         width: width, height: 1000, scheme), dir, "settings-api-anthropic-\(suffix).png")
            try write(await renderHosted(split(.apiOrg(api.openAIID), APIOrgDetailView(model: model, orgID: api.openAIID)),
                                         width: width, height: 1000, scheme), dir, "settings-api-openai-\(suffix).png")
            try write(await renderHosted(split(.alerts, alerts), width: width, height: 900, scheme), dir, "settings-alerts-api-\(suffix).png")
            try write(await renderHosted(AddAPIOrgSheet(model: model, onDone: {}), width: 480, height: 420, scheme),
                      dir, "settings-api-add-\(suffix).png")
            try write(await renderHosted(AddAPIOrgSheet(model: model, initialChoice: .adminKey(.anthropic), onDone: {}), width: 480, height: 420, scheme),
                      dir, "settings-api-add-key-\(suffix).png")
            try write(await renderHosted(AddAPIOrgSheet(model: model, initialChoice: .signIn(.typeSafe), onDone: {}), width: 480, height: 300, scheme),
                      dir, "settings-api-add-typesafe-\(suffix).png")
            try write(await renderHosted(ReplaceAPIKeySheet(model: model, orgID: api.anthropicID, onDone: {}), width: 440, height: 260, scheme),
                      dir, "settings-api-replace-\(suffix).png")
        }
    }

    private struct APISpendFixture {
        let model: APISpendModel
        let anthropicID: UUID
        let openAIID: UUID
        let directory: URL
        func remove() { try? FileManager.default.removeItem(at: directory) }
    }

    /// Two orgs: Anthropic over budget with Priority usage (lower bounds, a
    /// per-model table, other charges), OpenAI under budget with line items.
    private func makeAPISpendModel() async throws -> APISpendFixture {
        let dir = FileManager.default.temporaryDirectory.appending(path: "api-l10n-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(#"{"usageAlertsEnabled":true}"#.utf8).write(to: dir.appending(path: "app-settings.json"))
        let settings = AppSettings(fileURL: dir.appending(path: "app-settings.json"))
        try await settings.load()
        let anthropicID = UUID(), openAIID = UUID()
        var state = APISpendState()
        state.orgs = [
            APIOrgRecord(id: anthropicID, vendor: .anthropic, vendorOrgID: "org-a", label: "Agency API",
                         monthlyBudgetCents: 60_000, isPaused: false, displayOrder: 0, createdAt: now),
            APIOrgRecord(id: openAIID, vendor: .openAI, vendorOrgID: "org-o", label: "Personal",
                         monthlyBudgetCents: 10_000, isPaused: false, displayOrder: 1, createdAt: now),
        ]
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(state).write(to: dir.appending(path: "api-spend.json"))
        let keys = InMemoryAPIKeyStore()
        keys.seed("sk-ant-admin01-SENTINELSENTINEL", for: anthropicID)
        keys.seed("sk-admin-SENTINELSENTINEL", for: openAIID)
        let fixedNow = now
        let model = APISpendModel(
            dependencies: .init(
                clients: [.anthropic: FakeSpendClient(vendor: .anthropic), .openAI: FakeSpendClient(vendor: .openAI)],
                keyStore: keys,
                persistence: APISpendPersistence(stateURL: dir.appending(path: "api-spend.json"),
                                                 snapshotsURL: dir.appending(path: "api-spend-snapshots.json")),
                now: { fixedNow }, sleep: { _ in try await Task.sleep(for: .seconds(3_600)) },
                lowPowerMode: { false }, jitter: { 0 }, autoPoll: false
            ),
            settings: settings
        )
        await model.start()
        let month = UTCMonth(containing: now)
        let today = UTCDay.start(of: now)
        func days(_ cents: [Int]) -> [DayCost] {
            cents.enumerated().compactMap { index, value in
                let day = month.start.addingTimeInterval(Double(index) * 86_400)
                return day <= today ? DayCost(dayStart: day, cents: Decimal(value)) : nil
            }
        }
        let anthropicDays = days([1_820, 2_410, 3_050, 2_200, 900, 400, 3_300, 2_950, 3_100, 2_870, 2_640, 1_100, 600,
                                  3_420, 3_080, 2_990, 2_760, 2_540, 980, 520, 3_610, 3_200, 2_840, 2_690, 2_470, 1_050, 1_328])
        let modelTokens = ModelTokens(model: "claude-opus-4-1", input: 4_812_000, cacheWrite: 1_203_000, cacheRead: 38_400_000, output: 912_000)
        model.injectSnapshotForTesting(anthropicID, APISpendSnapshot(
            cost: APICostReport(month: month, fetchedAt: now, refreshStartedAt: now, days: anthropicDays,
                                byModel: [ModelCost(model: "claude-opus-4-1", cents: 51_020), ModelCost(model: "claude-sonnet-4-5", cents: 14_860)],
                                otherCharges: [DescriptionCost(description: "web_search", cents: 1_338)], byLineItem: []),
            tokens: APITokenReport(month: month, fetchedAt: now, refreshStartedAt: now, byModel: [modelTokens],
                                   hasPriorityTierUsage: true),
            priorityPresentMonth: month
        ))
        model.injectSnapshotForTesting(openAIID, APISpendSnapshot(
            cost: APICostReport(month: month, fetchedAt: now, refreshStartedAt: now,
                                days: days([310, 280, 350, 290, 120, 90, 330, 300, 340, 310, 290, 140, 80, 360, 320, 300,
                                            290, 280, 110, 70, 380, 330, 300, 290, 270, 120, 377]),
                                byModel: [], otherCharges: [],
                                byLineItem: [LineItemCost(lineItem: "gpt-5, input", cents: 5_230), LineItemCost(lineItem: "gpt-5, output", cents: 2_907)]),
            tokens: nil,
            priorityPresentMonth: nil
        ))
        return APISpendFixture(model: model, anthropicID: anthropicID, openAIID: openAIID, directory: dir)
    }

    // MARK: Claude Code switching

    /// The card rows, every status line, Settings › Claude Code (paused, one
    /// verified and one chosen link) and the Remember sheet.
    func testClaudeCode() async throws {
        let dir = try directory
        let work = sampleAccounts()[0]
        let model = try await makeClaudeCodeModel(workID: work.id)
        let lines: [ClaudeCodeStatusLine] = [
            .needsAttention, .paused, .failed, .noRoom,
            .rememberPrompt(organization: "client@example.com's Organization"),
            .switched(to: "Personal", automatic: true), .switched(to: "Personal", automatic: false),
        ]
        let popover = VStack(alignment: .leading, spacing: 10) {
            AccountCardView(presentation: work, onReauthenticate: {}, now: now, claudeCode: .current)
            AccountCardView(presentation: work, onReauthenticate: {}, now: now, claudeCode: .canSwitch)
            AccountCardView(presentation: work, onReauthenticate: {}, now: now, claudeCode: .switching, claudeCodeBusy: true)
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in ClaudeCodeStatusLineView(line: line, action: {}) }
        }
        .padding(.vertical, 8)
        .frame(width: 540, alignment: .leading)
        .background(Theme.ink)
        // Focus: Claude Code's line under the hero, with and without a target.
        let accounts = sampleAccounts()
        let byLabel = Dictionary(uniqueKeysWithValues: accounts.map { ($0.account.label, $0.id) })
        let focus = FocusModel.make(presentations: accounts, phases: [byLabel["Client"]!: .inUse(age: 60)],
                                    advice: [], fableCounts: { _ in false }, now: now)
        let focusViews = VStack(alignment: .leading, spacing: 10) {
            FocusView(model: focus, now: now, onShowHero: { _ in }, onReauthenticate: { _ in },
                      claudeCode: ClaudeCodeFocusLine(currentLabel: "Client", target: .init(accountID: byLabel["Personal"]!, label: "Personal")))
            FocusView(model: focus, now: now, onShowHero: { _ in }, onReauthenticate: { _ in },
                      claudeCode: ClaudeCodeFocusLine(currentLabel: "client@example.com's Organization", target: nil))
        }
        .frame(width: 540, alignment: .leading)
        .background(Theme.ink)
        for (scheme, suffix) in Self.schemes {
            try write(render(popover, scheme), dir, "claude-code-popover-\(suffix).png")
            try write(render(focusViews, scheme), dir, "claude-code-focus-\(suffix).png")
            try write(await renderHosted(ClaudeCodeDetailView(model: model), width: 520, height: 1250, scheme),
                      dir, "settings-claude-code-\(suffix).png")
            try write(await renderHosted(ClaudeCodeRememberSheet(model: model, onDone: {}).background(Color(nsColor: .windowBackgroundColor)), width: 480, height: 460, scheme),
                      dir, "settings-claude-code-remember-\(suffix).png")
        }
        // A 5-hour rule: the note says how an account with no 5-hour limit
        // (Ultra) is measured.
        await model.setAutoSwitch(enabled: model.state.autoSwitchEnabled, rule: .init(percent: 75, kind: .fiveHour))
        for (scheme, suffix) in Self.schemes {
            try write(await renderHosted(ClaudeCodeDetailView(model: model), width: 520, height: 1250, scheme),
                      dir, "settings-claude-code-five-hour-rule-\(suffix).png")
        }
    }

    // MARK: Codex switching

    /// A ChatGPT card with the CODEX tag, with SWITCH and switching, every
    /// Codex status line; the Focus line under Claude Code's, with and
    /// without a target, with the status line under it, and the status line
    /// alone (no login to name).
    func testCodexPopoverAndFocus() throws {
        let dir = try directory
        let accounts = sampleAccounts()
        let byLabel = Dictionary(uniqueKeysWithValues: accounts.map { ($0.account.label, $0.id) })
        let gpt20 = try XCTUnwrap(accounts.first { $0.account.label == "20x" })
        let lines: [CodexStatusLine] = [
            .needsAttention, .damaged, .paused, .failed, .stale(account: "5x"), .noRoom, .waiting,
            .rememberPrompt(email: "client@example.com"),
            .switched(to: "5x", automatic: true), .switched(to: "5x", automatic: false),
            .switched(to: "5x", automatic: false, verified: false), .switched(to: "5x", automatic: false, sameWorkspace: true),
        ]
        let popover = VStack(alignment: .leading, spacing: 10) {
            AccountCardView(presentation: gpt20, onReauthenticate: {}, now: now, codex: .current)
            AccountCardView(presentation: gpt20, onReauthenticate: {}, now: now, codex: .canSwitch(sameWorkspace: false))
            AccountCardView(presentation: gpt20, onReauthenticate: {}, now: now, codex: .switching, codexBusy: true)
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in CodexStatusLineView(line: line, action: {}) }
        }
        .padding(.vertical, 8)
        .frame(width: 540, alignment: .leading)
        .background(Theme.ink)
        let focus = FocusModel.make(presentations: accounts, phases: [byLabel["Client"]!: .inUse(age: 60), byLabel["20x"]!: .inUse(age: 60)],
                                    advice: [], fableCounts: { _ in false }, now: now)
        let focusViews = VStack(alignment: .leading, spacing: 10) {
            FocusView(model: focus, now: now, onShowHero: { _ in }, onReauthenticate: { _ in },
                      claudeCode: ClaudeCodeFocusLine(currentLabel: "Client", target: .init(accountID: byLabel["Personal"]!, label: "Personal")),
                      codex: CodexFocusLine(currentLabel: "20x", target: .init(accountID: byLabel["5x"]!, label: "5x")))
            FocusView(model: focus, now: now, onShowHero: { _ in }, onReauthenticate: { _ in },
                      codex: CodexFocusLine(currentLabel: "20x", target: nil),
                      codexStatus: .switched(to: "20x", automatic: false))
            FocusView(model: focus, now: now, onShowHero: { _ in }, onReauthenticate: { _ in },
                      codexStatus: .needsAttention)
        }
        .frame(width: 540, alignment: .leading)
        .background(Theme.ink)
        for (scheme, suffix) in Self.schemes {
            try write(render(popover, scheme), dir, "popover-codex-\(suffix).png")
            try write(render(focusViews, scheme), dir, "focus-codex-\(suffix).png")
        }
    }

    /// The popover over a live `CodexModel` on the fakes: the CODEX tag on
    /// 20x (Codex's login), SWITCH on 5x, and the status line under the
    /// ChatGPT header (an automatic switch two minutes ago).
    func testCodexPopoverLive() async throws {
        let dir = try directory
        let accounts = sampleAccounts()
        let gpt20 = try XCTUnwrap(accounts.first { $0.account.label == "20x" })
        let gpt5 = try XCTUnwrap(accounts.first { $0.account.label == "5x" })
        var state = CodexState()
        state.links = [CodexLiveFixture.loginA: gpt20.id, CodexLiveFixture.loginB: gpt5.id]
        state.status = .switched(at: now.addingTimeInterval(-120), from: CodexLiveFixture.loginB, to: CodexLiveFixture.loginA,
                                 automatic: true)
        let codex = try await CodexLiveFixture.make(now: now, state: state, candidates: [
            CodexLiveFixture.candidate(gpt20.id, "20x", identity: CodexLiveFixture.identityA, used: 0.75,
                                       order: gpt20.account.displayOrder, now: now),
            CodexLiveFixture.candidate(gpt5.id, "5x", identity: CodexLiveFixture.identityB, used: 0,
                                       order: gpt5.account.displayOrder, now: now),
        ])
        defer { try? FileManager.default.removeItem(at: codex.directory) }
        XCTAssertEqual(codex.model.cardState(for: gpt20.id), .current)
        XCTAssertEqual(codex.model.cardState(for: gpt5.id), .canSwitch(sameWorkspace: false))
        for (scheme, suffix) in Self.schemes {
            // The whole list fits the default room, so both ChatGPT cards
            // and the status line show without scrolling.
            try write(await renderHosted(popover(accounts, layout: .standard).withCodex(codex.model, onStatus: {}),
                                         width: 540, height: 1150, scheme),
                      dir, "popover-codex-live-\(suffix).png")
        }
    }

    /// Settings › Codex over a live model: Codex on 20x (remembered,
    /// verified), 5x linked by choice and saved 8 days ago (validity
    /// unknown), the acknowledgement not given, automatic switching paused,
    /// a stale status; and the Remember sheet.
    func testCodexSettings() async throws {
        let dir = try directory
        let accounts = sampleAccounts()
        let gpt20 = try XCTUnwrap(accounts.first { $0.account.label == "20x" })
        let gpt5 = try XCTUnwrap(accounts.first { $0.account.label == "5x" })
        var state = CodexState()
        state.links = [CodexLiveFixture.loginA: gpt20.id, CodexLiveFixture.loginB: gpt5.id]
        state.autoSwitchPaused = true
        state.status = .stale(at: now.addingTimeInterval(-300), login: CodexLiveFixture.loginB)
        let codex = try await CodexLiveFixture.make(now: now, state: state, bSavedAgo: 8 * 86_400, candidates: [
            CodexLiveFixture.candidate(gpt20.id, "20x", identity: CodexLiveFixture.identityA, used: 0.75,
                                       order: gpt20.account.displayOrder, now: now),
            CodexLiveFixture.candidate(gpt5.id, "5x", identity: nil, used: 0, order: gpt5.account.displayOrder, now: now),
        ])
        defer { try? FileManager.default.removeItem(at: codex.directory) }
        XCTAssertEqual(codex.model.signIns.map(\.verified), [true, false])
        XCTAssertEqual(codex.model.signIns.map(\.validityUnknown), [false, true])
        for (scheme, suffix) in Self.schemes {
            try write(await renderHosted(CodexDetailView(model: codex.model), width: 520, height: 1700, scheme),
                      dir, "settings-codex-\(suffix).png")
            try write(await renderHosted(CodexRememberSheet(model: codex.model, onDone: {})
                                            .background(Color(nsColor: .windowBackgroundColor)),
                                         width: 480, height: 480, scheme),
                      dir, "settings-codex-remember-\(suffix).png")
        }
    }

    /// Plan value's card line, Settings section and History chart after a
    /// real pass over fixture replies: twelve days of use, the sign-in proven
    /// for the last five (layout only; the figures are the fixture's).
    func testPlanValue() async throws {
        let dir = try directory
        let base = FileManager.default.temporaryDirectory.appending(path: "plan-value-l10n-\(UUID())", directoryHint: .isDirectory)
        let projects = base.appending(path: "projects", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: projects.appending(path: "-Users-me-app"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var lines: [String] = []
        for day in 0..<12 {
            for hour in [1, 3] {
                let at = now.addingTimeInterval(-Double(day) * 86_400 - Double(hour) * 3_600)
                lines.append(TokenBurnFixtures.line(
                    id: "m\(day)-\(hour)", request: "r\(day)-\(hour)", timestamp: iso.string(from: at),
                    model: day % 3 == 0 ? "claude-sonnet-5-5" : "claude-opus-5-5", input: 5_000, output: 40_000,
                    cacheRead: 2_000_000 * (day % 4 + 1), cacheWrite: 60_000, split5m: 40_000, split1h: 20_000))
            }
        }
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: projects.appending(path: "-Users-me-app/s1.jsonl"))
        let work = sampleAccounts()[0]
        let identity = SignInIdentity(accountUUID: "acc-W", organizationUUID: "org-W", billingType: "stripe_subscription")
        let fetched = now.addingTimeInterval(-5 * 86_400)
        let model = TokenBurnModel(dependencies: .init(
            folderAccess: FakeFolderAccess(),
            settings: JSONFileStore(fileURL: base.appending(path: "token-burn.json"), defaultValue: TokenBurnSettings()),
            databaseURL: base.appending(path: "token-burn.sqlite"),
            readSignIn: { (identity, fetched) }, scanInterval: .infinity, readingInterval: .infinity), now: { [now] in now })
        model.linksProvider = { ["acc-W": work.id] }
        _ = await model.enable(folder: projects)
        model.accountsDidChange([TokenBurnAccount(id: work.id, label: work.account.label, organizationID: "org-W",
                                                  personalPlanDetected: true, plan: .claudeUltra, renewalDay: nil)])
        await model.scanNow()
        XCTAssertGreaterThan(model.values[work.id]?.current.value.replies ?? 0, 0)
        let untracked = sampleAccounts()[1]
        // The section: total line, the rows, and the footer that gathers
        // their figures (Personal: no use).
        let unused = AccountPlanValue(period: model.values[work.id]!.current.period, value: PlanValue(), planPriceUSD: nil)
        let footer = TokenBurnSectionFooter.lines(
            [.init(label: work.account.label, value: model.values[work.id]?.current),
             .init(label: untracked.account.label, value: unused)],
            trackingSince: model.trackingSince, grantLost: false
        )
        let card = VStack(alignment: .leading, spacing: 0) {
            TokenBurnTotalLineView(text: TokenBurnCopy.totalLine(model.total ?? PlanValue(), choice: model.period))
            AccountCardView(presentation: work, onReauthenticate: {}, now: now)
            AccountCardView(presentation: untracked, onReauthenticate: {}, now: now)
            TokenBurnSectionFooterView(lines: footer)
        }
        .frame(width: 540).padding(.vertical, 8).background(Theme.ink)
        let section = Form {
            TokenBurnPlanValueSection(model: model, accountID: work.id, planName: PlanTier.claudeUltra.displayName)
        }.formStyle(.grouped)
        let history = TokenBurnHistoryView(model: model, accounts: [work.account]).background(Theme.ink)
        for (scheme, suffix) in Self.schemes {
            try write(render(card, scheme), dir, "plan-value-card-\(suffix).png")
            try write(await renderHosted(section, width: 520, height: 1300, scheme), dir, "settings-plan-value-section-\(suffix).png")
            try write(await renderHosted(history, width: 700, height: 480, scheme), dir, "history-plan-value-\(suffix).png")
        }
        await model.stop()
    }

    /// The Statistics window: every tool, one tool, one account, the hovered
    /// day's card, and the states without figures. Layout only: synthetic rows.
    func testStatistics() async throws {
        let dir = try directory
        let now = self.now
        let work = StatisticsAccount(id: UUID(), label: "Work", renewalDay: 12)
        func rows(_ source: UsageSource, _ models: [(String, Int)], account: UUID?) -> [StatisticsRow] {
            (0..<30).flatMap { day in
                models.enumerated().map { index, model in
                    let scale = model.1 * ((day * 7 + index * 3) % 9 + 1)
                    return StatisticsRow(
                        minute: Int64(now.timeIntervalSince1970 / 60) - Int64(day) * 1_440 - 1, source: source,
                        account: day < 12 ? account : nil,
                        total: .init(priceClass: PriceClass(model: model.0, speed: "standard", geo: "global", tier: "standard", longContext: false),
                                     tokens: TokenCounts(input: scale * 40, output: scale * 90_000, cacheRead: scale * 21_000_000,
                                                         cacheWrite5m: scale * 60_000, cacheWrite1h: scale * 250_000),
                                     webSearches: 0, replies: 40))
                }
            }
        }
        let claude = FakeStatisticsSource(.claudeCode), codex = FakeStatisticsSource(.codex)
        claude.rows = rows(.claudeCode, [("claude-opus-5-5", 14), ("claude-fable-5-2", 4), ("claude-opus-5-6", 3), ("claude-sonnet-5-6", 2),
                                         ("claude-haiku-5-5", 9), ("claude-future-9", 1)], account: work.id)
        codex.rows = rows(.codex, [("gpt-6-astra", 2), ("gpt-6.2-sol", 5), ("gpt-6.1-terra", 1)], account: nil)
        claude.countedThrough = now
        codex.countedThrough = now
        func model(_ filter: StatisticsFilter, _ period: TokenBurnPeriod.Choice = .last30Days) -> StatisticsModel {
            let model = StatisticsModel(sources: [claude, codex], accounts: Just([work]).eraseToAnyPublisher(), now: { now })
            model.setFilter(filter)
            model.setPeriod(period)
            return model
        }
        func view(_ model: StatisticsModel) -> some View { StatisticsView(model: model, onOpenFeatures: {}) }
        for (scheme, suffix) in Self.schemes {
            try write(await renderHosted(view(model(.all)), width: 720, height: 780, scheme, settle: 0.8), dir, "statistics-all-\(suffix).png")
            let hovered = Calendar.current.startOfDay(for: now.addingTimeInterval(-6 * 86_400))
            try write(await renderHosted(StatisticsView(model: model(.source(.claudeCode)), onOpenFeatures: {}, hoveredDay: hovered),
                                         width: 680, height: 480, scheme, settle: 0.8), dir, "statistics-hover-\(suffix).png")
            try write(await renderHosted(view(model(.source(.claudeCode))), width: 680, height: 780, scheme, settle: 0.8), dir, "statistics-claude-\(suffix).png")
            try write(await renderHosted(view(model(.account(work.id), .billingCycle)), width: 680, height: 780, scheme, settle: 0.8),
                      dir, "statistics-account-\(suffix).png")
            let shown = UsageStatistics.compute(rows: claude.rows, filter: .source(.claudeCode), choice: .last7Days, renewalDay: nil,
                                                now: now, calendar: .current)
            try write(render(StatisticsDayCard(day: shown.days[5], series: shown.series).padding(12).background(Theme.ink), scheme),
                      dir, "statistics-day-\(suffix).png")
            claude.phase = .counting(done: 41, total: 9_876)
            codex.phase = .grantLost
            try write(await renderHosted(view(model(.all)), width: 680, height: 480, scheme, settle: 0.8), dir, "statistics-notices-\(suffix).png")
            claude.phase = .off
            codex.phase = .off
            try write(await renderHosted(view(model(.all)), width: 680, height: 480, scheme), dir, "statistics-off-\(suffix).png")
            claude.phase = .ready
            codex.phase = .ready
        }
    }

    /// Usage credits: the card line (switch off; part of the balance
    /// expiring) and the account's Settings section.
    func testUsageCredits() async throws {
        let dir = try directory
        func euros(_ cents: Int64) -> Money { Money(minorUnits: cents, currency: "EUR", exponent: 2)! }
        func withCredits(_ presentation: AccountPresentation, _ grants: [UsageCreditGrant], enabled: Bool?) -> AccountPresentation {
            let balance = euros(grants.reduce(0) { $0 + $1.remaining.minorUnits })
            // Read this session for the snapshot's own organization, so the
            // card may show the expiry (see `usageCreditsVerified`).
            let credits = UsageCredits(fetchedAt: now.addingTimeInterval(-30), balance: balance, grants: grants, complete: true, organizationID: "org-1")
            let base = presentation.snapshot!
            let snapshot = UsageSnapshot(
                accountID: base.accountID, fetchedAt: base.fetchedAt, fiveHour: base.fiveHour, weekly: base.weekly,
                modelWeekly: base.modelWeekly, organizationID: "org-1", resetCredits: base.resetCredits,
                usageCredits: credits, usageCreditsEnabled: enabled
            )
            return AccountPresentation(account: presentation.account, snapshot: snapshot, state: presentation.state)
        }
        let samples = sampleAccounts()
        let off = withCredits(samples[0], [
            UsageCreditGrant(id: "p", kind: .promotional, remaining: euros(1000), granted: euros(1000), expiresAt: now.addingTimeInterval(200 * 86_400)),
        ], enabled: false)
        let expiring = withCredits(samples[1], [
            UsageCreditGrant(id: "a", kind: .promotional, remaining: euros(400), granted: euros(500), expiresAt: now.addingTimeInterval(18 * 3600)),
            UsageCreditGrant(id: "b", kind: .purchased, remaining: euros(123_456), granted: euros(200_000), expiresAt: nil),
        ], enabled: true)
        let chatGPT = samples[3]
        let codex = AccountPresentation(
            account: chatGPT.account,
            snapshot: chatGPT.snapshot!.replacingCodexCredits(CodexCredits(fetchedAt: now.addingTimeInterval(-60), balance: 1250, unlimited: false)),
            state: chatGPT.state
        )
        let cards = VStack(alignment: .leading, spacing: 0) {
            AccountCardView(presentation: off, onReauthenticate: {}, now: now)
            AccountCardView(presentation: expiring, onReauthenticate: {}, now: now)
            AccountCardView(presentation: codex, onReauthenticate: {}, now: now)
        }
        .frame(width: 540).padding(.vertical, 8).background(Theme.ink)
        let section = AccountDetailView(
            presentation: expiring, now: now,
            onRename: { _ in }, onRenameError: { _ in }, onReauthenticate: {}, onRemove: {},
            onSetAutoStart: { _ in }, onSetBillingRenewalDay: { _ in }, onSetPlan: { _ in },
            onSetPaused: { _ in }, onDebugSend: {}
        )
        .background(Theme.ink)
        for (scheme, suffix) in Self.schemes {
            try write(render(cards, scheme), dir, "usage-credits-cards-\(suffix).png")
            try write(await renderHosted(section, width: SettingsView.minimumWindowWidth, height: 1500, scheme), dir, "settings-usage-credits-\(suffix).png")
        }
    }

    /// TypeSafe: the balance-first card (one grant near its expiry) and the
    /// account's Settings page, with live figures.
    func testTypeSafe() async throws {
        let dir = try directory
        func usd(_ cents: Int64) -> Money { Money(minorUnits: cents, currency: "USD", exponent: 2)! }
        order += 1
        let id = UUID()
        let record = AccountRecord(
            id: id, provider: .typeSafe, label: "Work", webProfileID: UUID(), displayOrder: order,
            createdAt: now.addingTimeInterval(-10 * 86_400), billingRenewalDay: nil
        )
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let today = calendar.startOfDay(for: now)
        let inputs = [7816034, 4187890, 5870021, 3437157, 6562920, 3895772, 5362713, 8476215, 5360650, 14721310, 3807107, 3426547, 4384478, 5713112]
        let days = inputs.enumerated().map { index, input in
            TypeSafeDay(day: calendar.date(byAdding: .day, value: index - inputs.count + 1, to: today)!, inputTokens: input, outputTokens: input / 16, requests: input / 1100)
        }
        let grants = [
            UsageCreditGrant(id: "free", kind: .free, remaining: usd(158), granted: usd(500), expiresAt: now.addingTimeInterval(18 * 3600)),
            UsageCreditGrant(id: "bought", kind: .purchased, remaining: usd(2500), granted: usd(2500), expiresAt: now.addingTimeInterval(364 * 86_400)),
        ]
        let snapshot = UsageSnapshot(
            accountID: id, fetchedAt: now.addingTimeInterval(-60), fiveHour: nil, weekly: nil,
            usageCredits: UsageCredits(fetchedAt: now.addingTimeInterval(-60), balance: usd(2658), grants: grants, complete: true, readThisSession: true),
            typeSafeSpend: TypeSafeSpend(fetchedAt: now.addingTimeInterval(-60), cycleSpent: usd(341), cycleLabel: "September 2026",
                                         resetsAt: calendar.date(byAdding: .day, value: 1, to: today), autoRecharge: false),
            typeSafeDailyUsage: TypeSafeDailyUsage(fetchedAt: now.addingTimeInterval(-60), days: days)
        )
        let presentation = AccountPresentation(account: record, snapshot: snapshot, state: .current)
        let card = AccountCardView(presentation: presentation, onReauthenticate: {}, now: now)
            .frame(width: 540).padding(.vertical, 8).background(Theme.ink)
        // Below a $30 low-balance threshold: the balance in the warning colour.
        let lowCard = AccountCardView(presentation: presentation, onReauthenticate: {}, now: now, lowBalanceCents: 3_000)
            .frame(width: 540).padding(.vertical, 8).background(Theme.ink)
        // TypeSafe is an API: its card sits under the API header.
        let withTypeSafe = popover(Array(sampleAccounts().filter { !$0.account.isPaused }.prefix(2)) + [presentation], layout: .standard)
        let settingsDirectory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: settingsDirectory) }
        let alertSettings = AppSettings(fileURL: settingsDirectory.appending(path: "app-settings.json"))
        try await alertSettings.setUsageAlertsEnabled(true)
        try await alertSettings.setLowBalanceCents(500, provider: .typeSafe)
        let alerts = AlertsDetailView(
            settings: alertSettings, providers: [.claude, .typeSafe], notificationPermission: .allowed,
            onSetThresholds: { _, _, _, _ in .default }, onSetCursorSpend: { _, _ in .off },
            onSetDropEnabled: { _, _ in }, onSetNotificationEnabled: { _, _ in },
            onSetResetLeadDays: { _, _ in }, onError: { _ in }
        )
        let settings = AccountDetailView(
            presentation: presentation, now: now,
            onRename: { _ in }, onRenameError: { _ in }, onReauthenticate: {}, onRemove: {},
            onSetAutoStart: { _ in }, onSetBillingRenewalDay: { _ in }, onSetPlan: { _ in },
            onSetPaused: { _ in }, onDebugSend: {}
        )
        .background(Theme.ink)
        for (scheme, suffix) in Self.schemes {
            try write(render(card, scheme), dir, "typesafe-card-\(suffix).png")
            try write(render(lowCard, scheme), dir, "typesafe-card-low-\(suffix).png")
            try write(await renderHosted(withTypeSafe, width: 540, height: 1150, scheme), dir, "popover-typesafe-api-\(suffix).png")
            try write(await renderHosted(alerts, width: SettingsView.minimumWindowWidth - SettingsSidebar.idealColumnWidth, height: 900, scheme),
                      dir, "settings-alerts-typesafe-\(suffix).png")
            try write(await renderHosted(settings, width: SettingsView.minimumWindowWidth, height: 1300, scheme), dir, "settings-typesafe-\(suffix).png")
        }
    }

    /// A verified Claude Ultra account since Anthropic's 2026-10-30 change: no
    /// 5-hour window, so its row shows Fable and weekly only, and its
    /// Settings say warm-up has no window to start. A Max account keeps its
    /// 5-hour window beside it.
    func testUltraWithoutAFiveHourLimit() async throws {
        let dir = try directory
        let ultra = presentation("Work", .claude, plan: .claudeUltra, weekly: 0.30, fable: 0.10)
        let max = presentation("Personal", .claude, plan: .claudeMax, fiveHour: 0.40, weekly: 0.55, fable: 0.20)
        XCTAssertEqual(ultra.snapshot?.hasNoFiveHourLimit, true)
        XCTAssertEqual(max.snapshot?.hasNoFiveHourLimit, false)
        let rows = popover([ultra, max], layout: .standard)
        let settings = AccountDetailView(
            presentation: ultra, now: now,
            onRename: { _ in }, onRenameError: { _ in }, onReauthenticate: {}, onRemove: {},
            onSetAutoStart: { _ in }, onSetBillingRenewalDay: { _ in }, onSetPlan: { _ in },
            onSetPaused: { _ in }, onDebugSend: {}
        )
        .background(Theme.ink)
        for (scheme, suffix) in Self.schemes {
            try write(await renderHosted(rows, width: 540, height: 520, scheme), dir, "popover-ultra-no-5h-\(suffix).png")
            try write(await renderHosted(settings, width: SettingsView.minimumWindowWidth, height: 1100, scheme), dir, "settings-ultra-no-5h-\(suffix).png")
        }
    }

    /// Plan value: the consent sheet, and the Settings row after a real pass
    /// over a fixture folder (one reply, one malformed line).
    func testTokenBurn() async throws {
        let dir = try directory
        let base = FileManager.default.temporaryDirectory.appending(path: "token-burn-l10n-\(UUID())", directoryHint: .isDirectory)
        let projects = base.appending(path: "projects", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: projects.appending(path: "-Users-me-app"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        try Data((TokenBurnFixtures.line(id: "m1", request: "r1") + "\n{\"type\":\"assistant\"\n").utf8)
            .write(to: projects.appending(path: "-Users-me-app/s1.jsonl"))
        let model = TokenBurnModel(dependencies: .init(
            folderAccess: FakeFolderAccess(),
            settings: JSONFileStore(fileURL: base.appending(path: "token-burn.json"), defaultValue: TokenBurnSettings()),
            databaseURL: base.appending(path: "token-burn.sqlite"),
            readSignIn: { (SignInIdentity(accountUUID: "acc-W", organizationUUID: "org-W", billingType: "stripe_subscription"), nil) }, scanInterval: .infinity, readingInterval: .infinity), now: { [now] in now })
        _ = await model.enable(folder: projects)
        await model.scanNow()
        XCTAssertEqual(model.summary?.malformedLines, 1)
        let row = Form { Section { TokenBurnFeatureRow(model: model) } }.formStyle(.grouped)
        let consent = TokenBurnConsentSheet(consent: .claudeCode, onDone: { _ in }).background(Color(nsColor: .windowBackgroundColor))
        for (scheme, suffix) in Self.schemes {
            try write(await renderHosted(row, width: 520, height: 240, scheme), dir, "settings-plan-value-\(suffix).png")
            try write(await renderHosted(consent, width: 480, height: 640, scheme), dir, "settings-plan-value-consent-\(suffix).png")
        }
        await model.stop()
    }

    /// Codex usage: its consent sheet, and its Settings row after a real pass.
    func testCodexUsage() async throws {
        let dir = try directory
        let base = FileManager.default.temporaryDirectory.appending(path: "codex-usage-l10n-\(UUID())", directoryHint: .isDirectory)
        let folder = base.appending(path: ".codex", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder.appending(path: "sessions"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        try Data(([CodexUsageFixtures.turn(), CodexUsageFixtures.usage(id: "1")].joined(separator: "\n") + "\n").utf8)
            .write(to: folder.appending(path: "sessions/rollout-a.jsonl"))
        let model = CodexUsageModel(dependencies: .init(
            folderAccess: FakeFolderAccess(),
            settings: JSONFileStore(fileURL: base.appending(path: "codex-usage.json"), defaultValue: TokenBurnSettings()),
            databaseURL: base.appending(path: "codex-usage.sqlite"), scanInterval: .infinity), now: { [now] in now })
        _ = await model.enable(folder: folder)
        await model.scanNow()
        XCTAssertEqual(model.summary?.replies, 1)
        let row = Form { Section { CodexUsageFeatureRow(model: model) } }.formStyle(.grouped)
        let consent = TokenBurnConsentSheet(consent: .codex, onDone: { _ in }).background(Color(nsColor: .windowBackgroundColor))
        for (scheme, suffix) in Self.schemes {
            try write(await renderHosted(row, width: 520, height: 240, scheme), dir, "settings-codex-usage-\(suffix).png")
            try write(await renderHosted(consent, width: 480, height: 640, scheme), dir, "settings-codex-usage-consent-\(suffix).png")
        }
        await model.stop()
    }

    /// Claude Code on account A (remembered, verified); B remembered with a
    /// link the organization cannot prove; automatic switching on and paused.
    private func makeClaudeCodeModel(workID: UUID) async throws -> ClaudeCodeModel {
        let dir = FileManager.default.temporaryDirectory.appending(path: "claude-code-l10n-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let personal = UUID()
        var state = ClaudeCodeState()
        state.links = ["acc-A": workID, "acc-B": personal]
        state.autoSwitchEnabled = true
        state.autoSwitchPaused = true
        let stateStore = JSONFileStore(fileURL: dir.appending(path: "claude-code-switch.json"), defaultValue: ClaudeCodeState())
        try await stateStore.save(state)
        let model = ClaudeCodeModel(dependencies: .init(
            switcher: ClaudeCodeSwitcher(
                entry: ClaudeCodeKeychainEntry(tool: FakeSecurityTool(item: ["claudeAiOauth": ["refreshToken": "refresh-A"]]), user: "me"),
                config: FakeClaudeCodeConfig(bytes: ClaudeCodeConfigTests.file(account: ClaudeCodeConfigTests.account("A"))),
                store: InMemoryClaudeCodeSignInStore([ClaudeCodeSignInTests.signIn("A"), ClaudeCodeSignInTests.signIn("B")]),
                journal: InMemoryJournal(), now: { .now }, confirmDelay: 0),
            stateStore: stateStore,
            logStore: JSONFileStore(fileURL: dir.appending(path: "claude-code-switches.json"), defaultValue: [])))
        await model.start()
        model.usageDidChange([
            ClaudeCodeCandidate(accountID: workID, label: "Client", organizationID: "org-A", isPaused: false, usable: true,
                                snapshot: nil, planUnits: 20, order: 0),
            ClaudeCodeCandidate(accountID: personal, label: "Personal", organizationID: nil, isPaused: false, usable: true,
                                snapshot: nil, planUnits: 5, order: 1),
        ], now: now)
        return model
    }

    // MARK: Ring bar

    /// Both styles along the top edge and the hover card. The glass is AppKit
    /// and does not draw here; the text is what the sweep checks.
    func testRingBar() throws {
        let dir = try directory
        let id = UUID()
        let snapshot = UsageSnapshot(
            accountID: id, fetchedAt: now.addingTimeInterval(-60),
            fiveHour: UsageWindow(kind: .fiveHour, remainingFraction: 0.98, resetsAt: now.addingTimeInterval(3 * 3600 + 43 * 60)),
            weekly: UsageWindow(kind: .weekly, remainingFraction: 0.89, resetsAt: now.addingTimeInterval(5 * 86_400 + 5 * 3600)),
            modelWeekly: UsageWindow(kind: .modelWeekly, remainingFraction: 1, resetsAt: now.addingTimeInterval(5 * 86_400 + 5 * 3600),
                                     label: "Fable")
        )
        let claude = GaugeEntry(id: id, gauge: MenuBarGauge(provider: .claude, label: "Client", fraction: 0.89, windowKind: .weekly,
                                                            inUse: true), details: .subscription(snapshot))
        let gpt = GaugeEntry(id: UUID(), gauge: MenuBarGauge(provider: .chatGPT, label: "ChatGPT 20x", fraction: 0.5,
                                                             windowKind: .weekly, inUse: false), details: .credit)
        let api = GaugeEntry(id: UUID(), gauge: MenuBarGauge(source: .api(.anthropic), label: "Agency API", fraction: 0.98,
                                                             windowKind: nil, inUse: false,
                                                             budget: BudgetGaugeFacts(exactPercent: 2, isLowerBound: false)),
                             details: .apiBudget(nil, thresholds: .default))
        let groups = [
            RingBarGroup(source: .subscription(.claude), entries: [claude]),
            RingBarGroup(source: .subscription(.chatGPT), entries: [gpt]),
            RingBarGroup(source: .api(.anthropic), entries: [api]),
        ]
        for (scheme, suffix) in Self.schemes {
            for style in RingBarStyle.allCases {
                let model = RingBarModel()
                model.groups = groups
                model.style = style
                model.edge = .top
                model.displaysRemaining = true
                let sources = style == .rail ? groups.map(\.source) : [groups[1].source]
                let view = RingBarSegmentView(model: model, sources: sources, segment: 0).background(Theme.panel)
                try write(render(view, scheme), dir, "ringbar-\(style.rawValue)-\(suffix).png")
                model.keepAwake = .idle
                try write(render(view, scheme), dir, "ringbar-\(style.rawValue)-eye-idle-\(suffix).png")
                model.keepAwake = .held(.manual(until: nil))
                try write(render(view, scheme), dir, "ringbar-\(style.rawValue)-kept-awake-\(suffix).png")
            }
            let card = RingBarText.card(for: claude, displaysRemaining: true, now: now)
            try write(render(RingBarCardView(card: card), scheme), dir, "ringbar-card-\(suffix).png")
            let apiCard = RingBarText.card(for: api, displaysRemaining: false, now: now)
            try write(render(RingBarCardView(card: apiCard), scheme), dir, "ringbar-card-api-\(suffix).png")
        }
    }

    // MARK: Rendering

    /// Draws a pure SwiftUI view at 2× (the popover, the drop).
    private func render(_ view: some View, _ scheme: ColorScheme) throws -> NSBitmapImageRep {
        AppFonts.register(in: .main)
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, scheme))
        renderer.scale = 2
        renderer.colorMode = .nonLinear
        var image: CGImage?
        NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
            image = renderer.cgImage
        }
        return NSBitmapImageRep(cgImage: try XCTUnwrap(image))
    }

    /// Hosts the view in an offscreen window (`Form`, `NavigationSplitView`,
    /// pickers and `TimelineView` need AppKit) and caches its display.
    private func renderHosted(
        _ view: some View, width: CGFloat, height: CGFloat, _ scheme: ColorScheme, settle: Double = 0.4
    ) async throws -> NSBitmapImageRep {
        AppFonts.register(in: .main)
        let dark: Bool = scheme == .dark
        let hosting = NSHostingView(rootView: view.environment(\.colorScheme, scheme))
        let frame = NSRect(x: 0, y: 0, width: width, height: height)
        hosting.frame = frame
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        // Suspends (rather than spinning a nested run loop) so the views'
        // `.task`s — History's rollup loads — get the main actor.
        try await Task.sleep(for: .seconds(settle))
        hosting.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        window.contentView = nil
        window.close()
        return rep
    }

    private func write(_ rep: NSBitmapImageRep, _ dir: URL, _ name: String) throws {
        let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try data.write(to: dir.appending(path: name))
    }
}

/// Reports "enabled" and never touches the real login-item registry.
private final class SnapshotLaunchAtLoginService: LaunchAtLoginService {
    var status: LaunchAtLoginServiceStatus { .enabled }
    func register() async throws {}
    func unregister() async throws {}
    func openSystemSettings() {}
}
