// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-utils

/// The name a batch's hold on idle sleep carries. Replaced only by tests, which run beside other batches.
enum BatchSleepReason {
    @TaskLocal static var current = "Processing files"
}
