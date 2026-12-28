#if os(macOS)
import Foundation

/// The sampler is serial and on-demand. Once hidden/asleep, no timer or IOKit poll remains.
private actor SamplingSource {
    private var sampler: VitalSampler?
    private var generation: UInt64 = 0
    private var lastRead = -Double.infinity
    private var last: DisplayVitals?
    func next(session: UInt64) -> DisplayVitals? {
        guard !Task.isCancelled else { return nil }
        let time = ProcessInfo.processInfo.systemUptime
        if generation != session || sampler == nil {
            generation = session
            sampler = VitalSampler()
            last = nil
            lastRead = -.infinity
        }
        if time - lastRead < 0.65, let last { return last }
        guard let sampler else { return nil }
        let sample = sampler.sample()
        let caption: String?
        switch sample.batteryState {
        case .notPresent: caption = DuetCopy.pick("No battery", "无电池")
        default: caption = nil
        }
        let result = DisplayVitals(cpu: sample.cpuPercent, memory: sample.memoryPercent,
                                  battery: sample.batteryPercent.map(Double.init), batteryCaption: caption,
                                  onBatteryPower: sample.batteryState == .discharging)
        last = result
        lastRead = time
        return result
    }
}

@MainActor final class DesktopSampling {
    private let source = SamplingSource()
    private var loop: Task<Void, Never>?
    private var enabled = false
    private var expanded = false
    private var generation: UInt64 = 0
    private var hasCPUReading = false
    private let receive: (DisplayVitals) -> Void
    init(receive: @escaping (DisplayVitals) -> Void) { self.receive = receive }
    deinit { loop?.cancel() }

    func set(enabled next: Bool, expanded panel: Bool) {
        PixelSolverTrace.lifecycle(next ? (panel ? "sampler_expand" : "sampler_enable") : "sampler_disable")
        guard next != enabled || panel != expanded else { return }
        let wasActive = enabled
        enabled = next
        expanded = panel
        loop?.cancel()
        loop = nil
        guard next else { hasCPUReading = false; return }
        if !wasActive { generation &+= 1 }
        let deferOnCollapse = wasActive && !panel && hasCPUReading
        let session = generation
        let interval: Duration = panel ? .seconds(2) : .seconds(12)
        let source = self.source
        loop = Task { [weak self] in
            // Closing the card does not need another read or rendering callback.
            if deferOnCollapse {
                do { try await Task.sleep(for: interval, tolerance: .seconds(1)) }
                catch { return }
            }
            var first = true
            while !Task.isCancelled {
                guard let result = await source.next(session: session), !Task.isCancelled else { return }
                if result.cpu != nil { self?.hasCPUReading = true }
                self?.receive(result)
                // The first Mach sample establishes a baseline. Do not leave CPU blank
                // until the full 12-second background interval; allow normal polls to coalesce.
                let warming = first && result.cpu == nil
                first = false
                do { try await Task.sleep(for: warming ? .milliseconds(800) : interval,
                                          tolerance: panel || warming ? .milliseconds(100) : .seconds(1)) }
                catch { return }
            }
        }
    }
}
#endif
