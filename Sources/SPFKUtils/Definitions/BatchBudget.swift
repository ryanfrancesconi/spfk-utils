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
        let id: UUID
        let lease: Lease
        let continuation: CheckedContinuation<Bool, Never>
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

    /// Runs `body` holding a slot, waiting for one first if every slot is taken. Returns nil without
    /// running `body` when the task is cancelled before it has a slot.
    func withSlot<T: Sendable>(_ lease: Lease, _ body: () async throws -> T) async rethrows -> T? {
        guard !Self.isHoldingSlot else { return try await body() }

        guard await acquire(lease) else { return nil }
        defer { release(lease) }
        return try await Self.$isHoldingSlot.withValue(true) { try await body() }
    }

    /// False when the task was cancelled before a slot was taken.
    private func acquire(_ lease: Lease) async -> Bool {
        let capacity = capacity
        let taken = state.withLock { state in
            guard !Task.isCancelled else { return false as Bool? }
            guard state.canTake(lease, capacity: capacity) else { return nil }
            state.take(lease)
            return true
        }
        if let taken { return taken }

        let id = UUID()

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                // A slot may have come back, or the task been cancelled, since the check above.
                let resumeWith = state.withLock { state -> Bool? in
                    guard !Task.isCancelled else { return false }
                    guard state.canTake(lease, capacity: capacity) else {
                        state.waiting.append(Waiter(id: id, lease: lease, continuation: continuation))
                        return nil
                    }
                    state.take(lease)
                    return true
                }
                if let resumeWith { continuation.resume(returning: resumeWith) }
            }
        } onCancel: {
            let waiter = state.withLock { state -> Waiter? in
                guard let index = state.waiting.firstIndex(where: { $0.id == id }) else { return nil }
                return state.waiting.remove(at: index)
            }
            waiter?.continuation.resume(returning: false)
        }
    }

    private func release(_ lease: Lease) {
        let capacity = capacity
        let resumed = state.withLock { state -> [CheckedContinuation<Bool, Never>] in
            state.release(lease)

            var resumed = [CheckedContinuation<Bool, Never>]()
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

        for continuation in resumed { continuation.resume(returning: true) }
    }
}
