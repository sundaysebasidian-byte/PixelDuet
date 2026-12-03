#if os(macOS)
import Foundation

/// The sampler is serial and on-demand. Once hidden/asleep, no timer or IOKit poll remains.
private actor SamplingSource {
    private var sampler: VitalSampler?
    private var generation: UInt64 = 0
    private var lastRead = -Double.infinity
    private var last: DisplayVitals?
    func next(session: UInt64) -> DisplayVitals {
        let time = ProcessInfo.processInfo.systemUptime
        if generation != session || sampler == nil {
            generation = session
            sampler = VitalSampler()
            last = nil
            lastRead = -.infinity
        }
        if time - lastRead < 0.65, let last { return last }
        guard let sampler else { return DisplayVitals() }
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
    private let receive: (DisplayVitals) -> Void
    init(receive: @escaping (DisplayVitals) -> Void) { self.receive = receive }
    func set(enabled next: Bool, expanded panel: Bool) {
        guard next != enabled || panel != expanded else { return }
        let wasActive = enabled
        enabled = next
        expanded = panel
        loop?.cancel()
        loop = nil
        guard next else { return }
        if !wasActive { generation &+= 1 }
        let session = generation
        let interval: UInt64 = panel ? 2_000_000_000 : 12_000_000_000
        let source = self.source
        loop = Task { [weak self] in
            while !Task.isCancelled {
                let result = await source.next(session: session)
                guard !Task.isCancelled else { return }
                self?.receive(result)
                do { try await Task.sleep(nanoseconds: interval) } catch { return }
            }
        }
    }
}
#endif
