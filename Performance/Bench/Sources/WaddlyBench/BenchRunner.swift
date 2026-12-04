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

struct MovieFrameSample: Encodable {
    let frame: Int
    let red: Double
    let green: Double
    let blue: Double
}

struct VerificationResult {
    let checksum: String
    let movieSamples: [MovieFrameSample]?

    init(checksum: String, movieSamples: [MovieFrameSample]? = nil) {
        self.checksum = checksum
        self.movieSamples = movieSamples
    }
}

struct BenchmarkResult: Encodable {
    let name: String
    let warmup: Int
    let iterations: Int
    let callsPerIter: Int
    let samplesMs: [Double]
    let medianMs: Double
    let minMs: Double
    let maxMs: Double
    let p25Ms: Double
    let p75Ms: Double
    let iqrMs: Double
    let checksum: String
    let movieSamples: [MovieFrameSample]?
    let sink: UInt64

    enum CodingKeys: String, CodingKey {
        case name
        case warmup
        case iterations
        case callsPerIter = "calls_per_iter"
        case samplesMs = "samples_ms"
        case medianMs = "median_ms"
        case minMs = "min_ms"
        case maxMs = "max_ms"
        case p25Ms = "p25_ms"
        case p75Ms = "p75_ms"
        case iqrMs = "iqr_ms"
        case checksum
        case movieSamples = "movie_samples"
        case sink
    }
}

struct ProfileSummary: Encodable {
    let name: String
    let warmup: Int
    let profileSeconds: Int
    let completedIterations: Int
    let elapsedMs: Double
    let sink: UInt64

    enum CodingKeys: String, CodingKey {
        case name
        case warmup
        case profileSeconds = "profile_seconds"
        case completedIterations = "completed_iterations"
        case elapsedMs = "elapsed_ms"
        case sink
    }
}

enum BenchRunMode {
    case measure(warmup: Int, iterations: Int)
    case profile(warmup: Int, seconds: Int, readyFilePath: String?)
}

enum BenchOutput {
    case measured(BenchmarkResult)
    case profiled(ProfileSummary)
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

func executeBenchmark(
    name: String,
    callsPerIter: Int = 1,
    mode: BenchRunMode,
    prepareIteration: () throws -> URL? = { nil },
    cleanupIteration: (URL?) -> Void = { _ in },
    body: (URL?) throws -> UInt64,
    verify: () async throws -> VerificationResult
) async throws -> BenchOutput {
    let clock = ContinuousClock()
    var sink: UInt64 = 0

    let warmupCount: Int
    switch mode {
    case let .measure(warmup, _), let .profile(warmup, _, _):
        warmupCount = warmup
    }

    for _ in 0 ..< warmupCount {
        let contextURL = try prepareIteration()
        defer { cleanupIteration(contextURL) }
        let value = try autoreleasepool {
            try body(contextURL)
        }
        sink ^= consumeSink(value)
    }

    switch mode {
    case let .measure(warmup, iterations):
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
        let verification = try await verify()
        let sorted = samplesMs.sorted()
        let p25Value = percentile(sorted, fraction: 0.25)
        let p50Value = percentile(sorted, fraction: 0.50)
        let p75Value = percentile(sorted, fraction: 0.75)

        return .measured(
            BenchmarkResult(
                name: name,
                warmup: warmup,
                iterations: iterations,
                callsPerIter: callsPerIter,
                samplesMs: samplesMs,
                medianMs: p50Value,
                minMs: sorted.first ?? 0,
                maxMs: sorted.last ?? 0,
                p25Ms: p25Value,
                p75Ms: p75Value,
                iqrMs: p75Value - p25Value,
                checksum: verification.checksum,
                movieSamples: verification.movieSamples,
                sink: sink
            )
        )

    case let .profile(warmup, seconds, readyFilePath):
        if let readyFilePath {
            let pidData = Data("\(ProcessInfo.processInfo.processIdentifier)\n".utf8)
            try pidData.write(to: URL(fileURLWithPath: readyFilePath), options: .atomic)
        }

        let start = clock.now
        let deadline = start.advanced(by: .seconds(seconds))
        var completedIterations = 0

        repeat {
            let contextURL = try prepareIteration()
            defer { cleanupIteration(contextURL) }
            let value = try autoreleasepool {
                try body(contextURL)
            }
            sink ^= consumeSink(value)
            completedIterations += 1
        } while clock.now < deadline

        return .profiled(
            ProfileSummary(
                name: name,
                warmup: warmup,
                profileSeconds: seconds,
                completedIterations: completedIterations,
                elapsedMs: milliseconds(from: start.duration(to: clock.now)),
                sink: sink
            )
        )
    }
}
