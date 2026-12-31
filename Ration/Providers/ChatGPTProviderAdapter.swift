import Foundation
import WebKit

@MainActor
struct ChatGPTProviderAdapter: ProviderAdapter {
    typealias PrepareWebView = @MainActor (WKWebView) async throws -> Void

    let provider = Provider.chatGPT
    let signInURL = URL(string: "https://chatgpt.com/codex/settings/usage")!

    private let client: WebUsageClient
    private let now: @MainActor () -> Date
    private let prepareWebView: PrepareWebView
    private let pages: ProviderPages

    init(
        client: WebUsageClient = WebUsageClient(),
        now: @escaping @MainActor () -> Date = { .now },
        prepareWebView: PrepareWebView? = nil,
        pages: ProviderPages? = nil
    ) {
        self.client = client
        self.now = now
        self.prepareWebView = prepareWebView ?? ChatGPTWebViewPreparation.prepare
        self.pages = pages ?? prepareWebView.map(ProviderPages.websiteOnly)
            ?? ProviderPages(website: ChatGPTWebViewPreparation.prepare, standIn: ChatGPTUsagePage.standIn, isReady: ChatGPTUsagePage.isReady)
    }

    func verifySession(in webView: WKWebView) async throws {
        try await prepareWebView(webView)
        _ = try await usageRead(in: webView)
    }

    func fetchUsage(
        accountID: UUID,
        in webView: WKWebView
    ) async throws -> UsageSnapshot {
        let read = try await pages.read(for: accountID, in: webView) { try await usageRead(in: webView) }
        if read.resetCreditsWereChallenged { pages.partWasChallenged(for: accountID) }
        let fetchedAt = now()
        return UsageSnapshot(
            accountID: accountID,
            fetchedAt: fetchedAt,
            fiveHour: read.fiveHour,
            weekly: read.weekly,
            resetCredits: Self.resetCredits(
                from: read.resetCredits,
                fetchedAt: fetchedAt
            ),
            planDetection: PlanDetection.chatGPT(planType: read.payload.planType),
            codexCredits: Self.codexCredits(from: read.payload.credits, fetchedAt: fetchedAt),
            chatGPTIdentity: read.identity,
            unreadableWindowKinds: read.unreadable
        )
    }

    /// `nil` = not read (missing or unreadable block; the store carries the
    /// previous one). `balance` arrives as a string ("0") or a number; an
    /// unparseable or negative one is not read. Unlimited needs no balance.
    static func codexCredits(from payload: ChatGPTCodexCreditsPayload?, fetchedAt: Date) -> CodexCredits? {
        guard let payload else { return nil }
        if payload.unlimited == true {
            return CodexCredits(fetchedAt: fetchedAt, balance: 0, unlimited: true)
        }
        guard let balance = payload.balance, balance >= 0 else { return nil }
        return CodexCredits(fetchedAt: fetchedAt, balance: balance, unlimited: false)
    }

    private func usageRead(
        in webView: WKWebView
    ) async throws -> (
        fiveHour: UsageWindow?,
        weekly: UsageWindow?,
        payload: ChatGPTUsagePayload,
        resetCredits: WebResponseEnvelope?,
        identity: ChatGPTIdentity?,
        unreadable: Set<UsageWindowKind>,
        resetCreditsWereChallenged: Bool
    ) {
        let (body, result) = try await fetchResult(in: webView)
        let payload: ChatGPTUsagePayload = try await decode(body)
        var unreadable: Set<UsageWindowKind> = []
        let primary = try usageWindow(
            from: payload.rateLimit?.primaryWindow,
            fallbackKind: .fiveHour,
            unreadable: &unreadable
        )
        let secondary = try usageWindow(
            from: payload.rateLimit?.secondaryWindow,
            fallbackKind: .weekly,
            unreadable: &unreadable
        )
        if let primary, let secondary, primary.kind == secondary.kind {
            throw ProviderError.integrationChanged
        }
        let fiveHour = primary?.kind == .fiveHour
            ? primary
            : secondary?.kind == .fiveHour ? secondary : nil
        let weekly = primary?.kind == .weekly
            ? primary
            : secondary?.kind == .weekly ? secondary : nil
        guard fiveHour != nil || weekly != nil else {
            throw ProviderError.integrationChanged
        }
        return (fiveHour, weekly, payload, result.resetCredits, result.identity, unreadable, result.resetCreditsWereChallenged)
    }

    private func fetchResult(
        in webView: WKWebView
    ) async throws -> (body: String, result: ChatGPTFetchResult) {
        do {
            let result = try await client.fetchChatGPT(in: webView)
            let body = try ProviderResponseValidator.body(from: result.usage, now: now())
            return (body, result)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as ProviderError {
            throw error
        } catch let error as WebUsageClientError where error == .timedOut || error == .challenged {
            // Pass the timeout through untouched — AccountSessionManager
            // recycles the web view on it; the refresh coordinator's generic
            // catch maps it to .transport afterwards.
            throw error
        } catch {
            throw ProviderError.transport
        }
    }

    /// Off-main decode (see ClaudeProviderAdapter.decode for the rationale).
    private nonisolated func decode<Value: Decodable & Sendable>(
        _ body: String
    ) async throws -> Value {
        do {
            return try JSONDecoder().decode(Value.self, from: Data(body.utf8))
        } catch {
            throw ProviderError.integrationChanged
        }
    }

    /// nil when the slot is absent, or reported without its used percent or
    /// reset time — not a failed fetch (it may be a legitimate "no limit"),
    /// but its kind goes into `unreadable` so a rule never takes it for
    /// absent. A whole window that is invalid throws.
    private func usageWindow(
        from payload: ChatGPTUsageWindowPayload?,
        fallbackKind: UsageWindowKind,
        unreadable: inout Set<UsageWindowKind>
    ) throws -> UsageWindow? {
        guard let payload else { return nil }
        guard
            let usedPercent = payload.usedPercent,
            let resetTimestamp = payload.resetAt
        else {
            unreadable.insert(Self.kind(ofWindowSeconds: payload.limitWindowSeconds) ?? fallbackKind)
            return nil
        }
        guard
            usedPercent.isFinite,
            (0...100).contains(usedPercent),
            resetTimestamp.isFinite,
            resetTimestamp > 0
        else {
            throw ProviderError.integrationChanged
        }
        let kind: UsageWindowKind
        if payload.limitWindowSeconds == nil {
            kind = fallbackKind
        } else if let known = Self.kind(ofWindowSeconds: payload.limitWindowSeconds) {
            kind = known
        } else {
            throw ProviderError.integrationChanged
        }

        return UsageWindow(
            kind: kind,
            remainingFraction: 1 - (usedPercent / 100),
            resetsAt: Date(timeIntervalSince1970: resetTimestamp)
        )
    }

    /// The window a `limit_window_seconds` names; nil when absent or unknown.
    private static func kind(ofWindowSeconds seconds: Int?) -> UsageWindowKind? {
        switch seconds {
        case 5 * 60 * 60: .fiveHour
        case 7 * 24 * 60 * 60: .weekly
        default: nil
        }
    }

    /// `nil` = not read this fetch (non-2xx usage, abort, oversized, or wrong
    /// shape on the side-channel fetch) — the store carries the previous list.
    /// A credit missing its id/status/expiry, or with an unparseable expiry,
    /// is skipped and marks the list incomplete.
    static func resetCredits(
        from envelope: WebResponseEnvelope?,
        fetchedAt: Date
    ) -> ResetCredits? {
        guard
            let envelope, (200..<300).contains(envelope.status),
            let payload = try? JSONDecoder().decode(ChatGPTResetCreditsPayload.self, from: Data(envelope.body.utf8))
        else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let whole = ISO8601DateFormatter()
        var complete = true
        var items: [ResetCredit] = []
        for credit in payload.credits {
            guard
                let credit,
                let expiresAt = fractional.date(from: credit.expiresAt) ?? whole.date(from: credit.expiresAt)
            else { complete = false; continue }
            guard credit.status == "available" else { continue }
            items.append(ResetCredit(id: credit.id, title: credit.title, count: 1, expiresAt: expiresAt, usableNow: credit.isSupportedByPlan))
        }
        return ResetCredits(fetchedAt: fetchedAt, items: items, complete: complete)
    }
}

private struct ChatGPTUsagePayload: Decodable, Sendable {
    let rateLimit: ChatGPTRateLimitPayload?
    /// Live-verified 2026-09-24: `"prolite"` on a Pro 5x account. Lenient —
    /// a wrong shape reads as "not read", never a failed usage decode.
    let planType: String?
    /// Codex credits; lenient like `planType`.
    let credits: ChatGPTCodexCreditsPayload?

    enum CodingKeys: String, CodingKey {
        case rateLimit = "rate_limit"
        case planType = "plan_type"
        case credits
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rateLimit = try c.decodeIfPresent(ChatGPTRateLimitPayload.self, forKey: .rateLimit)
        planType = (try? c.decodeIfPresent(String.self, forKey: .planType)) ?? nil
        credits = (try? c.decodeIfPresent(ChatGPTCodexCreditsPayload.self, forKey: .credits)) ?? nil
    }
}

/// `wham/usage` → `credits` (verified live 2026-09-30):
/// `{"has_credits": false, "unlimited": false, "overage_limit_reached": false,
/// "balance": "0", "approx_local_messages": [0, 0], "approx_cloud_messages": [0, 0]}`.
/// Only `unlimited` and `balance` are read.
struct ChatGPTCodexCreditsPayload: Decodable, Sendable {
    let unlimited: Bool?
    /// A count of credits: a string in the verified response, a number
    /// tolerated. nil when missing or not a number.
    let balance: Decimal?

    enum CodingKeys: String, CodingKey { case unlimited, balance }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        unlimited = (try? c.decodeIfPresent(Bool.self, forKey: .unlimited)) ?? nil
        if let text = (try? c.decodeIfPresent(String.self, forKey: .balance)) ?? nil {
            balance = Self.decimal(fromWholeString: text)
        } else if let number = (try? c.decodeIfPresent(Decimal.self, forKey: .balance)) ?? nil {
            // Straight to `Decimal`: no `Double` step to lose digits.
            balance = number
        } else {
            balance = nil
        }
    }

    /// A string that is wholly a plain decimal number ("0", "1250.5") —
    /// never a numeric prefix: `Decimal(string:)` alone reads "12.3.4" as
    /// 12.3 and "12abc" as 12.
    static func decimal(fromWholeString text: String) -> Decimal? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.range(of: #"^[0-9]+(\.[0-9]+)?$"#, options: .regularExpression) != nil else { return nil }
        return Decimal(string: trimmed, locale: Locale(identifier: "en_US_POSIX"))
    }
}

private struct ChatGPTResetCreditsPayload: Decodable {
    let credits: [ChatGPTCreditPayload?]

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        credits = try c.decode([FailableCredit].self, forKey: .credits).map(\.value)
    }
    enum CodingKeys: String, CodingKey { case credits }
}

private struct FailableCredit: Decodable {
    let value: ChatGPTCreditPayload?
    init(from decoder: any Decoder) throws { value = try? ChatGPTCreditPayload(from: decoder) }
}

private struct ChatGPTCreditPayload: Decodable {
    let id: String
    let status: String
    let expiresAt: String
    let title: String?
    /// Per-credit — verified live 2026-09-23: chatgpt.com's own bundle
    /// disables the "Use reset" button only on this flag (or a pending
    /// redeem), never on the usage endpoint's aggregate
    /// `applicable_available_count`. `nil` when the provider doesn't say.
    let isSupportedByPlan: Bool?
    enum CodingKeys: String, CodingKey {
        case id, status, title
        case expiresAt = "expires_at"
        case isSupportedByPlan = "is_supported_by_plan"
    }
}

private struct ChatGPTRateLimitPayload: Decodable, Sendable {
    let primaryWindow: ChatGPTUsageWindowPayload?
    let secondaryWindow: ChatGPTUsageWindowPayload?

    enum CodingKeys: String, CodingKey {
        case primaryWindow = "primary_window"
        case secondaryWindow = "secondary_window"
    }
}

private struct ChatGPTUsageWindowPayload: Decodable, Sendable {
    let usedPercent: Double?
    let limitWindowSeconds: Int?
    let resetAt: Double?

    enum CodingKeys: String, CodingKey {
        case usedPercent = "used_percent"
        case limitWindowSeconds = "limit_window_seconds"
        case resetAt = "reset_at"
    }
}

enum ChatGPTUsagePage {
    static let standIn = ProviderStandInPage.url(at: "https://chatgpt.com/")

    private static let exactHost = "chatgpt.com"

    /// Origin-based, mirroring `ClaudeUsagePage`. The old gate pinned the
    /// exact `/codex/cloud/settings/analytics#usage` route — but logged out,
    /// `/codex/settings/usage` redirects to `/`, the gate never matched, and
    /// the fetch script's 401 path (the only signed-out detector) was
    /// unreachable: an expired session showed an endless `stale` badge
    /// instead of Sign In. Any settled chatgpt.com page is a valid session
    /// host — the fetch script enforces the origin itself.
    static func isReady(url: URL?, isLoading: Bool) -> Bool {
        !isLoading && isChatGPTOrigin(url)
    }

    static func isChatGPTOrigin(_ url: URL?) -> Bool {
        guard let url else { return false }
        return url.scheme?.lowercased() == "https"
            && url.host()?.lowercased() == exactHost
            && (url.port == nil || url.port == 443)
    }
}

@MainActor
private enum ChatGPTWebViewPreparation {
    private static let usageURL = URL(
        string: "https://chatgpt.com/codex/settings/usage"
    )!

    static func prepare(_ webView: WKWebView) async throws {
        // The stand-in is no website, whatever its address says.
        let isStandIn = ProviderStandInPage.isShown(in: webView)
        if !isStandIn, ChatGPTUsagePage.isReady(url: webView.url, isLoading: webView.isLoading) {
            return
        }

        if isStandIn || !ChatGPTUsagePage.isChatGPTOrigin(webView.url) {
            webView.load(URLRequest(url: usageURL))
        }

        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(30))
        var arrival = WebsiteArrival()
        while clock.now < deadline {
            try Task.checkCancellation()
            if try arrival.hasLeftStandIn(webView), ChatGPTUsagePage.isReady(
                url: webView.url,
                isLoading: webView.isLoading
            ) {
                return
            }
            try await Task.sleep(for: .milliseconds(100))
        }

        throw ProviderError.transport
    }
}
