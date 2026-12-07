import Darwin
import Synchronization

/// Sampled live malloc statistics and deltas from `malloc_zone_statistics` (`blocks_in_use`, `size_in_use`).
public struct AllocationStats: Sendable, Equatable {
    public let allocations: Int
    public let deallocations: Int
    public let bytesAllocated: Int

    public static func capture() -> AllocationStats {
        var stats = malloc_statistics_t()
        malloc_zone_statistics(nil, &stats)
        return AllocationStats(
            allocations: Int(clamping: stats.blocks_in_use),
            deallocations: 0,
            bytesAllocated: Int(clamping: stats.size_in_use)
        )
    }

    func delta(from baseline: AllocationStats) -> AllocationStats {
        let blockDelta = allocations - baseline.allocations
        let byteDelta = bytesAllocated - baseline.bytesAllocated
        return AllocationStats(
            allocations: max(0, blockDelta),
            deallocations: max(0, -blockDelta),
            bytesAllocated: byteDelta
        )
    }
}

public enum AllocationTracker {
    public static func measure<T>(
        _ operation: () async throws -> T
    ) async rethrows -> (result: T, stats: AllocationStats) {
        let before = AllocationStats.capture()
        let result = try await operation()
        let after = AllocationStats.capture()
        return (result, after.delta(from: before))
    }
}

public final class LeakDetector: Sendable {
    private let baseline: AllocationStats
    private let lastDelta: Mutex<(allocations: Int, bytes: Int)?>

    public init() {
        baseline = AllocationStats.capture()
        lastDelta = Mutex(nil)
    }

    public var netAllocations: Int {
        lastDelta.withLock { $0?.allocations } ?? currentDelta().allocations
    }

    public var netBytes: Int {
        lastDelta.withLock { $0?.bytes } ?? currentDelta().bytes
    }

    public func hasLeaks() -> Bool {
        let delta = currentDelta()
        lastDelta.withLock { $0 = delta }
        return delta.allocations > 0 || delta.bytes > 0
    }

    private func currentDelta() -> (allocations: Int, bytes: Int) {
        let current = AllocationStats.capture()
        return (
            allocations: current.allocations - baseline.allocations,
            bytes: current.bytesAllocated - baseline.bytesAllocated
        )
    }
}

public final class PeakMemoryTracker: Sendable {
    private let baseline: Int
    private let storage: Mutex<Int>

    public init() {
        let baseline = AllocationStats.capture().bytesAllocated
        self.baseline = baseline
        storage = Mutex(baseline)
    }

    public func sample() {
        let current = AllocationStats.capture().bytesAllocated
        storage.withLock { peak in
            if current > peak {
                peak = current
            }
        }
    }

    public var peakBytes: Int {
        storage.withLock { max(0, $0 - baseline) }
    }
}
