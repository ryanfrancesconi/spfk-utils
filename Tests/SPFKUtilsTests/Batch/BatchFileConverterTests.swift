// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-utils

import Foundation
import SPFKBase
import SPFKBaseTesting
import SPFKFileSystem
import SPFKTesting
import Testing

@testable import SPFKUtils

@Suite(.tags(.file, .conversion))
final class BatchFileConverterTests: BinTestCase {
    private struct Work: FileConversionWork {
        var input: URL
        var output: URL
        var originalInput: URL?
        var conflictScheme: FileConflictScheme = .overwrite
    }

    private struct ConversionFailure: Error {}

    /// Cancels a task from inside it, whichever of the two arrives first.
    private actor Canceller {
        private var action: (@Sendable () -> Void)?
        private var isPending = false

        func set(_ action: @escaping @Sendable () -> Void) {
            self.action = action
            if isPending { action() }
        }

        func cancel() {
            if let action { action() } else { isPending = true }
        }

        var isArmed: Bool { action != nil }
    }

    private actor Recorder {
        var converted: [String] = []
        var progress: [(completed: Int, total: Int)] = []

        func convert(_ name: String) { converted.append(name) }
        func report(_ completed: Int, _ total: Int) { progress.append((completed, total)) }
    }

    private func work(_ name: String, scheme: FileConflictScheme = .overwrite) -> Work {
        Work(
            input: bin.appending(component: "in-\(name)", directoryHint: .notDirectory),
            output: bin.appending(component: name, directoryHint: .notDirectory),
            conflictScheme: scheme
        )
    }

    @Test func anEmptyBatchThrows() async {
        await #expect(throws: (any Error).self) {
            _ = try await BatchFileConverter<Work>([]).start { $0 }
        }
    }

    /// The window takes each result as it finishes, so completion order is not input order. The
    /// first item is the slowest here.
    @Test func resultsComeBackInInputOrder() async throws {
        let items = ["slow", "b", "c", "d"].map { work($0) }

        let results = try await BatchFileConverter(items).start { item in
            if item.output.lastPathComponent == "slow" {
                try await Task.sleep(seconds: 0.2)
            }
            return item
        }

        #expect(results.map(\.work.output) == items.map(\.output))
    }

    @Test func aFailureIsIsolatedToItsItem() async throws {
        let items = ["a", "fail", "c"].map { work($0) }

        let results = try await BatchFileConverter(items).start { item in
            guard item.output.lastPathComponent != "fail" else { throw ConversionFailure() }
            return item
        }

        #expect(results.map { $0.error != nil } == [false, true, false])
    }

    /// A converter checking the disk for a free name would hand both of these the same one, since
    /// neither has written anything yet when the other looks.
    @Test func uniqueOutputsAreSettledBeforeAnythingConverts() async throws {
        let taken = bin.appending(component: "song.out", directoryHint: .notDirectory)
        try Data().write(to: taken)

        let items = [work("song.out", scheme: .unique), work("song.out", scheme: .unique)]

        let results = try await BatchFileConverter(items).start { $0 }
        let outputs = results.map(\.work.output)

        #expect(Set(outputs).count == 2)
        #expect(!outputs.contains(taken))
        #expect(results.allSatisfy { $0.work.conflictScheme == .overwrite })
    }

    @Test(arguments: [FileConflictScheme.overwrite, .error])
    func twoOutputsWithOnePathAreSettledApart(scheme: FileConflictScheme) async throws {
        let items = [work("song.out", scheme: scheme), work("song.out", scheme: scheme)]
        let recorder = Recorder()

        let results = try await BatchFileConverter(items).start { item in
            await recorder.convert(item.output.lastPathComponent)
            return item
        }

        #expect(results.map(\.work.output.lastPathComponent) == ["song.out", "song_1.out"])
        #expect(await recorder.converted.sorted() == ["song.out", "song_1.out"])
    }

    @Test func outputsDifferingOnlyInCaseAreSettledApartOnACaseInsensitiveVolume() async throws {
        let values = try bin.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
        try #require(values.volumeSupportsCaseSensitiveNames == false)

        let items = [work("Kick.wav"), work("kick.wav")]

        let results = try await BatchFileConverter(items).start { $0 }
        let paths = results.map { $0.work.output.path.lowercased() }

        #expect(Set(paths).count == 2)
    }

    /// The volume folds case by full Unicode rules, which `lowercased()` does not match: ß expands
    /// to ss, and a final sigma folds to σ.
    @Test(arguments: [FileConflictScheme.overwrite, .unique], [
        ("Stra\u{DF}e.wav", "STRASSE.wav"),
        ("\u{3C3}.wav", "\u{3C2}.wav"),
        ("\u{FB01}le.wav", "file.wav"),
    ])
    func outputsTheVolumeFoldsToOneNameAreSettledApart(scheme: FileConflictScheme, names: (String, String)) async throws {
        let values = try bin.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
        try #require(values.volumeSupportsCaseSensitiveNames == false)

        let items = [work(names.0, scheme: scheme), work(names.1, scheme: scheme)]

        let results = try await BatchFileConverter(items).start { item in
            try Data(item.output.lastPathComponent.utf8).write(to: item.output, options: .withoutOverwriting)
            return item
        }

        #expect(results.allSatisfy { $0.error == nil })

        let written = try FileManager.default.contentsOfDirectory(at: bin, includingPropertiesForKeys: nil)
        #expect(written.count == 2)
    }

    private func file(_ name: String) -> URL {
        bin.appending(component: name, directoryHint: .notDirectory)
    }

    /// An item whose output is its own input is left for its converter to refuse.
    @Test func anOutputNamingAnotherItemsInputIsNumberedApart() async throws {
        try Data([1]).write(to: file("a.wav"))

        let items = [
            Work(input: file("a.aif"), output: file("a.wav")),
            Work(input: file("a.wav"), output: file("a.wav")),
        ]

        let results = try await BatchFileConverter(items).start { $0 }

        #expect(results[0].work.output != file("a.wav"))
        #expect(results[1].work.output == file("a.wav"))
    }

    @Test func anOutputNamingAnotherItemsOriginalInputIsNumberedApart() async throws {
        try Data([1]).write(to: file("b.wav"))

        let items = [
            Work(input: file("render.wav"), output: file("b.flac"), originalInput: file("b.wav")),
            Work(input: file("x.aif"), output: file("b.wav")),
        ]

        let results = try await BatchFileConverter(items).start { $0 }

        #expect(results[1].work.output != file("b.wav"))
    }

    @Test func anItemConvertingItsOwnInputFirstStillKeepsItsOutput() async throws {
        try Data([1]).write(to: file("a.wav"))

        let items = [
            Work(input: file("a.wav"), output: file("a.wav")),
            Work(input: file("a.aif"), output: file("a.wav")),
        ]

        let results = try await BatchFileConverter(items).start { $0 }

        #expect(results[0].work.output == file("a.wav"))
        #expect(results[1].work.output != file("a.wav"))
    }

    /// The in-batch rename is about siblings; a file already on disk is still the scheme's call.
    @Test(arguments: [FileConflictScheme.overwrite, .error])
    func aFileAlreadyAtTheOutputIsStillHandledByItsScheme(scheme: FileConflictScheme) async throws {
        let existing = bin.appending(component: "song.out", directoryHint: .notDirectory)
        try Data().write(to: existing)

        let items = [work("song.out", scheme: scheme), work("song.out", scheme: scheme)]

        let results = try await BatchFileConverter(items).start { $0 }

        #expect(results.map(\.work.output) == [existing, bin.appending(component: "song_1.out")])
        #expect(results.map(\.work.conflictScheme) == [scheme, .overwrite])
    }

    @Test func aUniqueOutputWhoseFolderCannotBeCreatedFailsWithoutConverting() async throws {
        let blocker = bin.appending(component: "blocker", directoryHint: .notDirectory)
        try Data().write(to: blocker)

        var blocked = work("blocked", scheme: .unique)
        blocked.output = blocker.appending(component: "blocked.out", directoryHint: .notDirectory)

        let recorder = Recorder()
        let results = try await BatchFileConverter([blocked, work("ok", scheme: .unique)]).start { item in
            await recorder.convert(item.output.lastPathComponent)
            return item
        }

        #expect(results.map { $0.error != nil } == [true, false])
        #expect(await recorder.converted == ["ok"])
    }

    @Test func progressReportsEachItemOnce() async throws {
        let items = ["a", "b", "fail"].map { work($0) }
        let recorder = Recorder()

        _ = try await BatchFileConverter(items, batchSize: 2).start(
            progress: { completed, total, _ in await recorder.report(completed, total) },
            convert: { item in
                guard item.output.lastPathComponent != "fail" else { throw ConversionFailure() }
                return item
            }
        )

        let progress = await recorder.progress
        #expect(progress.map(\.completed).sorted() == [1, 2, 3])
        #expect(progress.allSatisfy { $0.total == 3 })
    }

    /// Holds every conversion until `count` of them have started.
    private actor Gate {
        private let count: Int
        private var arrived = 0
        private var waiting: [CheckedContinuation<Void, Never>] = []

        init(count: Int) { self.count = count }

        func arrive() async {
            arrived += 1

            guard arrived < count else {
                waiting.forEach { $0.resume() }
                waiting.removeAll()
                return
            }

            await withCheckedContinuation { waiting.append($0) }
        }
    }

    @Test func concurrentStartsOnOneConverterCountSeparately() async throws {
        let items = ["a", "b", "c"].map { work($0) }
        let converter = BatchFileConverter(items, batchSize: items.count)
        let gate = Gate(count: items.count * 2)
        let first = Recorder()
        let second = Recorder()

        func run(_ recorder: Recorder) async throws {
            _ = try await converter.start(
                progress: { completed, total, _ in await recorder.report(completed, total) },
                convert: { item in
                    await gate.arrive()
                    return item
                }
            )
        }

        async let a: Void = run(first)
        async let b: Void = run(second)
        _ = try await (a, b)

        #expect(await first.progress.map(\.completed).sorted() == [1, 2, 3])
        #expect(await second.progress.map(\.completed).sorted() == [1, 2, 3])
    }

    @Test func cancellingStopsTheBatch() async throws {
        let items = ["a", "b", "c"].map { work($0) }

        let task = Task {
            try await BatchFileConverter(items, batchSize: 1).start { item in
                try await Task.sleep(seconds: 5)
                return item
            }
        }

        task.cancel()

        let results = try await task.value
        #expect(results.map(\.work.output) == items.map(\.output))
        #expect(results.allSatisfy { $0.error is CancellationError })
    }

    /// A cancel keeps what already finished, one result per item in input order.
    @Test func cancellingKeepsTheFilesThatFinished() async throws {
        let items = ["a", "b", "c", "d"].map { work($0) }
        let first = items[0].output
        let canceller = Canceller()

        let task = Task {
            try await BatchFileConverter(items, batchSize: 1).start(
                progress: { _, _, result in
                    if result.work.output == first {
                        await canceller.cancel()
                    }
                },
                convert: { item in
                    if item.output != first {
                        try await Task.sleep(seconds: 5)
                    }
                    return item
                }
            )
        }

        await canceller.set { task.cancel() }
        let results = try await task.value

        #expect(results.map(\.work.output) == items.map(\.output))
        #expect(results.first?.error == nil)
        #expect(results.dropFirst().allSatisfy { $0.error is CancellationError })
    }

    // MARK: - Passes

    /// How many conversions are in flight, and the most seen per pass.
    private actor Concurrency {
        private var running = 0
        private(set) var peak: [String: Int] = [:]
        private(set) var events: [String] = []

        func enter(_ pass: String, _ name: String) {
            running += 1
            peak[pass] = max(peak[pass] ?? 0, running)
            events.append("+\(name)")
        }

        func leave(_ name: String) {
            running -= 1
            events.append("-\(name)")
        }
    }

    /// A pass never runs wider than its batch size, and the next starts only once it has drained.
    @Test func eachPassRunsAtItsOwnWidthAndAfterTheLast() async throws {
        let items = ["a1", "a2", "a3", "b1", "b2", "b3", "b4"].map { work($0) }
        let concurrency = Concurrency()

        let results = try await BatchFileConverter(items, passes: [
            FileConversionPass(indexes: [0, 1, 2], batchSize: 1),
            FileConversionPass(indexes: [3, 4, 5, 6], batchSize: 4),
        ]).start { item in
            let name = item.output.lastPathComponent
            await concurrency.enter(String(name.prefix(1)), name)
            try await Task.sleep(seconds: 0.02)
            await concurrency.leave(name)
            return item
        }

        #expect(results.allSatisfy { $0.error == nil })
        #expect(await concurrency.peak["a"] == 1)
        #expect(await concurrency.peak["b"] ?? 0 <= 4)

        let events = await concurrency.events
        let lastA = try #require(events.lastIndex { $0.hasPrefix("-a") })
        let firstB = try #require(events.firstIndex { $0.hasPrefix("+b") })
        #expect(lastA < firstB)
    }

    /// Names are settled once for the whole batch, so two passes cannot claim the same free name.
    @Test func outputsAreSettledAcrossPasses() async throws {
        let items = [work("song.out", scheme: .unique), work("song.out", scheme: .unique)]

        let results = try await BatchFileConverter(items, passes: [
            FileConversionPass(indexes: [1]),
            FileConversionPass(indexes: [0]),
        ]).start { $0 }

        #expect(Set(results.map(\.work.output)).count == 2)
    }

    /// Progress counts across passes, against the total of every pass.
    @Test func progressCountsAcrossPasses() async throws {
        let items = ["a", "b", "c"].map { work($0) }
        let recorder = Recorder()

        _ = try await BatchFileConverter(items, passes: [
            FileConversionPass(indexes: [0], batchSize: 1),
            FileConversionPass(indexes: [1, 2], batchSize: 1),
        ]).start(
            progress: { completed, total, _ in await recorder.report(completed, total) },
            convert: { $0 }
        )

        #expect(await recorder.progress.map(\.completed) == [1, 2, 3])
        #expect(await recorder.progress.allSatisfy { $0.total == 3 })
    }

    /// An index named twice runs once; one named by no pass fails without converting.
    @Test func anIndexRunsOnceAndAnUnnamedOneFails() async throws {
        let items = ["a", "b", "c"].map { work($0) }
        let recorder = Recorder()

        let results = try await BatchFileConverter(items, passes: [
            FileConversionPass(indexes: [0, 1]),
            FileConversionPass(indexes: [1, 7]),
        ]).start { item in
            await recorder.convert(item.output.lastPathComponent)
            return item
        }

        #expect(await recorder.converted.sorted() == ["a", "b"])
        #expect(results[0].error == nil && results[1].error == nil)
        #expect(results[2].error != nil && !(results[2].error is CancellationError))
    }

    @Test func cancellingInOnePassRunsNothingOfTheNext() async throws {
        let items = ["a", "b", "c"].map { work($0) }
        let canceller = Canceller()
        let recorder = Recorder()

        let task = Task {
            try await BatchFileConverter(items, passes: [
                FileConversionPass(indexes: [0], batchSize: 1),
                FileConversionPass(indexes: [1, 2], batchSize: 2),
            ]).start(
                progress: { _, _, _ in await canceller.cancel() },
                convert: { item in
                    // Holds the first pass open until the cancel is armed, so it lands before the next starts.
                    while await !canceller.isArmed { await Task.yield() }
                    await recorder.convert(item.output.lastPathComponent)
                    return item
                }
            )
        }

        await canceller.set { task.cancel() }
        let results = try await task.value

        #expect(await recorder.converted == ["a"])
        #expect(results.dropFirst().allSatisfy { $0.error is CancellationError })
    }
}
