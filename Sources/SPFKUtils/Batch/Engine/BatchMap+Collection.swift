// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-utils

import Foundation

/// Transforms `elements` concurrently, `kind.width` at a time, returning the non-nil results in input order.
///
/// ``batchMap(count:batchSize:budget:worker:)`` over a collection: the same budget and cancellation,
/// with each result placed back at its element's position.
public func batchMap<C: Collection, R: Sendable>(
    _ elements: C,
    kind: BatchWorkKind,
    budget: BatchBudget? = .shared,
    _ transform: @Sendable @escaping (C.Element) async throws -> R?
) async throws -> [R] where C.Element: Sendable {
    let elements = Array(elements)
    let indexed = try await batchMap(count: elements.count, batchSize: kind.width, budget: budget) { i in
        try await transform(elements[i]).map { (i, $0) }
    }
    return inInputOrder(indexed, count: elements.count)
}

/// ``batchMapKeepingFinished(count:batchSize:budget:worker:)`` over a collection, returning the non-nil
/// results in input order.
public func batchMapKeepingFinished<C: Collection, R: Sendable>(
    _ elements: C,
    kind: BatchWorkKind,
    budget: BatchBudget? = .shared,
    _ transform: @Sendable @escaping (C.Element) async -> R?
) async -> [R] where C.Element: Sendable {
    let elements = Array(elements)
    let indexed = await batchMapKeepingFinished(count: elements.count, batchSize: kind.width, budget: budget) { i in
        await transform(elements[i]).map { (i, $0) }
    }
    return inInputOrder(indexed, count: elements.count)
}

private func inInputOrder<R>(_ indexed: [(Int, R)], count: Int) -> [R] {
    var ordered = [R?](repeating: nil, count: count)
    for (index, result) in indexed {
        ordered[index] = result
    }
    return ordered.compactMap { $0 }
}
