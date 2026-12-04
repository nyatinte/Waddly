import Foundation

private enum BenchmarkID: String, CaseIterable {
    case renderCanvas = "render_canvas"
    case renderCanvas288 = "render_canvas_288"
    case renderCanvasFull = "render_canvas_full"
    case sheetInspect = "sheet_inspect"
    case sheetInspect768 = "sheet_inspect_768"
    case sheetInspect3072 = "sheet_inspect_3072"
    case storageRoundtrip = "storage_roundtrip"
    case storageStage = "storage_stage"
    case storageLoad = "storage_load"
    case storageThumbnails = "storage_thumbnails"
    case shareExport = "share_export"
    case shareSpriteSheetPNG = "share_sprite_sheet_png"
    case shareWriteMovie = "share_write_movie"

    var defaultWarmup: Int {
        switch self {
        case .renderCanvas, .renderCanvas288, .renderCanvasFull:
            3
        case .sheetInspect, .sheetInspect768, .sheetInspect3072, .storageThumbnails:
            2
        case .storageRoundtrip, .storageStage, .storageLoad,
             .shareExport, .shareSpriteSheetPNG, .shareWriteMovie:
            1
        }
    }

    var defaultIterations: Int {
        switch self {
        case .renderCanvas, .renderCanvas288, .renderCanvasFull, .sheetInspect768, .storageThumbnails:
            20
        case .sheetInspect, .sheetInspect3072:
            15
        case .storageLoad:
            10
        case .shareSpriteSheetPNG:
            8
        case .storageStage:
            6
        case .storageRoundtrip, .shareExport, .shareWriteMovie:
            5
        }
    }
}

private struct BenchOptions {
    var fixturePath = "Tests/WaddlyCoreTests/Fixtures/nyatinte-bot-3x3.png"
    var selected: [BenchmarkID] = BenchmarkID.allCases
    var warmupOverride: Int?
    var iterationsOverride: Int?
    var profileSeconds: Int?
    var profileReadyFile: String?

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
                options.iterationsOverride = try parsePositiveInt(arguments, index: index, flag: flag)
            } else if flag == "--profile-seconds" {
                index += 1
                options.profileSeconds = try parsePositiveInt(arguments, index: index, flag: flag)
            } else if flag == "--profile-ready-file" {
                index += 1
                guard index < arguments.count else {
                    throw BenchError.invalidArguments("missing value for --profile-ready-file")
                }
                options.profileReadyFile = arguments[index]
            } else {
                throw BenchError.invalidArguments("unknown flag: \(flag)")
            }
            index += 1
        }
        if options.profileReadyFile != nil, options.profileSeconds == nil {
            throw BenchError.invalidArguments("--profile-ready-file requires --profile-seconds")
        }
        if options.profileSeconds != nil, options.selected.count != 1 {
            throw BenchError.invalidArguments("--profile-seconds requires exactly one --bench target")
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

    private static func parsePositiveInt(_ arguments: [String], index: Int, flag: String) throws -> Int {
        let parsed = try parseNonNegativeInt(arguments, index: index, flag: flag)
        guard parsed > 0 else {
            throw BenchError.invalidArguments("\(flag) must be > 0")
        }
        return parsed
    }
}

@main
struct WaddlyBench {
    static func main() async {
        do {
            let options = try BenchOptions.parse(CommandLine.arguments)
            let inputs = try BenchInputs.load(fixturePath: options.fixturePath)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

            if let profileSeconds = options.profileSeconds, let benchmark = options.selected.first {
                let warmup = options.warmupOverride ?? benchmark.defaultWarmup
                fputs(
                    "Profiling \(benchmark.rawValue) (warmup=\(warmup), seconds=\(profileSeconds))...\n",
                    stderr
                )
                let output = try await run(
                    benchmark,
                    inputs: inputs,
                    mode: .profile(
                        warmup: warmup,
                        seconds: profileSeconds,
                        readyFilePath: options.profileReadyFile
                    )
                )
                guard case let .profiled(summary) = output else {
                    throw BenchError.executionFailed("unexpected measured output in profile mode")
                }
                let jsonData = try encoder.encode(summary)
                guard let jsonString = String(data: jsonData, encoding: .utf8) else {
                    throw BenchError.executionFailed("failed to encode profile JSON as UTF-8")
                }
                print(jsonString)
                return
            }

            var results: [BenchmarkResult] = []
            for benchmark in options.selected {
                let warmup = options.warmupOverride ?? benchmark.defaultWarmup
                let iterations = options.iterationsOverride ?? benchmark.defaultIterations
                fputs("Running \(benchmark.rawValue) (warmup=\(warmup), iterations=\(iterations))...\n", stderr)
                let output = try await run(
                    benchmark,
                    inputs: inputs,
                    mode: .measure(warmup: warmup, iterations: iterations)
                )
                guard case let .measured(result) = output else {
                    throw BenchError.executionFailed("unexpected profiled output in measure mode")
                }
                results.append(result)
            }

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
        mode: BenchRunMode
    ) async throws -> BenchOutput {
        switch benchmark {
        case .renderCanvas:
            try await runRenderCanvasBench(inputs: inputs, mode: mode)
        case .renderCanvas288:
            try await runRenderCanvas288Bench(inputs: inputs, mode: mode)
        case .renderCanvasFull:
            try await runRenderCanvasFullBench(inputs: inputs, mode: mode)
        case .sheetInspect:
            try await runSheetInspectBench(inputs: inputs, mode: mode)
        case .sheetInspect768:
            try await runSheetInspect768Bench(inputs: inputs, mode: mode)
        case .sheetInspect3072:
            try await runSheetInspect3072Bench(inputs: inputs, mode: mode)
        case .storageRoundtrip:
            try await runStorageRoundtripBench(inputs: inputs, mode: mode)
        case .storageStage:
            try await runStorageStageBench(inputs: inputs, mode: mode)
        case .storageLoad:
            try await runStorageLoadBench(inputs: inputs, mode: mode)
        case .storageThumbnails:
            try await runStorageThumbnailsBench(inputs: inputs, mode: mode)
        case .shareExport:
            try await runShareExportBench(inputs: inputs, mode: mode)
        case .shareSpriteSheetPNG:
            try await runShareSpriteSheetPNGBench(inputs: inputs, mode: mode)
        case .shareWriteMovie:
            try await runShareWriteMovieBench(inputs: inputs, mode: mode)
        }
    }
}
