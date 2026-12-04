import AppKit
import AVFoundation
import CryptoKit
import ImageIO
import UniformTypeIdentifiers
import WaddlyCore

private let cellPalette: [(red: UInt8, green: UInt8, blue: UInt8)] = [
    (220, 70, 70),
    (70, 175, 95),
    (65, 130, 225),
    (230, 170, 55),
    (170, 85, 210),
    (60, 185, 195),
    (235, 115, 65),
    (115, 135, 165),
    (185, 195, 80)
]

func makeSyntheticSpriteSheet(cellSide: Int) throws -> (cgImage: CGImage, pngData: Data) {
    let sheetSide = cellSide * 3
    let bytesPerRow = sheetSide * 4
    guard let context = CGContext(
        data: nil,
        width: sheetSide,
        height: sheetSide,
        bitsPerComponent: 8,
        bytesPerRow: bytesPerRow,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ), let storage = context.data else {
        throw BenchError.executionFailed("failed to allocate synthetic sheet context")
    }

    let pixels = storage.assumingMemoryBound(to: UInt8.self)
    for row in 0 ..< sheetSide {
        let cellRow = row / cellSide
        let localRow = row % cellSide
        for column in 0 ..< sheetSide {
            let cellColumn = column / cellSide
            let localColumn = column % cellSide
            let cellIndex = cellRow * 3 + cellColumn
            let offset = row * bytesPerRow + column * 4
            let rgba = syntheticPixelRGBA(
                cellIndex: cellIndex,
                localColumn: localColumn,
                localRow: localRow,
                cellSide: cellSide
            )
            pixels[offset] = rgba.red
            pixels[offset + 1] = rgba.green
            pixels[offset + 2] = rgba.blue
            pixels[offset + 3] = rgba.alpha
        }
    }

    guard let image = context.makeImage() else {
        throw BenchError.executionFailed("failed to make synthetic sheet CGImage")
    }
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(
        data,
        UTType.png.identifier as CFString,
        1,
        nil
    ) else {
        throw BenchError.executionFailed("failed to create PNG destination")
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        throw BenchError.executionFailed("failed to finalize synthetic PNG")
    }
    return (image, data as Data)
}

private func syntheticPixelRGBA(
    cellIndex: Int,
    localColumn: Int,
    localRow: Int,
    cellSide: Int
) -> (red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8) {
    let margin = cellSide / 5
    let inBody = localColumn >= margin && localColumn < cellSide - margin
        && localRow >= margin && localRow < cellSide - margin
    let inShadow = !inBody && localRow >= cellSide - margin && localRow < cellSide - margin / 2
        && localColumn >= margin && localColumn < cellSide - margin

    if inShadow {
        return (18, 22, 28, 128)
    }
    guard inBody else {
        return (0, 0, 0, 0)
    }

    let color = cellPalette[cellIndex % cellPalette.count]
    let checker = ((localColumn / 16) + (localRow / 16)).isMultiple(of: 2)
    let scale: UInt8 = checker ? 1 : 0
    return (
        color.red &- (scale * 24),
        color.green &- (scale * 20),
        color.blue &- (scale * 24),
        255
    )
}

func updateHash(_ hasher: inout SHA256, intValue: Int) {
    var bigEndian = Int64(intValue).bigEndian
    withUnsafeBytes(of: &bigEndian) { bytes in
        hasher.update(data: bytes)
    }
}

func updateHash(_ hasher: inout SHA256, with cgImage: CGImage) throws {
    updateHash(&hasher, intValue: cgImage.width)
    updateHash(&hasher, intValue: cgImage.height)
    let bytesPerRow = cgImage.width * 4
    let byteCount = bytesPerRow * cgImage.height
    var pixels = [UInt8](repeating: 0, count: byteCount)
    try pixels.withUnsafeMutableBytes { buffer in
        guard let context = CGContext(
            data: buffer.baseAddress,
            width: cgImage.width,
            height: cgImage.height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw BenchError.verificationFailed("failed to create canonical RGBA context")
        }
        context.interpolationQuality = .none
        context.setBlendMode(.copy)
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
    }
    pixels.withUnsafeBytes { bytes in
        hasher.update(data: bytes)
    }
}

func updateHash(_ hasher: inout SHA256, with image: NSImage) throws {
    guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
        throw BenchError.verificationFailed("missing CGImage backing on NSImage")
    }
    try updateHash(&hasher, with: cgImage)
}

func hexDigest(_ hasher: SHA256) -> String {
    hasher.finalize().map { String(format: "%02x", $0) }.joined()
}

func hashExportedMovie(at movieURL: URL, into hasher: inout SHA256) async throws -> [MovieFrameSample] {
    let asset = AVURLAsset(url: movieURL)
    let duration = try await asset.load(.duration)
    let durationSeconds = CMTimeGetSeconds(duration)
    guard durationSeconds.isFinite, abs(durationSeconds - 5.0) < 0.1 else {
        throw BenchError.verificationFailed("unexpected movie duration: \(durationSeconds)")
    }
    let durationTicks = Int((durationSeconds * 12.0).rounded())
    guard durationTicks == 60 else {
        throw BenchError.verificationFailed("unexpected movie duration ticks: \(durationTicks)")
    }
    guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
        throw BenchError.verificationFailed("exported movie has no video track")
    }
    let naturalSize = try await videoTrack.load(.naturalSize)
    let expectedWidth = Int(naturalSize.width)
    let expectedHeight = Int(naturalSize.height)
    guard expectedWidth == 384, expectedHeight == 384 else {
        throw BenchError.verificationFailed("unexpected movie dimensions: \(expectedWidth)x\(expectedHeight)")
    }

    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(
        track: videoTrack,
        outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    )
    output.alwaysCopiesSampleData = false
    guard reader.canAdd(output) else {
        throw BenchError.verificationFailed("cannot attach AVAssetReaderTrackOutput")
    }
    reader.add(output)
    guard reader.startReading() else {
        throw BenchError.verificationFailed("failed to start reading exported movie")
    }

    // Hash structural invariants (frame count, dimensions, duration ticks, presentation timestamps)
    // and return raw per-shot RGB means for tolerance comparison to tolerate H.264 encoder drift.
    let sampledIndices: Set<Int> = [6, 15, 18, 21, 24, 27, 32, 41, 53]
    var sampledFrames: [MovieFrameSample] = []
    var frameCount = 0

    while let sampleBuffer = output.copyNextSampleBuffer() {
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let ptsSeconds = CMTimeGetSeconds(pts)
        guard ptsSeconds.isFinite, abs(ptsSeconds - Double(frameCount) / 12.0) < 0.01 else {
            throw BenchError.verificationFailed("unexpected PTS \(ptsSeconds) at frame \(frameCount)")
        }
        let ptsTick = Int((ptsSeconds * 12.0).rounded())
        guard ptsTick == frameCount else {
            throw BenchError.verificationFailed("unexpected PTS tick \(ptsTick) at frame \(frameCount)")
        }
        updateHash(&hasher, intValue: ptsTick)

        if sampledIndices.contains(frameCount) {
            guard let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
                throw BenchError.verificationFailed("missing decoded image buffer at frame \(frameCount)")
            }
            sampledFrames.append(
                try sampleMovieFrameMean(imageBuffer: imageBuffer, frameIndex: frameCount)
            )
        }
        frameCount += 1
    }

    guard reader.status == .completed, frameCount == 60 else {
        throw BenchError.verificationFailed(
            "unexpected decoded frame count \(frameCount) status \(reader.status.rawValue)"
        )
    }
    guard sampledFrames.count == sampledIndices.count else {
        throw BenchError.verificationFailed("missing sampled movie frames: \(sampledFrames.count)")
    }
    updateHash(&hasher, intValue: frameCount)
    updateHash(&hasher, intValue: durationTicks)
    updateHash(&hasher, intValue: expectedWidth)
    updateHash(&hasher, intValue: expectedHeight)
    return sampledFrames
}

private func sampleMovieFrameMean(
    imageBuffer: CVPixelBuffer,
    frameIndex: Int
) throws -> MovieFrameSample {
    guard CVPixelBufferLockBaseAddress(imageBuffer, .readOnly) == kCVReturnSuccess else {
        throw BenchError.verificationFailed("failed to lock decoded pixel buffer")
    }
    defer { CVPixelBufferUnlockBaseAddress(imageBuffer, .readOnly) }

    guard let baseAddress = CVPixelBufferGetBaseAddress(imageBuffer) else {
        throw BenchError.verificationFailed("missing decoded pixel buffer base address")
    }
    let width = CVPixelBufferGetWidth(imageBuffer)
    let height = CVPixelBufferGetHeight(imageBuffer)
    let bytesPerRow = CVPixelBufferGetBytesPerRow(imageBuffer)
    let pixels = baseAddress.assumingMemoryBound(to: UInt8.self)

    var blueSum: Int = 0
    var greenSum: Int = 0
    var redSum: Int = 0

    for row in 0 ..< height {
        let rowOffset = row * bytesPerRow
        for column in 0 ..< width {
            let pixelOffset = rowOffset + column * 4
            blueSum += Int(pixels[pixelOffset])
            greenSum += Int(pixels[pixelOffset + 1])
            redSum += Int(pixels[pixelOffset + 2])
        }
    }

    let pixelCount = Double(max(1, width * height))
    return MovieFrameSample(
        frame: frameIndex,
        red: Double(redSum) / pixelCount,
        green: Double(greenSum) / pixelCount,
        blue: Double(blueSum) / pixelCount
    )
}

func makeTempDirectory(prefix: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

func removeDirectoryLoggingFailure(_ url: URL?) {
    guard let url else { return }
    do {
        try FileManager.default.removeItem(at: url)
    } catch {
        fputs("cleanup warning for \(url.path): \(error)\n", stderr)
    }
}
