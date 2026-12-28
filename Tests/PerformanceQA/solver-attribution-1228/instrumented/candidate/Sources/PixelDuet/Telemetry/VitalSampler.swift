import Foundation
import notify
import Darwin
import IOKit.ps

/// One instance per polling loop, confined to that loop's serial queue. Holds no timer.
final class VitalSampler {
    private let host: host_t
    private let pageBytes: UInt64
    private let total = ProcessInfo.processInfo.physicalMemory
    private var cpuWindow = CPUWindow()

    private var batteryToken: Int32 = -1
    private var cachedBattery: BatteryReading?
    private var batteryTime = -Double.infinity

    init() {
        host = mach_host_self()
        var token: Int32 = -1
        // Includes charge-percentage updates without running a callback or waking the sampler.
        if notify_register_check(kIOPSNotifyTimeRemaining, &token) == NOTIFY_STATUS_OK { batteryToken = token }
        var bytes: vm_size_t = 0
        pageBytes = host_page_size(host, &bytes) == KERN_SUCCESS ? UInt64(bytes) : 0
    }

    deinit {
        mach_port_deallocate(mach_task_self_, host)
        if batteryToken >= 0 { notify_cancel(batteryToken) }
    }

    func sample() -> VitalSample {
        let probeToken = PixelSamplerTrace.shared.begin(); defer { PixelSamplerTrace.shared.end(probeToken) }
        let now = ProcessInfo.processInfo.systemUptime
        let cpu = cpuWindow.push(cpuTicks(), at: now)
        let used = residentBytes()
        let battery = batteryReading(at: now)
        return VitalSample(cpuPercent: cpu, memoryUsedBytes: used, memoryTotalBytes: total,
                           batteryPercent: battery.percent, batteryState: battery.state)
    }

    private func cpuTicks() -> CPUTicks? {
        var load = host_cpu_load_info_data_t()
        let capacity = MemoryLayout.size(ofValue: load) / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(capacity)
        let result = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS, count == capacity else { return nil }
        let t = load.cpu_ticks
        return CPUTicks(user: t.0, system: t.1, idle: t.2, nice: t.3)
    }

    private func residentBytes() -> UInt64? {
        guard pageBytes > 0, total > 0 else { return nil }
        var vm = vm_statistics64_data_t()
        let capacity = MemoryLayout.size(ofValue: vm) / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(capacity)
        let result = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS, count == capacity else { return nil }
        return usedMemoryBytes(anonymous: vm.internal_page_count, purgeable: vm.purgeable_count,
                               wired: vm.wire_count, compressed: vm.compressor_page_count,
                               pageSize: pageBytes, total: total)
    }

    private func batteryReading(at now: TimeInterval) -> BatteryReading {
        // Charge/AC changes invalidate at the next sample (2 s with the panel open).
        // Keep a 12-second cache limit even if powerd emits no notification.
        // Without a notify token, the time limit alone still spares an IOKit read every poll.
        var changed: Int32 = 0
        let quiet = batteryToken < 0 || (notify_check(batteryToken, &changed) == NOTIFY_STATUS_OK && changed == 0)
        if quiet, now - batteryTime < 12, let cachedBattery { return cachedBattery }
        let value = Self.readBattery()
        cachedBattery = value.state == .unknown ? nil : value
        batteryTime = now
        return value
    }

    private static func readBattery() -> BatteryReading {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue()
        else { return .unavailable }
        return selectBattery((list as NSArray).lazy.map { source in
            IOPSGetPowerSourceDescription(info, source as CFTypeRef)?.takeUnretainedValue() as? [String: Any]
        })
    }

    static func selectBattery<S: Sequence>(_ sources: S) -> BatteryReading where S.Element == [String: Any]? {
        var incomplete = false
        var fallback: BatteryReading?
        for description in sources {
            guard let d = description, let type = d[kIOPSTypeKey] as? String else { incomplete = true; continue }
            guard type == kIOPSInternalBatteryType, d[kIOPSIsPresentKey] as? Bool != false else { continue }
            let supply = d[kIOPSPowerSourceStateKey] as? String
            let ac: Bool? = supply == kIOPSACPowerValue ? true : supply == kIOPSBatteryPowerValue ? false : nil
            let reading = BatteryReading.internalCell(current: integerCapacity(d[kIOPSCurrentCapacityKey]),
                                                      maximum: integerCapacity(d[kIOPSMaxCapacityKey]),
                                                      charging: d[kIOPSIsChargingKey] as? Bool ?? false,
                                                      charged: d[kIOPSIsChargedKey] as? Bool ?? false, ac: ac)
            if reading.percent != nil, reading.state != .unknown { return reading }
            if fallback == nil || (fallback?.percent == nil && reading.percent != nil) { fallback = reading }
        }
        return fallback ?? (incomplete ? .unavailable : .absent)
    }

    private static func integerCapacity(_ value: Any?) -> Int? {
        // Swift bridges CFBoolean true to 1. IOPS capacity requires a numeric CFNumber.
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number as? Int
    }
}
