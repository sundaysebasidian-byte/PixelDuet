import Foundation
import Darwin
import IOKit.ps

/// One instance per polling loop, confined to that loop's serial queue. Holds no timer.
final class VitalSampler {
    private let host: host_t
    private let pageBytes: UInt64
    private let total = ProcessInfo.processInfo.physicalMemory
    private var cpuWindow = CPUWindow()

    init() {
        host = mach_host_self()
        var bytes: vm_size_t = 0
        pageBytes = host_page_size(host, &bytes) == KERN_SUCCESS ? UInt64(bytes) : 0
    }

    deinit { mach_port_deallocate(mach_task_self_, host) }

    func reset() { cpuWindow = CPUWindow() }

    func sample() -> VitalSample {
        let now = ProcessInfo.processInfo.systemUptime
        let cpu = cpuWindow.push(cpuTicks(), at: now)
        let used = residentBytes()
        let battery = batteryReading()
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
        let pages = UInt64(vm.active_count) + UInt64(vm.wire_count) + UInt64(vm.compressor_page_count)
        return min(total, pages * pageBytes)
    }

    private func batteryReading() -> BatteryReading {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue()
        else { return .unavailable }
        var incomplete = false
        for source in list as NSArray {
            guard let d = IOPSGetPowerSourceDescription(info, source as CFTypeRef)?.takeUnretainedValue() as? [String: Any],
                  let type = d[kIOPSTypeKey] as? String else { incomplete = true; continue }
            guard type == kIOPSInternalBatteryType else { continue }
            let supply = d[kIOPSPowerSourceStateKey] as? String
            let ac: Bool? = supply == kIOPSACPowerValue ? true : supply == kIOPSBatteryPowerValue ? false : nil
            return .internalCell(current: d[kIOPSCurrentCapacityKey] as? Int, maximum: d[kIOPSMaxCapacityKey] as? Int,
                                 charging: d[kIOPSIsChargingKey] as? Bool ?? false,
                                 charged: d[kIOPSIsChargedKey] as? Bool ?? false, ac: ac)
        }
        return incomplete ? .unavailable : .absent
    }
}
