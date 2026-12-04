import Foundation

private enum BenchmarkID: String, CaseIterable {
    case renderCanvas = "render_canvas"
    case sheetInspect = "sheet_inspect"
    case storageRoundtrip = "storage_roundtrip"
    case shareExport = "share_export"

    var defaultWarmup: Int {
        switch self {
        case .renderCanvas: 3
        case .sheetInspect: 2
        case .storageRoundtrip: 1
        case .shareExport: 1
        }
    }

    var defaultIterations: Int {
        switch self {
        case .renderCanvas: 20
        case .sheetInspect: 15
        case .storageRoundtrip: 5
        case .shareExport: 5
        }
    }
}

private struct BenchOptions {
    var fixturePath = "Tests/WaddlyCoreTests/Fixtures/nyatinte-bot-3x3.png"
    var selected: [BenchmarkID] = BenchmarkID.allCases
    var warmupOverride: Int?
    var iterationsOverride: Int?

    static func parse(_ arguments: [String]) throws -> BenchOptions {
        var options = BenchOptions()
        var index = 1
        while index < arguments.count {
            let flag = arguments[index]
            if flag == "--fixture" {
                index += 1
                guard index < arguments.count else {
                    throw BenchError.invalidArguments("missing value for --fixture")
                }
                options.fixturePath = arguments[index]
            } else if flag == "--bench" {
                index += 1
                guard index < arguments.count else {
                    throw BenchError.invalidArguments("missing value for --bench")
                }
                options.selected = try parseBenchList(arguments[index])
            } else if flag == "--warmup" {
                index += 1
                options.warmupOverride = try parseNonNegativeInt(arguments, index: index, flag: flag)
            } else if flag == "--iterations" {
                index += 1
                let parsed = try parseNonNegativeInt(arguments, index: index, flag: flag)
                guard parsed > 0 else {
                    throw BenchError.invalidArguments("--iterations must be > 0")
                }
                options.iterationsOverride = parsed
            } else {
                throw BenchError.invalidArguments("unknown flag: \(flag)")
            }
            index += 1
        }
        return options
    }

    private static func parseBenchList(_ raw: String) throws -> [BenchmarkID] {
        let parts = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard !parts.isEmpty else {
            throw BenchError.invalidArguments("--bench must not be empty")
        }
        return try parts.map { token in
            guard let benchmarkID = BenchmarkID(rawValue: token) else {
                throw BenchError.invalidArguments("unknown benchmark: \(token)")
            }
            return benchmarkID
        }
    }

    private static func parseNonNegativeInt(_ arguments: [String], index: Int, flag: String) throws -> Int {
        guard index < arguments.count, let value = Int(arguments[index]), value >= 0 else {
            throw BenchError.invalidArguments("invalid integer for \(flag)")
        }
        return value
    }
}

@main
struct WaddlyBench {
    static func main() async {
        do {
            let options = try BenchOptions.parse(CommandLine.arguments)
            let inputs = try BenchInputs.load(fixturePath: options.fixturePath)
            var results: [BenchmarkResult] = []

            for benchmark in options.selected {
                let warmup = options.warmupOverride ?? benchmark.defaultWarmup
                let iterations = options.iterationsOverride ?? benchmark.defaultIterations
                fputs("Running \(benchmark.rawValue) (warmup=\(warmup), iterations=\(iterations))...\n", stderr)
                let result = try await run(
                    benchmark,
                    inputs: inputs,
                    warmup: warmup,
                    iterations: iterations
                )
                results.append(result)
            }

            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let jsonData = try encoder.encode(BenchmarkReport(benchmarks: results))
            guard let jsonString = String(data: jsonData, encoding: .utf8) else {
                throw BenchError.executionFailed("failed to encode JSON report as UTF-8")
            }
            print(jsonString)
        } catch {
            fputs("waddly-bench error: \(error)\n", stderr)
            exit(1)
        }
    }

    private static func run(
        _ benchmark: BenchmarkID,
        inputs: BenchInputs,
        warmup: Int,
        iterations: Int
    ) async throws -> BenchmarkResult {
        switch benchmark {
        case .renderCanvas:
            try await runRenderCanvasBench(inputs: inputs, warmup: warmup, iterations: iterations)
        case .sheetInspect:
            try await runSheetInspectBench(inputs: inputs, warmup: warmup, iterations: iterations)
        case .storageRoundtrip:
            try await runStorageRoundtripBench(inputs: inputs, warmup: warmup, iterations: iterations)
        case .shareExport:
            try await runShareExportBench(inputs: inputs, warmup: warmup, iterations: iterations)
        }
    }
}
