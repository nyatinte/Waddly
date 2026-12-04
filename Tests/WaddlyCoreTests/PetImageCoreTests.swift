import AppKit
import ImageIO
import Testing
import UniformTypeIdentifiers
import WaddlyCore
import zlib

@Test func rejectsInvalidPngData() {
    let invalidData = Data("not a PNG".utf8)

    #expect(PetSpriteSheetImporter.frames(from: invalidData) == nil)
    #expect(PetSpriteSheetImporter.image(from: invalidData) == nil)
    #expect(PetSpriteSheetImporter.optimizedImage(from: invalidData) == nil)
}

@Test func importsTransparentSpriteSheetIntoPetCategories() throws {
    let data = try #require(makePNG(width: 6, height: 6))
    let images = try #require(PetSpriteSheetImporter.frames(from: data))

    #expect(images[.idle].count == 2)
    #expect(images[.typing].count == 4)
    #expect(images[.sleep].count == 2)
    #expect(images[.enter].count == 1)
    #expect(images.isComplete)
    #expect(images[.idle][0].size == NSSize(width: 2, height: 2))
    #expect(PetSpriteSheetImporter.image(from: data) != nil)
    #expect(!PetImageSet().isComplete)
}

@Test func rejectsInvalidSpriteSheetDimensionsAndOpaqueImages() throws {
    let rectangle = try #require(makePNG(width: 6, height: 3))
    let opaque = try #require(makePNG(width: 6, height: 6, alphaInfo: .noneSkipLast))

    #expect(PetSpriteSheetImporter.frames(from: rectangle) == nil)
    #expect(PetSpriteSheetImporter.frames(from: opaque) == nil)
    #expect(PetSpriteSheetImporter.optimizedImage(from: opaque) == nil)
}

@Test func rejectsValidPngDataLargerThanTheFileLimit() throws {
    let data = try #require(makeOversizedPNG())
    let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    #expect(CGImageSourceCreateImageAtIndex(source, 0, nil) != nil)

    #expect(data.count > PetSpriteSheetImporter.maximumFileSize)
    #expect(PetSpriteSheetImporter.frames(from: data) == nil)
    #expect(PetSpriteSheetImporter.optimizedImage(from: data) == nil)
}

@Test func downsamplesLargePngsToTheConfiguredMaximum() throws {
    let data = try #require(makePNG(width: 2048, height: 2048))
    let optimized = try #require(PetSpriteSheetImporter.optimizedImage(from: data))
    let source = try #require(CGImageSourceCreateWithData(optimized.pngData as CFData, nil))
    let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    let width = try #require(properties[kCGImagePropertyPixelWidth] as? Int)
    let height = try #require(properties[kCGImagePropertyPixelHeight] as? Int)

    #expect(optimized.wasDownsampled)
    #expect(width == PetSpriteSheetImporter.maximumImageDimension)
    #expect(height == PetSpriteSheetImporter.maximumImageDimension)
    #expect(optimized.image.size == NSSize(width: 1024, height: 1024))
}

@Test func importsAndPersistsTheExampleSpriteSheet() throws {
    let fixtureURL = try #require(
        Bundle.module.url(
            forResource: "nyatinte-bot-3x3",
            withExtension: "png",
            subdirectory: "Fixtures"
        )
    )
    let data = try Data(contentsOf: fixtureURL)
    let images = try #require(PetSpriteSheetImporter.frames(from: data))

    #expect(images[.idle].count == 2)
    #expect(images[.typing].count == 4)
    #expect(images[.sleep].count == 2)
    #expect(images[.enter].count == 1)

    let temporaryDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("WaddlyTests-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

    let savedFile = temporaryDirectory.appendingPathComponent("nyatinte-bot-3x3.png")
    try PetSpriteSheetImporter.save(data, to: savedFile)

    #expect(FileManager.default.fileExists(atPath: savedFile.path))
    #expect(PetSpriteSheetImporter.load(from: savedFile) != nil)
}

@Test func spritePreviewIsBoundedAtRetinaDisplaySize() throws {
    let data = try #require(makePNG(width: 3072, height: 3072))
    let preview = try #require(PetSpriteSheetImporter.preview(from: data))
    #expect(preview.size == NSSize(width: 480, height: 480))
    let frames = try #require(PetSpriteSheetImporter.frames(from: data))
    #expect(frames[.idle][0].size == NSSize(width: 1024, height: 1024))
    #expect(frames.isWithinMemoryBudget)
}

@Test func imageTransactionsReuseOrderedFilesAndDeleteOnlyAfterCommit() throws {
    let data = try #require(makePNG(width: 6, height: 6))
    let images = try #require(PetSpriteSheetImporter.frames(from: data))
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let storage = PetImageStorage(directory: directory)
    let original = try storage.stage(images, replacing: PetImageSet(), files: [:])
    let loaded = try storage.load(original)
    #expect(loaded.0.isComplete)
    #expect(loaded.1 == original)
    var edited = loaded.0
    edited[.idle].reverse()
    edited[.typing].remove(at: 0)
    let staged = try storage.stage(edited, replacing: loaded.0, files: original)
    #expect(staged["idle"] == original["idle"]?.reversed().map(\.self))
    #expect(staged["typing"] == original["typing"]?.dropFirst().map(\.self))
    #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).count == 9)
    storage.removeObsoleteFiles(from: original, keeping: staged)
    #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).count == 8)
    #expect(try storage.load(staged).0.isComplete)
}

@Test func failedImageStagingRollsBackNewFilesAndKeepsThePreviousSet() throws {
    let data = try #require(makePNG(width: 6, height: 6))
    let previous = try #require(PetSpriteSheetImporter.frames(from: data))
    let replacement = try #require(PetSpriteSheetImporter.frames(from: data))
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let storage = PetImageStorage(directory: directory)
    let original = try storage.stage(previous, replacing: PetImageSet(), files: [:])
    let badData = Data(count: PetSpriteSheetImporter.maximumFileSize + 1)
    #expect(throws: CocoaError.self) {
        try storage.stage(
            replacement, replacing: previous, files: original,
            encodedImages: [ObjectIdentifier(replacement[.typing][0]): badData]
        )
    }
    #expect(try Set(FileManager.default.contentsOfDirectory(atPath: directory.path))
        == Set(original.values.flatMap(\.self)))
    #expect(try storage.load(original).0.isComplete)
}

@Test func residentBudgetRejectsGrowthWithoutDeletingSavedFrames() throws {
    let data = try #require(makePNG(width: 3072, height: 3072))
    var images = try #require(PetSpriteSheetImporter.frames(from: data))
    #expect(images.isWithinMemoryBudget)
    images[.idle].append(images[.typing][0])
    #expect(!images.isWithinMemoryBudget)
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let storage = PetImageStorage(directory: directory)
    #expect(throws: PetImageStorageError.self) {
        try storage.stage(images, replacing: PetImageSet(), files: [:])
    }
    #expect(!FileManager.default.fileExists(atPath: directory.path))
}

private func makeOversizedPNG() -> Data? {
    guard let png = makePNG(width: 1026, height: 1026) else { return nil }

    // A valid private ancillary chunk makes the PNG oversized without encoding millions of pixels.
    var chunk = Data("waDd".utf8)
    chunk.append(Data(count: PetSpriteSheetImporter.maximumFileSize))
    let checksum = chunk.withUnsafeBytes { bytes in
        crc32(0, bytes.bindMemory(to: UInt8.self).baseAddress, uInt(bytes.count))
    }
    var length = UInt32(PetSpriteSheetImporter.maximumFileSize).bigEndian
    var crc = UInt32(checksum).bigEndian
    var data = Data(png.dropLast(12)) // Insert before IEND.
    withUnsafeBytes(of: &length) { data.append(contentsOf: $0) }
    data.append(chunk)
    withUnsafeBytes(of: &crc) { data.append(contentsOf: $0) }
    data.append(png.suffix(12))
    return data
}

private func makePNG(
    width: Int,
    height: Int,
    alphaInfo: CGImageAlphaInfo = .premultipliedLast
) -> Data? {
    guard let context = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: alphaInfo.rawValue
    ), let image = context.makeImage() else {
        return nil
    }

    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(
        data,
        UTType.png.identifier as CFString,
        1,
        nil
    ) else {
        return nil
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { return nil }
    return data as Data
}

@Test func inspectionReportsTheReasonForEveryInvalidSheet() throws {
    func failure(_ data: Data) -> PetSheetValidationFailure? {
        if case let .failure(reason) = PetSpriteSheetImporter.inspect(data) {
            return reason
        }
        return nil
    }

    #expect(failure(Data("not a PNG".utf8)) == .unreadable)
    #expect(try failure(#require(makePNG(width: 6, height: 3))) == .notSquare)
    #expect(try failure(#require(makePNG(width: 4, height: 4))) == .gridNotDivisible)
    #expect(try failure(#require(makePNG(width: 6, height: 6, alphaInfo: .noneSkipLast))) == .noTransparency)
}

@Test func inspectionReturnsTheSourceAndCellGeometry() throws {
    let candidate: PetSheetCandidate? = try? PetSpriteSheetImporter.inspect(
        try #require(makePNG(width: 9, height: 9))
    ).get()

    #expect(candidate?.sourceDimension == 9)
    #expect(candidate?.cellSize == 3)
    #expect(candidate?.images[.idle].count == 2)
    #expect(candidate?.images[.typing].count == 4)
    #expect(candidate?.images[.enter].count == 1)
    #expect(candidate?.images[.sleep].count == 2)
}

@Test func inspectionUsesTheSameFileLimitAsFrames() throws {
    let data = try #require(makeOversizedPNG())
    guard case let .failure(reason) = PetSpriteSheetImporter.inspect(data) else {
        Issue.record("a PNG over the file limit must fail inspection")
        return
    }
    #expect(reason == .fileTooLarge)
}

@Test func oversizedFixtureWouldBeDownsampledWithoutThePadding() throws {
    let png = try #require(makePNG(width: 1026, height: 1026))
    let optimized = try #require(PetSpriteSheetImporter.optimizedImage(from: png))
    #expect(optimized.wasDownsampled)
    #expect(optimized.pngData.count < PetSpriteSheetImporter.maximumFileSize)
}

@Test func inspectExtractsEveryCellWithExactOrientationAndAlpha() throws {
    let sheet = try #require(spriteTestImage(width: 9, height: 9) { column, row in
        let cellIndex = (row / 3) * 3 + (column / 3)
        let localColumn = column % 3
        let localRow = row % 3
        let color = spriteTestCellColors[cellIndex]
        if localRow == 0 {
            return color
        }
        if localRow == 1 {
            if localColumn == 0 {
                return .clear
            }
            if localColumn == 1 {
                return SpriteTestPixel(red: 64, green: 32, blue: 16, alpha: 128)
            }
            return color
        }
        return color.inverted
    })
    let png = try #require(spriteTestPNGData(for: sheet))
    let candidate = try PetSpriteSheetImporter.inspect(png).get()
    #expect(candidate.sourceDimension == 9)
    #expect(candidate.cellSize == 3)
    #expect(candidate.images.isWithinMemoryBudget)
    for slot in SpriteFrameSlot.allCases {
        let frame = candidate.images[slot.category][slot.frameIndexInCategory]
        let raster = try #require(frame.cgImage(forProposedRect: nil, context: nil, hints: nil))
        #expect(raster.width == 3)
        #expect(raster.height == 3)
        let color = spriteTestCellColors[slot.rawValue]
        #expect(spriteTestPixel(of: raster, column: 1, row: 0) == color)
        #expect(spriteTestPixel(of: raster, column: 0, row: 1) == .clear)
        let translucent = spriteTestPixel(of: raster, column: 1, row: 1)
        #expect(translucent.alpha == 128)
        #expect(abs(Int(translucent.red) - 64) <= 1)
        #expect(abs(Int(translucent.green) - 32) <= 1)
        #expect(abs(Int(translucent.blue) - 16) <= 1)
        #expect(spriteTestPixel(of: raster, column: 2, row: 1) == color)
        #expect(spriteTestPixel(of: raster, column: 1, row: 2) == color.inverted)
    }
}

@Test @MainActor func stagePersistsReusedAndConcurrentReplacementFramesAndRollsBackOnError() throws {
    let store = makeImageStore()
    defer { closeImageStore(store) }
    let directory = try #require(store.directory)
    let storage = PetImageStorage(directory: directory)
    let sheet = try #require(spriteTestSolidSheet(cellSize: 3))
    let png = try #require(spriteTestPNGData(for: sheet))
    let firstSet = try #require(PetSpriteSheetImporter.frames(from: png))
    let firstFiles = try storage.stage(firstSet, replacing: PetImageSet(), files: [:])
    let (loadedFirst, loadedFiles) = try storage.load(firstFiles)
    #expect(loadedFiles == firstFiles)
    for slot in SpriteFrameSlot.allCases {
        let frame = loadedFirst[slot.category][slot.frameIndexInCategory]
        let raster = try #require(frame.cgImage(forProposedRect: nil, context: nil, hints: nil))
        #expect(spriteTestPixel(of: raster, column: 1, row: 1) == spriteTestCellColors[slot.rawValue])
    }

    var mixed = try #require(PetSpriteSheetImporter.frames(from: png))
    mixed[.idle] = loadedFirst[.idle]
    mixed[.enter] = loadedFirst[.enter]
    let secondFiles = try storage.stage(mixed, replacing: loadedFirst, files: firstFiles)
    #expect(secondFiles["idle"] == firstFiles["idle"])
    #expect(secondFiles["enter"] == firstFiles["enter"])
    #expect(Set(secondFiles["typing"] ?? []).isDisjoint(with: Set(firstFiles["typing"] ?? [])))
    #expect(Set(secondFiles["sleep"] ?? []).isDisjoint(with: Set(firstFiles["sleep"] ?? [])))
    let (loadedSecond, _) = try storage.load(secondFiles)
    for slot in SpriteFrameSlot.allCases {
        let frame = loadedSecond[slot.category][slot.frameIndexInCategory]
        let raster = try #require(frame.cgImage(forProposedRect: nil, context: nil, hints: nil))
        #expect(spriteTestPixel(of: raster, column: 1, row: 1) == spriteTestCellColors[slot.rawValue])
    }

    let failingSet = try #require(PetSpriteSheetImporter.frames(from: png))
    let badData = Data(count: PetSpriteSheetImporter.maximumFileSize + 1)
    let filesBeforeFailure = try Set(FileManager.default.contentsOfDirectory(atPath: directory.path))
    #expect(throws: CocoaError.self) {
        try storage.stage(
            failingSet,
            replacing: loadedSecond,
            files: secondFiles,
            encodedImages: [ObjectIdentifier(failingSet[.sleep][1]): badData]
        )
    }
    #expect(try Set(FileManager.default.contentsOfDirectory(atPath: directory.path)) == filesBeforeFailure)
}
