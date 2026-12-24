// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-utils

import Foundation

/// Keeps the system from idle-sleeping for as long as the instance exists. The display may still sleep.
///
/// A local one is kept to the end of its scope with `defer { withExtendedLifetime(hold) {} }`.
public final class IdleSleepHold {
    private let activity: any NSObjectProtocol

    /// - Parameter reason: Shown by `pmset -g assertions`.
    public init(reason: String) {
        activity = ProcessInfo.processInfo.beginActivity(options: .idleSystemSleepDisabled, reason: reason)
    }

    deinit {
        ProcessInfo.processInfo.endActivity(activity)
    }
}
