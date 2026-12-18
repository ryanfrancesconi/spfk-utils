// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-utils

import Foundation
import os
@testable import SPFKUtils
import Testing

/// An item cancelled while it waits for a budget slot does not run its body once a slot frees.
@Suite(.serialized) struct BatchBudgetCancellationTests {
    private final class Gate: Sendable {
        private struct State {
            var entered = 0
            var released = false
            var ran = false
        }

        private let state = OSAllocatedUnfairLock(initialState: State())

        var entered: Int { state.withLock { $0.entered } }
        var ran: Bool { state.withLock { $0.ran } }

        func hold() async {
            state.withLock { $0.entered += 1 }
            while !state.withLock({ $0.released }) {
                try? await Task.sleep(for: .milliseconds(5))
            }
        }

        func release() { state.withLock { $0.released = true } }
        func markRan() { state.withLock { $0.ran = true } }
    }

    @Test func anItemCancelledWhileQueuedNeverRunsItsBody() async throws {
        let budget = BatchBudget(1)
        let gate = Gate()
        let other = BatchBudget.Lease()
        let lease = BatchBudget.Lease()

        // One slot taken by another batch, and the one item over capacity a batch with nothing
        // running may take, so this batch's next item queues.
        let holders = [
            Task { await budget.withSlot(other) { await gate.hold() } },
            Task { await budget.withSlot(lease) { await gate.hold() } },
        ]

        while gate.entered < 2 {
            try await Task.sleep(for: .milliseconds(5))
        }

        let queued = Task { await budget.withSlot(lease) { gate.markRan() } }

        try await Task.sleep(for: .milliseconds(50))
        queued.cancel()
        #expect(!gate.ran, "the queued body ran while every slot was held")

        gate.release()
        for holder in holders { await holder.value }
        await queued.value

        #expect(!gate.ran)
    }
}
