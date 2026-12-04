import XCTest
import IOKit.ps
@testable import PixelDuet

final class VitalTests: XCTestCase {
    func testCPUWindowKeepsWrappingDeltasAndResets() {
        var w = CPUWindow()
        let a = CPUTicks(user: .max - 1, system: 12, idle: 4, nice: 0)
        let b = CPUTicks(user: 2, system: 14, idle: 8, nice: 0)
        XCTAssertNil(w.push(a, at: 1))
        XCTAssertEqual(w.push(b, at: 3), 60)
        XCTAssertNil(w.push(b, at: 4))
        XCTAssertNil(w.push(a, at: 100))
        XCTAssertNil(w.push(nil, at: 101))
        XCTAssertNil(w.push(a, at: 102))
    }

    func testBatteryPresenceAndNormalizedUnits() {
        XCTAssertNil(BatteryReading.unavailable.percent)
        XCTAssertNotEqual(BatteryReading.absent.state, BatteryReading.unavailable.state)
        let b = BatteryReading.internalCell(current: 68, maximum: 80, charging: false, charged: false, ac: true)
        XCTAssertEqual(b.percent, 85)
        XCTAssertEqual(b.state, .onAC)
        let bad = BatteryReading.internalCell(current: 68, maximum: 0, charging: true, charged: false, ac: true)
        XCTAssertNil(bad.percent)
        XCTAssertEqual(bad.state, .charging)
    }

    func testMemoryEstimateIsUnavailableOrNormalized() {
        let desktop = VitalSample(cpuPercent: nil, memoryUsedBytes: 7, memoryTotalBytes: 10,
                                  batteryPercent: nil, batteryState: .notPresent)
        XCTAssertEqual(desktop.memoryPercent, 70)
        let missing = VitalSample(cpuPercent: nil, memoryUsedBytes: nil, memoryTotalBytes: 0,
                                  batteryPercent: nil, batteryState: .unknown)
        XCTAssertNil(missing.memoryPercent)
    }

    func testFileCacheIsNotAppMemoryAndCompressorIsPhysical() {
        // Anonymous counts include active and inactive apps, not file-backed caches.
        XCTAssertEqual(usedMemoryBytes(anonymous: 60, purgeable: 10, wired: 20, compressed: 5,
                                       pageSize: 16_384, total: 100 * 16_384), 75 * 16_384)
        XCTAssertEqual(usedMemoryBytes(anonymous: 3, purgeable: 8, wired: 2, compressed: 1,
                                       pageSize: 4_096, total: 16 * 4_096), 3 * 4_096)
        XCTAssertNil(usedMemoryBytes(anonymous: 1, purgeable: 0, wired: 0, compressed: 0, pageSize: 0, total: 0))
    }

    func testBatterySlotAndUPSDoNotMasqueradeAsInternalBattery() {
        let absent: [String: Any] = [kIOPSTypeKey: kIOPSInternalBatteryType, kIOPSIsPresentKey: false]
        let ups: [String: Any] = [kIOPSTypeKey: kIOPSUPSType]
        let real: [String: Any] = [kIOPSTypeKey: kIOPSInternalBatteryType, kIOPSIsPresentKey: true,
                                   kIOPSCurrentCapacityKey: 43, kIOPSMaxCapacityKey: 100,
                                   kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue]
        XCTAssertEqual(VitalSampler.selectBattery([absent, ups]).state, .notPresent)
        XCTAssertEqual(VitalSampler.selectBattery([nil, ups]).state, .unknown)
        let b = VitalSampler.selectBattery([absent, ups, real])
        XCTAssertEqual(b.state, .discharging); XCTAssertEqual(b.percent, 43)
    }

    func testBatteryDoesNotFabricateFullOrIgnoreUnplugging() {
        let read = BatteryReading.internalCell
        XCTAssertNil(read(130, 100, false, false, true).percent)
        XCTAssertEqual(read(100, 100, false, false, true).state, .onAC)
        XCTAssertEqual(read(96, 100, false, true, true).state, .full)
        XCTAssertEqual(read(96, 100, true, true, false).state, .discharging)
        XCTAssertEqual(read(nil, nil, false, true, nil).state, .unknown)
    }
    func testOneFailedCPUReadKeepsTheBaseline() {
        var window = CPUWindow()
        XCTAssertNil(window.push(.init(user: .max - 1, system: 12, idle: 4, nice: 0), at: 1))
        XCTAssertNil(window.push(nil, at: 3))
        XCTAssertEqual(window.push(.init(user: 2, system: 14, idle: 8, nice: 0), at: 5), 60)
        XCTAssertNil(window.push(nil, at: 60))
        XCTAssertNil(window.push(.init(user: 9, system: 14, idle: 9, nice: 0), at: 61), "stale after 45 s")
    }
    func testCPUCounterResetDoesNotLookLikeARealWrap() {
        var window = CPUWindow()
        XCTAssertNil(window.push(.init(user: 50, system: 30, idle: 200, nice: 0), at: 100))
        XCTAssertNil(window.push(.init(user: 2, system: 3, idle: 4, nice: 0), at: 102))
        XCTAssertEqual(window.push(.init(user: 3, system: 3, idle: 7, nice: 0), at: 104), 25)
    }

    func testStalledCPUTicksDoNotExtendTheComparisonWindow() {
        var window = CPUWindow()
        let frozen = CPUTicks(user: 50, system: 30, idle: 200, nice: 0)
        XCTAssertNil(window.push(frozen, at: 100))
        XCTAssertNil(window.push(frozen, at: 126))
        XCTAssertNil(window.push(.init(user: 51, system: 30, idle: 203, nice: 0), at: 146))
        XCTAssertEqual(window.push(.init(user: 52, system: 30, idle: 206, nice: 0), at: 148), 25)
    }

    func testCompleteBatteryTakesPriorityOverIncompleteDescription() {
        let partial: [String: Any] = [kIOPSTypeKey: kIOPSInternalBatteryType, kIOPSIsPresentKey: true,
                                      kIOPSPowerSourceStateKey: kIOPSACPowerValue]
        let full = partial.merging([kIOPSCurrentCapacityKey: 77, kIOPSMaxCapacityKey: 100,
                                    kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue]) { _, new in new }
        XCTAssertEqual(VitalSampler.selectBattery([partial, full]).percent, 77)
        XCTAssertEqual(VitalSampler.selectBattery([partial, full]).state, .discharging)
        XCTAssertEqual(VitalSampler.selectBattery([partial]).state, .onAC)
    }

    func testBooleanCapacityIsUnavailableNotOnePercent() {
        let malformed: [String: Any] = [kIOPSTypeKey: kIOPSInternalBatteryType,
                                        kIOPSCurrentCapacityKey: NSNumber(value: true), kIOPSMaxCapacityKey: 100,
                                        kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue]
        XCTAssertNil(VitalSampler.selectBattery([malformed]).percent)
        XCTAssertEqual(VitalSampler.selectBattery([malformed]).state, .discharging)
    }
}
