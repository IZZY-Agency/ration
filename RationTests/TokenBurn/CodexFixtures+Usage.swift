import Foundation

/// Synthetic Codex rollout lines, built from the verified field names only.
enum CodexUsageFixtures {
    static func turn(model: String = "gpt-6.2-sol") -> String {
        json(["type": "turn_context", "payload": ["turn_id": "t", "model": model, "cwd": "/x"]])
    }

    static func settings(tier: String?) -> String {
        var settings: [String: Any] = ["model": "gpt-6.2-sol"]
        if let tier { settings["service_tier"] = tier }
        return json(["type": "event_msg", "payload": ["type": "thread_settings_applied", "thread_settings": settings]])
    }

    static func usage(id: String = "resp_1", input: Int = 1_000, cached: Int = 600, cacheWrite: Int = 100, output: Int = 50,
                      reasoning: Int = 20, model: String? = nil) -> String {
        let usage: [String: Any] = ["input_tokens": input, "cached_input_tokens": cached, "cache_write_input_tokens": cacheWrite,
                                    "output_tokens": output, "reasoning_output_tokens": reasoning, "total_tokens": input + output]
        // The running totals sit beside the reply's own usage and must not be read as it.
        let running: [String: Any] = usage.mapValues { ($0 as! Int) * 9 }
        var payload: [String: Any] = ["response_id": id, "turn_id": "t", "usage": usage, "turn_token_usage": running,
                                      "thread_token_usage": running]
        if let model { payload["model"] = model }
        return json(["type": "token_usage_record", "payload": payload])
    }

    /// Rate-limit updates repeat the last reply's usage: never counted.
    static let tokenCount = json(["type": "event_msg", "payload": ["type": "token_count", "info": ["last_token_usage": ["input_tokens": 5]]]])

    private static func json(_ value: [String: Any]) -> String {
        // "timestamp" and "type" come first, as Codex writes them.
        let payload = try! JSONSerialization.data(withJSONObject: value["payload"]!, options: [.sortedKeys])
        return #"{"timestamp":"2026-12-29T10:15:00.250Z","ordinal":1,"type":"\#(value["type"]!)","payload":\#(String(decoding: payload, as: UTF8.self))}"#
    }

    /// A valid zstd frame of raw (stored) blocks: the app has no encoder.
    static func zstd(_ content: Data) -> Data {
        var frame = Data([0x28, 0xB5, 0x2F, 0xFD, 0x00, 0x58])
        var rest = content[...]
        repeat {
            let block = rest.prefix(100_000)
            rest = rest.dropFirst(block.count)
            let header = UInt32(block.count) << 3 | (rest.isEmpty ? 1 : 0)
            frame.append(contentsOf: [UInt8(header & 0xFF), UInt8(header >> 8 & 0xFF), UInt8(header >> 16 & 0xFF)])
            frame.append(block)
        } while !rest.isEmpty
        return frame
    }

    /// 200 lines, "line N of a synthetic log", compressed by zstd -19.
    static let compressedSample = Data(base64Encoded: "KLUv/QRoJQcAQo8jFaCp2MAPvb/1NwAcyu7eKSUPajg1AlY0dyl3VjR3KXZWNHcpdVY0dyl0VjR3KXNWNHcpPyuauxSfFc1dSs+K5i6FZ0VzlyLCs6K5S7mzorlLsbOiuUups6K5S6GzorlLmbOiuUv5WdHcpfisaO5SelY0d8mzorlLQEGBOAQHxsDASDQWR+AgKA45BokDIoDIqCHgZ/8z4KVpDREkBP8jBB3dB/NKYjaU8Vod35p5VY3X6vjWzKtqvFbHt2ZOnT6gyFrIvB/V29g8P5Lf0D0/k7eSeT8q5DsC85jTnGytNrCrG4ZKuw==")!
}
