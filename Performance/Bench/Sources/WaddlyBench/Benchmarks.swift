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

func runRenderCanvasBench(
    inputs: BenchInputs,
    warmup: Int,
    iterations: Int
) async throws -> BenchmarkResult {
    let canvasSide = 1024
    let previewSide = 288
    return try await measureBenchmark(
        name: "render_canvas",
        warmup: warmup,
        iterations: iterations,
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
            return hexDigest(hasher)
        }
    )
}

func runSheetInspectBench(
    inputs: BenchInputs,
    warmup: Int,
    iterations: Int
) async throws -> BenchmarkResult {
    try await measureBenchmark(
        name: "sheet_inspect",
        warmup: warmup,
        iterations: iterations,
        body: { _ in
            var accumulator: UInt64 = 0
            for sheetData in [inputs.fixturePNGData, inputs.largeSheetPNGData] {
                let candidate = try PetSpriteSheetImporter.inspect(sheetData).get()
                accumulator &+= UInt64(candidate.sourceDimension &+ candidate.cellSize)
                accumulator &+= UInt64(candidate.sheetPNGData.count)
                for category in PetImageCategory.allCases {
                    accumulator &+= UInt64(candidate.images[category].count)
                }
            }
            return accumulator
        },
        verify: {
            var hasher = SHA256()
            for sheetData in [inputs.fixturePNGData, inputs.largeSheetPNGData] {
                let candidate = try PetSpriteSheetImporter.inspect(sheetData).get()
                updateHash(&hasher, intValue: candidate.sourceDimension)
                updateHash(&hasher, intValue: candidate.cellSize)
                updateHash(&hasher, intValue: candidate.sheetPNGData.count)
                for category in PetImageCategory.allCases {
                    for frame in candidate.images[category] {
                        try updateHash(&hasher, with: frame)
                    }
                }
            }
            return hexDigest(hasher)
        }
    )
}

func runStorageRoundtripBench(
    inputs: BenchInputs,
    warmup: Int,
    iterations: Int
) async throws -> BenchmarkResult {
    try await measureBenchmark(
        name: "storage_roundtrip",
        warmup: warmup,
        iterations: iterations,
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
            return hexDigest(hasher)
        }
    )
}

func runShareExportBench(
    inputs: BenchInputs,
    warmup: Int,
    iterations: Int
) async throws -> BenchmarkResult {
    try await measureBenchmark(
        name: "share_export",
        warmup: warmup,
        iterations: iterations,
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
            try await hashExportedMovie(at: movieURL, into: &hasher)
            return hexDigest(hasher)
        }
    )
}
