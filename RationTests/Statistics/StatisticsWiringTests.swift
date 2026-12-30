import AppKit
import Combine
import SwiftUI
import XCTest
@testable import Ration

@MainActor
final class StatisticsWiringTests: XCTestCase {
    func testThePopoverFooterOpensStatistics() throws {
        let fixture = try makeAlertsFixture()
        defer { fixture.removeFiles() }
        var opened = 0
        let content = MenuBarContent(
            model: fixture.model, history: fixture.model.history, pinSnapshot: AccountPinSnapshot(),
            settings: fixture.model.settings,
            onAddAccount: {}, onSettings: {}, onAbout: {}, onHistory: {}, onOpenSignIn: { _ in },
            onOpenSetupGuide: {}, attentionPresence: AttentionDropPresence(), onStatistics: { opened += 1 }
        )
        content.menuBarView.onStatistics()
        XCTAssertEqual(opened, 1)
    }

    /// Numbers follow the app's language, as the money and tokens beside them do.
    func testTheFileCountFollowsTheLanguageNotTheRegion() {
        let line = StatisticsCopy.notice(.counting(.codex, done: 41, total: 9_876), locale: Locale(identifier: "en_DE"))
        XCTAssertTrue(line.contains("9,876"), line)
    }

    /// The filter follows the account list: Claude's only, renewal day included.
    func testTheAccountListFollowsTheStore() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AccountStore(fileURL: directory.appending(path: "accounts.json"))
        let claude = AccountRecord(id: UUID(), provider: .claude, label: "Work", webProfileID: UUID(), displayOrder: 0,
                                   createdAt: Date(timeIntervalSince1970: 0))
        try await store.add(claude)
        try await store.add(AccountRecord(id: UUID(), provider: .chatGPT, label: "Other", webProfileID: UUID(), displayOrder: 1,
                                          createdAt: Date(timeIntervalSince1970: 0)))
        let fixture = try makeAlertsFixture(directory: directory)
        var seen: [[StatisticsAccount]] = []
        let watching = fixture.model.statisticsAccounts.sink { seen.append($0) }
        try await fixture.model.load(startBackgroundRefresh: false)
        try await fixture.model.requestSetBillingRenewalDay(accountID: claude.id, day: 12).value
        XCTAssertEqual(seen.last, [StatisticsAccount(id: claude.id, label: claude.historyLabel, renewalDay: 12)])
        XCTAssertEqual(seen.first, [])
        watching.cancel()
        fixture.model.stop()
    }

    /// The chart's colours stay clear of both grounds (3:1), light and dark.
    func testSeriesColoursAreVisibleOnTheWindowsGround() {
        for appearance in [NSAppearance.Name.darkAqua, .aqua] {
            let ink = resolvedHex(Theme.inkNS, appearance)
            for color in StatisticsPalette.families {
                XCTAssertGreaterThanOrEqual(contrast(resolvedHex(color, appearance), ink), 3)
            }
        }
    }
}
