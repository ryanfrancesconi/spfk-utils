// Copyright Ryan Francesconi. All Rights Reserved.

import Foundation
import os
import SPFKBase
@testable import SPFKUtils
import Testing

/// `processBatch` holds an item's budget slot for its work only, not for its callbacks or its gate.
struct ProcessBatchSlotTests {
    private struct Failure: Error {}

    private final class Observed: Sendable {
        private let state = OSAllocatedUnfairLock(initialState: [String: [Bool]]())

        func record(_ phase: String) {
            let holding = BatchBudget.isHoldingSlot
            state.withLock { $0[phase, default: []].append(holding) }
        }

        func holding(_ phase: String) -> [Bool] { state.withLock { $0[phase] ?? [] } }
    }

    @Test func workHoldsASlotAndCallbacksDoNot() async throws {
        let observed = Observed()

        _ = try await processBatch(
            count: 4, kind: .blocking, name: { "\($0)" },
            work: { index -> Int in
                observed.record("work")
                if index == 1 { throw Failure() }
                return index
            },
            completed: { _, _ in observed.record("completed") },
            failed: { _, _ in observed.record("failed") }
        )

        #expect(observed.holding("work") == [true, true, true, true])
        #expect(observed.holding("completed") == [false, false, false])
        #expect(observed.holding("failed") == [false])
    }

    @Test func theGateRunsBeforeTheSlotForEveryItem() async throws {
        let observed = Observed()

        let results = try await processBatch(
            count: 3, kind: .blocking, name: { "\($0)" },
            work: { $0 },
            gate: { observed.record("gate") }
        )

        #expect(results == [0, 1, 2])
        #expect(observed.holding("gate") == [false, false, false])
    }

    @Test func aThrowingGateEndsTheBatch() async throws {
        await #expect(throws: CancellationError.self) {
            _ = try await processBatch(
                count: 3, kind: .blocking, name: { "\($0)" },
                work: { $0 },
                gate: { throw CancellationError() }
            )
        }
    }
}
