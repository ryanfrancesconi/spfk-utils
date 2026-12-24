// Copyright Ryan Francesconi. All Rights Reserved.

#if os(macOS)
    import Foundation
    import SPFKBase
    import SPFKTesting
    @testable import SPFKUtils
    import Testing

    /// The Mac doesn't idle-sleep partway through a batch.
    struct BatchIdleSleepTests {
        @Test func aHoldLastsAsLongAsItsInstance() {
            let reason = UUID().uuidString
            var hold: IdleSleepHold? = IdleSleepHold(reason: reason)
            #expect(hold != nil)
            #expect(idleSleepHolds(reason: reason) == 1)

            hold = nil
            #expect(idleSleepHolds(reason: reason) == 0)
        }

        @Test func aMappedBatchHoldsSleep() async throws {
            let reason = UUID().uuidString
            let held = try await BatchSleepReason.$current.withValue(reason) {
                try await batchMap(count: 2, batchSize: 1) { _ in idleSleepHolds(reason: reason) }
            }

            #expect(held == [1, 1])
            #expect(idleSleepHolds(reason: reason) == 0)
        }

        @Test func aFailedBatchReleasesSleep() async {
            let reason = UUID().uuidString
            await #expect(throws: CancellationError.self) {
                try await BatchSleepReason.$current.withValue(reason) {
                    _ = try await batchMap(count: 1, batchSize: 1) { _ -> Int? in throw CancellationError() }
                }
            }

            #expect(idleSleepHolds(reason: reason) == 0)
        }

        @Test func aBatchKeepingFinishedItemsHoldsSleep() async {
            let reason = UUID().uuidString
            let held = await BatchSleepReason.$current.withValue(reason) {
                await batchMapKeepingFinished(count: 1, batchSize: 1) { _ in idleSleepHolds(reason: reason) }
            }

            #expect(held == [1])
            #expect(idleSleepHolds(reason: reason) == 0)
        }

        @Test func aStreamedBatchHoldsSleep() async throws {
            let reason = UUID().uuidString
            var held: [Int] = []
            let stream = BatchSleepReason.$current.withValue(reason) {
                batchStream([0], kind: .fileIO) { _ in idleSleepHolds(reason: reason) }
            }
            for await count in stream { held.append(count) }

            #expect(held == [1])
            try await waitUntil("the batch's task ends") { idleSleepHolds(reason: reason) == 0 }
        }
    }
#endif
