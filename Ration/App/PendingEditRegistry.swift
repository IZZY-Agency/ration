import Foundation

/// A Settings editor that saves after a debounce and may hold an edit that
/// is not on disk yet.
@MainActor
protocol PendingEditFlushing: AnyObject {
    /// True while an edit waits for its debounce, is being saved, or failed
    /// and is still the user's.
    var hasPendingEdit: Bool { get }
    /// Saves the pending edit now, skipping the debounce, and returns once the
    /// save has landed, failed or gone on to wait (e.g. for a busy account).
    func flushPendingEdit() async
}

/// Settings edits a quit must save first.
///
/// ONE editor per setting (`key`): a pane gets its editor from
/// `editor(forKey:make:)`, which hands back the live one if there is one.
/// A pane closed with a save still in flight keeps its editor alive (the
/// save's task holds it), so reopening the pane continues with that editor
/// and its draft instead of starting a second draft of the same setting —
/// two drafts would race each other to disk, and the older one could land
/// last.
///
/// Editors are held weakly: one with nothing unsaved is gone as soon as its
/// pane is. So "registered and pending" is asked of the editor itself at
/// quit time, never kept as a separate flag that could drift from it.
///
/// An editor whose unsaved edit can outlive its pane with no save running
/// (a holiday label whose save failed) asks to be held strongly while it is
/// pending (`setRetained`), so reopening the pane finds the edit and a quit
/// can still save it.
///
/// `requiresTerminationPreparation` asks `hasPendingEdits`, and
/// `prepareForTermination()` awaits `flushAll()`, bounded by `timeout` so a
/// save that never returns cannot hold the quit forever.
@MainActor
final class PendingEditRegistry {
    static let terminationTimeout: Duration = .seconds(2)

    typealias Sleep = @MainActor (Duration) async -> Void

    private struct Entry {
        weak var editor: (any PendingEditFlushing)?
        /// Set while the editor asked to be kept alive.
        var retained: (any PendingEditFlushing)?
    }

    private var entries: [String: Entry] = [:]
    private let timeout: Duration
    private let sleep: Sleep

    init(
        timeout: Duration = PendingEditRegistry.terminationTimeout,
        sleep: @escaping Sleep = { duration in try? await Task.sleep(for: duration) }
    ) {
        self.timeout = timeout
        self.sleep = sleep
    }

    /// The live editor for `key`, or a new one from `make`, registered.
    func editor<Editor: PendingEditFlushing>(
        forKey key: String,
        make: () -> Editor
    ) -> Editor {
        if let live = entries[key]?.editor as? Editor {
            return live
        }
        let editor = make()
        register(editor, key: key)
        return editor
    }

    /// Makes `editor` the one for `key`.
    func register(_ editor: any PendingEditFlushing, key: String) {
        pruneGoneEditors()
        entries[key] = Entry(editor: editor)
    }

    /// Forgets the editor for `key` — its setting is gone (a removed
    /// holiday), so a quit must not save it and a later
    /// `setRetained` for it does nothing.
    func removeEditor(forKey key: String) {
        entries[key] = nil
    }

    /// Holds `editor` strongly (`true`) or weakly again (`false`), if it is
    /// still the one for `key`.
    func setRetained(_ retained: Bool, editor: any PendingEditFlushing, key: String) {
        guard let entry = entries[key], entry.editor === editor else { return }
        entries[key]?.retained = retained ? editor : nil
    }

    var hasPendingEdits: Bool {
        !pendingEditors().isEmpty
    }

    /// Flushes every pending edit at once and waits for all of them, or for
    /// `timeout`, whichever comes first. Returns false on a timeout; the
    /// saves still running are left to finish if the process lives on.
    ///
    /// Unstructured tasks, not a task group: a group waits for all of its
    /// children before it returns, so a stuck save would defeat the timeout.
    ///
    /// `afterwards` runs once every edit has been flushed, inside the SAME
    /// bound: work an edit's save sets off (the alert a saved threshold
    /// causes) shares the one deadline instead of getting a second one.
    @discardableResult
    func flushAll(then afterwards: (@MainActor () async -> Void)? = nil) async -> Bool {
        let editors = pendingEditors()
        guard !editors.isEmpty || afterwards != nil else { return true }
        let outcome = FlushOutcome()
        let timeout = timeout
        let sleep = sleep
        return await withCheckedContinuation { continuation in
            outcome.continuation = continuation
            let flushes: [Task<Void, Never>] = editors.map { editor in
                Task { await editor.flushPendingEdit() }
            }
            let timer = Task {
                await sleep(timeout)
                outcome.finish(false)
            }
            Task {
                for flush in flushes {
                    await flush.value
                }
                await afterwards?()
                timer.cancel()
                outcome.finish(true)
            }
        }
    }

    private func pendingEditors() -> [any PendingEditFlushing] {
        pruneGoneEditors()
        var editors: [any PendingEditFlushing] = []
        for entry in entries.values {
            guard let editor = entry.editor, editor.hasPendingEdit else { continue }
            editors.append(editor)
        }
        return editors
    }

    private func pruneGoneEditors() {
        entries = entries.filter { $0.value.editor != nil }
    }
}

/// Resumes `flushAll()` exactly once: whichever of "all saved" and the
/// timeout comes first wins.
/// Settings writes started by a switch, tracked from the click so a quit
/// waits for them like a text field's save (`PendingEditRegistry.flushAll`).
/// A switch has no draft to hold, only a write that may still be queued.
@MainActor
final class PendingWrites: PendingEditFlushing {
    private var tasks: [UUID: Task<Void, Never>] = [:]

    var hasPendingEdit: Bool { !tasks.isEmpty }

    func track(_ write: @escaping @MainActor () async -> Void) {
        let id = UUID()
        tasks[id] = Task { [weak self] in
            await write()
            self?.tasks[id] = nil
        }
    }

    func flushPendingEdit() async {
        for task in Array(tasks.values) {
            await task.value
        }
    }
}

@MainActor
private final class FlushOutcome {
    var continuation: CheckedContinuation<Bool, Never>?

    func finish(_ completed: Bool) {
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(returning: completed)
    }
}
