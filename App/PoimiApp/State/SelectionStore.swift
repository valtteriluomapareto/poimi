//
//  SelectionStore.swift
//  PoimiApp — the in-memory selection + debounced durability (issue #29, D15; architecture §4/§12).
//
//  Selection is an in-memory `Set<String>` — the **source of truth, mutated instantly on every
//  tap**, never a per-tap SwiftData write (the riskiest persistence trap, D15). Durability is a
//  **debounced** snapshot to the active project's `selectionSnapshot`, flushed on
//  scenePhase→background and **before any project switch**.
//
//  v1 invariant: **exactly one project hydrated.** `activate` flushes the outgoing project to
//  its own snapshot first, then loads the incoming one. The debounce is keyed by the project's
//  `PersistentIdentifier` and cancelled/validated on switch, so a stale timer can never write
//  one project's picks onto another (the multi-project trap, §12).
//

import Foundation
import SwiftData
import Curation

@MainActor
@Observable
final class SelectionStore {
    /// Held so `context` stays valid — a `ModelContext` does not retain its container.
    private let container: ModelContainer
    private let context: ModelContext
    private let debounce: Duration

    /// The live selection for the active project — mutated on every tap.
    private(set) var selected: Set<String> = []
    /// The active project's target count, for the running total.
    private(set) var target: Int = 0
    /// The active project's persistent id (the debounce key), or `nil` when none is hydrated.
    private(set) var activeProjectID: PersistentIdentifier?

    private var activeProject: CurationProject?
    private var flushTask: Task<Void, Never>?
    /// Whether a debounced flush is scheduled and hasn't written yet (#297) — `true` from a mutation
    /// until the debounce fires or `flushNow()` runs. Observable, so "unsaved picks" is readable
    /// state (the control plane's `pending` block) instead of a private task handle.
    private(set) var hasPendingFlush = false

    /// Running total against the target (D15 / `Curation.TargetProgress`).
    var progress: TargetProgress { TargetProgress(picked: selected.count, target: target) }
    var isActive: Bool { activeProject != nil }

    /// `debounce` is injectable so tests can choose a long window (to prove no per-tap write) or
    /// drive the flush explicitly. The app uses the default.
    init(container: ModelContainer, debounce: Duration = .seconds(2)) {
        self.container = container
        self.context = container.mainContext
        self.debounce = debounce
    }

    /// Make `project` the single hydrated project. Flushes the outgoing project to its OWN
    /// snapshot first (picks never leak across projects), then loads this one's snapshot.
    func activate(_ project: CurationProject) {
        if activeProjectID == project.persistentModelID { return }
        flushNow()
        activeProject = project
        activeProjectID = project.persistentModelID
        target = project.targetCount
        selected = SelectionSnapshot.decode(project.selectionSnapshot).assetIDs
        let pickCount = selected.count, targetCount = target   // hoist out of the log autoclosure
        Log.selection.notice("activated project: \(pickCount) picks, target \(targetCount)")
    }

    /// Re-sync the live target after Settings edits `targetCount` on a project. The target is cached
    /// at `activate` time (a bare `project.targetCount = …` wouldn't reach the running tally), and only
    /// the active project's tally is on screen — so this is a no-op unless `project` is the active one.
    func retarget(_ project: CurationProject) {
        guard activeProjectID == project.persistentModelID else { return }
        target = project.targetCount
    }

    /// Flush and clear the active project (e.g. returning to the library with nothing open).
    func deactivate() {
        flushNow()
        activeProject = nil
        activeProjectID = nil
        selected = []
        target = 0
    }

    /// Deactivate ONLY if `project` is the currently-hydrated one — so deleting/resetting a project (from
    /// any call site) never leaves this store holding a dangling/stale model whose late debounce could
    /// `write(to:)` a deleted or just-zeroed project (#59). A no-op for any other project.
    func deactivateIfActive(_ project: CurationProject) {
        if activeProjectID == project.persistentModelID { deactivate() }
    }

    /// Destructive confirmations must include pending taps, even after returning to Albums.
    /// Only the hydrated album owns the live selection. Other albums use their saved snapshot.
    func pickedCount(for project: CurationProject) -> Int {
        activeProjectID == project.persistentModelID ? selected.count : project.persistedPickedCount
    }

    func contains(_ id: String) -> Bool { selected.contains(id) }

    /// Toggle an asset's membership; returns whether it is now selected. Schedules a debounced
    /// flush — no synchronous write.
    @discardableResult
    func toggle(_ id: String) -> Bool {
        guard activeProject != nil else { return false }
        let nowSelected: Bool
        if selected.contains(id) {
            selected.remove(id)
            nowSelected = false
        } else {
            selected.insert(id)
            nowSelected = true
        }
        scheduleFlush()
        return nowSelected
    }

    /// Bulk-select `ids` (e.g. "select all in this day-group"). One debounced flush for the whole
    /// batch — never a write per id (D15).
    func select(_ ids: some Sequence<String>) {
        guard activeProject != nil else { return }
        let before = selected.count
        selected.formUnion(ids)
        if selected.count != before { scheduleFlush() }
    }

    /// Bulk-deselect `ids` (the inverse of `select`, e.g. "deselect this day-group").
    func deselect(_ ids: some Sequence<String>) {
        guard activeProject != nil else { return }
        let before = selected.count
        selected.subtract(ids)
        if selected.count != before { scheduleFlush() }
    }

    /// Whether every one of `ids` is picked (`false` for none) — the grid's select-all chip state.
    func containsAll(_ ids: [String]) -> Bool {
        !ids.isEmpty && ids.allSatisfy(selected.contains)
    }

    /// The grid's select-all chip (and the control plane's `selection.toggleCluster`): unpick all of `ids`
    /// when every one is picked, else pick them all. One debounced flush (D15). Returns whether they are
    /// now all picked; `nil` (nothing changed) when no album is hydrated or `ids` is empty.
    @discardableResult
    func toggleAll(_ ids: [String]) -> Bool? {
        guard activeProject != nil, !ids.isEmpty else { return nil }
        if containsAll(ids) {
            deselect(ids)
            return false
        }
        select(ids)
        return true
    }

    /// Clear the entire selection ("Clear" / "Deselect all" in the review chrome).
    func clear() {
        guard activeProject != nil, !selected.isEmpty else { return }
        selected.removeAll()
        scheduleFlush()
    }

    /// Persist the current selection synchronously and cancel any pending debounce. Call on
    /// scenePhase→background and before switching projects (§12).
    func flushNow() {
        flushTask?.cancel()
        flushTask = nil
        write(to: activeProject)
    }

    /// Await the in-flight debounced flush (the `scheduleFlush` task) to completion, if any.
    /// Lets tests assert the debounce actually fired + persisted by awaiting the real task —
    /// no fixed `Task.sleep` guess, so it can't flake on a slow/loaded CI runner. No-op if
    /// nothing is pending.
    func awaitPendingFlush() async {
        await flushTask?.value
    }

    private func scheduleFlush() {
        flushTask?.cancel()
        let project = activeProject
        let window = debounce
        if !hasPendingFlush { hasPendingFlush = true }
        flushTask = Task { [weak self] in
            try? await Task.sleep(for: window)
            guard !Task.isCancelled else { return }
            self?.write(to: project)
        }
    }

    private func write(to project: CurationProject?) {
        // The pending flush ends here, whichever path got here (the debounce firing or `flushNow`).
        flushTask = nil
        if hasPendingFlush { hasPendingFlush = false }
        guard let project else { return }
        // Only the active project is ever written — a stale debounce captured from a previous
        // project is a no-op (the multi-project trap, §12). This guard also makes the next line
        // safe: we encode the *live* `selected`, and the guard guarantees `project` IS the
        // active project, whose set `selected` always is. (`project` is a key-check, not the
        // data source — never relax this guard without also passing the set explicitly.)
        guard project.persistentModelID == activeProjectID else { return }
        do {
            project.selectionSnapshot = try SelectionSnapshot(assetIDs: selected).encoded()
            try context.save()
        } catch {
            Log.selection.error("flush failed: \(String(describing: error), privacy: .public)")
        }
    }
}
