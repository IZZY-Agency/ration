import XCTest
@testable import Ration

final class ZstdLinesTests: XCTestCase {
    private var directory: URL!
    override func setUpWithError() throws { directory = try makeTempDirectory() }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: directory) }

    private func lines(_ data: Data, reader: LineReader = LineReader()) throws -> (lines: [String], outcome: LineReader.Outcome) {
        let url = directory.appending(path: "log.zst")
        try data.write(to: url)
        let fd = open(url.path(percentEncoded: false), O_RDONLY)
        defer { close(fd) }
        var seen: [String] = []
        let outcome = try reader.readZstd(fd: fd) { seen.append(String(decoding: $0, as: UTF8.self)) }
        return (seen, outcome)
    }

    func testReadsAFileZstdCompressed() throws {
        let read = try lines(CodexUsageFixtures.compressedSample)
        XCTAssertEqual(read.lines.count, 200)
        XCTAssertEqual(read.lines.first, "line 0 of a synthetic log")
        XCTAssertEqual(read.lines.last, "line 199 of a synthetic log")
    }

    func testLinesSpanningBlocksAndChunksStayWhole() throws {
        let long = String(repeating: "é", count: 90_000)
        XCTAssertEqual(try lines(CodexUsageFixtures.zstd(Data("a\n\(long)\nb\n".utf8))).lines, ["a", long, "b"])
    }

    func testSeveralFramesReadAsOneFile() throws {
        XCTAssertEqual(try lines(CodexUsageFixtures.zstd(Data("a\nb".utf8)) + CodexUsageFixtures.zstd(Data("c\n".utf8))).lines, ["a", "bc"])
    }

    func testOversizedLinesAreSkippedAndCounted() throws {
        let read = try lines(CodexUsageFixtures.zstd(Data("a\n\(String(repeating: "x", count: 50))\nb\n".utf8)), reader: LineReader(maxLine: 10))
        XCTAssertEqual(read.lines, ["a", "b"])
        XCTAssertEqual(read.outcome.oversized, 1)
    }

    func testDamagedAndCutOffFilesThrow() {
        XCTAssertThrowsError(try lines(Data("not zstd at all\n".utf8)))
        XCTAssertThrowsError(try lines(CodexUsageFixtures.compressedSample.dropLast(6)))
    }

    /// Also when no line ever ends.
    func testACancelledReadStops() async {
        let url = directory.appending(path: "log.zst")
        try? CodexUsageFixtures.zstd(Data(repeating: 0x78, count: 3 << 20)).write(to: url)
        let task = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            let fd = open(url.path(percentEncoded: false), O_RDONLY)
            defer { close(fd) }
            _ = try LineReader().readZstd(fd: fd) { _ in }
        }
        do {
            try await task.value
            XCTFail("read to the end")
        } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
    }

    func testAnEmptyFileHasNoLines() throws {
        XCTAssertEqual(try lines(Data()).lines, [])
    }
}
