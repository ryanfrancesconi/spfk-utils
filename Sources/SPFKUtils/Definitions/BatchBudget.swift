// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-utils

import Foundation
import os

/// How many batch items run at once across the whole process, whichever batch they belong to.
///
/// Each batch sizes itself as if it had the machine alone, so two at once can occupy every
/// cooperative thread between them: Normalize alongside a save rendering fades made a task posted
/// to the pool run up to 3 s late on 10 cores, where either alone stayed under 5 ms. A batch with
/// nothing running may exceed ``capacity`` by one item, so a batch whose item waits on another
/// batch, as a detached task inside an item can, still progresses.
public final class BatchBudget: Sendable {
    public static let shared = BatchBudget(BatchWorkKind.blocking.width)

    /// One batch's identity. Create one per batch and pass it to every item.
    struct Lease: Sendable, Hashable {
        private let id = UUID()
    }

    private struct Waiter: Sendable {
        let lease: Lease
        let continuation: CheckedContinuation<Void, Never>
    }

    private struct State: Sendable {
        var inUse = 0
        /// Running items per lease; a lease with none has no entry.
        var running: [Lease: Int] = [:]
        var waiting: [Waiter] = []

        func canTake(_ lease: Lease, capacity: Int) -> Bool {
            inUse < capacity || running[lease] == nil
        }

        mutating func take(_ lease: Lease) {
            inUse += 1
            running[lease, default: 0] += 1
        }

        mutating func release(_ lease: Lease) {
            inUse -= 1
            let count = (running[lease] ?? 1) - 1
            running[lease] = count > 0 ? count : nil
        }
    }

    /// Items inside a batch item take no slots: the item they run in already holds one.
    @TaskLocal static var isHoldingSlot = false

    private let state = OSAllocatedUnfairLock(initialState: State())

    public let capacity: Int

    public init(_ capacity: Int) {
        self.capacity = max(1, capacity)
    }

    /// Runs `body` holding a slot, waiting for one first if every slot is taken.
    func withSlot<T: Sendable>(_ lease: Lease, _ body: () async throws -> T) async rethrows -> T {
        guard !Self.isHoldingSlot else { return try await body() }

        await acquire(lease)
        defer { release(lease) }
        return try await Self.$isHoldingSlot.withValue(true) { try await body() }
    }

    private func acquire(_ lease: Lease) async {
        let capacity = capacity
        let taken = state.withLock { state in
            guard state.canTake(lease, capacity: capacity) else { return false }
            state.take(lease)
            return true
        }
        guard !taken else { return }

        await withCheckedContinuation { continuation in
            // A slot may have come back between the check above and here.
            let takenNow = state.withLock { state in
                guard state.canTake(lease, capacity: capacity) else {
                    state.waiting.append(Waiter(lease: lease, continuation: continuation))
                    return false
                }
                state.take(lease)
                return true
            }
            if takenNow { continuation.resume() }
        }
    }

    private func release(_ lease: Lease) {
        let capacity = capacity
        let resumed = state.withLock { state -> [CheckedContinuation<Void, Never>] in
            state.release(lease)

            var resumed = [CheckedContinuation<Void, Never>]()
            var index = 0
            while index < state.waiting.count {
                let waiter = state.waiting[index]
                if state.canTake(waiter.lease, capacity: capacity) {
                    state.take(waiter.lease)
                    resumed.append(state.waiting.remove(at: index).continuation)
                } else {
                    index += 1
                }
            }
            return resumed
        }

        for continuation in resumed { continuation.resume() }
    }
}
