// Copyright Ryan Francesconi. All Rights Reserved.

import Foundation
import SPFKTesting
import SPFKUtils
import os
import Testing

struct BatchStreamTests {
    private static func collect<R>(_ stream: AsyncStream<R>) async -> [R] {
        var results = [R]()
        for await result in stream { results.append(result) }
        return results
    }

    @Test func resultsArriveInCompletionOrder() async {
        let input = Array(0 ..< 8)
        let gates = input.map { _ in AsyncStream<Void>.makeStream() }
        gates.last?.continuation.finish()

        // Each element finishes only once the one after it has arrived, so the last finishes first.
        var results = [Int]()
        for await result in batchStream(input, kind: .custom(8), budget: nil, { value -> Int? in
            for await _ in gates[value].stream {}
            return value
        }) {
            results.append(result)
            if result > 0 { gates[result - 1].continuation.finish() }
        }
        #expect(results == input.reversed())
    }

    @Test func nilResultsAreDropped() async {
        let results = await Self.collect(batchStream(0 ..< 10, kind: .custom(3)) { value -> Int? in
            value.isMultiple(of: 3) ? nil : value
        })
        #expect(results.sorted() == [1, 2, 4, 5, 7, 8])
    }

    @Test func anEmptyCollectionEndsTheStream() async {
        let results = await Self.collect(batchStream([Int](), kind: .blocking) { $0 })
        #expect(results.isEmpty)
    }

    @Test func noMoreThanTheWidthRunAtOnce() async {
        let running = OSAllocatedUnfairLock(initialState: (now: 0, peak: 0))
        let results = await Self.collect(batchStream(0 ..< 20, kind: .custom(3), budget: nil) { value -> Int? in
            running.withLock { $0.now += 1; $0.peak = max($0.peak, $0.now) }
            try? await Task.sleep(for: .milliseconds(5))
            running.withLock { $0.now -= 1 }
            return value
        })
        #expect(results.count == 20)
        let peak = running.withLock { $0.peak }
        #expect(peak <= 3)
        #expect(peak > 1)
    }

    @Test func theBudgetBoundsTwoStreamsTogether() async {
        let budget = BatchBudget(2)
        let running = OSAllocatedUnfairLock(initialState: (now: 0, peak: 0))
        let transform: @Sendable (Int) async -> Int? = { value in
            running.withLock { $0.now += 1; $0.peak = max($0.peak, $0.now) }
            try? await Task.sleep(for: .milliseconds(5))
            running.withLock { $0.now -= 1 }
            return value
        }
        async let first = Self.collect(batchStream(0 ..< 10, kind: .custom(4), budget: budget, transform))
        async let second = Self.collect(batchStream(0 ..< 10, kind: .custom(4), budget: budget, transform))
        let (a, b) = await (first, second)
        #expect(a.count == 10 && b.count == 10)
        // Capacity 2, plus the one item a batch with nothing running may take: 3, where 8 would run unbudgeted.
        #expect(running.withLock { $0.peak } <= 3)
    }

    @Test func cancellingTheConsumerStopsNewWork() async throws {
        let started = OSAllocatedUnfairLock(initialState: 0)
        let consumer = Task {
            for await _ in batchStream(0 ..< 100, kind: .custom(2), budget: nil, { value -> Int? in
                started.withLock { $0 += 1 }
                try? await Task.sleep(for: .milliseconds(10))
                return value
            }) {}
        }
        try await waitUntil("an item starts") { started.withLock { $0 } > 0 }
        consumer.cancel()
        await consumer.value
        try await Task.sleep(for: .milliseconds(30))
        let afterCancel = started.withLock { $0 }
        let restartWindow: Duration = .milliseconds(30)
        try await Task.sleep(for: restartWindow)
        #expect(afterCancel < 100)
        #expect(started.withLock { $0 } == afterCancel)
    }
}
