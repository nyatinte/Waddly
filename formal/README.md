# Formal Verification of `PetImageStorage.stage`

## Property

For every pending frame list and every valid concurrent start/finish interleaving, the concurrent write phase of `PetImageStorage.stage` produces the same success/failure outcome, thrown error, on-disk created file set, and post-rollback emptiness as the `origin/main` (`214bf44`) sequential write loop, given a fixed precomputed filename mapping.

## Harm Prevented

Under the prior `firstError != nil` skip rule in `091e4c3`, a failing higher-index frame could cause a not-yet-started lower-index failing frame to be skipped, causing `stage` to throw a schedule-dependent higher-index error instead of the lowest-index error that sequential execution always threw.

## Swift-to-Lean Correspondence

| Lean definition (`WaddlyFormal/StageConcurrency.lean`) | Swift counterpart (`Sources/WaddlyCore/PetImageStorage.swift`) |
| --- | --- |
| `WriteOutcome` | Result/error of `PetImageStorage.writePendingFrame(_:)` |
| `PendingStageFrame` | `PendingStageFrame` |
| `StageResult` | Observable outcome `(diskFiles, Except Error manifest)` of `PetImageStorage.stage(_:replacing:files:encodedImages:)` |
| `StageWriteState` | `StageWriteState` |
| `StageWriteState.recordError` | `StageWriteState.recordError(_:at:)` |
| `StageWriteState.shouldSkip` | `StageWriteState.shouldSkip(index:)` |
| `StageWriteState.shouldSkipBroken` | Broken `state.withLock({ $0.firstError != nil })` skip guard from `091e4c3` |
| `stageSequential` | Sequential write loop in `PetImageStorage.stage` at `origin/main` (`214bf44`) |
| `Step`, `stepConcurrent`, `runConcurrent`, `stageConcurrentWith` | `DispatchQueue.concurrentPerform` worker loop and rollback in `PetImageStorage.writePendingFrames(_:)` |
| `stageConcurrent` | `PetImageStorage.writePendingFrames(_:)` with `StageWriteState.shouldSkip(index:)` |
| `stageConcurrentBroken` | `PetImageStorage.writePendingFrames(_:)` before fix (`091e4c3`) |
| `ValidSchedule` | Guarantee of `DispatchQueue.concurrentPerform(iterations:)` that each `0 ..< n` runs once in `start i ... finish i` order |
| `broken_skip_rule_counterexample` | Counterexample `[err 10, err 20]` under schedule `[start 1, finish 1, start 0, finish 0]` where `stageConcurrentBroken` throws `20` while `stageSequential` throws `10` |
| `stageConcurrent_matches_sequential` | Main equivalence theorem proving outcome, created disk files on success, and empty rollback on failure match `stageSequential` |

## Assumptions and Scope

This is a hand-written Lean 4 model of the Swift frame-write phase (`PetImageStorage.writePendingFrames(_:)`) and does not compile or analyze Swift source directly. It assumes:

1. Sequential planning (`reusableFilenames` and `UUID().uuidString` filename generation) completes before `writePendingFrames(_:)`. The returned filename mapping is an opaque value passed through unchanged, so planning is not verified. New filenames are pairwise distinct and disjoint from files already in the directory; the model's disk starts empty, so rollback of pre-existing files is not modeled.
2. `writePendingFrame(_:)` (`PetSpriteSheetImporter.pngData(from:)` and `Data.write(to:options: .atomic)`) is deterministic per frame, independent of other frames (no cross-frame effects such as running out of disk space), and either atomically creates `item.url` on success or leaves no new file on disk on error.
3. `FileManager.default.removeItem(at:)` removes every URL recorded in `finalState.created` during rollback.
4. `OSAllocatedUnfairLock.withLock` provides mutual exclusion around `StageWriteState`, and `DispatchQueue.concurrentPerform` acts as a completion barrier across all iterations under the real Swift/Darwin memory model. The model also treats a frame's write and its recording in `created` as one step, so a process crash between them is not covered.

## Running

```bash
cd formal && lake build
```

Last confirmed against commit `4aafebe631375423d9548c9ee2697be9596d5194`.
