//
//  SelectionStoreTests.swift
//  PoimiAppTests — in-memory selection, debounced durability, per-project isolation (#29, D15).
//

import Testing
import Foundation
import SwiftData
import Curation
@testable import PoimiApp

@MainActor
@Suite("SelectionStore (#29)")
struct SelectionStoreTests {

    // A shared in-memory context backing both stores, plus a ProjectStore to mint projects.
    private func makeStores(debounce: Duration = .seconds(60)) throws -> (ProjectStore, SelectionStore) {
        // Both stores share ONE container (so they see the same context) and each retains it.
        let container = try AppModelContainer.make(inMemory: true)
        return (
            ProjectStore(container: container, now: monotonicClock()),
            SelectionStore(container: container, debounce: debounce))
    }

    private func project(_ store: ProjectStore, _ title: String, target: Int = 50) -> CurationProject {
        store.create(title: title, rangeStart: TestDates.year2025Start, rangeEnd: TestDates.year2025End, targetCount: target)
    }

    @Test("confirmation counts include pending picks and unpicks only for their own album")
    func confirmationCountsBeforeFlush() throws {
        let (projects, selection) = try makeStores()
        let current = project(projects, "Current")
        let other = project(projects, "Other")
        selection.activate(other)
        selection.select(["x", "y"])
        selection.activate(current)   // saves the other album
        defer { selection.deactivate() }

        selection.toggle("z")
        #expect(selection.pickedCount(for: current) == 1)
        #expect(selection.pickedCount(for: other) == 2)
        #expect(selection.hasPendingFlush)
        #expect(current.persistedPickedCount == 0)

        selection.flushNow()
        selection.toggle("z")
        #expect(selection.pickedCount(for: current) == 0)
        #expect(selection.pickedCount(for: other) == 2)
        #expect(selection.hasPendingFlush)
        #expect(current.persistedPickedCount == 1)
    }

    @Test("a tap mutates the in-memory set but does NOT write per-tap — durability is debounced (D15)")
    func noPerTapWrite() throws {
        let (projects, selection) = try makeStores()   // 60s debounce — the timer won't fire in-test
        let a = project(projects, "A")

        selection.activate(a)
        selection.toggle("asset/x")
        #expect(selection.selected == ["asset/x"])               // in-memory truth updated
        #expect(SelectionSnapshot.decode(a.selectionSnapshot).assetIDs.isEmpty)  // NOT persisted yet

        selection.flushNow()
        #expect(SelectionSnapshot.decode(a.selectionSnapshot).assetIDs == ["asset/x"])  // now durable

        selection.deactivate()   // cancel the pending debounce
    }

    @Test("switching projects flushes the outgoing project to its own snapshot first")
    func flushOnSwitch() throws {
        let (projects, selection) = try makeStores()
        let a = project(projects, "A")
        let b = project(projects, "B")

        selection.activate(a)
        selection.toggle("asset/x")        // no manual flush
        selection.activate(b)              // the switch must flush A

        #expect(SelectionSnapshot.decode(a.selectionSnapshot).assetIDs == ["asset/x"])
        #expect(selection.selected.isEmpty)   // B starts from its own (empty) snapshot

        selection.deactivate()
    }

    @Test("selection is isolated per project across switches")
    func perProjectIsolation() throws {
        let (projects, selection) = try makeStores()
        let a = project(projects, "A")
        let b = project(projects, "B")

        selection.activate(a)
        selection.toggle("a/1"); selection.toggle("a/2")
        selection.activate(b)
        selection.toggle("b/1")
        selection.activate(a)
        #expect(selection.selected == ["a/1", "a/2"])
        selection.activate(b)
        #expect(selection.selected == ["b/1"])

        selection.deactivate()
    }

    @Test("the debounced flush actually fires after the window and persists — no manual flush")
    func debouncedFlushFires() async throws {
        let (projects, selection) = try makeStores(debounce: .milliseconds(10))
        let a = project(projects, "A")

        selection.activate(a)
        selection.toggle("x")
        // Await the actual scheduled task (sleep + write), not a fixed guess — deterministic on
        // any runner. No manual flushNow().
        await selection.awaitPendingFlush()
        #expect(SelectionSnapshot.decode(a.selectionSnapshot).assetIDs == ["x"])

        selection.deactivate()
    }

    /// The debounce task used to stay non-nil after it fired, so "unsaved picks" wasn't readable (#297).
    @Test("hasPendingFlush: true while a debounce is scheduled, false once it fires or flushNow runs (#297)")
    func hasPendingFlushTracksTheDebounce() async throws {
        let (projects, selection) = try makeStores(debounce: .milliseconds(10))
        let a = project(projects, "A")
        selection.activate(a)
        #expect(!selection.hasPendingFlush)

        selection.toggle("x")
        #expect(selection.hasPendingFlush)
        await selection.awaitPendingFlush()   // the real debounce task, not a fixed sleep
        #expect(!selection.hasPendingFlush)
        #expect(SelectionSnapshot.decode(a.selectionSnapshot).assetIDs == ["x"])

        selection.toggle("y")
        #expect(selection.hasPendingFlush)
        selection.flushNow()
        #expect(!selection.hasPendingFlush)
        selection.deactivate()
    }

    @Test("hasPendingFlush across a project switch: the switch flushes the outgoing one (#297)")
    func hasPendingFlushAcrossSwitch() throws {
        let (projects, selection) = try makeStores()
        let a = project(projects, "A")
        let b = project(projects, "B")
        selection.activate(a)
        selection.toggle("x")
        #expect(selection.hasPendingFlush)

        selection.activate(b)   // flushes A to its own snapshot first
        #expect(!selection.hasPendingFlush)
        #expect(SelectionSnapshot.decode(a.selectionSnapshot).assetIDs == ["x"])
        selection.toggle("y")
        #expect(selection.hasPendingFlush)
        selection.deactivate()
        #expect(!selection.hasPendingFlush)
    }

    @Test("switching cancels the outgoing project's pending debounce; the incoming one fires on its own")
    func switchCancelsStaleDebounceAndIncomingFires() async throws {
        let (projects, selection) = try makeStores(debounce: .milliseconds(10))
        let a = project(projects, "A")
        let b = project(projects, "B")

        selection.activate(a)
        selection.toggle("a/1")        // schedules A's debounce
        selection.activate(b)          // flushes A synchronously + cancels A's timer
        selection.toggle("b/1")        // schedules B's debounce
        await selection.awaitPendingFlush()   // await B's timer (A's was cancelled on switch)

        // A keeps only its flush-on-switch value (its cancelled timer never re-fired, and could
        // never write B's pick onto A); B's own timer fired and persisted its set.
        #expect(SelectionSnapshot.decode(a.selectionSnapshot).assetIDs == ["a/1"])
        #expect(SelectionSnapshot.decode(b.selectionSnapshot).assetIDs == ["b/1"])

        selection.deactivate()
    }

    @Test("re-activating the already-active project keeps the unflushed live selection")
    func reactivateSameProjectPreservesLiveSelection() throws {
        let (projects, selection) = try makeStores()    // 60s debounce — nothing flushed yet
        let a = project(projects, "A")

        selection.activate(a)
        selection.toggle("x")
        selection.activate(a)   // same project: must early-return, NOT reload the (empty) snapshot
        #expect(selection.selected == ["x"])

        selection.deactivate()
    }

    @Test("deactivate flushes the live selection and clears active state")
    func deactivateFlushesAndClears() throws {
        let (projects, selection) = try makeStores()
        let a = project(projects, "A", target: 10)

        selection.activate(a)
        selection.toggle("x")
        selection.deactivate()
        #expect(SelectionSnapshot.decode(a.selectionSnapshot).assetIDs == ["x"])   // flushed
        #expect(selection.selected.isEmpty)
        #expect(selection.isActive == false)
        #expect(selection.activeProjectID == nil)
        #expect(selection.progress.target == 0)
    }

    @Test("running total tracks picks against the project's target")
    func runningTotal() throws {
        let (projects, selection) = try makeStores()
        let a = project(projects, "A", target: 10)

        selection.activate(a)
        #expect(selection.progress.target == 10)
        #expect(selection.progress.picked == 0)

        selection.toggle("x"); selection.toggle("y"); selection.toggle("x")  // x added then removed
        #expect(selection.selected == ["y"])
        #expect(selection.progress.picked == 1)

        selection.deactivate()
    }

    @Test("toggles are ignored when no project is active")
    func inertWhenInactive() throws {
        let (_, selection) = try makeStores()
        #expect(selection.toggle("x") == false)
        #expect(selection.selected.isEmpty)
    }

    @Test("bulk select / deselect add and remove whole id sets (select-all-section, #35)")
    func bulkSelectDeselect() throws {
        let (projects, selection) = try makeStores()
        let a = project(projects, "A")
        selection.activate(a)

        selection.select(["s/1", "s/2", "s/3"])
        #expect(selection.selected == ["s/1", "s/2", "s/3"])
        selection.select(["s/3", "s/4"])               // overlap is a no-op union, not a duplicate
        #expect(selection.selected == ["s/1", "s/2", "s/3", "s/4"])

        selection.deselect(["s/2", "s/4", "s/nope"])    // unknown ids are harmless
        #expect(selection.selected == ["s/1", "s/3"])

        selection.deactivate()
    }

    @Test("clear empties the whole selection")
    func clearAll() throws {
        let (projects, selection) = try makeStores()
        let a = project(projects, "A")
        selection.activate(a)
        selection.select(["x", "y", "z"])

        selection.clear()
        #expect(selection.selected.isEmpty)
        #expect(selection.progress.picked == 0)

        selection.deactivate()
    }

    @Test("bulk ops are inert when no project is active")
    func bulkInertWhenInactive() throws {
        let (_, selection) = try makeStores()
        selection.select(["x", "y"])
        selection.clear()
        #expect(selection.selected.isEmpty)
    }

    @Test("a bulk select persists on flush — one debounced write for the batch (D15)")
    func bulkPersists() async throws {
        let (projects, selection) = try makeStores(debounce: .milliseconds(10))
        let a = project(projects, "A")
        selection.activate(a)

        selection.select(["a/1", "a/2", "a/3"])
        await selection.awaitPendingFlush()
        #expect(SelectionSnapshot.decode(a.selectionSnapshot).assetIDs == ["a/1", "a/2", "a/3"])

        selection.deactivate()
    }
}
