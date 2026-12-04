import AppKit
import SpriteKit
import Darwin

@main enum NativeSoak {
    @MainActor static func main() {
        setbuf(stdout,nil)
        let sys = NSApplication.shared
        sys.setActivationPolicy(.accessory)
        let suite = "PixelDuet.NativeSoak." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        let desktop = DesktopApp(behaviorDefaults:defaults, pointerLocation:{ CGPoint(x:-9000,y:-9000) })
        let stage = desktop.stage
        let scene = stage.scene
        let duration = Double(CommandLine.arguments.dropFirst().first ?? "100") ?? 100
        let start = ProcessInfo.processInfo.systemUptime
        func now() -> TimeInterval { ProcessInfo.processInfo.systemUptime }
        func emit(_ s:String) { print(String(format:"%6.2f",now()-start),s) }
        func mouse(_ type:NSEvent.EventType,_ window:NSWindow,_ point:CGPoint) {
            let e = NSEvent.mouseEvent(with:type,location:window.convertPoint(fromScreen:point),
                modifierFlags:[],timestamp:now(),windowNumber:window.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
            window.sendEvent(e)
        }
        var crossed = 0, lost = 0, motions = 0, waits = 0, previous: CGFloat?
        var staleRun = 0, staleWorst = 0, count = 0
        var clicks = 0
        desktop.stage.onClick = { pet in clicks += 1; scene.triggerSolo(pet:pet,index:8) }
        desktop.stage.show()
        let canvas = scene.view!.window!
        let screen = canvas.screen!.visibleFrame
        let offsetX = CommandLine.arguments.contains("--right-stage")
            ? screen.maxX - canvas.frame.width - 24 : screen.minX + 24
        canvas.setFrameOrigin(CGPoint(x: offsetX, y: screen.minY + 17))
        stage.syncHitPanels()
        scene.setBehavior(.playful)
        var starts = 0, restored = 0, previousView = scene.view
        var transitions = 0, maxFrameGap = 0.0, lastActiveTime = now()
        var previousCompleted = scene.completedFrames, lastWarning = now()
        var minFootprint = UInt64.max, maxFootprint: UInt64 = 0
        let args = CommandLine.arguments
        let noInteractions = args.contains("--ambient-only")
        let explicitSaving = args.contains("--cycle-power")
        func peakMemory() -> UInt64 {
            var info = task_vm_info_data_t()
            var n = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
            let result = withUnsafeMutablePointer(to:&info) { $0.withMemoryRebound(to:integer_t.self, capacity:Int(n)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n)
            } }
            return result == KERN_SUCCESS ? info.phys_footprint : 0
        }
        minFootprint = peakMemory()
        let timer = Timer(timeInterval:0.15,repeats:true) { timer in
            MainActor.assumeIsolated {
                if previousView !== scene.view { restored += 1; previousView = scene.view }
                guard scene.view!.isPaused == false else {
                    if now() - lastActiveTime > 11 && now() - lastWarning > 3 && !explicitSaving {
                        lastWarning = now()
                        emit("warning: no rendering burst in \(now() - lastActiveTime)s; awaitingFrame=\(scene.awaitingFrames)")
                    }
                    waits += 1
                    if (waits % 60) == 1 { emit("rest sample") }
                    return
                }
                guard stage.visible else { return }
                let stop = now()
                if scene.completedFrames != previousCompleted {
                    if stop - lastActiveTime >= 0.20 {
                        starts += 1
                        maxFrameGap = max(maxFrameGap, stop - lastActiveTime)
                    }
                    previousCompleted = scene.completedFrames
                    lastActiveTime = stop
                } else if stop - lastActiveTime > 1.8 && stop - lastWarning > 3 {
                    lastWarning = stop
                    emit("warning: requested frame not delivered in \(stop - lastActiveTime)s")
                }
                let mem = peakMemory()
                if mem > 0 { minFootprint = min(minFootprint, mem); maxFootprint = max(maxFootprint, mem) }
                let rect = stage.anchor(for:0)
                let pos = scene.children[0].position
                let center = CGPoint(x:rect.midX,y:rect.midY)
                let target = NSApp.windows.first { $0.frame == rect }
                if let target {
                    if NSWindow.windowNumber(at:center,belowWindowWithWindowNumber:0) != target.windowNumber {
                        lost += 1
                        if lost < 9 { emit("hit lost pos=\(pos), frame=\(rect)") }
                    }
                }
                if let previous, previous != pos.x { motions += 1; staleRun = 0 } else { staleRun += 1; staleWorst = max(staleWorst,staleRun) }
                previous = pos.x; count += 1
                if count % 75 == 0 { emit("state frames=\(count) moving=\(motions) idle samples=\(waits) hit lost=\(lost)") }
            }
        }
        RunLoop.main.add(timer,forMode:.common)
        var next: TimeInterval = now()+8
        while now()-start < duration {
            let before = now()
            CFRunLoopRunInMode(.defaultMode,0.07,false)
            if now()-before >= 0.55 { emit("main loop delay \(now()-before)") }
            if !noInteractions && now() >= next {
                next += 9
                crossed += 1
                if crossed % 3 == 0 {
                    _ = desktop.perform(NSSelectorFromString("screensSleep"))
                    _ = desktop.perform(NSSelectorFromString("macSleep"))
                    _ = desktop.perform(NSSelectorFromString("macWake"))
                    _ = desktop.perform(NSSelectorFromString("screensWake"))
                    _ = desktop.perform(NSSelectorFromString("activeSpaceChanged"))
                    transitions += 1
                    if explicitSaving { scene.setEnergySaving((transitions % 2) == 1) }
                }
                if crossed % 3 == 1 {
                    let menu = NSMenu()
                    desktop.menuNeedsUpdate(menu)
                    let item = menu.items.first { $0.action == NSSelectorFromString("randomDuet") }!
                    menu.performActionForItem(at:menu.index(of:item))
                }
                if crossed % 3 == 2 {
                    let rect = stage.anchor(for:0)
                    if let window = NSApp.windows.first(where:{$0.isVisible && $0.frame == rect}) {
                        let center = CGPoint(x:rect.midX,y:rect.midY)
                        mouse(.leftMouseDown,window,center); mouse(.leftMouseUp,window,center)
                    }
                }
            }
        }
        timer.invalidate()
        stage.hide()
        defaults.removePersistentDomain(forName:suite)
        emit("done: updates=\(count) moving=\(motions) idle=\(waits) mismatch=\(lost) clicks=\(clicks) interactions=\(crossed) max stationary burst=\(staleWorst) bursts=\(starts) estimated max gap=\(maxFrameGap)s replaced view=\(restored) memory MiB=\(minFootprint/1_048_576)…\(maxFootprint/1_048_576)")
        precondition(count > 0 && motions > 0 && waits > 0 && lost == 0)
    }
}
