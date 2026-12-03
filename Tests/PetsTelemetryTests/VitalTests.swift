import XCTest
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
}
