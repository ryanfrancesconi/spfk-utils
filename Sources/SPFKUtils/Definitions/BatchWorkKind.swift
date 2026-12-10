// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-utils

import Foundation

/// What a batch item spends its time on, which sets how many run at once.
///
/// A tool picks the kind rather than a number. A tool that needs a different width says why in
/// ``custom(_:)``, with the measurement behind it.
public enum BatchWorkKind: Sendable, Equatable {
    /// Decode, analysis or rendering that holds a cooperative thread for the whole item.
    ///
    /// Two fewer than the cores, since the cooperative pool has one thread per core: on 10 cores,
    /// ten at a time made a task posted to the pool run up to seconds late, which an app shows as a
    /// stall; eight did not, for about a tenth of the speed.
    case blocking

    /// Rendering an edit to a new file, which holds the whole decoded signal per item.
    ///
    /// One per 8 GB of memory, between 2 and the blocking width. On 32 GB, fades on files over
    /// 20 MB finished no sooner at eight than at four, while peak memory rose from 1.8 GB to
    /// 3.1 GB; a pitch change on 4-minute files finished twice as many at eight as at four, at
    /// about 243 MB each. Memory grows with file length, so see ``wholeFile(duration:)``.
    case render

    /// Metadata reads and writes, and work done in memory.
    case fileIO

    /// One item at a time.
    case serial

    case custom(Int)

    public var width: Int {
        switch self {
        case .blocking: Self.blockingWidth
        case .render: Self.renderWidth
        case .fileIO: 8
        case .serial: 1
        case let .custom(width): max(1, width)
        }
    }

    /// The kind for an item holding a whole decoded file `duration` seconds long: `.render` past
    /// five minutes or when the length is unknown, `.blocking` otherwise.
    ///
    /// A batch of mixed lengths runs at `.blocking` and admits its `.render` items through a
    /// ``BatchSlots`` of the render width.
    public static func wholeFile(duration: TimeInterval?) -> BatchWorkKind {
        guard let duration, duration > 0 else { return .render }
        return duration > wholeFileRenderDuration ? .render : .blocking
    }

    static let wholeFileRenderDuration: TimeInterval = 5 * 60

    static let blockingWidth = blockingWidth(activeCores: ProcessInfo.processInfo.activeProcessorCount)

    static let renderWidth = renderWidth(memory: ProcessInfo.processInfo.physicalMemory, blockingWidth: blockingWidth)

    static func blockingWidth(activeCores: Int) -> Int {
        max(2, activeCores - 2)
    }

    static func renderWidth(memory: UInt64, blockingWidth: Int) -> Int {
        let perEightGB = Int(memory / (8 << 30))
        return min(blockingWidth, max(2, perEightGB))
    }
}
