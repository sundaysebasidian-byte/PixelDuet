import AppKit
import Darwin
import Foundation
import CoreFoundation
import CoreGraphics
import CryptoKit

private func pixelProbeMemory() -> [String:UInt64] {
    var r = task_vm_info_data_t()
    var n = mach_msg_type_number_t(MemoryLayout.size(ofValue:r)/MemoryLayout<integer_t>.size)
    let status = withUnsafeMutablePointer(to:&r) { $0.withMemoryRebound(to:integer_t.self,capacity:Int(n)) {
        task_info(mach_task_self_,task_flavor_t(TASK_VM_INFO),$0,&n)
    } }
    precondition(status == KERN_SUCCESS && r.phys_footprint > 0)
    return ["physicalFootprint":r.phys_footprint,"resident":r.resident_size,
            "internal":r.`internal`,"external":r.external,"compressed":r.compressed,
            "reusable":r.reusable,"device":r.device]
}

// This is an instrumented DIAGNOSTIC only. The previous uninstrumented
// AppLoadProbe-guarded.swift remains byte-identical and scores the original gates.
@MainActor final class LifecycleProbe {
    private let app: NSApplication
    private let desktop: DesktopApp
    private let sampling: DesktopSampling?
    private let defaults: UserDefaults
    private let suite: String
    private let mode: String
    private var observer: NSObjectProtocol?
    private var runLoopObserver: CFRunLoopObserver?
    private var expectedProfile = ""
    private var phase = "", start: Double = 0, startCPU: Double = 0, frames0: UInt64 = 0
    private var deadline = DispatchTime.now(), samples: [[String:UInt64]] = [], actions = 0
    private var anchors: [String:[String:UInt64]] = [:]
    private var results: [String:Any] = [:]
    init(mode: String) {
        let suite = "PixelDuet.Diagnostic." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        defaults.removePersistentDomain(forName:suite)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let before = pixelProbeMemory()
        let desktop = DesktopApp(behaviorDefaults: defaults, pointerLocation: { CGPoint(x:-9000,y:-9000) })
        let after = pixelProbeMemory()
        desktop.stage.scene.setBehavior(.quiet)
        self.mode = mode
        self.suite = suite
        self.defaults = defaults
        self.app = app
        self.desktop = desktop
        if mode == "lifecycle" {
            let sampling = DesktopSampling { [weak desktop] value in desktop?.accept(value) }
            self.sampling = sampling
            desktop.onSamplerState = { [weak sampling] enabled, expanded in
                sampling?.set(enabled:enabled,expanded:expanded)
            }
        } else { self.sampling = nil }
        anchors = ["beforeDesktop":before,"afterDesktop":after]
    }
    private func cpu() -> Double {
        var u = rusage(); precondition(getrusage(RUSAGE_SELF,&u) == 0)
        return Double(u.ru_utime.tv_sec) + Double(u.ru_utime.tv_usec)/1e6
             + Double(u.ru_stime.tv_sec) + Double(u.ru_stime.tv_usec)/1e6
    }
    private func now() -> Double { ProcessInfo.processInfo.systemUptime }
    private var scene: DuetScene { desktop.stage.scene }
    private func profile() -> String {
        guard let surface = desktop.stage.renderSurface as? PixelCanvas,
              scene.pixelSurface === surface, let window = surface.window, window.isVisible,
              let color = window.screen?.colorSpace?.cgColorSpace,
              let profile = color.copyICCData() else { preconditionFailure("PRIMARY_PIXELCANVAS_OR_PROFILE_UNAVAILABLE") }
        let bytes = profile as Data; precondition(!bytes.isEmpty)
        return SHA256.hash(data:bytes).map { String(format:"%02x",Int($0)) }.joined()
    }
    private func profileCheck() { precondition(profile()==expectedProfile,"PRIMARY_PROFILE_CHANGED") }
    private func installLoopObserver() {
        let activities = CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.afterWaiting.rawValue
        let observer = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault,activities,true,0) { _,activity in
            MainActor.assumeIsolated {
                PixelSolverTrace.note(activity == .beforeWaiting ? "main_before_wait" : "main_after_wait")
            }
        }
        precondition(observer != nil); runLoopObserver = observer
        CFRunLoopAddObserver(CFRunLoopGetMain(),observer,CFRunLoopMode.commonModes)
    }
    private func removeLoopObserver() {
        if let observer = runLoopObserver { CFRunLoopRemoveObserver(CFRunLoopGetMain(),observer,CFRunLoopMode.commonModes) }
        runLoopObserver = nil
    }
    private func emit() {
        profileCheck()
        precondition(results.keys.sorted()==["active","quiet"])
        let life = PixelSolverTrace.lifecycleCounts()
        if mode=="lifecycle" {
            precondition(life["desktop_launch"]==1 && life["sampler_enable"]==1 &&
                (life["vitals_delivery"] ?? 0)>=2 && life["updater_start"]==1 &&
                (life["updater_schedule_wake"] ?? 0)>=1,"LIFECYCLE_NOT_EXERCISED")
        } else { precondition(life.isEmpty,"MANUAL_FIXTURE_CHANGED") }
        let record: [String:Any] = ["schema":"pixelduet-solver-diagnostic-v1",
            "mode":mode,"iccSHA256":expectedProfile,"lifecycle":life,
            "lowPowerMode":ProcessInfo.processInfo.isLowPowerModeEnabled,
            "systemReduceMotion":NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            "memoryAnchors":anchors,"phases":results,"diagnosticOnly":true,"updaterNetworkAllowed":false]
        let data = try! JSONSerialization.data(withJSONObject:record,options:[.sortedKeys])
        FileHandle.standardOutput.write(data);FileHandle.standardOutput.write(Data("\n".utf8))
    }
    private func action(_ tick:Int) {
        guard phase=="active", tick%2==0 else { return }
        let i=tick/2
        if i%3==2 { scene.triggerDuo(index:i%4) }
        else { scene.triggerSolo(pet:i%2,index:i%8) }
        actions += 1
    }
    private func openPhase(_ name:String) {
        profileCheck()
        phase=name;samples=[];actions=0
        start=now();startCPU=cpu();frames0=scene.completedFrames;deadline=DispatchTime.now()
        PixelSolverTrace.reset(name)
        action(0)
    }
    private func closePhase() {
        let elapsed=now()-start, used=cpu()-startCPU, frames=scene.completedFrames-frames0
        let trace=PixelSolverTrace.report(phase)
        profileCheck()
        precondition(elapsed>=23.9 && elapsed<25.5 && used>=0 && samples.count==24)
        precondition(phase=="active" ? actions==12 && frames>=24 : actions==0)
        results[phase]=["elapsed":elapsed,"cpuSeconds":used,"completedFrames":frames,"explicitActions":actions,
                        "footprintBytes":samples.map { $0["physicalFootprint"]! },"memorySamples":samples,"trace":trace] as [String:Any]
    }
    private func manualPump(until end:Double) {
        while now()<end {
            PixelSolverTrace.note("manual_pump_call")
            CFRunLoopRunInMode(.defaultMode,min(0.025,max(0,end-now())),false)
        }
    }
    private func manual() {
        precondition(sampling == nil)
        desktop.stage.show(); scene.setEnergySaving(false);scene.setReducedMotion(false)
        anchors["afterShow"]=pixelProbeMemory()
        manualPump(until:now()+4)
        expectedProfile=profile();precondition(scene.completedFrames>0);anchors["afterWarm"]=pixelProbeMemory()
        for name in ["quiet","active"] {
            openPhase(name)
            for tick in 1...24 {
                manualPump(until:start+Double(tick));samples.append(pixelProbeMemory())
                if tick<24 { action(tick) }
            }
            closePhase()
        }
        emit()
        removeLoopObserver()
        desktop.stage.hide();defaults.removePersistentDomain(forName:suite)
    }
    private func lifecycleWarm() {
        precondition(app.isRunning && desktop.stage.visible)
        precondition(!ProcessInfo.processInfo.isLowPowerModeEnabled &&
                     !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,"CONTROLLED_HOST_STATE_CHANGED")
        anchors["afterShow"]=pixelProbeMemory()
        DispatchQueue.main.asyncAfter(deadline:.now()+4) { [weak self] in
            guard let self else { return }
            self.expectedProfile=self.profile();precondition(self.scene.completedFrames>0);self.anchors["afterWarm"]=pixelProbeMemory()
            self.openPhase("quiet");self.scheduleTick(1)
        }
    }
    private func scheduleTick(_ tick:Int) {
        DispatchQueue.main.asyncAfter(deadline:deadline + .seconds(tick)) { [weak self] in
            guard let self else { return }
            self.samples.append(pixelProbeMemory())
            if tick<24 { self.action(tick);self.scheduleTick(tick+1);return }
            self.closePhase()
            if self.phase=="quiet" { self.openPhase("active");self.scheduleTick(1);return }
            self.emit();self.removeLoopObserver()
            self.defaults.removePersistentDomain(forName:self.suite)
            // Real AppKit delegate termination; raw stderr marker is checked.
            self.app.terminate(nil)
        }
    }
    private func lifecycle() {
        precondition(sampling != nil)
        observer=NotificationCenter.default.addObserver(forName:NSApplication.didFinishLaunchingNotification,
            object:app,queue:.main) { [weak self] _ in
                MainActor.assumeIsolated {
                    DispatchQueue.main.async { [weak self] in self?.lifecycleWarm() }
                }
        }
        app.delegate=desktop
        withExtendedLifetime(self) { app.run() }
        preconditionFailure("APP_RUN_RETURNED_WITHOUT_NATIVE_TERMINATION")
    }
    func run() {
        installLoopObserver()
        if mode=="manual" { manual() }
        else { lifecycle() }
    }
}
@main enum PixelSolverDiagnostic {
    @MainActor static func main() {
        let args=CommandLine.arguments
        precondition(args.count==2 && ["manual","lifecycle"].contains(args[1]))
        // Only the unique disposable hosted app bundle; never original product.
        guard let id=Bundle.main.bundleIdentifier,
              id.hasPrefix("com.sebasidian.pixelduet.qa.solver."),
              Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String == "0.1.9",
              UserDefaults.standard.persistentDomain(forName:id)==nil else {
            preconditionFailure("UNISOLATED_QA_BUNDLE")
        }
        // Real updater's normal delayed schedule, but recent-check registration
        // makes it wait 24h instead of performing a network request.
        UserDefaults.standard.register(defaults:[
          "pixelDuet.automaticUpdateChecks":true,"pixelDuet.lastUpdateCheck":Date.now])
        let probe=LifecycleProbe(mode:args[1]);probe.run()
    }
}
