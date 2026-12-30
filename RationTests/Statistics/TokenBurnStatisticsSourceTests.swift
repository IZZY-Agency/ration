import Combine
import XCTest
@testable import Ration

/// The Claude Code engine as the Statistics window reads it: a real pass over
/// synthetic logs, attributed as every other figure is.
@MainActor
final class TokenBurnStatisticsSourceTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_100_000)
    private let work = UUID()

    func testRowsCarryTheProvenAccountAndMatchTheOtherFigures() async throws {
        let base = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: base) }
        let projects = base.appending(path: "projects", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: projects, withIntermediateDirectories: true)
        let iso = ISO8601DateFormatter()
        let lines = [(5.0, "in"), (60.0, "before")].map { minutes, id in
            TokenBurnFixtures.line(id: id, request: id, timestamp: iso.string(from: now.addingTimeInterval(-minutes * 60)))
        }
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: projects.appending(path: "s.jsonl"))
        let identity = SignInIdentity(accountUUID: "acc-W", organizationUUID: "org-W", billingType: "stripe_subscription")
        let model = TokenBurnModel(dependencies: .init(
            folderAccess: FakeFolderAccess(),
            settings: JSONFileStore(fileURL: base.appending(path: "token-burn.json"), defaultValue: TokenBurnSettings()),
            databaseURL: base.appending(path: "token-burn.sqlite"),
            readSignIn: { [now] in (identity, now.addingTimeInterval(-600)) },
            scanInterval: .infinity, readingInterval: .infinity), now: { [now] in now })
        model.linksProvider = { [work] in ["acc-W": work] }

        let off = try await model.statisticsRows(from: .distantPast, to: .distantFuture, byAccount: true)
        XCTAssertEqual(off, [], "off: nothing")
        var changes = 0
        let watching = model.statisticsDidChange.sink { changes += 1 }
        _ = await model.enable(folder: projects)
        await model.scanNow()
        for _ in 0..<100 where changes == 0 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertGreaterThan(changes, 0)
        watching.cancel()

        let rows = try await model.statisticsRows(from: now.addingTimeInterval(-86_400), to: now, byAccount: true)
        XCTAssertEqual(rows.map(\.account), [nil, work], "before the sign-in was proven, then after")
        XCTAssertEqual(rows.map(\.source), [.claudeCode, .claudeCode])
        let plain = try await model.statisticsRows(from: now.addingTimeInterval(-86_400), to: now, byAccount: false)
        XCTAssertEqual(plain.map(\.account), [nil, nil])
        XCTAssertEqual(plain.map(\.total), rows.map(\.total), "the same usage")
        XCTAssertEqual(rows.map(\.total.replies).reduce(0, +), model.total?.replies)
        await model.stop()
    }
}
