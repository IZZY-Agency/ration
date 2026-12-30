import XCTest
@testable import Ration

/// Checks the Codex scanner against an independent count, per model. Reads the
/// real logs READ-ONLY into a temporary store, and only when asked:
///
///   TEST_RUNNER_CODEX_CORPUS=~/.codex
///   TEST_RUNNER_CODEX_EXPECTED=<JSON: "model|long" → [replies, input, cached, written, output]>
///
/// Prints aggregates only.
final class CodexCorpusProbe: XCTestCase {
    func testScannerMatchesTheIndependentCount() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let corpus = env["CODEX_CORPUS"], let expectedPath = env["CODEX_EXPECTED"] else {
            throw XCTSkip("runs only with TEST_RUNNER_CODEX_CORPUS and _EXPECTED")
        }
        let expected = try JSONDecoder().decode([String: [Int]].self, from: Data(contentsOf: URL(fileURLWithPath: expectedPath)))
        let work = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: work) }
        let scanner = try TokenBurnScanner(databaseURL: work.appending(path: "codex.sqlite"), format: .codex)
        var report = TokenBurnScanner.Report()
        let elapsed = try await ContinuousClock().measure { report = try await scanner.scan(XCTUnwrap(LogFolder(URL(fileURLWithPath: corpus, isDirectory: true)))) }
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        print("PROBE codex: \(elapsed); \(report); peak RSS \(usage.ru_maxrss / 1_048_576) MB")

        let totals = try await scanner.totals(from: .distantPast, to: .distantFuture)
        var counted: [String: [Int]] = [:]
        for total in totals {
            let t = total.tokens, key = "\(total.priceClass.model)|\(total.priceClass.longContext)"
            let row = [total.replies, t.input + t.cacheRead + t.cacheWrite, t.cacheRead, t.cacheWrite, t.output]
            counted[key] = zip(counted[key] ?? [0, 0, 0, 0, 0], row).map(+)
        }
        XCTAssertEqual(counted, expected)
        let value = TokenBurnPricing.value(of: totals, table: OpenAIPriceTable.current)
        print("PROBE codex value: \(value.cents / 100) USD; unpriced \(value.unpricedTokens), assumed \(value.assumedTokens)")

        let again = try await scanner.scan(XCTUnwrap(LogFolder(URL(fileURLWithPath: corpus, isDirectory: true))))
        print("PROBE codex rescan: \(again.filesUnchanged) unchanged, \(again.filesRead) read, \(again.repliesCounted) counted")
    }
}
