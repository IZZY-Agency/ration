import WebKit
import XCTest
@testable import Ration

/// Which page a usage read runs on: the provider's website, or the empty
/// stand-in that costs a fraction of it.
@MainActor
final class ProviderPagesTests: XCTestCase {
    private let account = UUID()
    private var clock = Date(timeIntervalSince1970: 1_798_000_000)
    private var loads: [String] = []
    /// What the scripted view shows.
    private var shown = "nothing"

    private func makePages(standIn: Bool = true) -> ProviderPages {
        let empty: ProviderPages.Step = { [unowned self] _ in
            if shown != "stand-in" { loads.append("stand-in") }
            shown = "stand-in"
        }
        return ProviderPages(
            website: { [unowned self] _ in
                if shown != "website" { loads.append("website") }
                shown = "website"
            },
            standIn: standIn ? empty : nil,
            shows: { [unowned self] _ in
                switch shown {
                case "website": .website
                case "stand-in": .standIn
                default: .nothing
                }
            },
            now: { [unowned self] in clock }
        )
    }

    private func read(_ pages: ProviderPages, _ body: @MainActor () async throws -> Int = { 1 }) async throws -> Int {
        try await pages.read(for: account, in: WKWebView(), body)
    }

    func testTheFirstReadUsesTheWebsiteAndLaterReloadsTheStandIn() async throws {
        let pages = makePages()
        _ = try await read(pages)
        _ = try await read(pages)
        XCTAssertEqual(loads, ["website"], "a page still loaded is used as it is")
        // Memory pressure drops the page before each of the next polls.
        for _ in 0..<3 {
            shown = "nothing"
            clock += 300
            _ = try await read(pages)
        }
        XCTAssertEqual(loads, ["website", "stand-in", "stand-in", "stand-in"])
    }

    func testAStandInStillLoadedIsNotLoadedAgain() async throws {
        let pages = makePages()
        _ = try await read(pages)
        shown = "nothing"
        _ = try await read(pages)
        _ = try await read(pages)
        XCTAssertEqual(loads, ["website", "stand-in"])
    }

    func testTheWebsiteIsVisitedOnceADay() async throws {
        let pages = makePages()
        _ = try await read(pages)
        shown = "nothing"
        _ = try await read(pages)
        clock += 24 * 3_600
        _ = try await read(pages)
        XCTAssertEqual(loads, ["website", "stand-in", "website"])
        shown = "nothing"
        _ = try await read(pages)
        XCTAssertEqual(loads.last, "stand-in", "the day starts again")
    }

    func testEachAccountHasItsOwnDay() async throws {
        let pages = makePages()
        _ = try await read(pages)
        shown = "nothing"
        _ = try await pages.read(for: UUID(), in: WKWebView()) { 1 }
        XCTAssertEqual(loads, ["website", "website"])
    }

    /// A refusal on the stand-in can be about the page (a bot check, a session
    /// only the website renews), so it is no proof until the website agrees.
    func testARefusalOnTheStandInIsTriedAgainOnTheWebsite() async throws {
        for refusal in [ProviderError.authenticationRequired, .integrationChanged, .transport, .server(statusCode: 0), .server(statusCode: 404)] {
            let pages = makePages()
            shown = "nothing"
            _ = try await read(pages)
            shown = "nothing"
            loads = []
            let value = try await read(pages) {
                if shown == "stand-in" { throw refusal }
                return 7
            }
            XCTAssertEqual(value, 7, "\(refusal)")
            XCTAssertEqual(loads, ["stand-in", "website"], "\(refusal)")
        }
    }

    func testWhatTheWebsiteSaysIsFinal() async throws {
        let pages = makePages()
        _ = try await read(pages)
        shown = "nothing"
        loads = []
        var reads = 0
        do {
            _ = try await read(pages) {
                reads += 1
                throw ProviderError.authenticationRequired
            }
            XCTFail("signed out")
        } catch { XCTAssertEqual(error as? ProviderError, .authenticationRequired) }
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(loads, ["stand-in", "website"])
    }

    /// A busy or failing provider answers the same on any page.
    func testAnErrorThatIsNotAboutThePageLoadsNothingMore() async throws {
        let errors: [any Error] = [ProviderError.rateLimited(retryAt: nil), ProviderError.server(statusCode: 503), ProviderError.offline,
                                   WebUsageClientError.timedOut, CancellationError()]
        for error in errors {
            let pages = makePages()
            shown = "nothing"
            _ = try await read(pages)
            shown = "nothing"
            loads = []
            do {
                _ = try await read(pages) { throw error }
                XCTFail("\(error)")
            } catch {}
            XCTAssertEqual(loads, ["stand-in"], "\(error)")
        }
    }

    /// Reads once on the website, then drops the page, as memory pressure does.
    private func makeSettledPages() async throws -> ProviderPages {
        let pages = makePages()
        shown = "nothing"
        _ = try await read(pages)
        shown = "nothing"
        loads = []
        return pages
    }

    func testAnAccountTheStandInIsRefusedForUsesTheWebsiteForADay() async throws {
        let pages = try await makeSettledPages()
        let picky: @MainActor () async throws -> Int = { [unowned self] in
            if shown == "stand-in" { throw ProviderError.server(statusCode: 403) }
            return 1
        }
        for _ in 0..<3 {
            _ = try await read(pages, picky)
            shown = "nothing"
            clock += 300
        }
        XCTAssertEqual(loads, ["stand-in", "website", "website", "website"], "not refused again at every poll")
        clock += 24 * 3_600
        _ = try await read(pages, picky)
        shown = "nothing"
        _ = try await read(pages, picky)
        XCTAssertEqual(loads.suffix(3), ["website", "stand-in", "website"], "tried again a day later")
    }

    /// Signed out: as before there was a stand-in, the website is asked, and
    /// not both pages at every poll.
    func testASignedOutAccountUsesTheWebsiteUntilItWorks() async throws {
        let pages = try await makeSettledPages()
        var signedIn = false
        let session: @MainActor () async throws -> Int = {
            if !signedIn { throw ProviderError.authenticationRequired }
            return 1
        }
        for _ in 0..<3 {
            _ = try? await read(pages, session)
            shown = "nothing"
        }
        XCTAssertEqual(loads, ["stand-in", "website", "website", "website"])
        signedIn = true
        _ = try await read(pages, session)
        shown = "nothing"
        _ = try await read(pages, session)
        XCTAssertEqual(loads.suffix(2), ["website", "stand-in"], "the account was at fault, not the page")
    }

    func testAfterAHungStandInTheNextReadUsesTheWebsite() async throws {
        let pages = try await makeSettledPages()
        _ = try? await read(pages) { throw WebUsageClientError.timedOut }
        XCTAssertEqual(loads, ["stand-in"], "the caller drops the view first")
        for _ in 0..<2 {
            shown = "nothing"
            _ = try await read(pages)
        }
        XCTAssertEqual(loads, ["stand-in", "website", "website"])
    }

    func testAStandInThatDoesNotLoadIsReplacedByTheWebsite() async throws {
        var standInLoads = 0
        let pages = ProviderPages(website: { [unowned self] _ in loads.append("website") },
                                  standIn: { _ in standInLoads += 1; throw ProviderError.transport }, shows: { _ in .nothing })
        _ = try await read(pages)
        let value = try await read(pages) { 5 }
        XCTAssertEqual(value, 5)
        XCTAssertEqual(standInLoads, 1)
        XCTAssertEqual(loads, ["website", "website"])
    }

    /// Plan, credits and past cycles keep their failures to themselves, so a
    /// bot check in front of only those is noticed here.
    func testABotCheckOnASideReadSendsTheNextReadToTheWebsite() async throws {
        let pages = try await makeSettledPages()
        let view = WKWebView()
        func poll() async throws { _ = try await pages.read(for: account, in: view) { 1 } }
        try await poll()
        XCTAssertFalse(pages.isPageFault(ProviderError.transport, began: .standIn, in: view), "an ordinary failure")
        XCTAssertFalse(pages.isPageFault(WebUsageClientError.challenged, began: .website, in: view))
        try await poll()
        XCTAssertEqual(loads, ["stand-in"], "nothing to look into yet")
        XCTAssertTrue(pages.isPageFault(WebUsageClientError.challenged, began: .standIn, in: view))
        try await poll()
        XCTAssertEqual(loads, ["stand-in", "website"])
        XCTAssertTrue(pages.isPageFault(ProviderError.transport, began: .standIn, in: view), "its page was replaced")
    }

    /// An ordinary refusal of a side read is worth one visit, not a day of
    /// them: the usage read has nothing against the stand-in. A hang is.
    func testASideReadsRefusalIsWorthOneVisitAndAHangADay() async throws {
        for (error, days) in [(ProviderError.authenticationRequired as any Error, false), (ProviderError.integrationChanged, false),
                              (ProviderError.server(statusCode: 403), false), (WebUsageClientError.timedOut, true)] {
            let pages = try await makeSettledPages()
            let view = WKWebView()
            func poll() async throws { shown = "nothing"; _ = try await pages.read(for: account, in: view) { 1 } }
            try await poll()
            XCTAssertTrue(pages.isPageFault(error, began: .standIn, in: view))
            try await poll()
            try await poll()
            XCTAssertEqual(loads, ["stand-in", "website", days ? "website" : "stand-in"], "\(error)")
        }
        let pages = try await makeSettledPages()
        shown = "stand-in"
        for error in [ProviderError.server(statusCode: 502), .rateLimited(retryAt: nil), .offline] {
            XCTAssertFalse(pages.isPageFault(error, began: .standIn, in: WKWebView()), "the provider's own trouble")
        }
    }

    /// Good limits are kept when only the reset credits meet a bot check.
    func testChatGPTsUsageSurvivesABotCheckOnTheResetCredits() async throws {
        let view = try await makeView(at: ChatGPTUsagePage.standIn)
        var reads = 0
        let client = WebUsageClient { [unowned self] _, _, _ in
            reads += 1
            let credits: [String: Any] = shown == "stand-in" ? ["status": 403, "body": "", "challenged": true] : ["status": 200, "body": #"{"credits":[]}"#]
            return ["status": 200, "resetCredits": credits,
                    "body": #"{"rate_limit":{"primary_window":{"used_percent":10,"limit_window_seconds":18000,"reset_at":1790010000},"secondary_window":{"used_percent":20,"limit_window_seconds":604800,"reset_at":1790500000}}}"#]
        }
        shown = "nothing"
        let adapter = ChatGPTProviderAdapter(client: client, pages: makePages())
        _ = try await adapter.fetchUsage(accountID: account, in: view)
        shown = "nothing"
        let snapshot = try await adapter.fetchUsage(accountID: account, in: view)
        XCTAssertNotNil(snapshot.weekly)
        XCTAssertNil(snapshot.resetCredits, "not read: the previous ones stay")
        XCTAssertEqual(reads, 2, "not asked twice")
        _ = try await adapter.fetchUsage(accountID: account, in: view)
        XCTAssertEqual(loads, ["website", "stand-in", "website"])
    }

    /// Past cycles: a page a poll put in the read's place, whichever it began
    /// on, and an ordinary refusal on the stand-in, both hand the day back.
    /// The website's own refusal spends it.
    func testCursorsPastCyclesAreHandedBackWhenThePageWasAtFault() async throws {
        let view = try await makeView(at: URL(string: "https://cursor.com/dashboard")!)
        let spend: [String: Any] = ["status": 200, "body": #"{"membershipType":"pro","periodStartMs":1796083200000,"periodEndMs":1798761600000,"spentCents":5}"#]
        var history: @MainActor () async throws -> Any? = { ["status": 401, "body": ""] }
        let client = WebUsageClient { _, arguments, _ in arguments["months"] == nil ? spend : try await history() }
        shown = "nothing"
        let adapter = CursorProviderAdapter(client: client, sleep: { _ in }, pages: makePages())
        func pastCycles(_ dispatch: @escaping @MainActor () throws -> Void = {}) async -> (any Error)? {
            let request = CursorHistoryRequest(months: [.init(year: 2026, month: 10)], currentPeriodStart: .now)
            do { _ = try await adapter.fetchCursorSpendHistory(request, mayDispatch: dispatch, in: view); return nil } catch { return error }
        }
        _ = try await adapter.fetchUsage(accountID: account, in: view)
        var error = await pastCycles()
        XCTAssertEqual(error as? ProviderError, .authenticationRequired, "the website's word")
        error = await pastCycles { throw CursorHistoryReadVetoed() }
        XCTAssertTrue(error is CursorHistoryReadVetoed, "a veto stays one")

        history = { [unowned self] in
            clock += 25 * 3_600    // the daily visit falls due under the read
            _ = try await adapter.fetchUsage(accountID: account, in: view)
            throw ProviderError.transport
        }
        error = await pastCycles()
        XCTAssertTrue(error is CursorHistoryReadVetoed, "\(String(describing: error))")

        shown = "nothing"
        _ = try await adapter.fetchUsage(accountID: account, in: view)
        XCTAssertEqual(shown, "stand-in")
        history = { ["status": 200, "body": "{}"] }
        error = await pastCycles()
        XCTAssertTrue(error is CursorHistoryReadVetoed, "\(String(describing: error))")
        _ = try await adapter.fetchUsage(accountID: account, in: view)
        XCTAssertEqual(shown, "website")
        error = await pastCycles()
        XCTAssertEqual(error as? ProviderError, .integrationChanged)
    }

    /// Credits that hang on the stand-in are asked for on the website next.
    func testClaudesCreditsThatHangOnTheStandInMoveToTheWebsite() async throws {
        let organization = UUID().uuidString.lowercased()
        let client = WebUsageClient { script, arguments, _ in
            if script.contains("lastActiveOrg") { return organization }
            if (arguments["path"] as? String)?.hasSuffix("credits") == true { throw WebUsageClientError.timedOut }
            return ["status": 200, "body": #"{"five_hour":{"utilization":5,"resets_at":null},"seven_day":{"utilization":53,"resets_at":null}}"#]
        }
        let view = WKWebView()
        shown = "nothing"
        let adapter = ClaudeProviderAdapter(client: client, pages: makePages())
        _ = try await adapter.fetchUsage(accountID: account, in: view)
        shown = "nothing"
        let snapshot = try await adapter.fetchUsage(accountID: account, in: view)
        do {
            _ = try await adapter.fetchUsageCredits(for: snapshot, in: view)
            XCTFail("hangs")
        } catch { XCTAssertEqual(error as? WebUsageClientError, .timedOut, "the view is still recycled on it") }
        shown = "nothing"
        _ = try await adapter.fetchUsage(accountID: account, in: view)
        XCTAssertEqual(loads, ["website", "stand-in", "website"])
    }

    /// A page open for more than a day is no visit: it is loaded anew.
    func testTheDailyVisitIsARealOneThoughTheWebsiteIsStillOpen() async throws {
        let pages = makePages()
        _ = try await read(pages)
        clock += 23 * 3_600
        _ = try await read(pages)
        XCTAssertEqual(loads, ["website"])
        clock += 3_600
        _ = try await read(pages)
        _ = try await read(pages)
        XCTAssertEqual(loads, ["website", "stand-in", "website"])
    }

    /// The view is the user's once a sign-in window has it, whatever the read
    /// that was under way makes of that.
    func testNothingIsLoadedOverASignInWindow() async throws {
        final class Window: @unchecked Sendable { var isOpen = false }
        let window = Window()
        let pages = try await makeSettledPages()
        await ProviderPages.$isTaken.withValue({ window.isOpen }) {
            do {
                _ = try await read(pages) {
                    window.isOpen = true
                    shown = "nothing"    // the window loads its own page
                    throw ProviderError.transport
                }
                XCTFail("interrupted")
            } catch { XCTAssertTrue(error is CancellationError, "\(error): says nothing about the account") }
            shown = "nothing"
            _ = try? await read(pages)
        }
        XCTAssertEqual(loads, ["stand-in"])
        shown = "nothing"
        _ = try await read(pages)
        XCTAssertEqual(loads, ["stand-in", "website"], "looked into once the window is closed")
    }

    /// Through the real reader: a 200 that makes no sense is tried again too.
    func testClaudesUnreadableAnswerOnTheStandInIsTriedAgainOnTheWebsite() async throws {
        let organization = UUID().uuidString.lowercased()
        let client = WebUsageClient { [unowned self] script, _, _ in
            if script.contains("lastActiveOrg") { return organization }
            let body = shown == "stand-in" ? "<!DOCTYPE html>"
                : #"{"five_hour":{"utilization":5,"resets_at":null},"seven_day":{"utilization":53,"resets_at":null}}"#
            return ["status": 200, "retryAfter": NSNull(), "body": body]
        }
        let adapter = ClaudeProviderAdapter(client: client, pages: makePages())
        _ = try await adapter.fetchUsage(accountID: account, in: WKWebView())
        shown = "nothing"
        let snapshot = try await adapter.fetchUsage(accountID: account, in: WKWebView())
        XCTAssertNotNil(snapshot.weekly)
        XCTAssertEqual(loads, ["website", "stand-in", "website"])
    }

    func testWithoutAStandInEveryReadUsesTheWebsite() async throws {
        let pages = makePages(standIn: false)
        for _ in 0..<2 {
            shown = "nothing"
            _ = try await read(pages)
        }
        XCTAssertEqual(loads, ["website", "website"])
    }

    // MARK: The page itself (a real web view; nothing is requested)

    func testTheStandInIsAnEmptyPageAtTheProvidersAddress() async throws {
        for (page, origin) in [(ClaudeUsagePage.standIn, "https://claude.ai"), (ChatGPTUsagePage.standIn, "https://chatgpt.com"),
                               (CursorUsagePage.standIn, "https://cursor.com")] {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            let view = WKWebView(frame: .zero, configuration: configuration)
            XCTAssertFalse(ProviderStandInPage.isShown(in: view))
            try await ProviderStandInPage.load(page, in: view)
            XCTAssertTrue(ProviderStandInPage.isShown(in: view))
            let found = try await view.callAsyncJavaScript("return location.origin + ' ' + document.scripts.length", contentWorld: .page)
            XCTAssertEqual(found as? String, "\(origin) 0")
            XCTAssertTrue(ClaudeUsagePage.isReady(url: view.url, isLoading: view.isLoading) == (origin == "https://claude.ai"))
        }
        XCTAssertTrue(CursorUsagePage.isReady(url: CursorUsagePage.standIn, isLoading: false), "past cycles are read on it too")
    }

    /// A website that never arrived leaves the stand-in at an address that
    /// looks right.
    func testTheStandInIsNeverTakenForTheWebsiteThatFailedToArrive() async throws {
        let view = try await makeView(at: CursorUsagePage.standIn)
        var arrival = WebsiteArrival()
        for _ in 0..<9 { XCTAssertFalse(try arrival.hasLeftStandIn(view)) }
        XCTAssertThrowsError(try arrival.hasLeftStandIn(view)) { XCTAssertEqual($0 as? ProviderError, .transport) }
        let website = try await makeView(at: URL(string: "https://cursor.com/dashboard")!)
        XCTAssertTrue(try arrival.hasLeftStandIn(website))
    }

    private func makeView(at page: URL) async throws -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.loadSimulatedRequest(URLRequest(url: page), responseHTML: "<!doctype html><title></title>")
        while view.isLoading { try await Task.sleep(for: .milliseconds(20)) }
        return view
    }

    /// Every production script, with Cloudflare answering for the provider: on
    /// the stand-in it is an error of its own, on the website the plain status.
    func testABotCheckIsToldApartOnlyOnTheStandIn() async throws {
        let client = WebUsageClient()
        let request = CursorHistoryRequest(months: [.init(year: 2026, month: 10)], currentPeriodStart: .now)
        let reads: [(URL, @MainActor (WKWebView) async throws -> WebResponseEnvelope)] = [
            (ClaudeUsagePage.standIn, { try await client.fetch(path: "/api/x", expectedOrigin: "https://claude.ai", in: $0) }),
            (ChatGPTUsagePage.standIn, { try await client.fetchChatGPT(in: $0).usage }),
            (CursorUsagePage.standIn, { try await client.fetchCursor(in: $0) }),
            (CursorUsagePage.standIn, { try await client.fetchCursorHistory(months: request.months, currentPeriodStart: request.currentPeriodStart, in: $0) }),
        ]
        for (index, (page, read)) in reads.enumerated() {
            for status in [403, 429, 503] {
                for isWebsite in [false, true] {
                    let address = isWebsite ? URL(string: page.absoluteString.replacingOccurrences(of: "#\(ProviderStandInPage.fragment)", with: ""))! : page
                    let view = try await makeView(at: address)
                    _ = try await view.callAsyncJavaScript("""
                    window.fetch = async () => new Response("<!DOCTYPE html>", { status, headers: { "cf-mitigated": "challenge" } });
                    """, arguments: ["status": status], contentWorld: .defaultClient)
                    do {
                        let answer = try await read(view)
                        XCTAssertTrue(isWebsite, "script \(index), \(status)")
                        XCTAssertEqual(answer.status, status)
                    } catch {
                        XCTAssertFalse(isWebsite, "script \(index), \(status): \(error)")
                        XCTAssertEqual(error as? WebUsageClientError, .challenged)
                    }
                }
            }
        }
    }

    /// Past cycles refused on the stand-in: the day is handed back, and the
    /// next poll visits the website, which the read then runs on.
    func testCursorsPastCyclesRefusedOnTheStandInAreReadAfterAVisit() async throws {
        let view = try await makeView(at: CursorUsagePage.standIn)
        let client = WebUsageClient { _, arguments, view in
            guard arguments["months"] == nil else { return ["status": 403, "body": "", "challenged": true] }
            return ["status": 200, "body": #"{"membershipType":"pro","periodStartMs":1796083200000,"periodEndMs":1798761600000,"spentCents":5}"#]
        }
        shown = "nothing"
        let pages = makePages()
        let adapter = CursorProviderAdapter(client: client, pages: pages)
        _ = try await adapter.fetchUsage(accountID: account, in: view)
        shown = "nothing"
        _ = try await adapter.fetchUsage(accountID: account, in: view)
        let request = CursorHistoryRequest(months: [.init(year: 2026, month: 10)], currentPeriodStart: .now)
        do {
            _ = try await adapter.fetchCursorSpendHistory(request, mayDispatch: {}, in: view)
            XCTFail("refused")
        } catch { XCTAssertTrue(error is CursorHistoryReadVetoed, "\(error)") }
        _ = try await adapter.fetchUsage(accountID: account, in: view)
        XCTAssertEqual(loads, ["website", "stand-in", "website"])
    }
}
