import CryptoKit
import Darwin
import Foundation

/// Counts usage from the session logs under one folder (spec §5.1), Claude
/// Code's or Codex's (`UsageLogFormat`). Opens only log files, keeps no path, and commits each file on
/// its own: a quit or crash mid-scan loses nothing and counts nothing twice.
actor TokenBurnScanner {
    struct Report: Equatable, Sendable {
        var filesSeen = 0
        var filesRead = 0
        var filesUnchanged = 0
        var filesUnreadable = 0
        var repliesCounted = 0
        var duplicatesIgnored = 0
        var malformedLines = 0
        var oversizedLines = 0
        var pendingBytes: Int64 = 0
        var bytesRead: Int64 = 0
        var stoppedEarly = false
        /// The minutes counted from the one `scan` was asked for on.
        var recentMinutes: Set<Int64> = []
    }

    private let store: TokenBurnStore
    private let reader: LineReader
    private let format: UsageLogFormat
    private let batchSize: Int

    init(databaseURL: URL, format: UsageLogFormat = .claudeCode, reader: LineReader = LineReader(), batchSize: Int = 5_000) throws {
        self.format = format
        store = try TokenBurnStore(url: databaseURL)
        self.reader = reader
        self.batchSize = batchSize
    }

    func close() { store.close() }

    func summary() throws -> TokenBurnStore.Summary { try store.summary() }

    func totals(from start: Date, to end: Date) throws -> [TokenBurnStore.UsageTotal] {
        try store.totals(fromMinute: Self.minute(start, .down), toMinute: Self.minute(end, .up))
    }

    func minuteTotals(from start: Date, to end: Date) throws -> [(minute: Int64, total: TokenBurnStore.UsageTotal)] {
        try store.minuteTotals(fromMinute: Self.minute(start, .down), toMinute: Self.minute(end, .up))
    }

    private static func minute(_ date: Date, _ rule: FloatingPointRoundingRule) -> Int64 {
        let value = (date.timeIntervalSince1970 / 60).rounded(rule)
        guard value.isFinite else { return value < 0 ? .min : .max }
        return Int64(max(min(value, Double(Int64.max / 2)), Double(Int64.min / 2)))
    }

    // Sign-in spans and bindings: the store is the scanner's alone.
    func observe(_ identity: SignInIdentity?, fetchedAt: Date?, at date: Date) throws {
        try store.observe(identity, fetchedAt: fetchedAt, at: date)
    }
    func signInSpans() throws -> [SignInSpan] { try store.signInSpans() }
    func setOrganization(_ organization: String, for account: UUID, at date: Date) throws {
        try store.setOrganization(organization, for: account, at: date)
    }
    func organizationBindings() throws -> [UUID: String] { try store.organizationBindings() }
    func removeBinding(account: UUID) throws { try store.removeBinding(account: account) }
    func recordConfigWrite(at date: Date) throws { try store.recordConfigWrite(at: date) }
    func recordLoggedSwitch(at date: Date) throws { try store.recordLoggedSwitch(at: date) }
    func configWrites() throws -> [Date] { try store.configWrites() }
    func deleteUsage(minutes: [Int64]) throws { try store.deleteUsage(minutes: minutes) }
    func deleteSpans(of identities: Set<SignInIdentity>) throws { try store.deleteSpans(of: identities) }

    private struct StopEarly: Error {}

    /// What one file's lines have added since its last commit.
    private final class FileReading {
        private var pass: TokenBurnStore.FilePass
        private var decoder: any UsageLineDecoder
        private let store: TokenBurnStore
        private let batchSize: Int
        var count: Int { pass.replies.count }

        init(pass: TokenBurnStore.FilePass, decoder: any UsageLineDecoder, store: TokenBurnStore, batchSize: Int) {
            self.pass = pass
            self.decoder = decoder
            self.store = store
            self.batchSize = batchSize
        }

        func take(_ line: Data) {
            switch decoder.decode(line) {
            case .reply(let reply): pass.replies.append(reply)
            case .malformed: pass.malformed += 1
            case .notAReply: break
            }
        }

        /// What `write` has added, for the report once it is committed.
        private(set) var written = TokenBurnStore.CommitResult()
        private(set) var writtenMalformed = 0

        func takeAndWrite(_ line: Data) throws {
            take(line)
            if count >= batchSize { try write() }
        }

        /// Writes what was taken so far, inside the caller's transaction.
        func write(checkpoint: Int64 = 0, size: Int64 = 0, mtime: Int64 = 0, tail: Int64 = 0, oversized: Int = 0) throws {
            let pass = finish(checkpoint: checkpoint, size: size, mtime: mtime, tail: tail, oversized: oversized)
            let result = try store.write(pass)
            written.counted += result.counted
            written.duplicates += result.duplicates
            written.minutes.formUnion(result.minutes)
            writtenMalformed += pass.malformed
        }

        /// The pass to commit; the next one starts empty after it.
        func finish(checkpoint: Int64, size: Int64, mtime: Int64, tail: Int64, oversized: Int) -> TokenBurnStore.FilePass {
            pass.checkpoint = checkpoint
            pass.size = size
            pass.mtime = mtime
            pass.tail = tail
            pass.oversized = oversized
            pass.context = decoder.context
            defer {
                pass.replies = []
                pass.malformed = 0
                pass.rebuild = false
            }
            return pass
        }
    }

    /// Ends the pass after that many commits (a file, or a batch inside one),
    /// as a kill would (tests and `TokenBurnCorpusProbe`). `progress` gets
    /// (files done, files in this pass): (0, M) first, then once per file.
    func scan(_ root: LogFolder, stopAfterCommits: Int? = nil, recentFrom: Int64 = .max,
              progress: (@Sendable (Int, Int) -> Void)? = nil) throws -> Report {
        var report = Report()
        let known = try store.fileStates()
        var seen = Set<TokenBurnStore.FileIdentity>()
        var commits = 0
        // The folder is held first, then listed and read as held: neither it
        // nor anything in it can be swapped for a link that leads elsewhere.
        let folder = try root.open()
        defer { Darwin.close(folder) }
        let listing = try format.logFiles(in: folder)
        let files = listing.files
        report.filesUnreadable += listing.unlisted
        // Whether some log is still there could not be told.
        var unsure = listing.unlisted > 0
        progress?(0, files.count)
        do {
            for (index, path) in files.enumerated() {
                try Task.checkCancellation()
                defer { progress?(index + 1, files.count) }
                report.filesSeen += 1
                let fd = openat(folder, path, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK)
                guard fd >= 0 else {
                    // Codex swaps a log for its compressed copy: one listed,
                    // then gone, is seen by the next pass as what replaced it.
                    let gone = errno == ENOENT
                    if !gone || format != .codex { report.filesUnreadable += 1 }
                    if !gone { unsure = true }
                    continue
                }
                defer { Darwin.close(fd) }
                var info = stat()
                guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
                    report.filesUnreadable += 1
                    unsure = true
                    continue
                }
                let identity = TokenBurnStore.FileIdentity(
                    device: Int64(info.st_dev), inode: Int64(info.st_ino),
                    birth: Int64(info.st_birthtimespec.tv_sec) * 1_000_000_000 + Int64(info.st_birthtimespec.tv_nsec))
                seen.insert(identity)
                let size = Int64(info.st_size)
                let mtime = Int64(info.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(info.st_mtimespec.tv_nsec)
                let previous = known[identity]
                if let previous, !previous.gone, previous.size == size, previous.mtime == mtime {
                    report.filesUnchanged += 1
                    continue
                }
                // Carry on after the checkpoint only while the bytes before it
                // are the ones read last time; otherwise the file was rewritten
                // and is read again from the top (counted replies stay counted,
                // so nothing doubles).
                // A compressed log never grows and is read whole.
                let isCompressed = path.hasSuffix(".zst")
                var start: Int64 = 0
                if !isCompressed, let previous, previous.checkpoint > 0, previous.checkpoint <= size,
                   Self.tail(fd, before: previous.checkpoint) == previous.tail {
                    start = previous.checkpoint
                }
                let reading = FileReading(
                    pass: .init(identity: identity, rebuild: (previous?.checkpoint ?? 0) > 0 && start == 0, checkpoint: start, size: start),
                    decoder: format.decoder(context: start > 0 ? previous?.context : nil), store: store, batchSize: batchSize)
                // A batch records its checkpoint as the size and no time, so a
                // pass cut short is never mistaken for an unchanged file.
                func commit(through checkpoint: Int64, size recordedSize: Int64, mtime recordedTime: Int64, oversized: Int) throws {
                    let pass = reading.finish(checkpoint: checkpoint, size: recordedSize, mtime: recordedTime,
                                              tail: Self.tail(fd, before: checkpoint) ?? 0, oversized: oversized)
                    add(try store.commit(pass), malformed: pass.malformed)
                    try committed()
                }
                func add(_ result: TokenBurnStore.CommitResult, malformed: Int) {
                    report.repliesCounted += result.counted
                    report.duplicatesIgnored += result.duplicates
                    report.recentMinutes.formUnion(result.minutes.filter { $0 >= recentFrom })
                    report.malformedLines += malformed
                }
                func committed() throws {
                    commits += 1
                    if let stopAfterCommits, commits >= stopAfterCommits { throw StopEarly() }
                }
                let batchSize = self.batchSize
                var position = start
                var oversized = 0
                var outcome: LineReader.Outcome
                do {
                    if isCompressed {
                        // Written in batches, so it is never in memory whole,
                        // but committed as one: a batch could not be resumed.
                        try store.begin()
                        do {
                            outcome = try reader.readZstd(fd: fd) { try reading.takeAndWrite($0) }
                            try Task.checkCancellation()
                            outcome.checkpoint = size
                            try reading.write(checkpoint: size, size: size, mtime: mtime, tail: Self.tail(fd, before: size) ?? 0,
                                              oversized: outcome.oversized)
                            try store.end()
                        } catch {
                            store.rollBack()
                            throw error
                        }
                        oversized = outcome.oversized
                        add(reading.written, malformed: reading.writtenMalformed)
                    } else {
                        while true {
                            outcome = try reader.read(fd: fd, from: position, to: size) { line, _ in
                                reading.take(line)
                                return reading.count >= batchSize
                            }
                            oversized += outcome.oversized
                            guard outcome.stopped else { break }
                            // A full batch: commit it with its own checkpoint.
                            try Task.checkCancellation()
                            try commit(through: outcome.checkpoint, size: outcome.checkpoint, mtime: 0, oversized: outcome.oversized)
                            position = outcome.checkpoint
                        }
                    }
                } catch where error is POSIXError || error is ZstdFailure {
                    // Batches already committed stay; the rest is read next pass.
                    report.filesUnreadable += 1
                    continue
                }
                if isCompressed {
                    try committed()
                } else {
                    try Task.checkCancellation()
                    try commit(through: outcome.checkpoint, size: size, mtime: mtime, oversized: outcome.oversized)
                }
                report.filesRead += 1
                report.bytesRead += size - start
                report.oversizedLines += oversized
                report.pendingBytes += outcome.pendingBytes
            }
        } catch is StopEarly {
            report.stoppedEarly = true
            return report
        }
        if !unsure { try store.markGone(notIn: seen) }
        return report
    }

    /// A hash of up to 4 KiB just before `offset`: whether the bytes before a
    /// checkpoint are still the ones read. Records can end in the same few
    /// dozen bytes, so the window spans whole records. A hash, never the bytes.
    private static func tail(_ fd: Int32, before offset: Int64) -> Int64? {
        guard offset > 0 else { return 0 }
        let length = Int(min(4_096, offset))
        var bytes = [UInt8](repeating: 0, count: length)
        let got = bytes.withUnsafeMutableBytes { pread(fd, $0.baseAddress, length, off_t(offset - Int64(length))) }
        guard got == length else { return nil }
        return SHA256.hash(data: bytes).withUnsafeBytes { Int64(bitPattern: $0.loadUnaligned(as: UInt64.self)) }
    }
}
