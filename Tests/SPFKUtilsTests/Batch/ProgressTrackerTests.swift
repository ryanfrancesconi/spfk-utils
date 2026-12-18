// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-utils

import Foundation
import SPFKUtils
import Testing

final class ProgressTrackerTests {
    @Test func singleIncrement() async {
        let tracker = ProgressTracker(total: 10)
        let progress = tracker.increment()
        #expect(progress == 0.1)
    }

    @Test func fullCompletion() async {
        let tracker = ProgressTracker(total: 5)
        var lastProgress: Double = 0

        for _ in 0 ..< 5 {
            lastProgress = tracker.increment()
        }

        #expect(lastProgress == 1.0)
        let index = tracker.index
        #expect(index == 5)
    }

    @Test func incrementBeyondTotal() async {
        let tracker = ProgressTracker(total: 2)
        _ = tracker.increment()
        _ = tracker.increment()
        let progress = tracker.increment() // beyond total
        #expect(progress == 1.0)
    }

    @Test func zeroTotal() async {
        let tracker = ProgressTracker(total: 0)
        let progress = tracker.increment()
        #expect(progress == 0)
    }

    @Test func concurrentIncrementsReturnEveryFractionOnce() async {
        let total = 200
        let tracker = ProgressTracker(total: total)

        let fractions = await withTaskGroup(of: Double.self) { group in
            for _ in 0 ..< total {
                group.addTask { tracker.increment() }
            }
            return await group.reduce(into: [Double]()) { $0.append($1) }
        }

        let expected = (1 ... total).map { Double($0) / Double(total) }
        #expect(fractions.sorted() == expected)
        #expect(tracker.increment() == 1)
    }

    @Test func concurrentIncrementsPairEachIndexWithItsFraction() async {
        let total = 200
        let tracker = ProgressTracker(total: total)

        let steps = await withTaskGroup(of: (index: Int, progress: Double).self) { group in
            for _ in 0 ..< total {
                group.addTask { tracker.incrementWithIndex() }
            }
            return await group.reduce(into: [(index: Int, progress: Double)]()) { $0.append($1) }
        }

        #expect(steps.map(\.index).sorted() == Array(1 ... total))
        #expect(steps.allSatisfy { $0.progress == Double($0.index) / Double(total) })

        let beyond = tracker.incrementWithIndex()
        #expect(beyond.index == total)
        #expect(beyond.progress == 1)
    }

    @Test func incrementWithIndexOnZeroTotal() async {
        let step = ProgressTracker(total: 0).incrementWithIndex()
        #expect(step.index == 0)
        #expect(step.progress == 0)
    }
}
