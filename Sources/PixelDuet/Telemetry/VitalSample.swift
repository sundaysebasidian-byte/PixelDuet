import Foundation

enum BatteryState: Equatable { case charging, full, discharging, onAC, notPresent, unknown }

struct VitalSample {
    let cpuPercent: Double?
    /// Non-purgeable anonymous memory + wired memory + physical compressor storage. This is an estimate, not memory pressure.
    let memoryUsedBytes: UInt64?
    let memoryTotalBytes: UInt64
    let batteryPercent: Int?
    let batteryState: BatteryState

    var memoryPercent: Double? {
        guard let used = memoryUsedBytes, memoryTotalBytes > 0 else { return nil }
        return min(100, Double(used) * 100 / Double(memoryTotalBytes))
    }
}

struct CPUTicks: Equatable {
    let user, system, idle, nice: UInt32

    func percent(since old: Self) -> Double? {
        // Each wrapping Mach tick counter must be subtracted before widening.
        let busy = UInt64(user &- old.user) + UInt64(system &- old.system) + UInt64(nice &- old.nice)
        let total = busy + UInt64(idle &- old.idle)
        // Genuine counter wrapping yields small unsigned deltas. Billions of ticks over
        // a sampling window instead indicate the counters went backwards/reset.
        guard (1...UInt64(UInt32.max / 2)).contains(total) else { return nil }
        return 100 * Double(busy) / Double(total)
    }
}

struct CPUWindow {
    private var last: (ticks: CPUTicks, time: TimeInterval)?
    mutating func push(_ ticks: CPUTicks?, at now: TimeInterval) -> Double? {
        // A failed host_statistics read keeps the baseline; the 45 s limit still expires it.
        guard let ticks else { return nil }
        let previous = last
        last = (ticks, now)
        guard let previous, now > previous.time, now - previous.time <= 45 else { return nil }
        if ticks == previous.ticks {
            // A no-progress reading must not make an old baseline look more recent.
            last = previous
            return nil
        }
        return ticks.percent(since: previous.ticks)
    }
}

/// Matches the physical categories of Memory Used, not all resident file caches or pressure.
func usedMemoryBytes(anonymous: UInt32, purgeable: UInt32, wired: UInt32, compressed: UInt32,
                     pageSize: UInt64, total: UInt64) -> UInt64? {
    guard pageSize > 0, total > 0 else { return nil }
    let app = UInt64(anonymous - min(anonymous, purgeable))
    return min(total / pageSize, app + UInt64(wired) + UInt64(compressed)) * pageSize
}

struct BatteryReading {
    let percent: Int?
    let state: BatteryState
    static let absent = Self(percent: nil, state: .notPresent)
    static let unavailable = Self(percent: nil, state: .unknown)

    static func internalCell(current: Int?, maximum: Int?, charging: Bool, charged: Bool, ac: Bool?) -> Self {
        let percentage: Int?
        if let current, let maximum, current >= 0, maximum > 0, current <= maximum {
            percentage = Int((100 * Double(current) / Double(maximum)).rounded())
        } else { percentage = nil }
        let state: BatteryState
        if ac == false { state = .discharging }
        else if charging { state = .charging }
        else if ac == true && charged { state = .full }
        else if ac == true { state = .onAC }
        else { state = .unknown }
        return Self(percent: percentage, state: state)
    }
}
