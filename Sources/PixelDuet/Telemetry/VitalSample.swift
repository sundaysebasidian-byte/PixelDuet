import Foundation

enum BatteryState: Equatable { case charging, full, discharging, onAC, notPresent, unknown }

struct VitalSample {
    let cpuPercent: Double?
    /// Active + wired + physical compressor pages. This is an estimate, not memory pressure.
    let memoryUsedBytes: UInt64?
    let memoryTotalBytes: UInt64
    let batteryPercent: Int?
    let batteryState: BatteryState

    var memoryPercent: Double? {
        guard let used = memoryUsedBytes, memoryTotalBytes > 0 else { return nil }
        return min(100, Double(used) * 100 / Double(memoryTotalBytes))
    }
}

struct CPUTicks {
    let user, system, idle, nice: UInt32

    func percent(since old: Self) -> Double? {
        // Each wrapping Mach tick counter must be subtracted before widening.
        let busy = UInt64(user &- old.user) + UInt64(system &- old.system) + UInt64(nice &- old.nice)
        let total = busy + UInt64(idle &- old.idle)
        return total > 0 ? 100 * Double(busy) / Double(total) : nil
    }
}

struct CPUWindow {
    private var last: (ticks: CPUTicks, time: TimeInterval)?
    mutating func push(_ ticks: CPUTicks?, at now: TimeInterval) -> Double? {
        defer { last = ticks.map { ($0, now) } }
        guard let ticks, let last, now > last.time, now - last.time <= 45 else { return nil }
        return ticks.percent(since: last.ticks)
    }
}

struct BatteryReading {
    let percent: Int?
    let state: BatteryState
    static let absent = Self(percent: nil, state: .notPresent)
    static let unavailable = Self(percent: nil, state: .unknown)

    static func internalCell(current: Int?, maximum: Int?, charging: Bool, charged: Bool, ac: Bool?) -> Self {
        let percentage: Int?
        if let current, let maximum, current >= 0, maximum > 0 {
            percentage = Int((100 * min(1, Double(current) / Double(maximum))).rounded())
        } else { percentage = nil }
        let state: BatteryState
        if charging { state = .charging }
        else if ac == false { state = .discharging }
        else if charged || (ac == true && percentage == 100) { state = .full }
        else if ac == true { state = .onAC }
        else { state = .unknown }
        return Self(percent: percentage, state: state)
    }
}
