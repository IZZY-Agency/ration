import Foundation
import WebKit

/// An empty page at a provider's address, in place of its website. The usage
/// requests need a page of the provider's origin, for its cookies, and nothing
/// on it; the website itself costs seconds of processor time and hundreds of
/// megabytes per account each time it is loaded.
@MainActor
enum ProviderStandInPage {
    /// Marks the page as ours. A fragment never leaves the web view.
    nonisolated static let fragment = "ration-stand-in"

    nonisolated static func url(at address: String) -> URL { URL(string: "\(address)#\(fragment)")! }

    static func isShown(in webView: WKWebView) -> Bool { webView.url?.fragment() == fragment }

    /// Nothing is requested: WebKit takes the page from here as if `page` had
    /// answered with it.
    static func load(_ page: URL, in webView: WKWebView) async throws {
        if isShown(in: webView), !webView.isLoading { return }
        webView.loadSimulatedRequest(URLRequest(url: page), responseHTML: "<!doctype html><title></title>")
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(10))
        while webView.isLoading {
            guard clock.now < deadline else { throw ProviderError.transport }
            try await Task.sleep(for: .milliseconds(20))
        }
        guard isShown(in: webView) else { throw ProviderError.transport }
    }
}

/// Waiting for a website that was asked for over the stand-in. A load that
/// fails before anything arrives leaves the stand-in in place, at an address
/// that looks right: that is no website.
@MainActor
struct WebsiteArrival {
    private var idle = 0

    /// False while the stand-in is still there; throws once it plainly stays.
    mutating func hasLeftStandIn(_ webView: WKWebView) throws -> Bool {
        guard ProviderStandInPage.isShown(in: webView) else { return true }
        if !webView.isLoading { idle += 1 }
        // A second of the callers' polls.
        if idle >= 10 { throw ProviderError.transport }
        return false
    }
}

/// Which page an account's usage read runs on. The website first after a
/// launch and once a day, as only a visit may renew a session; otherwise, when
/// no page is loaded (macOS asked for memory, or the Mac slept), the stand-in.
/// What the stand-in is refused is asked again on the website, and only the
/// website's answer counts.
@MainActor
final class ProviderPages {
    typealias Step = @MainActor (WKWebView) async throws -> Void
    enum Shown { case nothing, standIn, website }

    /// What an account's reads have shown about the stand-in.
    private enum Standing {
        case trusted
        /// It failed; whether the page or the account is at fault is for the
        /// next read, on the website, to say.
        case suspect
        /// A read beside the usage read was refused on it: one visit, which
        /// that read then runs on. The usage read has nothing against it.
        case visitDue
        /// The website answered what the stand-in was refused.
        case refused(since: Date)
        /// The website failed too (signed out, no network): the website until
        /// it works again.
        case down
    }

    static let websiteInterval: TimeInterval = 24 * 3_600

    /// Whether a sign-in window has the view the running read uses. It is the
    /// user's from then on: no page may be loaded over it.
    @TaskLocal static var isTaken: @MainActor @Sendable () -> Bool = { false }

    /// The read that ends a sign-in, on the window's own page: it is the
    /// website's, and what an earlier session was refused no longer counts.
    @TaskLocal static var completesSignIn = false

    private let website: Step
    private let standIn: Step?
    private let shows: @MainActor (WKWebView) -> Shown
    private let now: @MainActor () -> Date
    private var websiteVisits: [UUID: Date] = [:]
    private var standings: [UUID: Standing] = [:]
    private let accounts = NSMapTable<WKWebView, NSUUID>.weakToStrongObjects()
    private let loads = NSMapTable<WKWebView, NSNumber>.weakToStrongObjects()

    /// `website` returns at once when it is already loaded. No `standIn`:
    /// every read uses the website. `standIn` too returns at once when shown.
    init(website: @escaping Step, standIn: Step?, shows: @escaping @MainActor (WKWebView) -> Shown, now: @escaping @MainActor () -> Date = { .now }) {
        self.website = website
        self.standIn = standIn
        self.shows = shows
        self.now = now
    }

    /// `isReady`: whether a settled page can serve the provider's requests.
    convenience init(website: @escaping Step, standIn page: URL, isReady: @escaping @MainActor (URL?, Bool) -> Bool) {
        self.init(website: website, standIn: { try await ProviderStandInPage.load(page, in: $0) }, shows: { webView in
            if ProviderStandInPage.isShown(in: webView) { return .standIn }
            return isReady(webView.url, webView.isLoading) ? .website : .nothing
        })
    }

    static func websiteOnly(_ website: @escaping Step) -> ProviderPages {
        ProviderPages(website: website, standIn: nil, shows: { _ in .nothing })
    }

    func read<Value>(for account: UUID, in webView: WKWebView, _ body: @MainActor () async throws -> Value) async throws -> Value {
        guard let standIn else {
            try await website(webView)
            return try await body()
        }
        accounts.setObject(account as NSUUID, forKey: webView)
        guard !Self.completesSignIn else {
            standings[account] = nil
            return try await readOnWebsite(for: account, in: webView, body)
        }
        guard mayUseStandIn(account) else {
            // A page open since the last visit is no new one.
            if let visit = websiteVisits[account], !isWithinADay(visit), shows(webView) == .website, !Self.isTaken() {
                countLoad(in: webView)
                try? await standIn(webView)
            }
            return try await readOnWebsite(for: account, in: webView, body)
        }
        if shows(webView) == .website { return try await body() }
        do {
            guard !Self.isTaken() else { throw CancellationError() }
            if shows(webView) != .standIn { countLoad(in: webView) }
            try await standIn(webView)
            return try await body()
        } catch let error as WebUsageClientError where error == .timedOut {
            // The caller drops this view; the next read asks the website.
            standings[account] = .suspect
            throw error
        } catch where Self.mayBeThePage(error) {
            standings[account] = .suspect
            return try await readOnWebsite(for: account, in: webView, body)
        }
    }

    private func mayUseStandIn(_ account: UUID) -> Bool {
        guard let visit = websiteVisits[account], isWithinADay(visit) else { return false }
        return switch standings[account] ?? .trusted {
        case .trusted: true
        case .refused(let since): !isWithinADay(since)
        case .suspect, .visitDue, .down: false
        }
    }

    private func isWithinADay(_ date: Date) -> Bool { now().timeIntervalSince(date) < Self.websiteInterval }

    private func readOnWebsite<Value>(for account: UUID, in webView: WKWebView, _ body: @MainActor () async throws -> Value) async throws -> Value {
        // A read a sign-in window interrupted says nothing about the account.
        guard !Self.isTaken() else { throw CancellationError() }
        let value: Value
        do {
            if shows(webView) != .website { countLoad(in: webView) }
            try await website(webView)
            websiteVisits[account] = now()
            value = try await body()
        } catch {
            if Self.mayBeThePage(error) { standings[account] = .down }
            throw error
        }
        switch standings[account] ?? .trusted {
        case .suspect: standings[account] = .refused(since: now())
        case .visitDue, .down: standings[account] = .trusted
        case .refused(let since): if !isWithinADay(since) { standings[account] = .trusted }
        case .trusted: break
        }
        return value
    }

    // MARK: Reads beside the usage read

    func page(in webView: WKWebView) -> Shown { shows(webView) }

    /// How many pages were loaded into the view here: a read that finds
    /// another number at its end lost its page.
    func loadCount(in webView: WKWebView) -> Int { loads.object(forKey: webView)?.intValue ?? 0 }

    private func countLoad(in webView: WKWebView) {
        loads.setObject(loadCount(in: webView) + 1 as NSNumber, forKey: webView)
    }

    /// A bot check met by a part of the usage read that is not needed for it.
    func partWasChallenged(for account: UUID) { standings[account] = .suspect }

    /// For a read that keeps its failures to itself (plan, credits, past
    /// cycles): whether this one was the page's doing, so it is no answer and
    /// may be made again after the next poll. What the stand-in itself failed
    /// also sends that poll to the website, so nothing is made again on it
    /// for ever. `began`: the page the read started on.
    func isPageFault(_ error: any Error, began: Shown, in webView: WKWebView) -> Bool {
        guard began == .standIn else { return false }
        // Replaced under the read: a sign-in window, or a visit to the website.
        guard shows(webView) == .standIn else { return true }
        let standing: Standing
        switch error {
        case WebUsageClientError.challenged, WebUsageClientError.timedOut: standing = .suspect
        case ProviderError.authenticationRequired, ProviderError.integrationChanged: standing = .visitDue
        case ProviderError.server(let status) where status < 500: standing = .visitDue
        default: return false
        }
        if let account = accounts.object(forKey: webView) as UUID?, mayUseStandIn(account) { standings[account] = standing }
        return true
    }

    /// Whether another page could be answered differently: a bot check, a
    /// session the website renews. A busy or failing provider is not.
    private static func mayBeThePage(_ error: any Error) -> Bool {
        if error as? WebUsageClientError == .challenged { return true }
        return switch error as? ProviderError {
        case .authenticationRequired, .integrationChanged, .transport: true
        case .server(let status): status < 500
        case .rateLimited, .offline, nil: false
        }
    }
}
