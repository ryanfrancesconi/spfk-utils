// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-utils

import Foundation

/// Transforms `elements` concurrently, `kind.width` at a time, yielding each non-nil result as it finishes.
///
/// Each item takes a slot from `budget`, as in ``batchMap(_:kind:budget:_:)``. Cancelling the consumer or
/// dropping the stream skips items not yet started. `transform` doesn't throw: return a failure as a value,
/// such as a `Result`, so one failure leaves the rest running.
public func batchStream<C: Collection, R: Sendable>(
    _ elements: C,
    kind: BatchWorkKind,
    budget: BatchBudget? = .shared,
    _ transform: @Sendable @escaping (C.Element) async -> R?
) -> AsyncStream<R> where C.Element: Sendable {
    let elements = Array(elements)
    let width = kind.width
    let (stream, continuation) = AsyncStream<R>.makeStream()

    let work = Task {
        let sleepHold = IdleSleepHold(reason: BatchSleepReason.current)
        defer { withExtendedLifetime(sleepHold) {} }

        await withTaskGroup(of: R?.self) { taskGroup in
            let lease = BatchBudget.Lease()
            // A slice, so popFirst() is O(1).
            var pending = elements[...]

            @Sendable func item(_ element: C.Element) async -> R? {
                // nil when cancelled before starting, so a cancelled batch yields nothing more.
                guard !Task.isCancelled else { return nil }
                guard let budget else { return await transform(element) }
                return await budget.withSlot(lease) { await transform(element) } ?? nil
            }

            func startNext() -> Bool {
                guard !Task.isCancelled, let element = pending.popFirst() else { return false }
                taskGroup.addTask { await item(element) }
                return true
            }

            // Sliding window: start `width`, then one more each time one finishes.
            for _ in 0 ..< width where !startNext() { break }

            for await result in taskGroup {
                if let result { continuation.yield(result) }
                _ = startNext()
            }
        }
        continuation.finish()
    }

    continuation.onTermination = { _ in work.cancel() }
    return stream
}
