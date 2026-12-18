# SPFKUtils
[![Version](https://img.shields.io/github/v/tag/ryanfrancesconi/spfk-utils)](https://github.com/ryanfrancesconi/spfk-utils/tags)
[![Swift](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fryanfrancesconi%2Fspfk-utils%2Fbadge%3Ftype%3Dswift-versions)](https://swiftpackageindex.com/ryanfrancesconi/spfk-utils)
[![Platforms](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fryanfrancesconi%2Fspfk-utils%2Fbadge%3Ftype%3Dplatforms)](https://swiftpackageindex.com/ryanfrancesconi/spfk-utils)

General utilities that need more than Foundation: AppKit, Core Graphics and Core Animation
extensions, timers, batch processing, and persisted table and outline state.

## Features

- AppKit, Core Graphics and Core Animation extensions
- Display-link timers
- Bounded-concurrency batch processing, including batch file conversion
- CSV and XML helpers
- Outline nodes, expansion state, table column layout and sort state
- Cooperative stopping (`ParseStopSignal`) and progress reporting for parse passes
- Debounced main-actor work (`DebouncedTask`)
- Error sentences worded in the running product's nouns (`ProductErrorVocabulary`)
- Running a child process (`ProcessRunner`)

## Concurrency

Swift 6 language mode with strict concurrency checking. A batch's width follows the kind of work
(`BatchWorkKind`), and every item in the process also takes a slot of one shared budget, so two
batches at once cannot occupy every cooperative thread. A batch an item runs in its own task takes
no slots of its own, and a batch with nothing running may exceed the budget by one item, so one
started from a detached task inside an item still progresses. Only `processBatch`'s `work` holds
the item's slot: its `completed` and `failed` callbacks run after the slot is released, and its
`gate` before the slot is taken. A task cancelled while it waits for a slot never runs. Cancelling
`processBatch` ends the batch and rethrows; `batchMapKeepingFinished` lets started items finish and
keeps their results. `BatchFileConverter` is a `Sendable` struct; each `start()` counts its own
progress, so one converter can run concurrently. `DebouncedTask` is `@MainActor`; each operation
starts only once the one it cancelled has ended, and sees the cancel only at its own checks. Stop a
parse pass with `ParseStopSignal` rather than cancelling its task: cancelling during an `AVAsset`
load leaks the continuation behind it. `ProcessRunner` waits on a child process without blocking a
thread, and a timeout or a cancel of the calling task ends it.

## License

Includes [EntropyString](https://github.com/EntropyString/EntropyString-Swift) under its MIT
license, for random identifiers.

## About

[Spongefork](https://spongefork.com) is a small software studio in Portland, Oregon. Founded in [1999](https://spongefork.com/history/) by musician and developer [Ryan Francesconi](https://ryanfrancesconi.com/), Spongefork began as a live audio improvisation instrument of the same name. From 2026, it returns as a home for media tools and experiments for anyone curating collections of sound, photos or video. Alongside the apps, Spongefork shares open source components on [GitHub](https://github.com/ryanfrancesconi).
