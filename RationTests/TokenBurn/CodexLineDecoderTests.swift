import XCTest
@testable import Ration

final class CodexLineDecoderTests: XCTestCase {
    private func decode(_ lines: String..., context: String? = nil) -> (results: [ReplyLineDecoder.Result], context: String?) {
        var decoder = CodexLineDecoder(context: context)
        let results = lines.map { decoder.decode(Data($0.utf8)) }
        return (results, decoder.context)
    }

    private func reply(_ result: ReplyLineDecoder.Result?) -> ReplyUsage? {
        if case .reply(let reply)? = result { reply } else { nil }
    }

    /// Codex's input includes cached and cache-write tokens; reasoning is part
    /// of the output. Each token is counted once.
    func testSplitsInputIntoNewCachedAndWritten() throws {
        let result = decode(CodexUsageFixtures.settings(tier: "default"), CodexUsageFixtures.turn(), CodexUsageFixtures.usage())
        XCTAssertEqual(result.results.prefix(2), [.notAReply, .notAReply])
        let reply = try XCTUnwrap(reply(result.results.last))
        XCTAssertEqual(reply.tokens, TokenCounts(input: 300, output: 50, cacheRead: 600, cacheWriteUnsplit: 100))
        XCTAssertEqual(reply.tokens.total, 1_050)
        XCTAssertEqual(reply.priceClass, PriceClass(model: "gpt-6.2-sol", speed: "standard", geo: "global", tier: "standard", longContext: false))
        XCTAssertEqual(reply.key, ReplyKey(messageID: "resp_1", requestID: ""))
    }

    func testTheRecordsOwnModelWinsOverTheTurns() {
        let result = decode(CodexUsageFixtures.turn(model: "gpt-6-astra"), CodexUsageFixtures.usage(model: "gpt-6.1-terra"), CodexUsageFixtures.usage(id: "2"))
        XCTAssertEqual(result.results.compactMap(reply).map(\.priceClass.model), ["gpt-6.1-terra", "gpt-6-astra"])
    }

    func testNoModelAnywhereIsMalformedNeverGuessed() {
        XCTAssertEqual(decode(CodexUsageFixtures.usage()).results, [.malformed])
    }

    func testServiceTiers() {
        for (tier, speed) in [("default", "standard"), ("priority", "fast"), ("fast", "fast"), ("flex", "flex"), ("turbo", "turbo"), (nil, "")] as [(String?, String)] {
            let result = decode(CodexUsageFixtures.turn(), CodexUsageFixtures.settings(tier: tier), CodexUsageFixtures.usage())
            XCTAssertEqual(reply(result.results.last)?.priceClass.speed, speed, tier ?? "none")
        }
    }

    /// GPT-6.2's Ultrafast promotion ends with February 2027, Pacific time.
    func testUltrafastIsPromotionalThroughFebruary() {
        func speed(_ stamp: String) -> String? {
            let usage = CodexUsageFixtures.usage().replacingOccurrences(of: "2026-12-29T10:15:00.250Z", with: stamp)
            return reply(decode(CodexUsageFixtures.turn(), CodexUsageFixtures.settings(tier: "ultrafast"), usage).results.last)?.priceClass.speed
        }
        XCTAssertEqual(speed("2027-03-01T07:59:59Z"), "ultrafast-promo")
        XCTAssertEqual(speed("2027-03-01T08:00:00Z"), "ultrafast")
    }

    /// The store keeps names, never a path or free text a log puts there.
    func testAModelOrTierThatIsNoNameIsNotKept() throws {
        for text in ["/Users/me/client/model.gguf", "please fix the login", String(repeating: "x", count: 65)] {
            let result = decode(CodexUsageFixtures.turn(model: text), CodexUsageFixtures.settings(tier: text), CodexUsageFixtures.usage(),
                                CodexUsageFixtures.usage(id: "2", model: text))
            let replies = result.results.compactMap(reply)
            XCTAssertEqual(replies.map(\.priceClass.model), ["unknown", "unknown"])
            XCTAssertEqual(replies.map(\.priceClass.speed), ["unknown", "unknown"])
            XCTAssertFalse(try XCTUnwrap(result.context).contains(text))
        }
    }

    /// Older logs hold only running usage events: marked, never guessed at.
    func testUsageBeforeAnyRecordMarksAnOlderLog() throws {
        XCTAssertTrue(try XCTUnwrap(decode(CodexUsageFixtures.turn(), CodexUsageFixtures.tokenCount).context).contains("older"))
        let current = decode(CodexUsageFixtures.turn(), CodexUsageFixtures.usage(), CodexUsageFixtures.tokenCount)
        XCTAssertFalse(try XCTUnwrap(current.context).contains("older"))
        XCTAssertFalse(try XCTUnwrap(decode(CodexUsageFixtures.tokenCount, context: current.context).context).contains("older"), "nor when it carries on")
    }

    func testLongContextIsOver272KInputTokens() {
        func isLong(_ input: Int) -> Bool? {
            reply(decode(CodexUsageFixtures.turn(), CodexUsageFixtures.usage(input: input)).results.last)?.priceClass.longContext
        }
        XCTAssertEqual(isLong(272_000), false)
        XCTAssertEqual(isLong(272_001), true)
    }

    /// A pass that carries on mid-file still knows the turn's model and tier.
    func testContextCarriesTheModelAndTierToTheNextPass() {
        let first = decode(CodexUsageFixtures.turn(model: "gpt-6.1-sol"), CodexUsageFixtures.settings(tier: "flex"))
        let second = decode(CodexUsageFixtures.usage(), context: first.context)
        XCTAssertEqual(reply(second.results.last)?.priceClass.model, "gpt-6.1-sol")
        XCTAssertEqual(reply(second.results.last)?.priceClass.speed, "flex")
    }

    func testOtherLinesAndRepeatedTokenCountsAreNotReplies() {
        let quoted = #"{"timestamp":"2026-12-29T10:15:00Z","type":"response_item","payload":{"text":"\"type\":\"token_usage_record\""}}"#
        XCTAssertEqual(decode(CodexUsageFixtures.tokenCount, quoted).results, [.notAReply, .notAReply])
    }

    /// A record can name its own model before any turn: seen all the same.
    func testARecordAloneIsRememberedByTheNextPass() throws {
        let first = decode(CodexUsageFixtures.usage(model: "gpt-6.1-sol"))
        let second = decode(CodexUsageFixtures.tokenCount, context: first.context)
        XCTAssertFalse(try XCTUnwrap(second.context).contains("older"))
    }

    func testAnEndlessIdIsMalformed() {
        XCTAssertEqual(decode(CodexUsageFixtures.turn(), CodexUsageFixtures.usage(id: String(repeating: "x", count: 257))).results.last, .malformed)
    }

    func testBrokenCountsAreMalformed() {
        XCTAssertEqual(decode(CodexUsageFixtures.turn(), CodexUsageFixtures.usage(output: -1)).results.last, .malformed)
        XCTAssertEqual(decode(CodexUsageFixtures.turn(), CodexUsageFixtures.usage(input: 10, cached: 11, cacheWrite: 0)).results.last, .malformed,
                       "more cached than sent")
        XCTAssertEqual(decode(#"{"timestamp":"x","type":"token_usage_record","payload":{"#).results, [.malformed])
    }
}
