// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-utils

import Foundation

/// Processes `count` items concurrently with a sliding window of `batchSize`.
///
/// The worker closure receives an index (0..<count) and returns an optional result.
/// Nil results are filtered out. Cancellation is checked between iterations, and throws away
/// every result already finished; ``batchMapKeepingFinished(count:batchSize:budget:worker:)`` keeps them.
/// The system doesn't idle-sleep while a batch runs.
/// Each item also takes a slot from `budget`, which bounds every batch sharing it; pass nil for work
/// that suspends rather than blocks, so `batchSize` alone sets the width.
///
/// ## Choosing a batchSize
///
/// The right `batchSize` depends on whether the work inside the closure **blocks**
/// a thread or **suspends** a task:
///
/// **Blocking work** (CPU computation, synchronous syscalls, XPC calls that don't
/// yield): each running task occupies a cooperative thread for its full duration.
/// Swift's thread pool has a fixed size equal to the active CPU core count, so
/// running more tasks than cores provides no throughput benefit - extra tasks just
/// queue up waiting for a thread. Set `batchSize` to roughly the core count
/// (`ProcessInfo.processInfo.activeProcessorCount`).
///
/// **Suspending work** (async network requests, async file I/O - anything that
/// genuinely hits `await` and releases its thread while waiting): tasks do not hold
/// a thread while suspended, so the thread pool is not the bottleneck. Hundreds of
/// tasks can be in flight simultaneously with only 8 threads. In this case `batchSize`
/// is a resource-management knob - use it to cap memory overhead, rate-limit an
/// external service, or limit open file handles, not to protect the thread pool.
/// A much higher value is appropriate here, with `budget` nil: the shared budget is
/// sized for blocking work and would cap the batch at its ``BatchBudget/capacity``.
public func batchMap<R: Sendable>(
    count: Int,
    batchSize: Int,
    budget: BatchBudget? = .shared,
    worker: @Sendable @escaping (Int) async throws -> R?
) async throws -> [R] {
    try await batchMap(count: count, batchSize: batchSize, budget: budget, beforeSlot: nil, inSlot: worker) { $1 }
}

/// ``batchMap(count:batchSize:budget:worker:)`` with each item in three parts: `beforeSlot` runs before the
/// item takes its budget slot, `inSlot` holding it, and `afterSlot` once it is released.
func batchMap<W: Sendable, R: Sendable>(
    count: Int,
    batchSize: Int,
    budget: BatchBudget?,
    beforeSlot: (@Sendable () async throws -> Void)?,
    inSlot: @Sendable @escaping (Int) async throws -> W,
    afterSlot: @Sendable @escaping (Int, W) async throws -> R?
) async throws -> [R] {
    guard count > 0 else { return [] }
    let batchSize = max(1, batchSize)

    let sleepHold = IdleSleepHold(reason: BatchSleepReason.current)
    defer { withExtendedLifetime(sleepHold) {} }

    return try await withThrowingTaskGroup(
        of: R?.self,
        returning: [R].self
    ) { taskGroup in
        try Task.checkCancellation()
        let lease = BatchBudget.Lease()

        @Sendable func item(_ index: Int) async throws -> R? {
            try await beforeSlot?()
            let done: W
            if let budget {
                guard let slotted = try await budget.withSlot(lease, { try await inSlot(index) }) else { return nil }
                done = slotted
            } else {
                done = try await inSlot(index)
            }
            return try await afterSlot(index, done)
        }

        for i in 0 ..< min(batchSize, count) {
            taskGroup.addTask { try await item(i) }
        }

        var index = batchSize
        var results = [R]()

        for try await result in taskGroup {
            try Task.checkCancellation()

            if let result {
                results.append(result)
            }

            if index < count {
                taskGroup.addTask { [index] in try await item(index) }
                index += 1
            }
        }

        return results
    }
}

/// Like ``batchMap(count:batchSize:budget:worker:)``, except that cancelling stops only new work: items already
/// started run to the end, and every result is returned rather than discarded.
///
/// For work that cannot be taken back once started, such as rewriting a file, where losing a finished
/// result makes the caller repeat it.
public func batchMapKeepingFinished<R: Sendable>(
    count: Int,
    batchSize: Int,
    budget: BatchBudget? = .shared,
    worker: @Sendable @escaping (Int) async -> R?
) async -> [R] {
    guard count > 0 else { return [] }
    let batchSize = max(1, batchSize)

    let sleepHold = IdleSleepHold(reason: BatchSleepReason.current)
    defer { withExtendedLifetime(sleepHold) {} }

    return await withTaskGroup(of: R?.self, returning: [R].self) { taskGroup in
        let lease = BatchBudget.Lease()
        var index = 0

        @Sendable func item(_ index: Int) async -> R? {
            guard let budget else { return await worker(index) }
            return await budget.withSlot(lease) { await worker(index) } ?? nil
        }

        while index < min(batchSize, count), !Task.isCancelled {
            taskGroup.addTask { [index] in await item(index) }
            index += 1
        }

        var results = [R]()

        for await result in taskGroup {
            if let result {
                results.append(result)
            }

            if index < count, !Task.isCancelled {
                taskGroup.addTask { [index] in await item(index) }
                index += 1
            }
        }

        return results
    }
}
