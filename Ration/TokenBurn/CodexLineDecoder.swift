import Foundation

/// Turns the lines of a Codex rollout log into reply usage. Codex writes one
/// `token_usage_record` per model response, with that response's id. The model
/// is in the record itself since late 2026, before that only in the
/// `turn_context` ahead of it; the service tier is in the thread's settings.
/// `token_count` events are not counted: they repeat a reply's usage whenever a
/// limit changes, and carry no id to tell repeats apart. A log that has them
/// before its first record is from an older Codex; it is marked as one.
/// The model and tier are kept only when they look like identifiers: the
/// store holds no free text and no path.
struct CodexLineDecoder: UsageLineDecoder {
    /// The line's own type sits in its first bytes. Looking only there skips
    /// prompts and output (most of a log) without parsing them, and text that
    /// merely quotes a record is never taken for one.
    private static let headLength = 512
    /// Real ids have some 50 bytes. Replies wait in memory with theirs.
    private static let maxIDLength = 256
    private static let markers = ["\"token_usage_record\"", "\"turn_context\"", "\"thread_settings_applied\""].map { Data($0.utf8) }

    private struct Context: Codable {
        var model: String?
        /// nil until the thread's settings are seen.
        var tier: String?
        /// A `token_usage_record` was seen.
        var counted: Bool?
        /// Usage came before any record: an older log's, not counted.
        var older: Bool?
    }

    private static let tokenCount = Data("\"token_count\"".utf8)
    private static let tokenCountUsage = Data("\"last_token_usage\"".utf8)
    /// GPT-6.2's Ultrafast price is promotional through February 28, 2027,
    /// Pacific time.
    private static let ultrafastPromotionEnd = Date(timeIntervalSince1970: 1_803_888_000)

    private var state = Context()
    private let json = JSONDecoder()
    private let withFraction = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private let withoutFraction = Date.ISO8601FormatStyle()

    init(context: String? = nil) {
        if let context, let saved = try? json.decode(Context.self, from: Data(context.utf8)) { state = saved }
    }

    var context: String? {
        guard let data = try? JSONEncoder().encode(state) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    mutating func decode(_ line: Data) -> ReplyLineDecoder.Result {
        let head = line.prefix(Self.headLength)
        if state.counted == nil, state.older == nil, head.range(of: Self.tokenCount) != nil, line.range(of: Self.tokenCountUsage) != nil {
            state.older = true
        }
        guard Self.markers.contains(where: { head.range(of: $0) != nil }) else { return .notAReply }
        guard let record = try? json.decode(Record.self, from: line) else { return .malformed }
        switch (record.type, record.payload?.type) {
        case ("turn_context", _):
            if let model = record.payload?.model, !model.isEmpty { state.model = Self.identifier(model) }
            return .notAReply
        case ("event_msg", "thread_settings_applied"):
            state.tier = record.payload?.settings?.tier.map(Self.identifier)
            return .notAReply
        case ("token_usage_record", _):
            state.counted = true
            return usage(record)
        default:
            return .notAReply
        }
    }

    private func usage(_ record: Record) -> ReplyLineDecoder.Result {
        guard let payload = record.payload, let id = payload.responseID, (1...Self.maxIDLength).contains(id.utf8.count), let usage = payload.usage,
              let model = payload.model.map(Self.identifier) ?? state.model, let stamp = record.timestamp,
              let timestamp = (try? withFraction.parse(stamp)) ?? (try? withoutFraction.parse(stamp))
        else { return .malformed }
        let cached = usage.cached ?? 0, written = usage.cacheWrite ?? 0
        // Cached and written tokens are part of `input_tokens`, reasoning
        // tokens of `output_tokens`. How long a write is kept, and so its
        // price, is not in the log.
        guard [usage.input, usage.output, cached, written].allSatisfy({ (0...ReplyLineDecoder.maxCount).contains($0) }),
              cached + written <= usage.input
        else { return .malformed }
        let tokens = TokenCounts(input: usage.input - cached - written, output: usage.output, cacheRead: cached, cacheWriteUnsplit: written)
        let priceClass = PriceClass(model: model, speed: Self.speed(state.tier, at: timestamp), geo: "global", tier: "standard",
                                    longContext: usage.input > OpenAIPriceTable.longContextThreshold)
        return .reply(ReplyUsage(key: ReplyKey(messageID: id, requestID: ""), timestamp: timestamp, priceClass: priceClass,
                                 tokens: tokens, webSearches: 0))
    }

    /// Codex's service tier in the words the price table uses; empty when the
    /// log does not say, any other value as it is (and so unpriced).
    private static func speed(_ tier: String?, at date: Date) -> String {
        switch tier {
        case nil: ""
        case "default": "standard"
        case "priority": "fast"
        case "ultrafast": date < ultrafastPromotionEnd ? "ultrafast-promo" : "ultrafast"
        case let tier?: tier
        }
    }

    /// A model or tier name as it is; anything else is "unknown", unpriced.
    private static func identifier(_ text: String) -> String {
        let isName = text.utf8.count <= 64 && text.unicodeScalars.allSatisfy {
            ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0) || "-._:".unicodeScalars.contains($0)
        }
        return isName ? text : "unknown"
    }

    private struct Record: Decodable {
        let type: String?
        let timestamp: String?
        let payload: Payload?
    }

    private struct Payload: Decodable {
        let type: String?
        let model: String?
        let responseID: String?
        let usage: Usage?
        let settings: Settings?
        enum CodingKeys: String, CodingKey { case type, model, responseID = "response_id", usage, settings = "thread_settings" }
    }

    private struct Settings: Decodable {
        let tier: String?
        enum CodingKeys: String, CodingKey { case tier = "service_tier" }
    }

    private struct Usage: Decodable {
        let input: Int
        let output: Int
        let cached: Int?
        let cacheWrite: Int?
        enum CodingKeys: String, CodingKey {
            case input = "input_tokens", output = "output_tokens", cached = "cached_input_tokens", cacheWrite = "cache_write_input_tokens"
        }
    }
}
