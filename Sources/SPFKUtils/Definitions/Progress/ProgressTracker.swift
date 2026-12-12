// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-utils

import Foundation
import os
import SPFKBase

/// Tracks a collection of items based on index/total. Synchronized by a lock.
public final class ProgressTracker: Sendable {
    private struct State {
        let total: Int
        var index: Int = 0
        var progress: UnitInterval = 0
    }

    private let state: OSAllocatedUnfairLock<State>

    public var total: Int {
        state.withLock { $0.total }
    }

    public var index: Int {
        state.withLock { $0.index }
    }

    public var progress: UnitInterval {
        state.withLock { $0.progress }
    }

    public var description: String {
        state.withLock { "\($0.index)/\($0.total)" }
    }

    public init(total: Int) {
        state = OSAllocatedUnfairLock(initialState: State(total: total))
    }

    public func increment() -> UnitInterval {
        incrementWithIndex().progress
    }

    /// ``increment()``, also returning the index it reached, both read under one lock.
    public func incrementWithIndex() -> (index: Int, progress: UnitInterval) {
        state.withLock { state in
            guard state.total > 0 else { return (0, 0) }

            guard state.index < state.total else { return (state.index, 1) }

            state.index += 1
            state.progress = state.index.double / state.total.double

            return (state.index, state.progress)
        }
    }
}
