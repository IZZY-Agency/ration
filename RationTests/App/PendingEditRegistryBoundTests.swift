import XCTest
@testable import Ration

/// `flushAll(then:)` runs the edits' saves and the work they set off under
/// ONE deadline: a quit is held for the bound once, not once per phase.
@MainActor
final class PendingEditRegistryBoundTests: XCTestCase {
    func testWorkAfterTheFlushSharesItsOneDeadline() async {
        let sleeps = Counter()
        let timer = Hold()
        let work = Hold()
        let registry = PendingEditRegistry(timeout: .seconds(2), sleep: { _ in
            sleeps.value += 1
            await timer.wait()
        })
        let editor = ImmediateEditor()
        registry.register(editor, key: "editor")
        let workStarted = Counter()

        let flush = Task {
            await registry.flushAll(then: {
                workStarted.value += 1
                await work.wait()
            })
        }
        for _ in 0..<1_000 where !(workStarted.value == 1 && sleeps.value == 1) {
            await Task.yield()
        }
        XCTAssertEqual(workStarted.value, 1, "the work runs once the edit is flushed")
        XCTAssertTrue(editor.flushed)

        timer.release()  // the deadline passes while the work is still stuck
        let completed = await flush.value

        XCTAssertFalse(completed, "a stuck step lets the quit go on at the deadline")
        XCTAssertEqual(sleeps.value, 1, "one deadline for the flush and what follows it")
        work.release()
    }

    func testNothingPendingAndNothingToFollowReturnsAtOnce() async {
        let sleeps = Counter()
        let registry = PendingEditRegistry(timeout: .seconds(2), sleep: { _ in sleeps.value += 1 })

        let completed = await registry.flushAll()

        XCTAssertTrue(completed)
        XCTAssertEqual(sleeps.value, 0)
    }
}

@MainActor
private final class Counter {
    var value = 0
}

@MainActor
private final class ImmediateEditor: PendingEditFlushing {
    private(set) var flushed = false
    var hasPendingEdit: Bool { !flushed }
    func flushPendingEdit() async { flushed = true }
}

/// Suspends `wait()` until `release()`.
@MainActor
private final class Hold {
    private var released = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        guard !released else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        released = true
        for waiter in waiters { waiter.resume() }
        waiters = []
    }
}
