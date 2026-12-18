// Copyright Ryan Francesconi. All Rights Reserved.

import Foundation
import SPFKUtils
import Testing

struct BatchMapCollectionTests {
    /// Earlier elements sleep longer, so completion order is the reverse of input order.
    private static func reverseFinishDelay(_ value: Int, of count: Int) async {
        try? await Task.sleep(for: .milliseconds(5 * (count - value)))
    }

    @Test func resultsComeBackInInputOrderWhateverOrderTheyFinish() async throws {
        let input = Array(0 ..< 8)
        let results = try await batchMap(input, kind: .custom(8), budget: nil) { value -> Int? in
            await Self.reverseFinishDelay(value, of: input.count)
            return value * 10
        }
        #expect(results == input.map { $0 * 10 })
    }

    @Test func nilResultsAreDroppedAndTheRestKeepTheirOrder() async throws {
        let results = try await batchMap(0 ..< 10, kind: .custom(3)) { value -> Int? in
            value.isMultiple(of: 3) ? nil : value
        }
        #expect(results == [1, 2, 4, 5, 7, 8])
    }

    @Test func aTransformReturningANonOptionalValueInfersItsResultType() async throws {
        let results = try await batchMap(["a", "b", "c"], kind: .fileIO) { $0.uppercased() }
        #expect(results == ["A", "B", "C"])
    }

    @Test func anEmptyCollectionReturnsNothing() async throws {
        let results = try await batchMap([Int](), kind: .blocking) { $0 }
        #expect(results.isEmpty)
    }

    @Test func keepingFinishedReturnsInInputOrder() async {
        let input = Array(0 ..< 8)
        let results = await batchMapKeepingFinished(input, kind: .custom(8), budget: nil) { value -> Int? in
            await Self.reverseFinishDelay(value, of: input.count)
            return value.isMultiple(of: 2) ? value : nil
        }
        #expect(results == [0, 2, 4, 6])
    }
}
