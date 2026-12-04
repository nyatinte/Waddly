import AppKit
import CryptoKit
import Foundation
import WaddlyCore

struct BenchInputs {
    let fixturePNGData: Data
    let largeSheetImage: CGImage
    let largeSheetPNGData: Data
    let largeFrames: PetImageSet
    let renderAdjustments: [FrameAdjustment]

    static func load(fixturePath: String) throws -> BenchInputs {
        let fixtureURL = URL(fileURLWithPath: fixturePath)
        guard FileManager.default.fileExists(atPath: fixtureURL.path) else {
            throw BenchError.fixtureMissing(fixturePath)
        }
        let fixturePNGData = try Data(contentsOf: fixtureURL)
        let synthetic = try makeSyntheticSpriteSheet(cellSide: 1024)
        guard let largeFrames = PetSpriteSheetImporter.frames(from: synthetic.pngData),
              largeFrames.isComplete
        else {
            throw BenchError.executionFailed("failed to decode synthetic 3072x3072 sprite sheet")
        }

        let editing = SpriteFrameEditing.identity(
            mode: .sheet,
            sourceSides: Array(repeating: 1024, count: SpriteFrameSlot.allCases.count),
            cellSize: 1024
        )
        let adjustments = SpriteFrameSlot.allCases.enumerated().map { index, slot in
            let baseline = editing.adjustment(for: slot).crop
            let cropDelta = (index % 3) * 48
            let offsetShift = index.isMultiple(of: 2) ? 24 : -18
            let crop = SquareCrop(
                x: baseline.x + (index % 2) * 20,
                y: baseline.y + ((index + 1) % 2) * 16,
                size: max(640, baseline.size - cropDelta)
            )
            return FrameAdjustment(crop: crop, offsetX: offsetShift, offsetY: -offsetShift)
        }

        return BenchInputs(
            fixturePNGData: fixturePNGData,
            largeSheetImage: synthetic.cgImage,
            largeSheetPNGData: synthetic.pngData,
            largeFrames: largeFrames,
            renderAdjustments: adjustments
        )
    }
}

func runRenderCanvasBench(inputs: BenchInputs, mode: BenchRunMode) async throws -> BenchOutput {
    let canvasSide = 1024
    let previewSide = 288
    return try await executeBenchmark(
        name: "render_canvas",
        mode: mode,
        body: { _ in
            var checksumAcc: UInt64 = 0
            for adjustment in inputs.renderAdjustments {
                guard let preview = SpriteFrameRenderer.renderCanvas(
                    source: inputs.largeSheetImage,
                    adjustment: adjustment,
                    canvasSide: canvasSide,
                    cappedOutputSide: previewSide
                ), let full = SpriteFrameRenderer.renderCanvas(
                    source: inputs.largeSheetImage,
                    adjustment: adjustment,
                    canvasSide: canvasSide,
                    cappedOutputSide: nil
                ) else {
                    throw BenchError.executionFailed("renderCanvas returned nil")
                }
                checksumAcc &+= UInt64(preview.width &+ preview.height &+ preview.bytesPerRow)
                checksumAcc &+= UInt64(full.width &+ full.height &+ full.bytesPerRow)
            }
            return checksumAcc
        },
        verify: {
            var hasher = SHA256()
            for adjustment in inputs.renderAdjustments {
                guard let preview = SpriteFrameRenderer.renderCanvas(
                    source: inputs.largeSheetImage,
                    adjustment: adjustment,
                    canvasSide: canvasSide,
                    cappedOutputSide: previewSide
                ), let full = SpriteFrameRenderer.renderCanvas(
                    source: inputs.largeSheetImage,
                    adjustment: adjustment,
                    canvasSide: canvasSide,
                    cappedOutputSide: nil
                ) else {
                    throw BenchError.verificationFailed("renderCanvas returned nil during verify")
                }
                guard preview.width == previewSide, preview.height == previewSide,
                      full.width == canvasSide, full.height == canvasSide
                else {
                    throw BenchError.verificationFailed("unexpected rendered output dimensions")
                }
                try updateHash(&hasher, with: preview)
                try updateHash(&hasher, with: full)
            }
            return VerificationResult(checksum: hexDigest(hasher))
        }
    )
}

func runRenderCanvas288Bench(inputs: BenchInputs, mode: BenchRunMode) async throws -> BenchOutput {
    try await runRenderCanvasPhaseBench(
        name: "render_canvas_288",
        cappedOutputSide: 288,
        expectedSide: 288,
        inputs: inputs,
        mode: mode
    )
}

func runRenderCanvasFullBench(inputs: BenchInputs, mode: BenchRunMode) async throws -> BenchOutput {
    try await runRenderCanvasPhaseBench(
        name: "render_canvas_full",
        cappedOutputSide: nil,
        expectedSide: 1024,
        inputs: inputs,
        mode: mode
    )
}

private func runRenderCanvasPhaseBench(
    name: String,
    cappedOutputSide: Int?,
    expectedSide: Int,
    inputs: BenchInputs,
    mode: BenchRunMode
) async throws -> BenchOutput {
    let canvasSide = 1024
    return try await executeBenchmark(
        name: name,
        callsPerIter: inputs.renderAdjustments.count,
        mode: mode,
        body: { _ in
            var checksumAcc: UInt64 = 0
            for adjustment in inputs.renderAdjustments {
                guard let rendered = SpriteFrameRenderer.renderCanvas(
                    source: inputs.largeSheetImage,
                    adjustment: adjustment,
                    canvasSide: canvasSide,
                    cappedOutputSide: cappedOutputSide
                ) else {
                    throw BenchError.executionFailed("renderCanvas returned nil")
                }
                checksumAcc &+= UInt64(rendered.width &+ rendered.height &+ rendered.bytesPerRow)
            }
            return checksumAcc
        },
        verify: {
            var hasher = SHA256()
            for adjustment in inputs.renderAdjustments {
                guard let rendered = SpriteFrameRenderer.renderCanvas(
                    source: inputs.largeSheetImage,
                    adjustment: adjustment,
                    canvasSide: canvasSide,
                    cappedOutputSide: cappedOutputSide
                ) else {
                    throw BenchError.verificationFailed("renderCanvas returned nil during verify")
                }
                guard rendered.width == expectedSide, rendered.height == expectedSide else {
                    throw BenchError.verificationFailed("unexpected rendered output dimensions")
                }
                try updateHash(&hasher, with: rendered)
            }
            return VerificationResult(checksum: hexDigest(hasher))
        }
    )
}

func runSheetInspectBench(inputs: BenchInputs, mode: BenchRunMode) async throws -> BenchOutput {
    try await executeBenchmark(
        name: "sheet_inspect",
        mode: mode,
        body: { _ in
            var accumulator: UInt64 = 0
            for sheetData in [inputs.fixturePNGData, inputs.largeSheetPNGData] {
                let candidate = try PetSpriteSheetImporter.inspect(sheetData).get()
                accumulateInspectCandidate(candidate, into: &accumulator)
            }
            return accumulator
        },
        verify: {
            var hasher = SHA256()
            for sheetData in [inputs.fixturePNGData, inputs.largeSheetPNGData] {
                let candidate = try PetSpriteSheetImporter.inspect(sheetData).get()
                try hashInspectCandidate(candidate, into: &hasher)
            }
            return VerificationResult(checksum: hexDigest(hasher))
        }
    )
}

func runSheetInspect768Bench(inputs: BenchInputs, mode: BenchRunMode) async throws -> BenchOutput {
    try await runSingleSheetInspectBench(
        name: "sheet_inspect_768",
        sheetData: inputs.fixturePNGData,
        mode: mode
    )
}

func runSheetInspect3072Bench(inputs: BenchInputs, mode: BenchRunMode) async throws -> BenchOutput {
    try await runSingleSheetInspectBench(
        name: "sheet_inspect_3072",
        sheetData: inputs.largeSheetPNGData,
        mode: mode
    )
}

private func runSingleSheetInspectBench(
    name: String,
    sheetData: Data,
    mode: BenchRunMode
) async throws -> BenchOutput {
    try await executeBenchmark(
        name: name,
        mode: mode,
        body: { _ in
            var accumulator: UInt64 = 0
            let candidate = try PetSpriteSheetImporter.inspect(sheetData).get()
            accumulateInspectCandidate(candidate, into: &accumulator)
            return accumulator
        },
        verify: {
            var hasher = SHA256()
            let candidate = try PetSpriteSheetImporter.inspect(sheetData).get()
            try hashInspectCandidate(candidate, into: &hasher)
            return VerificationResult(checksum: hexDigest(hasher))
        }
    )
}

private func accumulateInspectCandidate(_ candidate: PetSheetCandidate, into accumulator: inout UInt64) {
    accumulator &+= UInt64(candidate.sourceDimension &+ candidate.cellSize)
    accumulator &+= UInt64(candidate.sheetPNGData.count)
    for category in PetImageCategory.allCases {
        accumulator &+= UInt64(candidate.images[category].count)
    }
}

private func hashInspectCandidate(_ candidate: PetSheetCandidate, into hasher: inout SHA256) throws {
    updateHash(&hasher, intValue: candidate.sourceDimension)
    updateHash(&hasher, intValue: candidate.cellSize)
    updateHash(&hasher, intValue: candidate.sheetPNGData.count)
    for category in PetImageCategory.allCases {
        for frame in candidate.images[category] {
            try updateHash(&hasher, with: frame)
        }
    }
}

func runStorageRoundtripBench(inputs: BenchInputs, mode: BenchRunMode) async throws -> BenchOutput {
    try await executeBenchmark(
        name: "storage_roundtrip",
        mode: mode,
        prepareIteration: {
            try makeTempDirectory(prefix: "waddly-bench-storage")
        },
        cleanupIteration: { directory in
            removeDirectoryLoggingFailure(directory)
        },
        body: { directory in
            guard let directory else {
                throw BenchError.executionFailed("missing storage directory")
            }
            let storage = PetImageStorage(directory: directory)
            let manifest = try storage.stage(inputs.largeFrames, replacing: PetImageSet(), files: [:])
            let (loaded, _) = try storage.load(manifest)
            let thumbnails = PetSpriteSheetImporter.thumbnails(for: loaded)
            return UInt64(manifest.values.reduce(0) { $0 + $1.count } &+ thumbnails.count)
        },
        verify: {
            let directory = try makeTempDirectory(prefix: "waddly-bench-storage-verify")
            defer { removeDirectoryLoggingFailure(directory) }
            let storage = PetImageStorage(directory: directory)
            let manifest = try storage.stage(inputs.largeFrames, replacing: PetImageSet(), files: [:])
            let (loaded, _) = try storage.load(manifest)
            guard loaded.isComplete else {
                throw BenchError.verificationFailed("loaded PetImageSet is incomplete")
            }
            let thumbnails = PetSpriteSheetImporter.thumbnails(for: loaded)
            var hasher = SHA256()
            for category in PetImageCategory.allCases {
                let frames = loaded[category]
                updateHash(&hasher, intValue: frames.count)
                for frame in frames {
                    try updateHash(&hasher, with: frame)
                    guard let thumb = thumbnails[ObjectIdentifier(frame)] else {
                        throw BenchError.verificationFailed("missing thumbnail for frame")
                    }
                    try updateHash(&hasher, with: thumb)
                }
            }
            return VerificationResult(checksum: hexDigest(hasher))
        }
    )
}

func runStorageStageBench(inputs: BenchInputs, mode: BenchRunMode) async throws -> BenchOutput {
    try await executeBenchmark(
        name: "storage_stage",
        mode: mode,
        prepareIteration: {
            try makeTempDirectory(prefix: "waddly-bench-storage-stage")
        },
        cleanupIteration: { directory in
            removeDirectoryLoggingFailure(directory)
        },
        body: { directory in
            guard let directory else {
                throw BenchError.executionFailed("missing storage directory")
            }
            let storage = PetImageStorage(directory: directory)
            let manifest = try storage.stage(inputs.largeFrames, replacing: PetImageSet(), files: [:])
            return UInt64(manifest.values.reduce(0) { $0 + $1.count })
        },
        verify: {
            let directory = try makeTempDirectory(prefix: "waddly-bench-storage-stage-verify")
            defer { removeDirectoryLoggingFailure(directory) }
            let storage = PetImageStorage(directory: directory)
            let manifest = try storage.stage(inputs.largeFrames, replacing: PetImageSet(), files: [:])
            let (loaded, _) = try storage.load(manifest)
            return VerificationResult(checksum: try hashLoadedImageSet(loaded))
        }
    )
}

func runStorageLoadBench(inputs: BenchInputs, mode: BenchRunMode) async throws -> BenchOutput {
    let directory = try makeTempDirectory(prefix: "waddly-bench-storage-load")
    defer { removeDirectoryLoggingFailure(directory) }
    let storage = PetImageStorage(directory: directory)
    let manifest = try storage.stage(inputs.largeFrames, replacing: PetImageSet(), files: [:])

    return try await executeBenchmark(
        name: "storage_load",
        mode: mode,
        body: { _ in
            let (loaded, _) = try storage.load(manifest)
            return UInt64(PetImageCategory.allCases.reduce(0) { $0 + loaded[$1].count })
        },
        verify: {
            let (loaded, _) = try storage.load(manifest)
            return VerificationResult(checksum: try hashLoadedImageSet(loaded))
        }
    )
}

private func hashLoadedImageSet(_ loaded: PetImageSet) throws -> String {
    guard loaded.isComplete else {
        throw BenchError.verificationFailed("loaded PetImageSet is incomplete")
    }
    var hasher = SHA256()
    for category in PetImageCategory.allCases {
        let frames = loaded[category]
        updateHash(&hasher, intValue: frames.count)
        for frame in frames {
            try updateHash(&hasher, with: frame)
        }
    }
    return hexDigest(hasher)
}

func runStorageThumbnailsBench(inputs: BenchInputs, mode: BenchRunMode) async throws -> BenchOutput {
    try await executeBenchmark(
        name: "storage_thumbnails",
        mode: mode,
        body: { _ in
            let thumbnails = PetSpriteSheetImporter.thumbnails(for: inputs.largeFrames)
            return UInt64(thumbnails.count)
        },
        verify: {
            let thumbnails = PetSpriteSheetImporter.thumbnails(for: inputs.largeFrames)
            var hasher = SHA256()
            for category in PetImageCategory.allCases {
                let frames = inputs.largeFrames[category]
                updateHash(&hasher, intValue: frames.count)
                for frame in frames {
                    guard let thumb = thumbnails[ObjectIdentifier(frame)] else {
                        throw BenchError.verificationFailed("missing thumbnail for frame")
                    }
                    try updateHash(&hasher, with: thumb)
                }
            }
            return VerificationResult(checksum: hexDigest(hasher))
        }
    )
}

func runShareExportBench(inputs: BenchInputs, mode: BenchRunMode) async throws -> BenchOutput {
    try await executeBenchmark(
        name: "share_export",
        mode: mode,
        prepareIteration: {
            try makeTempDirectory(prefix: "waddly-bench-share")
        },
        cleanupIteration: { directory in
            removeDirectoryLoggingFailure(directory)
        },
        body: { directory in
            guard let directory else {
                throw BenchError.executionFailed("missing share directory")
            }
            guard let pngData = PetShareExporter.spriteSheetPNG(from: inputs.largeFrames) else {
                throw BenchError.executionFailed("spriteSheetPNG returned nil")
            }
            let movieURL = directory.appendingPathComponent("share.mp4")
            try PetShareExporter.writeMovie(from: inputs.largeFrames, to: movieURL)
            let attrs = try FileManager.default.attributesOfItem(atPath: movieURL.path)
            let fileSize = (attrs[.size] as? NSNumber)?.intValue ?? 0
            return UInt64(pngData.count &+ fileSize)
        },
        verify: {
            let directory = try makeTempDirectory(prefix: "waddly-bench-share-verify")
            defer { removeDirectoryLoggingFailure(directory) }
            guard let pngData = PetShareExporter.spriteSheetPNG(from: inputs.largeFrames),
                  let sheetImage = PetFrameSourceDecoder.sheetImage(from: pngData)
            else {
                throw BenchError.verificationFailed("failed to decode exported spriteSheetPNG")
            }
            guard sheetImage.width == 3072, sheetImage.height == 3072 else {
                throw BenchError.verificationFailed("unexpected exported sheet size \(sheetImage.width)")
            }
            let movieURL = directory.appendingPathComponent("share.mp4")
            try PetShareExporter.writeMovie(from: inputs.largeFrames, to: movieURL)
            var hasher = SHA256()
            try updateHash(&hasher, with: sheetImage)
            let movieSamples = try await hashExportedMovie(at: movieURL, into: &hasher)
            return VerificationResult(checksum: hexDigest(hasher), movieSamples: movieSamples)
        }
    )
}

func runShareSpriteSheetPNGBench(inputs: BenchInputs, mode: BenchRunMode) async throws -> BenchOutput {
    try await executeBenchmark(
        name: "share_sprite_sheet_png",
        mode: mode,
        body: { _ in
            guard let pngData = PetShareExporter.spriteSheetPNG(from: inputs.largeFrames) else {
                throw BenchError.executionFailed("spriteSheetPNG returned nil")
            }
            return UInt64(pngData.count)
        },
        verify: {
            guard let pngData = PetShareExporter.spriteSheetPNG(from: inputs.largeFrames),
                  let sheetImage = PetFrameSourceDecoder.sheetImage(from: pngData)
            else {
                throw BenchError.verificationFailed("failed to decode exported spriteSheetPNG")
            }
            guard sheetImage.width == 3072, sheetImage.height == 3072 else {
                throw BenchError.verificationFailed("unexpected exported sheet size \(sheetImage.width)")
            }
            var hasher = SHA256()
            try updateHash(&hasher, with: sheetImage)
            return VerificationResult(checksum: hexDigest(hasher))
        }
    )
}

func runShareWriteMovieBench(inputs: BenchInputs, mode: BenchRunMode) async throws -> BenchOutput {
    try await executeBenchmark(
        name: "share_write_movie",
        mode: mode,
        prepareIteration: {
            try makeTempDirectory(prefix: "waddly-bench-share-movie")
        },
        cleanupIteration: { directory in
            removeDirectoryLoggingFailure(directory)
        },
        body: { directory in
            guard let directory else {
                throw BenchError.executionFailed("missing share directory")
            }
            let movieURL = directory.appendingPathComponent("share.mp4")
            try PetShareExporter.writeMovie(from: inputs.largeFrames, to: movieURL)
            let attrs = try FileManager.default.attributesOfItem(atPath: movieURL.path)
            let fileSize = (attrs[.size] as? NSNumber)?.intValue ?? 0
            return UInt64(fileSize)
        },
        verify: {
            let directory = try makeTempDirectory(prefix: "waddly-bench-share-movie-verify")
            defer { removeDirectoryLoggingFailure(directory) }
            let movieURL = directory.appendingPathComponent("share.mp4")
            try PetShareExporter.writeMovie(from: inputs.largeFrames, to: movieURL)
            var hasher = SHA256()
            let movieSamples = try await hashExportedMovie(at: movieURL, into: &hasher)
            return VerificationResult(checksum: hexDigest(hasher), movieSamples: movieSamples)
        }
    )
}
