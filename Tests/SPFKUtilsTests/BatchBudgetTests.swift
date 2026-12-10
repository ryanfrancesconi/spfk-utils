// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-utils

import Foundation
import os
@testable import SPFKUtils
import Testing

@Suite(.serialized) struct BatchBudgetTests {
    private final class InFlight: Sendable {
        private let state = OSAllocatedUnfairLock(initialState: (current: 0, highest: 0))

        var highest: Int { state.withLock { $0.highest } }

        func enter() { state.withLock { $0.current += 1; $0.highest = max($0.highest, $0.current) } }
        func leave() { state.withLock { $0.current -= 1 } }
    }

    private final class Done: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Int?
        var count: Int? { lock.withLock { value } }
        func set(_ count: Int) { lock.withLock { value = count } }
    }

    private static func batch(_ budget: BatchBudget, count: Int, width: Int, inFlight: InFlight) async {
        let lease = BatchBudget.Lease()
        await withTaskGroup(of: Void.self) { group in
            for _ in 0 ..< width {
                group.addTask {
                    for _ in 0 ..< count / width {
                        await budget.withSlot(lease) {
                            inFlight.enter()
                            try? await Task.sleep(for: .milliseconds(5))
                            inFlight.leave()
                        }
                    }
                }
            }
        }
    }

    @Test func twoBatchesTogetherStayWithinTheBudgetPlusOne() async {
        let budget = BatchBudget(4)
        let inFlight = InFlight()

        async let first: Void = Self.batch(budget, count: 60, width: 6, inFlight: inFlight)
        async let second: Void = Self.batch(budget, count: 60, width: 6, inFlight: inFlight)
        _ = await (first, second)

        // One over only while a batch with nothing running would otherwise wait.
        #expect(inFlight.highest <= 5)
    }

    @Test func batchMapWithoutABudgetRunsAtItsFullBatchSize() async throws {
        let width = BatchBudget.shared.capacity + 4
        let inFlight = InFlight()
        _ = try await batchMap(count: width * 3, batchSize: width, budget: nil) { i -> Int? in
            inFlight.enter()
            try await Task.sleep(for: .milliseconds(20))
            inFlight.leave()
            return i
        }
        #expect(inFlight.highest == width)
    }

    @Test func batchMapHoldsToTheBudgetItIsGiven() async throws {
        let budget = BatchBudget(2)
        let inFlight = InFlight()
        let results = try await batchMap(count: 12, batchSize: 6, budget: budget) { i -> Int? in
            inFlight.enter()
            try await Task.sleep(for: .milliseconds(10))
            inFlight.leave()
            return i
        }
        #expect(results.count == 12)
        #expect(inFlight.highest == 2)
    }

    @Test func batchMapKeepingFinishedHoldsToTheBudgetItIsGiven() async {
        let budget = BatchBudget(2)
        let inFlight = InFlight()
        let results = await batchMapKeepingFinished(count: 12, batchSize: 6, budget: budget) { i -> Int? in
            inFlight.enter()
            try? await Task.sleep(for: .milliseconds(10))
            inFlight.leave()
            return i
        }
        #expect(results.count == 12)
        #expect(inFlight.highest == 2)
    }

    @Test func oneBatchWithinTheBudgetRunsAtItsFullWidth() async {
        let budget = BatchBudget(8)
        let inFlight = InFlight()
        await Self.batch(budget, count: 60, width: 6, inFlight: inFlight)
        #expect(inFlight.highest == 6)
    }

    /// Items that enter, record their name, and stay running until released by name.
    private final class Held: Sendable {
        private struct State {
            var entered: [String] = []
            var waiting: [String: CheckedContinuation<Void, Never>] = [:]
            var released: Set<String> = []
        }

        private let state = OSAllocatedUnfairLock(initialState: State())

        var entered: [String] { state.withLock { $0.entered } }

        func run(_ name: String) async {
            await withCheckedContinuation { continuation in
                let isReleased = state.withLock { state in
                    state.entered.append(name)
                    if state.released.contains(name) { return true }
                    state.waiting[name] = continuation
                    return false
                }
                if isReleased { continuation.resume() }
            }
        }

        func release(_ name: String) {
            let continuation = state.withLock { state in
                state.released.insert(name)
                return state.waiting.removeValue(forKey: name)
            }
            continuation?.resume()
        }

        func waitFor(_ count: Int) async throws {
            let deadline = Date().addingTimeInterval(5)
            while entered.count < count, Date() < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
        }
    }

    @Test func twoLeasesOnOneBudgetCountTheirRunningItemsApart() async throws {
        let budget = BatchBudget(1)
        let a = BatchBudget.Lease()
        let b = BatchBudget.Lease()
        let held = Held()

        let a1 = Task { await budget.withSlot(a) { await held.run("a1") } }
        try await held.waitFor(1)

        // `a` is running, so its second item waits; `b` has nothing running, so it takes one over.
        let a2 = Task { await budget.withSlot(a) { await held.run("a2") } }
        try await Task.sleep(for: .milliseconds(50))
        let b1 = Task { await budget.withSlot(b) { await held.run("b1") } }
        try await held.waitFor(2)
        let b2 = Task { await budget.withSlot(b) { await held.run("b2") } }
        try await Task.sleep(for: .milliseconds(100))
        #expect(held.entered == ["a1", "b1"])

        // Releasing `a1` leaves `a` with nothing running: `a2` takes one over, `b2` keeps waiting.
        held.release("a1")
        try await held.waitFor(3)
        try await Task.sleep(for: .milliseconds(100))
        #expect(held.entered == ["a1", "b1", "a2"])

        held.release("b1")
        try await held.waitFor(4)
        #expect(held.entered == ["a1", "b1", "a2", "b2"])

        held.release("a2")
        held.release("b2")
        for task in [a1, a2, b1, b2] { await task.value }
    }

    @Test func aBatchInsideAnItemDoesNotWaitForSlots() async throws {
        // Every slot is held by an outer item, each of which runs a batch of its own.
        let width = BatchBudget.shared.capacity
        let results = try await batchMap(count: width, batchSize: width) { i -> Int? in
            let inner = try await batchMap(count: 4, batchSize: 4) { j -> Int? in j }
            return i + inner.count
        }
        #expect(results.count == width)
    }

    @Test func aBatchStartedFromADetachedTaskInsideAnItemStillFinishes() async throws {
        // A detached task does not inherit the nesting mark, so the inner batch competes for
        // slots every outer item holds while waiting on it.
        let width = BatchBudget.shared.capacity
        let done = Done()
        _ = Task {
            let results = try await batchMap(count: width, batchSize: width) { i -> Int? in
                let inner = try await Task.detached {
                    try await batchMap(count: 4, batchSize: 4) { j -> Int? in j }.count
                }.value
                return i + inner
            }
            done.set(results.count)
        }

        // A deadlocked batch never returns, so poll rather than await it.
        let deadline = Date().addingTimeInterval(10)
        while done.count == nil, Date() < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(done.count == width)
    }
}
