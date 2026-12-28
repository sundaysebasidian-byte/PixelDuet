import AppKit
import Darwin
import Foundation
import CoreGraphics
import CryptoKit
import SpriteKit

// Standalone native desktop fixture. Same source and fixed workload on each revision.
@main enum AppLoadProbe {
    private struct Reading: Codable {
        let elapsed: Double
        let cpuSeconds: Double
        let cpuPercentOfOneCore: Double
        let footprintBytes: [UInt64]
        let completedFrames: UInt64
        let explicitActions: Int
    }
    private static func cpuSeconds() -> Double {
        var u = rusage()
        precondition(getrusage(RUSAGE_SELF, &u) == 0, "getrusage failed")
        return Double(u.ru_utime.tv_sec) + Double(u.ru_utime.tv_usec) / 1e6
             + Double(u.ru_stime.tv_sec) + Double(u.ru_stime.tv_usec) / 1e6
    }
    private static func physicalFootprint() -> UInt64 {
        var r = task_vm_info_data_t()
        var n = mach_msg_type_number_t(MemoryLayout.size(ofValue: r) / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &r) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n)
        } }
        precondition(status == KERN_SUCCESS && r.phys_footprint > 0, "task footprint unavailable")
        return r.phys_footprint
    }
    @MainActor static func main() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let suite = "PixelDuet.AppLoadProbe." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let desktop = DesktopApp(behaviorDefaults: defaults, pointerLocation: { CGPoint(x: -9000, y: -9000) })
        let scene = desktop.stage.scene
        desktop.stage.show()
        defer { desktop.stage.hide() }
        scene.setBehavior(.quiet)
        scene.setEnergySaving(false)
        scene.setReducedMotion(false)
        func now() -> Double { ProcessInfo.processInfo.systemUptime }
        func pump(until deadline: Double) {
            while now() < deadline { CFRunLoopRunInMode(.defaultMode, min(0.025, max(0, deadline - now())), false) }
        }
        // Warm exactly the same initial native desktop window in every fresh process.
        pump(until: now() + 4)
        precondition(scene.completedFrames > 0, "native view produced no frames")
        // This is a PixelCanvas benchmark, not an accidental SKView benchmark.
        // Read outside timed intervals; no profile hashing in the measurement loop.
        func primaryProfileDigest() -> String {
            guard let surface = desktop.stage.renderSurface as? PixelCanvas,
                  scene.pixelSurface === surface, let window = surface.window, window.isVisible,
                  let color = window.screen?.colorSpace?.cgColorSpace,
                  let profile = color.copyICCData() else {
                preconditionFailure("PRIMARY_PIXELCANVAS_OR_PROFILE_UNAVAILABLE")
            }
            let bytes = profile as Data
            precondition(!bytes.isEmpty, "EMPTY_PRIMARY_PROFILE")
            return SHA256.hash(data: bytes).map { String(format: "%02x", Int($0)) }.joined()
        }
        let expectedProfile = primaryProfileDigest()
        func assertPrimaryProfile(_ phase: String) {
            precondition(primaryProfileDigest() == expectedProfile, "PRIMARY_PROFILE_CHANGED")
            FileHandle.standardError.write(Data(("PIXEL_PRIMARY_PROFILE " + phase + " " + expectedProfile + "\n").utf8))
        }
        assertPrimaryProfile("warm")
        func measure(active: Bool) -> Reading {
            let mode = active ? "active" : "quiet"
            assertPrimaryProfile(mode + "-before")
            PixelCacheTrace.reset()
            let start = now(), cpu0 = cpuSeconds(), frames0 = scene.completedFrames
            var footprints = [UInt64](), actionCount = 0
            let seconds = 24
            for tick in 0..<seconds {
                if active && tick % 2 == 0 {
                    let i = tick / 2
                    if i % 3 == 2 { scene.triggerDuo(index: i % 4) }
                    else { scene.triggerSolo(pet: i % 2, index: i % 8) }
                    actionCount += 1
                }
                pump(until: start + Double(tick + 1))
                footprints.append(physicalFootprint())
            }
            let elapsed = now() - start, used = cpuSeconds() - cpu0
            PixelCacheTrace.report(mode)
            assertPrimaryProfile(mode + "-after")
            precondition(elapsed >= 23.9 && elapsed < 25.5 && used >= 0 && footprints.count == seconds,
                         "incomplete timing sample")
            let frames = scene.completedFrames - frames0
            if active { precondition(actionCount == 12 && frames >= 24, "native actions did not advance frames") }
            else { precondition(actionCount == 0, "quiet phase unexpectedly scheduled actions") }
            return Reading(elapsed: elapsed, cpuSeconds: used, cpuPercentOfOneCore: 100 * used / elapsed,
                           footprintBytes: footprints, completedFrames: frames, explicitActions: actionCount)
        }
        let quiet = measure(active: false)
        let active = measure(active: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        print(String(data: try enc.encode(["quiet": quiet, "active": active]), encoding: .utf8)!)
    }
}

/// QA-only out-of-band attribution, separate instrumented process.
/// Nested wall-clock buckets overlap. Never use these intervals as CPU proof.
@MainActor private enum PixelCacheTraceStorage {
    static var counts: [String: UInt64] = [:]
    static var ns: [String: UInt64] = [:]
    static func reset() { counts.removeAll(keepingCapacity: true); ns.removeAll(keepingCapacity: true) }
}
@MainActor enum PixelCacheTrace {
    static func reset() { PixelCacheTraceStorage.reset() }
    static func begin() -> UInt64 { DispatchTime.now().uptimeNanoseconds }
    static func end(_ key: String, _ start: UInt64) {
        let elapsed = DispatchTime.now().uptimeNanoseconds - start
        PixelCacheTraceStorage.counts[key, default: 0] += 1
        PixelCacheTraceStorage.ns[key, default: 0] += elapsed
    }
    static func note(_ key: String) {
        PixelCacheTraceStorage.counts[key, default: 0] += 1
    }
    static func timed<T>(_ key: String, _ block: () -> T) -> T {
        let start = begin(); defer { end(key, start) }
        return block()
    }
    static func report(_ phase: String) {
        let record: [String: Any] = ["phase": phase, "counts": PixelCacheTraceStorage.counts,
                                     "wallNanoseconds": PixelCacheTraceStorage.ns]
        let bytes = try! JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
        FileHandle.standardError.write(Data("PIXEL_CACHE_TRACE ".utf8))
        FileHandle.standardError.write(bytes)
        FileHandle.standardError.write(Data("\n".utf8))
    }
}
