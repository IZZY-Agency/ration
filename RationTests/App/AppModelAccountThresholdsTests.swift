import XCTest
@testable import Ration

/// One account's own thresholds, end to end through `AppModel`: the
/// notification fires at the account's number, an edit is a crossing, and a
/// removed account leaves no pairs behind.
@MainActor
final class AppModelAccountThresholdsTests: XCTestCase {
    /// 68% of the 5-hour window: under the 75% default. Read a minute before
    /// the fixture's clock (1 000), in a window that resets in an hour.
    private func saveSnapshot(
        _ fixture: AlertsFixture,
        accountID: UUID,
        at time: TimeInterval = 940,
        resetsAt: TimeInterval = 4_600
    ) async throws {
        try await fixture.snapshots.save(UsageSnapshot(
            accountID: accountID,
            fetchedAt: Date(timeIntervalSince1970: time),
            fiveHour: UsageWindow(
                kind: .fiveHour, remainingFraction: 0.32, resetsAt: Date(timeIntervalSince1970: resetsAt)
            ),
            weekly: nil
        ))
    }

    private func signIn(_ fixture: AlertsFixture, label: String) async throws -> AccountRecord {
        let sessionID = try fixture.model.beginSignIn(provider: .claude)
        try await fixture.model.completeSignIn(sessionID: sessionID, label: label)
        return try XCTUnwrap(fixture.model.accounts.first { $0.label == label })
    }

    func testOnlyTheAccountWithItsOwnWarningIsNotified() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try makeAlertsFixture(directory: directory)
        try await fixture.model.load(startBackgroundRefresh: false)
        let own = try await signIn(fixture, label: "Own")
        let other = try await signIn(fixture, label: "Other")
        try await fixture.model.setUsageAlertsEnabled(true)
        try await saveSnapshot(fixture, accountID: own.id)
        try await saveSnapshot(fixture, accountID: other.id)
        await fixture.model.flushAlertEvaluations()
        let before = await fixture.scheduler.posts
        XCTAssertTrue(before.isEmpty, "68% must not cross the 75% default")

        try await fixture.model.setOwnThresholds(true, accountID: own.id)
        await fixture.model.flushAlertEvaluations()
        let afterSwitch = await fixture.scheduler.posts
        XCTAssertTrue(afterSwitch.isEmpty, "switching on copies the provider's pair: nothing changes yet")

        // No snapshot arrives after this — the edit is the only event.
        try await fixture.model.setAccountThresholds(
            warning: .set(60), critical: .keep, accountID: own.id, provider: .claude, window: .fiveHour
        )
        await fixture.model.flushAlertEvaluations()

        let posts = await fixture.scheduler.posts
        XCTAssertEqual(posts.count, 1, "only the account with its own 60% warning has crossed")
        let post = try XCTUnwrap(posts.first)
        XCTAssertTrue(post.title.contains("60%"), "the post states the account's own 60%, got \(post.title)")
        XCTAssertTrue(
            (post.title + post.body).contains("Own"),
            "the post names the account with its own threshold, got \(post.title) / \(post.body)"
        )
    }

    func testSwitchingOwnThresholdsOffFollowsTheProviderAgain() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try makeAlertsFixture(directory: directory)
        try await fixture.model.load(startBackgroundRefresh: false)
        let own = try await signIn(fixture, label: "Own")
        try await fixture.model.setUsageAlertsEnabled(true)
        // The provider warns at 60%; the account's own pair holds it at 90%.
        try await fixture.model.setWarningPercent(60, provider: .claude, window: .fiveHour)
        try await fixture.model.setOwnThresholds(true, accountID: own.id)
        try await fixture.model.setAccountThresholds(
            warning: .set(90), critical: .set(95), accountID: own.id, provider: .claude, window: .fiveHour
        )
        try await saveSnapshot(fixture, accountID: own.id)
        await fixture.model.flushAlertEvaluations()
        let before = await fixture.scheduler.posts
        XCTAssertTrue(before.isEmpty, "68% is under the account's own 90%")

        try await fixture.model.setOwnThresholds(false, accountID: own.id)
        await fixture.model.flushAlertEvaluations()

        let posts = await fixture.scheduler.posts
        XCTAssertEqual(posts.count, 1, "back on the provider's 60%, 68% has crossed")
        XCTAssertFalse(fixture.model.settings.data.hasOwnThresholds(accountID: own.id, provider: .claude))
    }

    func testRemovingAnAccountRemovesItsOwnThresholds() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try makeAlertsFixture(directory: directory)
        try await fixture.model.load(startBackgroundRefresh: false)
        let own = try await signIn(fixture, label: "Own")
        let other = try await signIn(fixture, label: "Other")
        try await fixture.model.setOwnThresholds(true, accountID: own.id)
        try await fixture.model.setOwnThresholds(true, accountID: other.id)

        try await fixture.model.removeAccount(id: own.id)

        let data = fixture.model.settings.data
        XCTAssertFalse(data.hasOwnThresholds(accountID: own.id, provider: .claude))
        XCTAssertTrue(data.hasOwnThresholds(accountID: other.id, provider: .claude), "another account's pairs are kept")
    }

    // MARK: - Only a reading that still describes the present

    /// An edit can come long after the last poll. A reading whose window has
    /// since reset says nothing about the new window: the edit must neither
    /// alert on it nor mark the tier as notified.
    func testAnEditDoesNotAlertOnAReadingItsWindowHasResetSince() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try makeAlertsFixture(directory: directory)
        try await fixture.model.load(startBackgroundRefresh: false)
        let own = try await signIn(fixture, label: "Own")
        try await fixture.model.setUsageAlertsEnabled(true)
        try await fixture.model.setOwnThresholds(true, accountID: own.id)
        // Read at 940; the window reset at 950; the clock says 1 000.
        try await saveSnapshot(fixture, accountID: own.id, at: 940, resetsAt: 950)
        await fixture.model.flushAlertEvaluations()

        try await fixture.model.setAccountThresholds(
            warning: .set(60), critical: .keep, accountID: own.id, provider: .claude, window: .fiveHour
        )
        await fixture.model.flushAlertEvaluations()

        let afterEdit = await fixture.scheduler.posts
        XCTAssertTrue(afterEdit.isEmpty, "68% belongs to a window that has already reset")
        XCTAssertNil(
            fixture.model.alertStateForTesting(accountID: own.id)?.fiveHour.notifiedTier,
            "and it must not mark the new window's warning as given"
        )
    }

    /// The sink also fires when nothing new was read for an account — here,
    /// another account's poll. It must not then alert on the reading the
    /// edit just refused.
    func testAnotherAccountsPollDoesNotAlertOnAReadingItsWindowHasResetSince() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try makeAlertsFixture(directory: directory)
        try await fixture.model.load(startBackgroundRefresh: false)
        let own = try await signIn(fixture, label: "Own")
        let other = try await signIn(fixture, label: "Other")
        try await fixture.model.setUsageAlertsEnabled(true)
        try await fixture.model.setOwnThresholds(true, accountID: own.id)
        try await saveSnapshot(fixture, accountID: own.id, at: 940, resetsAt: 950)
        try await fixture.model.setAccountThresholds(
            warning: .set(60), critical: .keep, accountID: own.id, provider: .claude, window: .fiveHour
        )
        await fixture.model.flushAlertEvaluations()

        // 68% on the other account: under its 75%, so it posts nothing itself.
        try await saveSnapshot(fixture, accountID: other.id)
        await fixture.model.flushAlertEvaluations()

        let posts = await fixture.scheduler.posts
        XCTAssertTrue(posts.isEmpty, "got \(posts.map(\.title))")
        XCTAssertNil(fixture.model.alertStateForTesting(accountID: own.id)?.fiveHour.notifiedTier)
    }

    /// A reading is true when it is fetched. One taken just before a reset
    /// reaches the sink a moment later (its save comes first), possibly
    /// after the reset: the crossing it shows is still alerted, once.
    func testANewReadingIsJudgedEvenIfItsWindowResetBeforeItWasPublished() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try makeAlertsFixture(directory: directory)
        try await fixture.model.load(startBackgroundRefresh: false)
        let own = try await signIn(fixture, label: "Own")
        let other = try await signIn(fixture, label: "Other")
        try await fixture.model.setUsageAlertsEnabled(true)
        try await fixture.model.setWarningPercent(60, provider: .claude, window: .fiveHour)

        // Read at 940 with 68% used; its window reset at 950; the clock says 1 000.
        try await saveSnapshot(fixture, accountID: own.id, at: 940, resetsAt: 950)
        await fixture.model.flushAlertEvaluations()
        let first = await fixture.scheduler.posts
        XCTAssertEqual(first.count, 1, "the reading is new: it is judged as it was fetched")

        // Replayed by another account's poll: nothing more.
        try await fixture.snapshots.save(UsageSnapshot(
            accountID: other.id,
            fetchedAt: Date(timeIntervalSince1970: 960),
            fiveHour: UsageWindow(kind: .fiveHour, remainingFraction: 0.90, resetsAt: Date(timeIntervalSince1970: 4_600)),
            weekly: nil
        ))
        await fixture.model.flushAlertEvaluations()
        let second = await fixture.scheduler.posts
        XCTAssertEqual(second.count, 1)
    }

    /// After a relaunch the readings come from disk: none of them has just
    /// arrived, whatever the sink has or has not seen in this run.
    func testAReadingLoadedAtLaunchIsNotTakenForANewOne() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let before = try makeAlertsFixture(directory: directory)
        try await before.model.load(startBackgroundRefresh: false)
        let own = try await signIn(before, label: "Own")
        let other = try await signIn(before, label: "Other")
        try await before.model.setUsageAlertsEnabled(true)
        // 68%, under the 75% default: nothing is notified in the first run.
        try await saveSnapshot(before, accountID: own.id, at: 940, resetsAt: 950)
        await before.model.flushAlertEvaluations()

        let scheduler = NotificationSchedulingSpy()
        let fixture = try makeAlertsFixture(directory: directory, scheduler: scheduler)
        try await fixture.model.load(startBackgroundRefresh: false)
        try await fixture.model.setOwnThresholds(true, accountID: own.id)
        try await fixture.model.setAccountThresholds(
            warning: .set(60), critical: .keep, accountID: own.id, provider: .claude, window: .fiveHour
        )
        await fixture.model.flushAlertEvaluations()
        try await saveSnapshot(fixture, accountID: other.id)
        await fixture.model.flushAlertEvaluations()

        let posts = await scheduler.posts
        XCTAssertTrue(posts.isEmpty, "got \(posts.map(\.title))")
        XCTAssertNil(fixture.model.alertStateForTesting(accountID: own.id)?.fiveHour.notifiedTier)
    }

    /// Usage alerts switched on during launch makes the master switch read
    /// true before the stored readings and the stored alert memory are in.
    /// Nothing may be judged that early: the decision would start from an
    /// empty memory and its save could replace what is stored.
    func testNothingIsJudgedBeforeTheStartupLoadHasFinished() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let before = try makeAlertsFixture(directory: directory)
        try await before.model.load(startBackgroundRefresh: false)
        let own = try await signIn(before, label: "Own")
        let other = try await signIn(before, label: "Other")
        // 80% used, past the 75% default, in a window that has since reset.
        try await before.snapshots.save(UsageSnapshot(
            accountID: own.id,
            fetchedAt: Date(timeIntervalSince1970: 940),
            fiveHour: UsageWindow(kind: .fiveHour, remainingFraction: 0.20, resetsAt: Date(timeIntervalSince1970: 950)),
            weekly: nil
        ))
        var stored = AccountAlertState()
        stored.weekly.dismissedTier = .critical
        try await before.alertStateStore.save(stored, for: other.id)

        let gate = HydrationGate()
        gate.arm()
        let fixture = try makeAlertsFixture(directory: directory, hydrationGate: gate)
        try await fixture.model.setUsageAlertsEnabled(true)
        let loading = Task { try await fixture.model.load(startBackgroundRefresh: false) }
        await gate.waitUntilSuspended()
        await fixture.model.flushAlertEvaluations()

        XCTAssertNil(
            fixture.alertStateStore.state(for: own.id).fiveHour.notifiedTier,
            "no decision was made, or saved, while the app was still loading"
        )
        XCTAssertEqual(fixture.alertStateStore.state(for: other.id), stored, "the stored memory is intact")
        gate.release()
        try await loading.value
    }

    /// A reading that arrived while Usage alerts was off has been seen: it
    /// is not a new one once alerts are on.
    func testAReadingThatArrivedWhileAlertsWereOffIsNotTakenForANewOne() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try makeAlertsFixture(directory: directory)
        try await fixture.model.load(startBackgroundRefresh: false)
        let own = try await signIn(fixture, label: "Own")
        let other = try await signIn(fixture, label: "Other")
        try await saveSnapshot(fixture, accountID: own.id, at: 940, resetsAt: 950)

        try await fixture.model.setUsageAlertsEnabled(true)
        try await fixture.model.setOwnThresholds(true, accountID: own.id)
        try await fixture.model.setAccountThresholds(
            warning: .set(60), critical: .keep, accountID: own.id, provider: .claude, window: .fiveHour
        )
        await fixture.model.flushAlertEvaluations()
        try await saveSnapshot(fixture, accountID: other.id)
        await fixture.model.flushAlertEvaluations()

        let posts = await fixture.scheduler.posts
        XCTAssertTrue(posts.isEmpty, "got \(posts.map(\.title))")
    }

    /// The same edit on a reading that is still current does alert — the
    /// other half of the rule above.
    func testAnEditAlertsOnAReadingThatIsStillCurrent() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try makeAlertsFixture(directory: directory)
        try await fixture.model.load(startBackgroundRefresh: false)
        let own = try await signIn(fixture, label: "Own")
        try await fixture.model.setUsageAlertsEnabled(true)
        try await fixture.model.setOwnThresholds(true, accountID: own.id)
        try await saveSnapshot(fixture, accountID: own.id)

        try await fixture.model.setAccountThresholds(
            warning: .set(60), critical: .keep, accountID: own.id, provider: .claude, window: .fiveHour
        )
        await fixture.model.flushAlertEvaluations()

        let posts = await fixture.scheduler.posts
        XCTAssertEqual(posts.count, 1)
    }

    // MARK: - While notifications are not allowed

    /// A poll while notifications are denied still records the crossing (it
    /// posts nothing). An edit must leave the same record, or what happens
    /// once notifications are allowed would depend on whether a poll
    /// happened to fall between two edits.
    func testAnEditRecordsTheCrossingWhileNotificationsAreDenied() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let scheduler = NotificationSchedulingSpy()
        await scheduler.setAuthorizationStatusResult(false)
        await scheduler.setAuthorizationResult(false)
        let fixture = try makeAlertsFixture(directory: directory, scheduler: scheduler)
        try await fixture.model.load(startBackgroundRefresh: false)
        let own = try await signIn(fixture, label: "Own")
        try await fixture.model.setUsageAlertsEnabled(true)
        XCTAssertTrue(fixture.model.settings.usageAlertsEnabled, "the switch stays on while macOS says no")
        try await fixture.model.setOwnThresholds(true, accountID: own.id)
        try await saveSnapshot(fixture, accountID: own.id)
        await fixture.model.flushAlertEvaluations()

        try await fixture.model.setAccountThresholds(
            warning: .set(60), critical: .keep, accountID: own.id, provider: .claude, window: .fiveHour
        )
        await fixture.model.flushAlertEvaluations()

        let posts = await fixture.scheduler.posts
        XCTAssertTrue(posts.isEmpty, "nothing is posted without permission")
        XCTAssertEqual(
            fixture.model.alertStateForTesting(accountID: own.id)?.fiveHour.notifiedTier,
            .warning,
            "the crossing is recorded exactly as a poll would have recorded it"
        )
    }

    // MARK: - Quitting

    /// The switch is a write with no text field behind it: a quit right
    /// after the click must wait for it like any Settings edit.
    func testAQuitRightAfterTheSwitchWaitsForItsWrite() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try makeAlertsFixture(directory: directory)
        try await fixture.model.load(startBackgroundRefresh: false)
        let own = try await signIn(fixture, label: "Own")

        fixture.model.requestSetOwnThresholds(true, accountID: own.id)

        XCTAssertTrue(fixture.model.requiresTerminationPreparation, "the write is pending from the click")
        _ = await fixture.model.prepareForTermination()
        XCTAssertTrue(fixture.model.settings.data.hasOwnThresholds(accountID: own.id, provider: .claude))
        XCTAssertFalse(fixture.model.requiresTerminationPreparation)
    }

    /// An edit saves in milliseconds; the alert it causes is still queued
    /// when the save returns. A quit in that gap must wait for the alert
    /// too, not leave at once because no edit is pending any more.
    func testAQuitRightAfterASavedEditWaitsForItsAlert() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try makeAlertsFixture(directory: directory)
        try await fixture.model.load(startBackgroundRefresh: false)
        let own = try await signIn(fixture, label: "Own")
        try await fixture.model.setUsageAlertsEnabled(true)
        try await fixture.model.setOwnThresholds(true, accountID: own.id)
        try await saveSnapshot(fixture, accountID: own.id)
        await fixture.model.flushAlertEvaluations()
        XCTAssertFalse(fixture.model.requiresTerminationPreparation, "nothing is pending before the edit")

        try await fixture.model.setAccountThresholds(
            warning: .set(60), critical: .keep, accountID: own.id, provider: .claude, window: .fiveHour
        )

        XCTAssertTrue(fixture.model.requiresTerminationPreparation, "the alert is still on its way")
        _ = await fixture.model.prepareForTermination()
        let posts = await fixture.scheduler.posts
        XCTAssertEqual(posts.count, 1)
        XCTAssertFalse(fixture.model.requiresTerminationPreparation)
    }

    /// A row still focused at quit is saved by the quit. That save is a
    /// crossing: its notification must be out before the app may exit, or the
    /// next launch finds the tier already recorded and never posts it.
    func testAQuitWithAFocusedRowPostsTheAlertItsSaveCaused() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try makeAlertsFixture(directory: directory)
        try await fixture.model.load(startBackgroundRefresh: false)
        let own = try await signIn(fixture, label: "Own")
        try await fixture.model.setUsageAlertsEnabled(true)
        try await fixture.model.setOwnThresholds(true, accountID: own.id)
        try await saveSnapshot(fixture, accountID: own.id)
        await fixture.model.flushAlertEvaluations()
        let editor = SettingsEditors.accountThresholdRow(
            accountID: own.id,
            provider: .claude,
            window: .fiveHour,
            cycle: fixture.model.settings.ownThresholdsCycle(accountID: own.id),
            stored: .default,
            in: fixture.model.pendingEdits,
            save: SettingsEditors.accountThresholdsSave(fixture.model),
            onError: { _ in }
        )

        editor.focusChanged(to: .warning)
        editor.warningText = "60"
        XCTAssertTrue(fixture.model.requiresTerminationPreparation)
        _ = await fixture.model.prepareForTermination()

        // No `flushAlertEvaluations()` here: the quit itself must have waited.
        let posts = await fixture.scheduler.posts
        XCTAssertEqual(posts.count, 1, "the alert the saved draft caused is posted before the quit goes on")
    }
}
