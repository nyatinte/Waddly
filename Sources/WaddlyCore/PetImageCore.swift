import AppKit
import ImageIO
import UniformTypeIdentifiers

public enum PetImageCategory: String, CaseIterable, Sendable {
    case idle
    case typing
    case sleep
    case enter
}

public struct PetImageSet: Sendable {
    private var images: [PetImageCategory: [NSImage]]
    /// The sheet and per-slot edits these frames were produced from, or `nil` for legacy sets.
    public var editingSource: PetImageEditingSource?

    public init(
        _ images: [PetImageCategory: [NSImage]] = [:],
        editingSource: PetImageEditingSource? = nil
    ) {
        self.images = images
        self.editingSource = editingSource
    }

    public subscript(_ category: PetImageCategory) -> [NSImage] {
        get { images[category] ?? [] }
        set { images[category] = newValue }
    }

    /// Bounds decoded frames and metadata; total process footprint also includes rendering and scratch buffers.
    public static let maximumResidentBytes = 40 * 1024 * 1024

    public var estimatedResidentBytes: Int {
        var cost = 0
        for category in PetImageCategory.allCases {
            for image in self[category] {
                guard let raster = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
                      raster.height > 0, raster.bytesPerRow <= Self.maximumResidentBytes / raster.height
                else {
                    return Self.maximumResidentBytes + 1
                }
                cost += raster.bytesPerRow * raster.height + 192 * 1024
                if cost > Self.maximumResidentBytes {
                    return cost
                }
            }
        }
        return cost
    }

    public var isWithinMemoryBudget: Bool {
        estimatedResidentBytes <= Self.maximumResidentBytes
    }

    public var isComplete: Bool {
        PetImageCategory.allCases.allSatisfy { !self[$0].isEmpty }
    }
}

public struct OptimizedPetImage: Sendable {
    public let image: NSImage
    public let pngData: Data
    public let wasDownsampled: Bool
}

/// A validated 3×3 sheet, ready to stage without touching persistent state.
public struct PetSheetCandidate: Sendable {
    public let images: PetImageSet
    /// The source PNG's pixel width (square).
    public let sourceDimension: Int
    /// One cell's pixel side after the sheet is bounded to the importer's maximum.
    public let cellSize: Int
    /// PNG bytes of the working sheet the frame editor crops from.
    ///
    /// This is the original input buffer when the sheet was not downsampled, so a staged draft does
    /// not duplicate a large import.
    public let sheetPNGData: Data
    /// Sheet-mode identity editing for every slot, carrying the PNG for staged drafts.
    public var editingSource: PetImageEditingSource
}

/// Why a sheet could not be imported. Each case maps to one concrete inline message.
public enum PetSheetValidationFailure: Error, Equatable, Sendable {
    case notPNG
    case unreadable
    case fileTooLarge
    case notSquare
    case gridNotDivisible
    case dimensionTooLarge
    case noTransparency
    case frameExtractionFailed
}

/// The source PNG's pixel geometry, read before any decode so an invalid grid is never resized.
private struct SheetGeometry {
    let side: Int
    let isSquare: Bool
    let isDivisibleByThree: Bool
    let isWithinDimensionLimit: Bool
}

public enum PetSpriteSheetImporter {
    public static let maximumFileSize = 20 * 1024 * 1024
    public static let maximumImageDimension = 1024

    public static func thumbnails(for images: PetImageSet) -> [ObjectIdentifier: NSImage] {
        var thumbnails: [ObjectIdentifier: NSImage] = [:]
        for category in PetImageCategory.allCases {
            for image in images[category] {
                if let thumbnail = thumbnail(for: image) {
                    thumbnails[ObjectIdentifier(image)] = thumbnail
                }
            }
        }
        return thumbnails
    }

    private static func thumbnail(for image: NSImage) -> NSImage? {
        guard let raster = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let scale = min(1, 128 / Double(max(raster.width, raster.height)))
        let width = max(1, Int(Double(raster.width) * scale))
        let height = max(1, Int(Double(raster.height) * scale))
        let space = raster.colorSpace?.model == .rgb ? raster.colorSpace : CGColorSpaceCreateDeviceRGB()
        guard let space, let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(raster, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let thumbnail = context.makeImage() else { return nil }
        return NSImage(cgImage: thumbnail, size: NSSize(width: width, height: height))
    }

    public static func optimizedImage(from data: Data) -> OptimizedPetImage? {
        guard data.count <= maximumFileSize,
              let source = CGImageSourceCreateWithData(
                  data as CFData,
                  [kCGImageSourceShouldCache: false] as CFDictionary
              ),
              let sourceType = CGImageSourceGetType(source),
              sourceType as String == UTType.png.identifier,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 4096, height <= 4096,
              let cgImage = image(from: source, maxDimension: maximumImageDimension),
              hasAlpha(cgImage) else { return nil }
        let wasDownsampled = max(width, height) > maximumImageDimension
        guard let pngData = wasDownsampled ? pngData(from: cgImage) : data,
              pngData.count <= maximumFileSize else { return nil }
        return OptimizedPetImage(
            image: NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height)),
            pngData: pngData,
            wasDownsampled: wasDownsampled
        )
    }

    public static func preview(from data: Data) -> NSImage? {
        guard data.count <= maximumFileSize,
              let source = CGImageSourceCreateWithData(
                  data as CFData,
                  [kCGImageSourceShouldCache: false] as CFDictionary
              ),
              CGImageSourceGetType(source) as String? == UTType.png.identifier,
              let cgImage = image(from: source, maxDimension: 480), hasAlpha(cgImage) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    public static func readPNG(from url: URL) -> Data? {
        guard url.pathExtension.lowercased() == "png",
              let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber,
              size.intValue <= maximumFileSize else { return nil }
        return try? Data(contentsOf: url, options: .mappedIfSafe)
    }

    /// Reads and validates one PNG file while preserving the reason an oversized file was rejected.
    public static func inspectFile(at url: URL) -> Result<PetSheetCandidate, PetSheetValidationFailure> {
        guard url.pathExtension.lowercased() == "png" else { return .failure(.notPNG) }
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber
        else { return .failure(.unreadable) }
        guard size.intValue <= maximumFileSize else { return .failure(.fileTooLarge) }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return .failure(.unreadable) }
        return inspect(data)
    }

    public static func image(from data: Data) -> NSImage? {
        optimizedImage(from: data)?.image
    }

    public static func frames(from data: Data) -> PetImageSet? {
        if case let .success(candidate) = inspect(data) {
            return candidate.images
        }
        return nil
    }

    /// Decode `data` into the nine cells plus the metadata the import screen reports.
    ///
    /// This is the single validation entry point: it keeps the limits `frames(from:)` always
    /// enforced (20 MB, square, divisible by three, 4096 px) and adds a reason for each failure so
    /// the caller can explain it instead of showing one generic message.
    public static func inspect(_ data: Data) -> Result<PetSheetCandidate, PetSheetValidationFailure> {
        guard data.count <= maximumFileSize else { return .failure(.fileTooLarge) }
        guard let source = CGImageSourceCreateWithData(
            data as CFData,
            [kCGImageSourceShouldCache: false] as CFDictionary
        ), let sourceType = CGImageSourceGetType(source) else { return .failure(.unreadable) }
        guard sourceType as String == UTType.png.identifier else { return .failure(.notPNG) }
        guard let geometry = sheetGeometry(of: source) else { return .failure(.unreadable) }
        guard geometry.side > 0, geometry.isSquare else { return .failure(.notSquare) }
        guard geometry.isDivisibleByThree else { return .failure(.gridNotDivisible) }
        guard geometry.isWithinDimensionLimit else { return .failure(.dimensionTooLarge) }
        return cells(from: source, sourceDimension: geometry.side, originalData: data)
    }

    /// The source pixel dimensions, read before any decode so an invalid grid is never resized.
    private static func sheetGeometry(of source: CGImageSource) -> SheetGeometry? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        return SheetGeometry(
            side: width,
            isSquare: width == height,
            isDivisibleByThree: width % 3 == 0,
            isWithinDimensionLimit: width <= 4096
        )
    }

    private static func cells(
        from source: CGImageSource,
        sourceDimension: Int,
        originalData: Data
    ) -> Result<PetSheetCandidate, PetSheetValidationFailure> {
        guard let image = image(from: source, maxDimension: maximumImageDimension * 3) else {
            return .failure(.unreadable)
        }
        guard hasAlpha(image) else { return .failure(.noTransparency) }
        let cellSize = image.width / 3
        guard let nineCells = nineCells(from: image, cellSize: cellSize), let sheetPNGData = workingSheetPNGData(
            image: image,
            originalData: originalData,
            sourceDimension: sourceDimension
        ) else {
            return .failure(.frameExtractionFailed)
        }
        let editingSource = PetImageEditingSource(
            editing: SpriteFrameEditing.identity(
                mode: .sheet,
                sourceSides: Array(repeating: cellSize, count: SpriteFrameSlot.allCases.count),
                cellSize: cellSize
            ),
            sheetPNGData: sheetPNGData
        )
        return .success(
            PetSheetCandidate(
                images: PetImageSet(
                    [
                        .idle: [nineCells[0], nineCells[1]],
                        .typing: [nineCells[2], nineCells[3], nineCells[4], nineCells[5]],
                        .sleep: [nineCells[7], nineCells[8]],
                        .enter: [nineCells[6]]
                    ],
                    editingSource: editingSource
                ),
                sourceDimension: sourceDimension,
                cellSize: cellSize,
                sheetPNGData: sheetPNGData,
                editingSource: editingSource
            )
        )
    }

    /// Split the sheet row by row into its nine cells, or `nil` if any cell cannot be cropped.
    private static func nineCells(from image: CGImage, cellSize: Int) -> [NSImage]? {
        guard let sheet = decodedSheet(from: image) else { return nil }
        let pointSize = CGFloat(cellSize)
        let positions = (0 ..< 3).flatMap { row in (0 ..< 3).map { column in (row, column) } }
        var cells: [NSImage] = []
        for (row, column) in positions {
            guard let cell = spriteFrame(from: sheet, row: row, column: column, size: pointSize) else {
                return nil
            }
            cells.append(cell)
        }
        return cells
    }

    private static func spriteFrame(from image: CGImage, row: Int, column: Int, size: CGFloat) -> NSImage? {
        let rect = CGRect(x: CGFloat(column) * size, y: CGFloat(row) * size, width: size, height: size)
        guard let cell = image.cropping(to: rect) else { return nil }
        let space = cell.colorSpace?.model == .rgb ? cell.colorSpace : CGColorSpaceCreateDeviceRGB()
        guard let space, let context = CGContext(
            data: nil, width: cell.width, height: cell.height,
            bitsPerComponent: cell.bitsPerComponent, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.setBlendMode(.copy)
        context.draw(cell, in: CGRect(x: 0, y: 0, width: cell.width, height: cell.height))
        guard let raster = context.makeImage() else { return nil }
        return NSImage(cgImage: raster, size: NSSize(width: size, height: size))
    }

    public static func load(from url: URL) -> NSImage? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let fileSize = attributes[.size] as? NSNumber,
              fileSize.intValue <= maximumFileSize,
              let data = try? Data(contentsOf: url),
              let optimized = optimizedImage(from: data) else { return nil }
        if optimized.wasDownsampled {
            try? optimized.pngData.write(to: url, options: .atomic)
        }
        return optimized.image
    }

    public static func pngData(for image: NSImage) -> Data? {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return pngData(from: cgImage)
    }

    private static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .first, .last, .premultipliedFirst, .premultipliedLast, .alphaOnly:
            true
        default:
            false
        }
    }

    private static func image(from source: CGImageSource, maxDimension: Int) -> CGImage? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        guard max(width, height) > maxDimension else {
            return CGImageSourceCreateImageAtIndex(
                source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
            )
        }
        let options: [CFString: Any] = [
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension,
            kCGImageSourceCreateThumbnailWithTransform: false
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func pngData(from image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    public static func save(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: url, options: .atomic)
    }
}

/// Sheet encoding helpers kept out of the importer body to keep each type focused.
private extension PetSpriteSheetImporter {
    /// The untouched input buffer when the decoded sheet is full size, or a PNG of the working sheet.
    ///
    /// Sharing the original `Data` keeps a large staged import from doubling its memory footprint.
    private static func workingSheetPNGData(
        image: CGImage,
        originalData: Data,
        sourceDimension: Int
    ) -> Data? {
        if image.width == sourceDimension, image.height == sourceDimension {
            return originalData
        }
        guard let encoded = pngData(from: image), encoded.count <= maximumFileSize else { return nil }
        return encoded
    }

    // Materialize the uncached ImageIO raster once so slicing nine cells does not re-decode the PNG nine times.
    private static func decodedSheet(from image: CGImage) -> CGImage? {
        autoreleasepool {
            let space = image.colorSpace?.model == .rgb ? image.colorSpace : CGColorSpaceCreateDeviceRGB()
            guard let space, let context = CGContext(
                data: nil,
                width: image.width,
                height: image.height,
                bitsPerComponent: image.bitsPerComponent,
                bytesPerRow: 0,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return context.makeImage()
        }
    }
}
