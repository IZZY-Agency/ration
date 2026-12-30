import Combine
import Foundation
import os

/// What Settings shows of a counting engine.
@MainActor
protocol UsageCounting: ObservableObject {
    var phase: TokenBurnModel.Phase { get }
    var folderName: String? { get }
    var countedThrough: Date? { get }
    var lastReport: TokenBurnScanner.Report? { get }
    var summary: TokenBurnStore.Summary? { get }
}

extension TokenBurnModel: UsageCounting {}

/// Counts Codex's usage from its session logs, for the Statistics window. Off
/// until the user consents and grants the folder; its grant, settings and
/// store are its own, apart from Claude plan value's. Usage is on no account:
/// a log names the login that began the session, and a session resumed after
/// a switch goes on under another.
@MainActor
final class CodexUsageModel: ObservableObject, UsageCounting, StatisticsSource {
    struct Dependencies: Sendable {
        let folderAccess: any TokenBurnFolderAccess
        /// `codex-usage.json`; its `period` is not used.
        let settings: JSONFileStore<TokenBurnSettings>
        let databaseURL: URL
        var scanInterval: TimeInterval = 300
    }

    enum EnableProblem: Equatable, Sendable {
        /// The folder has neither of Codex's session folders.
        case noSessions
        /// The folder could not be kept, or the store could not open.
        case failed
    }

    @Published private(set) var phase: TokenBurnModel.Phase = .off
    @Published private(set) var summary: TokenBurnStore.Summary?
    @Published private(set) var lastReport: TokenBurnScanner.Report?
    @Published private(set) var countedThrough: Date?
    @Published private(set) var folderName: String?
    @Published private(set) var enableProblem: EnableProblem?
    /// Stop and forget could not delete everything; turning the switch off
    /// again tries again.
    @Published private(set) var forgetFailed = false

    let source = UsageSource.codex
    var unreadableFiles: Int { lastReport?.filesUnreadable ?? 0 }
    var isEnabled: Bool { phase != .off }
    var isShown: Bool { isEnabled && !isErasing }
    var statisticsDidChange: AnyPublisher<Void, Never> { changes.eraseToAnyPublisher() }
    private let changes = PassthroughSubject<Void, Never>()

    private let deps: Dependencies
    private let now: () -> Date
    private let lifecycle = SerializedMutationQueue()
    private var scanner: TokenBurnScanner?
    private var folder: URL? {
        didSet { root = folder.flatMap(LogFolder.init) }
    }
    /// The very folder that was granted; another put in its place is refused.
    private var root: LogFolder?
    private var loop: Task<Void, Never>?
    /// The pass running now, the loop's or `scanNow`'s: one at a time.
    private var running: Task<Void, Never>?
    private var passes = 0
    /// Bumped whenever counting stops: a pass begun before publishes nothing.
    private var generation = 0

    private static let log = Logger(subsystem: "agency.izzy.ration", category: "codex-usage")

    init(dependencies: Dependencies, now: @escaping () -> Date = { .now }) {
        self.deps = dependencies
        self.now = now
    }

    static func live(directory: URL) -> CodexUsageModel {
        CodexUsageModel(dependencies: .init(
            folderAccess: SecurityScopedFolderAccess(),
            settings: JSONFileStore(fileURL: directory.appending(path: "codex-usage.json"), defaultValue: TokenBurnSettings()),
            databaseURL: directory.appending(path: "codex-usage.sqlite")))
    }

    /// Stop and forget was asked for and is not done: nothing counted is shown
    /// any more, though a deletion that failed keeps the switch on.
    @Published private(set) var isErasing = false
    /// The requests still in the lifecycle queue. Turning it on, or a launch,
    /// that was queued before one does nothing.
    private var forgetRequests: Set<UUID> = []
    private var forgetting: UsageForgetting { UsageForgetting(settings: deps.settings, databaseURL: deps.databaseURL) }

    /// Finishes what was begun. False when Stop and forget was asked for
    /// (again) meanwhile: the marker is then that request's, and stays for it.
    /// `asked`: 1 for the request that is being carried out.
    private func finishForgetting(asked own: Int = 0) async throws -> Bool {
        if forgetting.isBegun {
            try await forgetting.erase()
            // No await from here to the end: no request can slip in between.
            guard forgetRequests.count <= own else { return false }
            try forgetting.end()
        }
        forgetFailed = false
        isErasing = false
        return true
    }

    // MARK: Lifecycle, one step at a time

    /// At launch: carries on when it is on.
    func start() async {
        try? await lifecycle.run { [weak self] in await self?.startBody() }
    }

    /// After consent and the open panel. False when it did not turn on.
    func enable(folder url: URL) async -> Bool {
        var result = false
        try? await lifecycle.run { [weak self] in result = await self?.enableBody(url) ?? false }
        return result
    }

    /// Quit: stops counting, keeps everything.
    func stop() async {
        try? await lifecycle.run { [weak self] in await self?.stopBody() }
    }

    /// Stops, then deletes the counts, the grant and the settings. The store
    /// is closed first, so no late write can bring it back.
    func stopAndForget() async -> Bool {
        // Before anything waits: from here a quit at any point is finished by
        // the next launch.
        do { try forgetting.begin() } catch {
            forgetFailed = true
            return false
        }
        let request = UUID()
        forgetRequests.insert(request)
        isErasing = true
        changes.send()
        var result = false
        try? await lifecycle.run { [weak self] in
            defer { self?.forgetRequests.remove(request) }
            result = await self?.forgetBody() ?? false
        }
        return result
    }

    private func startBody() async {
        // Turned on before the launch got here: it is counting already.
        guard folder == nil else { return }
        guard forgetRequests.isEmpty else { return }
        do {
            guard try await finishForgetting() else { return }
        } catch {
            phase = .failed
            forgetFailed = true
            isErasing = true
            return
        }
        let settings = (try? await deps.settings.load()) ?? TokenBurnSettings()
        guard settings.enabled, let bookmark = settings.bookmark, openStore() else { return }
        guard let resolved = try? deps.folderAccess.resolve(bookmark), deps.folderAccess.startAccessing(resolved.url) else {
            await loseGrant()
            return
        }
        if resolved.isStale {
            var renewed = settings
            renewed.bookmark = try? deps.folderAccess.bookmark(for: resolved.url)
            guard renewed.bookmark != nil, (try? await deps.settings.save(renewed)) != nil else {
                deps.folderAccess.stopAccessing(resolved.url)
                await loseGrant()
                return
            }
        }
        begin(in: resolved.url)
    }

    private func enableBody(_ url: URL) async -> Bool {
        guard forgetRequests.isEmpty else { return false }
        let access = deps.folderAccess
        guard let bookmark = try? access.bookmark(for: url), let resolved = try? access.resolve(bookmark).url,
              access.startAccessing(resolved)
        else {
            enableProblem = .failed
            return false
        }
        guard Self.hasSessions(resolved) else {
            access.stopAccessing(resolved)
            enableProblem = .noSessions
            return false
        }
        var settings = TokenBurnSettings()
        settings.enabled = true
        settings.bookmark = bookmark
        settings.grantedAt = now()
        do {
            if scanner == nil {
                guard try await finishForgetting() else { throw CancellationError() }
            }
            guard openStore() else { throw CocoaError(.fileReadUnknown) }
            try await deps.settings.save(settings)
        } catch {
            access.stopAccessing(resolved)
            enableProblem = .failed
            return false
        }
        await stopCounting()
        enableProblem = nil
        begin(in: resolved)
        return true
    }

    private func begin(in url: URL) {
        folder = url
        folderName = url.lastPathComponent
        phase = .ready
        changes.send()
        let interval = deps.scanInterval
        loop = Task(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                await self?.pass()
                guard interval.isFinite else { return }
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    /// Ends the loop and any pass in it, and releases the folder.
    private func stopCounting() async {
        generation += 1
        // No pass can begin without a folder.
        let released = folder
        folder = nil
        loop?.cancel()
        while let running {
            running.cancel()
            await running.value
        }
        await loop?.value
        loop = nil
        if let released { deps.folderAccess.stopAccessing(released) }
    }

    private func stopBody() async {
        await stopCounting()
        await scanner?.close()
        scanner = nil
    }

    private func forgetBody() async -> Bool {
        await stopBody()
        phase = .off
        summary = nil
        lastReport = nil
        countedThrough = nil
        folderName = nil
        enableProblem = nil
        defer { changes.send() }
        do {
            _ = try await finishForgetting(asked: 1)
            return true
        } catch {
            phase = .failed
            forgetFailed = true
            return false
        }
    }

    private func openStore() -> Bool {
        if scanner != nil { return true }
        scanner = try? TokenBurnScanner(databaseURL: deps.databaseURL, format: .codex)
        if scanner == nil {
            phase = .failed
            changes.send()
            Self.log.error("store did not open")
        }
        return scanner != nil
    }

    private func loseGrant() async {
        phase = .grantLost
        summary = try? await scanner?.summary()
        changes.send()
    }

    private static func hasSessions(_ folder: URL) -> Bool {
        UsageLogFormat.codexFolders.contains { name in
            var isDirectory: ObjCBool = false
            let path = folder.appending(path: name).path(percentEncoded: false)
            return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
        }
    }

    // MARK: Counting

    /// A full pass now, after the one running.
    func scanNow() async { await pass() }

    private func pass() async {
        while let running { await running.value }
        guard let scanner, let folder else { return }
        passes += 1
        let pass = Task(priority: .utility) { [passes] in
            await scan(folder, with: scanner, pass: passes)
            running = nil
        }
        running = pass
        await pass.value
    }

    private func scan(_ folder: URL, with scanner: TokenBurnScanner, pass: Int) async {
        let generation = self.generation
        let started = now()
        // Codex makes its session folders when it needs them; only the folder
        // itself going means the grant is lost.
        guard let root, FileManager.default.isReadableFile(atPath: folder.path(percentEncoded: false)) else {
            await loseGrant()
            return
        }
        do {
            let report = try await scanner.scan(root, progress: { [weak self] done, total in
                Task { @MainActor [weak self] in self?.progress(done: done, total: total, pass: pass) }
            })
            let summary = try await scanner.summary()
            guard generation == self.generation else { return }
            lastReport = report
            self.summary = summary
            countedThrough = started
            phase = .ready
            changes.send()
        } catch is CancellationError {
            return
        } catch is LogFolder.Replaced {
            guard generation == self.generation else { return }
            await loseGrant()
        } catch {
            guard generation == self.generation else { return }
            // What was counted stays shown; the next pass tries again.
            phase = .failed
            changes.send()
            Self.log.error("pass failed")
        }
    }

    /// Only a first count is worth showing: later passes read a file or two.
    private func progress(done: Int, total: Int, pass: Int) {
        guard running != nil, pass == passes, folder != nil, countedThrough == nil, isEnabled, phase != .grantLost, done < total else { return }
        let begins = phase.kind != .counting
        phase = .counting(done: done, total: total)
        // Once: the window then follows the numbers by itself.
        if begins { changes.send() }
    }

    func statisticsRows(from start: Date, to end: Date, byAccount: Bool) async throws -> [StatisticsRow] {
        guard let scanner else { return [] }
        let generation = self.generation
        do {
            let minutes = try await scanner.minuteTotals(from: start, to: end)
            guard generation == self.generation else { return [] }
            return minutes.map { StatisticsRow(minute: $0.minute, source: .codex, account: nil, total: $0.total) }
        } catch {
            guard generation == self.generation else { return [] }
            Self.log.error("could not read statistics")
            throw error
        }
    }
}
