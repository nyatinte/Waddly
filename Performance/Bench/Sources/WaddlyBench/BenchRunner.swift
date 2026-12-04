import Foundation

enum BenchError: Error, CustomStringConvertible {
    case invalidArguments(String)
    case fixtureMissing(String)
    case executionFailed(String)
    case verificationFailed(String)

    var description: String {
        switch self {
        case let .invalidArguments(message):
            "invalid arguments: \(message)"
        case let .fixtureMissing(path):
            "fixture not found: \(path)"
        case let .executionFailed(message):
            "execution failed: \(message)"
        case let .verificationFailed(message):
            "verification failed: \(message)"
        }
    }
}

struct BenchmarkResult: Encodable {
    let name: String
    let warmup: Int
    let iterations: Int
    let samplesMs: [Double]
    let medianMs: Double
    let minMs: Double
    let maxMs: Double
    let p25Ms: Double
    let p75Ms: Double
    let iqrMs: Double
    let checksum: String
    let sink: UInt64

    enum CodingKeys: String, CodingKey {
        case name
        case warmup
        case iterations
        case samplesMs = "samples_ms"
        case medianMs = "median_ms"
        case minMs = "min_ms"
        case maxMs = "max_ms"
        case p25Ms = "p25_ms"
        case p75Ms = "p75_ms"
        case iqrMs = "iqr_ms"
        case checksum
        case sink
    }
}

struct BenchmarkReport: Encodable {
    let benchmarks: [BenchmarkResult]
}

@inline(never)
func consumeSink(_ value: UInt64) -> UInt64 {
    value &* 6_364_136_223_846_793_005 &+ 1
}

func percentile(_ sorted: [Double], fraction: Double) -> Double {
    guard !sorted.isEmpty else { return 0 }
    if sorted.count == 1 {
        return sorted[0]
    }
    let clamped = min(max(fraction, 0), 1)
    let position = clamped * Double(sorted.count - 1)
    let lowerIndex = Int(position.rounded(.down))
    let upperIndex = Int(position.rounded(.up))
    if lowerIndex == upperIndex {
        return sorted[lowerIndex]
    }
    let weight = position - Double(lowerIndex)
    return sorted[lowerIndex] * (1 - weight) + sorted[upperIndex] * weight
}

private func milliseconds(from duration: Duration) -> Double {
    let components = duration.components
    return Double(components.seconds) * 1000.0 + Double(components.attoseconds) / 1e15
}

func measureBenchmark(
    name: String,
    warmup: Int,
    iterations: Int,
    prepareIteration: () throws -> URL? = { nil },
    cleanupIteration: (URL?) -> Void = { _ in },
    body: (URL?) throws -> UInt64,
    verify: () async throws -> String
) async throws -> BenchmarkResult {
    let clock = ContinuousClock()
    var sink: UInt64 = 0

    for _ in 0 ..< warmup {
        let contextURL = try prepareIteration()
        defer { cleanupIteration(contextURL) }
        let value = try autoreleasepool {
            try body(contextURL)
        }
        sink ^= consumeSink(value)
    }

    var samplesMs: [Double] = []
    samplesMs.reserveCapacity(iterations)

    for _ in 0 ..< iterations {
        let contextURL = try prepareIteration()
        defer { cleanupIteration(contextURL) }
        let start = clock.now
        let value = try autoreleasepool {
            try body(contextURL)
        }
        let elapsed = start.duration(to: clock.now)
        sink ^= consumeSink(value)
        samplesMs.append(milliseconds(from: elapsed))
    }

    // Verification runs outside timing so SHA-256 hashing never pollutes measured latency.
    let checksum = try await verify()
    let sorted = samplesMs.sorted()
    let p25Value = percentile(sorted, fraction: 0.25)
    let p50Value = percentile(sorted, fraction: 0.50)
    let p75Value = percentile(sorted, fraction: 0.75)

    return BenchmarkResult(
        name: name,
        warmup: warmup,
        iterations: iterations,
        samplesMs: samplesMs,
        medianMs: p50Value,
        minMs: sorted.first ?? 0,
        maxMs: sorted.last ?? 0,
        p25Ms: p25Value,
        p75Ms: p75Value,
        iqrMs: p75Value - p25Value,
        checksum: checksum,
        sink: sink
    )
}
