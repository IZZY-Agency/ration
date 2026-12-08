import Combine
import XCTest
@testable import Ration

/// An account may carry its own warning/critical pair per window, which
/// replaces its provider's pair for that one account. Every surface resolves
/// thresholds through `AppSettingsData.thresholds(accountID:provider:window:)`,
/// so the notification, the drop, Focus and the switch advice cannot disagree
/// about whether an account has crossed.
@MainActor
final class AccountAlertThresholdsTests: XCTestCase {
    private let own = UUID()
    private let other = UUID()
    private let now = Date(timeIntervalSince1970: 1_000_000)

    // MARK: - The resolver

    func testAccountThresholdKeyIsAccountIDDotWindow() {
        let id = UUID(uuidString: "0B5F3C5E-7D0A-4C55-9F0B-2C1B5A7D9E10")!
        XCTAssertEqual(
            AppSettingsData.accountThresholdKey(accountID: id, window: .weekly),
            "0B5F3C5E-7D0A-4C55-9F0B-2C1B5A7D9E10.weekly"
        )
    }

    func testAnAccountsOwnPairReplacesItsProvidersPair() {
        let data = AppSettingsData(
            alertThresholds: [
                AppSettingsData.thresholdKey(provider: .claude, window: .weekly):
                    ThresholdPair(warningPercent: 70, criticalPercent: 95)
            ],
            accountAlertThresholds: [
                AppSettingsData.accountThresholdKey(accountID: own, window: .weekly):
                    ThresholdPair(warningPercent: 50, criticalPercent: 80)
            ]
        )

        XCTAssertEqual(
            data.thresholds(accountID: own, provider: .claude, window: .weekly),
            ThresholdPair(warningPercent: 50, criticalPercent: 80)
        )
        XCTAssertEqual(
            data.thresholds(accountID: other, provider: .claude, window: .weekly),
            ThresholdPair(warningPercent: 70, criticalPercent: 95),
            "another account of the same provider keeps the provider's pair"
        )
    }

    func testAWindowWithoutAnOwnPairFollowsTheProvider() {
        let data = AppSettingsData(
            alertThresholds: [
                AppSettingsData.thresholdKey(provider: .claude, window: .fiveHour):
                    ThresholdPair(warningPercent: 65, criticalPercent: 85)
            ],
            accountAlertThresholds: [
                AppSettingsData.accountThresholdKey(accountID: own, window: .weekly):
                    ThresholdPair(warningPercent: 50, criticalPercent: 80)
            ]
        )

        XCTAssertEqual(
            data.thresholds(accountID: own, provider: .claude, window: .fiveHour),
            ThresholdPair(warningPercent: 65, criticalPercent: 85)
        )
        XCTAssertEqual(
            data.thresholds(accountID: own, provider: .claude, window: .modelWeekly),
            .default
        )
    }

    func testHasOwnThresholdsIsPerAccount() {
        let data = AppSettingsData(
            accountAlertThresholds: [
                AppSettingsData.accountThresholdKey(accountID: own, window: .weekly): .default
            ]
        )
        XCTAssertTrue(data.hasOwnThresholds(accountID: own, provider: .claude))
        XCTAssertFalse(data.hasOwnThresholds(accountID: other, provider: .claude))
    }

    /// A key that names no window its provider alerts on judges nothing, so
    /// it must not show the switch as on (or list the account in Alerts).
    func testAKeyForAWindowTheProviderDoesNotAlertOnIsNotAnOwnThreshold() {
        let data = AppSettingsData(
            accountAlertThresholds: [
                "\(own.uuidString).typo": .default,
                AppSettingsData.accountThresholdKey(accountID: other, window: .modelWeekly): .default
            ]
        )
        XCTAssertFalse(data.hasOwnThresholds(accountID: own, provider: .claude))
        XCTAssertFalse(
            data.hasOwnThresholds(accountID: other, provider: .chatGPT),
            "Fable is a Claude window"
        )
        XCTAssertTrue(data.hasOwnThresholds(accountID: other, provider: .claude))
    }

    func testAlertWindowsPerProvider() {
        XCTAssertEqual(Provider.claude.alertWindows, [.fiveHour, .weekly, .modelWeekly])
        XCTAssertEqual(Provider.chatGPT.alertWindows, [.fiveHour, .weekly])
        XCTAssertEqual(Provider.cursor.alertWindows, [])
        XCTAssertEqual(Provider.typeSafe.alertWindows, [])
    }

    // MARK: - Decoding

    func testLegacyFileWithoutAccountThresholdsDecodesToNone() throws {
        let data = try JSONDecoder().decode(AppSettingsData.self, from: Data("{}".utf8))
        XCTAssertTrue(data.accountAlertThresholds.isEmpty)
    }

    func testMalformedAccountThresholdEntryDropsAlone() throws {
        let good = AppSettingsData.accountThresholdKey(accountID: own, window: .weekly)
        let bad = AppSettingsData.accountThresholdKey(accountID: other, window: .weekly)
        let json = """
        {"usageAlertsEnabled":true,
         "accountAlertThresholds":{"\(bad)":"not-an-object",
                                   "\(good)":{"warningPercent":50,"criticalPercent":80}}}
        """
        let data = try JSONDecoder().decode(AppSettingsData.self, from: Data(json.utf8))

        XCTAssertTrue(data.usageAlertsEnabled, "one bad entry must not reset other settings")
        XCTAssertEqual(
            data.accountAlertThresholds,
            [good: ThresholdPair(warningPercent: 50, criticalPercent: 80)]
        )
    }

    /// A number JSON allows and no Swift number holds, in one account's
    /// pair, must cost that pair alone.
    func testAnOutOfRangeNumberInOnePairKeepsTheOthers() throws {
        let good = AppSettingsData.accountThresholdKey(accountID: own, window: .weekly)
        let bad = AppSettingsData.accountThresholdKey(accountID: other, window: .weekly)
        let json = """
        {"usageAlertsEnabled":true,
         "accountAlertThresholds":{"\(bad)":{"warningPercent":1e400,"criticalPercent":80},
                                   "\(good)":{"warningPercent":50,"criticalPercent":80}}}
        """
        let data = try JSONDecoder().decode(AppSettingsData.self, from: Data(json.utf8))

        XCTAssertTrue(data.usageAlertsEnabled)
        XCTAssertEqual(
            data.accountAlertThresholds,
            [good: ThresholdPair(warningPercent: 50, criticalPercent: 80)]
        )
    }

    // MARK: - The store

    func testTurningOwnThresholdsOnSeedsEveryWindowFromTheProviderAndPersists() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appending(path: "settings.json")
        let store = AppSettings(fileURL: fileURL)
        try await store.load()
        try await store.setThresholds(
            ThresholdPair(warningPercent: 60, criticalPercent: 85),
            provider: .claude,
            window: .weekly
        )

        try await store.setOwnThresholds(true, accountID: own, provider: .claude)

        let restored = AppSettings(fileURL: fileURL)
        try await restored.load()
        XCTAssertEqual(
            restored.data.accountAlertThresholds,
            [
                AppSettingsData.accountThresholdKey(accountID: own, window: .fiveHour): .default,
                AppSettingsData.accountThresholdKey(accountID: own, window: .weekly):
                    ThresholdPair(warningPercent: 60, criticalPercent: 85),
                AppSettingsData.accountThresholdKey(accountID: own, window: .modelWeekly): .default
            ]
        )
    }

    func testTurningOwnThresholdsOnAgainKeepsWhatWasTyped() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppSettings(fileURL: directory.appending(path: "settings.json"))
        try await store.load()
        try await store.setOwnThresholds(true, accountID: own, provider: .chatGPT)
        try await store.setAccountThresholds(
            warning: .set(40), critical: .keep, accountID: own, provider: .chatGPT, window: .weekly
        )

        try await store.setOwnThresholds(true, accountID: own, provider: .chatGPT)

        XCTAssertEqual(
            store.data.thresholds(accountID: own, provider: .chatGPT, window: .weekly),
            ThresholdPair(warningPercent: 40, criticalPercent: 90)
        )
    }

    func testTurningOwnThresholdsOffRemovesOnlyThatAccountsPairs() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appending(path: "settings.json")
        let store = AppSettings(fileURL: fileURL)
        try await store.load()
        try await store.setOwnThresholds(true, accountID: own, provider: .claude)
        try await store.setOwnThresholds(true, accountID: other, provider: .chatGPT)

        try await store.setOwnThresholds(false, accountID: own, provider: .claude)

        let restored = AppSettings(fileURL: fileURL)
        try await restored.load()
        XCTAssertFalse(restored.data.hasOwnThresholds(accountID: own, provider: .claude))
        XCTAssertTrue(restored.data.hasOwnThresholds(accountID: other, provider: .chatGPT))
        XCTAssertEqual(restored.data.accountAlertThresholds.count, 2)
    }

    func testAccountDraftIsCanonicalisedOnceAndReturnsThePairAsSaved() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppSettings(fileURL: directory.appending(path: "settings.json"))
        try await store.load()
        try await store.setOwnThresholds(true, accountID: own, provider: .claude)

        // From 75/90: as one draft this is 95/99 whichever field was typed
        // first (one at a time, warning 95 would be clamped to 89).
        let saved = try await store.setAccountThresholds(
            warning: .set(95), critical: .set(99), accountID: own, provider: .claude, window: .weekly
        )

        XCTAssertEqual(saved, ThresholdPair(warningPercent: 95, criticalPercent: 99))
        XCTAssertEqual(store.data.thresholds(accountID: own, provider: .claude, window: .weekly), saved)
        XCTAssertEqual(
            store.data.thresholds(provider: .claude, window: .weekly),
            .default,
            "the provider's pair is untouched"
        )
    }

    /// The row saves its draft as it disappears, which is exactly when the
    /// switch goes off: that late draft must not switch it back on.
    func testADraftForAnAccountThatFollowsItsProviderIsNotSaved() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppSettings(fileURL: directory.appending(path: "settings.json"))
        try await store.load()
        try await store.setThresholds(
            ThresholdPair(warningPercent: 60, criticalPercent: 85),
            provider: .claude,
            window: .weekly
        )
        try await store.setOwnThresholds(true, accountID: own, provider: .claude)
        try await store.setOwnThresholds(false, accountID: own, provider: .claude)

        let saved = try await store.setAccountThresholds(
            warning: .set(40), critical: .keep, accountID: own, provider: .claude, window: .weekly
        )

        XCTAssertEqual(saved, ThresholdPair(warningPercent: 60, criticalPercent: 85), "the provider's pair, as shown")
        XCTAssertFalse(store.data.hasOwnThresholds(accountID: own, provider: .claude))
    }

    /// A row keeps the turn of the switch it was drawn in. Its draft, typed
    /// before the switch went off, can reach the store after the switch came
    /// back on (it waits behind the row's earlier save): it must not replace
    /// the pair the new turn started with.
    func testADraftFromAnEarlierTurnOfTheSwitchIsNotSaved() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppSettings(fileURL: directory.appending(path: "settings.json"))
        try await store.load()
        try await store.setOwnThresholds(true, accountID: own, provider: .claude)
        let drawnIn = store.ownThresholdsCycle(accountID: own)
        try await store.setOwnThresholds(false, accountID: own, provider: .claude)
        try await store.setOwnThresholds(true, accountID: own, provider: .claude)

        let late = try await store.setAccountThresholds(
            warning: .set(40), critical: .keep, accountID: own, provider: .claude, window: .weekly, cycle: drawnIn
        )
        XCTAssertEqual(late, .default, "the pair as it stands, for the row to show")
        XCTAssertEqual(store.data.thresholds(accountID: own, provider: .claude, window: .weekly), .default)

        let current = try await store.setAccountThresholds(
            warning: .set(40), critical: .keep, accountID: own, provider: .claude, window: .weekly,
            cycle: store.ownThresholdsCycle(accountID: own)
        )
        XCTAssertEqual(current, ThresholdPair(warningPercent: 40, criticalPercent: 90), "this turn's rows do save")
    }

    /// The rows on screen belong to a turn of the switch. If switching off
    /// fails to save, the switch is still on and those rows are still there:
    /// they must keep saving.
    func testAFailedSwitchOffKeepsTheTurnSoItsRowsStillSave() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appending(path: "settings.json")
        let failing = ArmedSaveFailure()
        let store = AppSettings(fileURL: fileURL, saveSettings: { data in
            if failing.isArmed { throw CocoaError(.fileWriteNoPermission) }
            try await JSONFileStore(fileURL: fileURL, defaultValue: AppSettingsData()).save(data)
        })
        try await store.load()
        try await store.setOwnThresholds(true, accountID: own, provider: .claude)
        let drawnIn = store.ownThresholdsCycle(accountID: own)

        failing.isArmed = true
        do {
            try await store.setOwnThresholds(false, accountID: own, provider: .claude)
            XCTFail("the save was set to fail")
        } catch {}
        failing.isArmed = false

        XCTAssertTrue(store.data.hasOwnThresholds(accountID: own, provider: .claude), "the switch is still on")
        XCTAssertEqual(store.ownThresholdsCycle(accountID: own), drawnIn)
        let saved = try await store.setAccountThresholds(
            warning: .set(40), critical: .keep, accountID: own, provider: .claude, window: .weekly, cycle: drawnIn
        )
        XCTAssertEqual(saved, ThresholdPair(warningPercent: 40, criticalPercent: 90))
    }

    /// A failed switch ON publishes no pairs, so it starts no turn either.
    func testAFailedSwitchOnStartsNoTurn() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appending(path: "settings.json")
        let failing = ArmedSaveFailure()
        let store = AppSettings(fileURL: fileURL, saveSettings: { data in
            if failing.isArmed { throw CocoaError(.fileWriteNoPermission) }
            try await JSONFileStore(fileURL: fileURL, defaultValue: AppSettingsData()).save(data)
        })
        try await store.load()
        let before = store.ownThresholdsCycle(accountID: own)

        failing.isArmed = true
        do {
            try await store.setOwnThresholds(true, accountID: own, provider: .claude)
            XCTFail("the save was set to fail")
        } catch {}

        XCTAssertEqual(store.ownThresholdsCycle(accountID: own), before)
        XCTAssertFalse(store.data.hasOwnThresholds(accountID: own, provider: .claude))
    }

    /// A switch-on whose save fails, with a retry queued right behind it:
    /// the rows drawn when the retry publishes must carry the turn that is
    /// still current once both calls have returned.
    func testARetryQueuedBehindAFailedSwitchOnKeepsItsTurn() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appending(path: "settings.json")
        let gate = SaveGate()
        let failing = ArmedSaveFailure()
        let store = AppSettings(fileURL: fileURL, saveSettings: { data in
            await gate.pass()
            if failing.isArmed {
                failing.isArmed = false  // the first save only
                throw CocoaError(.fileWriteNoPermission)
            }
            try await JSONFileStore(fileURL: fileURL, defaultValue: AppSettingsData()).save(data)
        })
        try await store.load()
        var turnWhenDrawn: Int?
        let drawn = store.$accountAlertThresholds.dropFirst().sink { [own] pairs in
            guard !pairs.isEmpty else { return }
            turnWhenDrawn = store.ownThresholdsCycle(accountID: own)
        }
        defer { drawn.cancel() }

        // The first save is held open, the retry is queued behind it, and
        // only then is the first save let go — to fail.
        failing.isArmed = true
        let baseline = gate.entries
        gate.hold()
        let first = Task { try await store.setOwnThresholds(true, accountID: self.own, provider: .claude) }
        await gate.waitUntilHeld()
        let retry = Task { try await store.setOwnThresholds(true, accountID: self.own, provider: .claude) }
        for _ in 0..<1_000 where store.queuedMutationCountForTesting < 2 {
            await Task.yield()
        }
        XCTAssertEqual(store.queuedMutationCountForTesting, 2, "the retry is queued behind the held save")
        // Give the retry every chance to run: a queue that no longer made it
        // wait for the save ahead would let its own save start now.
        for _ in 0..<200 { await Task.yield() }
        XCTAssertEqual(gate.entries, baseline + 1, "and its own save has not started")
        gate.release()
        do {
            try await first.value
            XCTFail("the first save was set to fail")
        } catch {}
        try await retry.value

        let drawnIn = try XCTUnwrap(turnWhenDrawn)
        XCTAssertEqual(drawnIn, store.ownThresholdsCycle(accountID: own))
        let saved = try await store.setAccountThresholds(
            warning: .set(40), critical: .keep, accountID: own, provider: .claude, window: .weekly, cycle: drawnIn
        )
        XCTAssertEqual(saved, ThresholdPair(warningPercent: 40, criticalPercent: 90), "the rows drawn then still save")
    }

    /// Switching on an account that is already on changes nothing, so its
    /// rows stay the rows of the same turn.
    func testSwitchingOnAgainKeepsTheTurn() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppSettings(fileURL: directory.appending(path: "settings.json"))
        try await store.load()
        try await store.setOwnThresholds(true, accountID: own, provider: .claude)
        let drawnIn = store.ownThresholdsCycle(accountID: own)

        try await store.setOwnThresholds(true, accountID: own, provider: .claude)

        XCTAssertEqual(store.ownThresholdsCycle(accountID: own), drawnIn)
    }

    /// The switch's save can still be queued when the account is removed:
    /// the published pairs are empty then, and a cleanup that looked at them
    /// would leave the pairs of an account that no longer exists.
    func testRemovalDropsPairsWhoseSaveWasStillQueued() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appending(path: "settings.json")
        let gate = SaveGate()
        let store = AppSettings(fileURL: fileURL, saveSettings: { data in
            await gate.pass()
            try await JSONFileStore(fileURL: fileURL, defaultValue: AppSettingsData()).save(data)
        })
        try await store.load()

        gate.hold()
        let enabling = Task { try await store.setOwnThresholds(true, accountID: self.own, provider: .claude) }
        await gate.waitUntilHeld()
        let removing = Task { try await store.removeAccountThresholds(accountID: self.own) }
        // Let the removal reach the queue behind the held save.
        for _ in 0..<5 { await Task.yield() }
        gate.release()
        try await enabling.value
        try await removing.value

        XCTAssertTrue(store.data.accountAlertThresholds.isEmpty)
        let restored = AppSettings(fileURL: fileURL)
        try await restored.load()
        XCTAssertTrue(restored.data.accountAlertThresholds.isEmpty)
    }

    // MARK: - Copy

    func testTheAlertsPaneNamesAccountsWithTheirOwnThresholds() {
        let settings = AppSettingsData(
            accountAlertThresholds: [
                AppSettingsData.accountThresholdKey(accountID: own, window: .weekly): .default
            ]
        )
        let accounts = [record(id: own, label: "Own"), record(id: other, label: "Other")]

        XCTAssertEqual(
            AlertsDetailView.ownThresholdLabels(accounts, provider: .claude, settings: settings),
            ["Own"]
        )
        XCTAssertEqual(
            AlertsDetailView.ownThresholdLabels(accounts, provider: .chatGPT, settings: settings),
            [],
            "another provider's section names nobody"
        )
        XCTAssertNil(AccountAlertsCopy.ownThresholdsNote(labels: []))
        XCTAssertEqual(
            AccountAlertsCopy.ownThresholdsNote(labels: ["Own"], locale: Locale(identifier: "en")),
            "Accounts with their own thresholds: Own"
        )
    }

    func testTheAccountNoteSaysWhoseThresholdsJudgeIt() {
        let en = Locale(identifier: "en")
        XCTAssertEqual(
            AccountAlertsCopy.note(ownThresholds: false, provider: .claude, locale: en),
            "This account follows Claude’s thresholds in Alerts."
        )
        XCTAssertEqual(
            AccountAlertsCopy.note(ownThresholds: true, provider: .chatGPT, locale: en),
            "These replace ChatGPT’s thresholds in Alerts for this account. Notify and Drop stay per provider."
        )
    }

    // MARK: - The drop

    /// Two Claude accounts at 60% of the weekly window; only one has its own
    /// warning at 50%.
    func testOnlyTheAccountWithItsOwnThresholdGetsADropRow() throws {
        var settings = AppSettingsData()
        settings.usageAlertsEnabled = true
        settings.accountAlertThresholds[
            AppSettingsData.accountThresholdKey(accountID: own, window: .weekly)
        ] = ThresholdPair(warningPercent: 50, criticalPercent: 80)

        let rows = AttentionDropModel.rows(
            presentations: [presentation(id: own, label: "Own"), presentation(id: other, label: "Other")],
            settings: settings,
            alertStates: [:],
            schedule: .allowAll,
            now: now,
            calendar: Calendar(identifier: .gregorian)
        )

        XCTAssertEqual(rows.map(\.accountID), [own])
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row.tier, .warning)
        XCTAssertEqual(row.thresholdPercent, 50, "the row carries the account's own number")
    }

    // MARK: - Switch advice and Focus

    func testSwitchAdviceAndFocusResolveThresholdsPerAccount() {
        var asked: [UUID] = []
        // Only `own` has crossed: its own critical is 55%, the other account
        // keeps a pair 60% used does not reach.
        let thresholds: (AccountRecord, UsageWindowKind) -> ThresholdPair = { [own] account, _ in
            asked.append(account.id)
            return account.id == own
                ? ThresholdPair(warningPercent: 50, criticalPercent: 55)
                : ThresholdPair(warningPercent: 98, criticalPercent: 99)
        }
        let presentations = [presentation(id: own, label: "Own"), presentation(id: other, label: "Other")]

        // `own` is in use at 60%; `roomy` has 50 points more headroom, so it
        // is a target as soon as `own` is past ITS warning.
        let roomy = AccountPresentation(
            account: record(id: other, label: "Other"),
            snapshot: snapshot(id: other, weeklyUsed: 0.10),
            state: .current
        )
        let advised = SwitchAdvisor.advice(
            presentations: [presentation(id: own, label: "Own"), roomy],
            phases: [own: .inUse(age: 0)],
            thresholds: thresholds,
            fableCounts: { _ in false },
            now: now
        )
        XCTAssertEqual(advised.map(\.fromAccountID), [own], "60% is past this account's own 50% warning")
        XCTAssertEqual(advised.map(\.toAccountID), [other])
        let following = SwitchAdvisor.advice(
            presentations: [presentation(id: own, label: "Own"), roomy],
            phases: [own: .inUse(age: 0)],
            thresholds: { _, _ in .default },
            fableCounts: { _ in false },
            now: now
        )
        XCTAssertEqual(following, [], "following its provider's 75%, the same account has not crossed")
        asked = []

        // `other` is in use and so the hero; `own` is idle, where Focus
        // warns once a window is past the account's critical.
        let focus = FocusModel.make(
            presentations: presentations,
            phases: [other: .inUse(age: 0)],
            advice: [],
            fableCounts: { _ in false },
            thresholds: thresholds,
            pinnedHeroID: nil,
            now: now
        )
        XCTAssertEqual(
            focus.warnings.map(\.presentation.id),
            [own],
            "60% used is past this account's own 55% critical, and not past the other's 99%"
        )
    }

    // MARK: - Fixtures

    private func record(id: UUID, label: String) -> AccountRecord {
        AccountRecord(
            id: id,
            provider: .claude,
            label: label,
            webProfileID: UUID(),
            displayOrder: 0,
            createdAt: Date(timeIntervalSince1970: 0)
        )
    }

    /// 60% of the weekly window used, unless told otherwise.
    private func snapshot(id: UUID, weeklyUsed: Double = 0.60) -> UsageSnapshot {
        UsageSnapshot(
            accountID: id,
            fetchedAt: now.addingTimeInterval(-60),
            fiveHour: nil,
            weekly: UsageWindow(kind: .weekly, remainingFraction: 1 - weeklyUsed, resetsAt: now.addingTimeInterval(3_600))
        )
    }

    private func presentation(id: UUID, label: String) -> AccountPresentation {
        AccountPresentation(account: record(id: id, label: label), snapshot: snapshot(id: id), state: .current)
    }
}

@MainActor
private final class ArmedSaveFailure {
    var isArmed = false
}

/// Holds the NEXT settings save open until released, and only that one;
/// counts every save that starts.
@MainActor
private final class SaveGate {
    private(set) var entries = 0
    private var holdsNext = false
    private var held: CheckedContinuation<Void, Never>?
    private var heldWaiters: [CheckedContinuation<Void, Never>] = []

    func hold() { holdsNext = true }

    func pass() async {
        entries += 1
        guard holdsNext else { return }
        holdsNext = false
        await withCheckedContinuation { continuation in
            held = continuation
            for waiter in heldWaiters { waiter.resume() }
            heldWaiters = []
        }
    }

    func waitUntilHeld() async {
        guard held == nil else { return }
        await withCheckedContinuation { heldWaiters.append($0) }
    }

    func release() {
        held?.resume()
        held = nil
    }
}
