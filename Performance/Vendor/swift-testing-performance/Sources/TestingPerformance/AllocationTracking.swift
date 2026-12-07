// AllocationTracking.swift
// TestingPerformance
//
// Memory allocation tracking for performance tests

@_exported import MemoryAllocation

extension TestingPerformance {
    /// Memory allocation statistics
    ///
    /// Type alias to `MemoryAllocation.AllocationStats` for convenience.
    public typealias AllocationStats = MemoryAllocation.AllocationStats

    /// Capture current allocation statistics
    ///
    /// Delegates to `MemoryAllocation.AllocationStats.capture()`.
    static func captureAllocationStats() -> AllocationStats {
        return AllocationStats.capture()
    }
}
