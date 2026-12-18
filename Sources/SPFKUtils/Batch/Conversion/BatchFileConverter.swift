// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-utils

import Foundation
import os
import SPFKBase
import SPFKFileSystem

/// Converts a batch of files concurrently, in one or more ``FileConversionPass``es.
///
/// Owns what is the same for every kind of file: settling output names before anything runs,
/// isolating each file's failure, and returning results in input order. The per-file converter owns
/// the rest, including refusing an output that is its own input and removing a partial output
/// on cancel.
public struct BatchFileConverter<Work: FileConversionWork>: Sendable {
    public typealias Result = BatchFileConversionResult<Work>

    private let work: [Work]
    private let passes: [FileConversionPass]
    private let ownInputIsTaken: Bool

    public init(_ work: [Work], batchSize: Int = FileConversionPass.defaultBatchSize) {
        self.init(work, passes: [FileConversionPass(indexes: Array(work.indices), batchSize: batchSize)])
    }

    /// An item no pass names fails rather than converting.
    ///
    /// - Parameter ownInputIsTaken: numbers an output naming its own input, rather than leaving the
    ///   converter to refuse it.
    public init(_ work: [Work], passes: [FileConversionPass], ownInputIsTaken: Bool = false) {
        self.work = work
        self.passes = passes
        self.ownInputIsTaken = ownInputIsTaken
    }

    /// Converts every item, returning a result for each in the order given.
    ///
    /// Cancelling stops new items, in this pass and every later one; those already running finish,
    /// and every item not run is `.failed` with `CancellationError`, so the results still hold one
    /// per item.
    ///
    /// - Parameters:
    ///   - progress: called as each item finishes, with how many have finished so far across every pass.
    ///   - convert: converts one item and returns it as converted. Runs concurrently.
    /// - Throws: on an empty batch.
    public func start(
        progress: (@Sendable (_ completed: Int, _ total: Int, _ result: Result) async -> Void)? = nil,
        convert: @escaping @Sendable (Work) async throws -> Work
    ) async throws -> [Result] {
        guard work.isNotEmpty else {
            throw NSError(description: "No files to process")
        }

        let work = work
        let finishedCount = OSAllocatedUnfairLock(initialState: 0)
        let resolved = Self.resolvingOutputs(work, ownInputIsTaken: ownInputIsTaken)

        var scheduled = Set<Int>()
        let passes: [(indexes: [Int], batchSize: Int)] = self.passes.map { pass in
            (indexes: pass.indexes.filter { work.indices.contains($0) && scheduled.insert($0).inserted }, batchSize: pass.batchSize)
        }

        let total = scheduled.count
        var finished: [(index: Int, result: Result)] = []

        for pass in passes where !Task.isCancelled {
            finished += await run(
                pass.indexes,
                batchSize: pass.batchSize,
                resolved: resolved,
                total: total,
                finishedCount: finishedCount,
                progress: progress,
                convert: convert
            )
        }

        let byIndex = Dictionary(finished.map { ($0.index, $0.result) }, uniquingKeysWith: { first, _ in first })

        return work.indices.map { index in
            if let result = byIndex[index] { return result }

            return .failed(
                work[index],
                scheduled.contains(index) ? CancellationError() : NSError(description: "\(work[index].input.lastPathComponent) is in no conversion pass")
            )
        }
    }

    private func run(
        _ indexes: [Int],
        batchSize: Int,
        resolved: [Swift.Result<Work, any Error>],
        total: Int,
        finishedCount: OSAllocatedUnfairLock<Int>,
        progress: (@Sendable (_ completed: Int, _ total: Int, _ result: Result) async -> Void)?,
        convert: @escaping @Sendable (Work) async throws -> Work
    ) async -> [(index: Int, result: Result)] {
        let work = work

        // batchMap appends as tasks finish, so each result carries the index it was asked for.
        return await batchMapKeepingFinished(count: indexes.count, batchSize: batchSize) { offset in
            let index = indexes[offset]
            let result: Result

            switch resolved[index] {
            case let .success(item):
                do {
                    result = try await .success(convert(item))
                } catch {
                    result = .failed(item, error)
                }

            case let .failure(error):
                result = .failed(work[index], error)
            }

            let completed = finishedCount.withLock { count in
                count += 1
                return count
            }
            await progress?(completed, total, result)

            return (index: index, result: result)
        }
    }

    /// Settles every output before anything converts; see ``BatchOutputClaims/resolve(_:ownInputIsTaken:)``.
    /// A name is held in memory rather than claimed on disk, so an item the converter later refuses
    /// leaves nothing behind.
    static func resolvingOutputs(_ work: [Work], ownInputIsTaken: Bool = false) -> [Swift.Result<Work, any Error>] {
        let claims = work.map {
            BatchOutputClaims.Claim(
                output: $0.output,
                conflictScheme: $0.conflictScheme,
                inputs: [$0.input, $0.originalInput].compactMap { $0 }
            )
        }

        return zip(work, BatchOutputClaims.resolve(claims, ownInputIsTaken: ownInputIsTaken)).map { item, result in
            result.map { claim in
                var item = item
                item.output = claim.output
                item.conflictScheme = claim.conflictScheme
                return item
            }
        }
    }
}
