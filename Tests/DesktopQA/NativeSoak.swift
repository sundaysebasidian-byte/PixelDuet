import AppKit
import SpriteKit
import Darwin
import CryptoKit

@main enum NativeSoak {
    /// Capture only the test window. Hash decoded pixels, not PNG timestamps/metadata.
    private nonisolated static func capture(_ window: Int) -> SHA256.Digest? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("duet-soak-\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: url) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-o", "-l", String(window), url.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run(); process.waitUntilExit() } catch { return nil }
        guard process.terminationStatus == 0, let data = try? Data(contentsOf: url),
              let image = NSBitmapImageRep(data: data), let bytes = image.bitmapData else { return nil }
        return SHA256.hash(data: Data(bytes: bytes, count: image.bytesPerRow * image.pixelsHigh))
    }

    private enum HitKind: String {
        case ownProxy, externalCover, ownCover, delayedGeometry, bypassedOwnProxy, absentProxy, noHit, indeterminate
        var explained: Bool { self == .ownProxy || self == .externalCover }
    }

    /// Quartz coordinates originate at the top-left of the primary display.
    /// Log only order, layers and dimensions, never outside window IDs or names.
    @MainActor private static func classify(_ hit: Int, point: CGPoint, proxy: NSWindow) -> (HitKind, String) {
        let origin = NSScreen.screens[0].frame
        let loc = CGPoint(x: point.x - origin.minX, y: origin.maxY - point.y)
        let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        func matching(_ id: Int) -> (order: Int, layer: Int, bounds: CGRect, sameProcess: Bool)? {
            for (index, row) in raw.enumerated() where row[kCGWindowNumber as String] as? Int == id {
                guard let layer = row[kCGWindowLayer as String] as? Int,
                      let data = row[kCGWindowBounds as String] as? NSDictionary,
                      let bounds = CGRect(dictionaryRepresentation: data) else { return nil }
                return (index, layer, bounds, row[kCGWindowOwnerPID as String] as? Int == Int(getpid()))
            }
            return nil
        }
        guard let ours = matching(proxy.windowNumber) else { return (.absentProxy, "own proxy missing from on-screen stack") }
        let own = "proxy order=\(ours.order) layer=\(ours.layer) ignoresMouse=\(proxy.ignoresMouseEvents)"
        guard ours.bounds.contains(loc) else { return (.delayedGeometry, "\(own): Quartz still outside current target") }
        guard hit > 0 else { return (.noHit, own) }
        guard let actual = matching(hit), actual.bounds.contains(loc) else { return (.indeterminate, own) }
        let actualGeometry = "hit order=\(actual.order) layer=\(actual.layer) size=\(Int(actual.bounds.width))×\(Int(actual.bounds.height))"
        if actual.order < ours.order {
            return (actual.sameProcess ? .ownCover : .externalCover, "\(own); \(actualGeometry)")
        }
        return (.bypassedOwnProxy, "\(own); \(actualGeometry)")
    }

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
        let canvas = stage.renderSurface.window!
        let args = CommandLine.arguments
        let useRecordedScreen = args.contains("--recorded-stage")
        let recordedAnchor = CGPoint(x: 953, y: 1089)
        let display = useRecordedScreen
            ? NSScreen.screens.first { $0.frame.contains(recordedAnchor) } ?? canvas.screen!
            : canvas.screen!
        let screen = display.visibleFrame
        let offsetX = useRecordedScreen ? screen.midX - canvas.frame.width / 2
            : args.contains("--right-stage") ? screen.maxX - canvas.frame.width - 24 : screen.minX + 24
        canvas.setFrameOrigin(CGPoint(x: offsetX, y: screen.minY + (useRecordedScreen ? 105 : 17)))
        stage.syncHitPanels()
        let ownProxies = (0..<2).map { pet in NSApp.windows.first {
            $0.isVisible && $0.frame == stage.anchor(for: pet) && $0 != canvas
        }! }
        emit("test display scale=\(canvas.backingScaleFactor), canvas=\(canvas.frame)")
        scene.setBehavior(.playful)
        var starts = 0, restored = 0, previousView = stage.renderSurface
        var transitions = 0, maxFrameGap = 0.0, lastActiveTime = now()
        var previousCompleted = scene.completedFrames, lastWarning = now()
        var minFootprint = UInt64.max, maxFootprint: UInt64 = 0
        let noInteractions = args.contains("--ambient-only")
        let explicitSaving = args.contains("--cycle-power")
        let observePixels = args.contains("--pixels")
        precondition(!observePixels || CGPreflightScreenCaptureAccess(), "pixel soak needs existing capture permission")
        let windowID = canvas.windowNumber
        var saving = false
        var lastPixelProgress = now(), lastPixelRead = now(), lastPixelCheck = -Double.infinity
        var lastPixels: SHA256.Digest?, pixelReads = 0, pixelChanges = 0, captureInFlight = false
        var maxPixelGap = 0.0, captureFailures = 0, keepSampling = true
        let pixelQueue = DispatchQueue(label: "test.pixel-duet.canvas")
        func watchPixels() {
            guard observePixels, !captureInFlight, now() - lastPixelCheck >= 0.75 else { return }
            captureInFlight = true
            lastPixelCheck = now()
            pixelQueue.async {
                let result = capture(windowID)
                DispatchQueue.main.async {
                    captureInFlight = false
                    guard keepSampling else { return }
                    guard let result else { captureFailures += 1; return }
                    pixelReads += 1
                    lastPixelRead = now()
                    if let lastPixels, lastPixels != result {
                        maxPixelGap = max(maxPixelGap, now() - lastPixelProgress)
                        lastPixelProgress = now()
                        pixelChanges += 1
                    }
                    lastPixels = result
                }
            }
        }
        func peakMemory() -> UInt64 {
            var info = task_vm_info_data_t()
            var n = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
            let result = withUnsafeMutablePointer(to:&info) { $0.withMemoryRebound(to:integer_t.self, capacity:Int(n)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n)
            } }
            return result == KERN_SUCCESS ? info.phys_footprint : 0
        }
        minFootprint = peakMemory()
        var counts = [HitKind: Int]()
        var unexplainedSince = [TimeInterval?](repeating: nil, count: 2)
        var longestUnexplained = 0.0
        func hitInfo(_ pet: Int) -> (point: CGPoint, hit: Int) {
            let frame = stage.anchor(for: pet)
            let point = CGPoint(x: frame.midX, y: frame.midY)
            return (point, NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0))
        }
        func checkHits() {
            for pet in 0..<2 {
                let info = hitInfo(pet)
                let accepted = ownProxies.contains { $0.windowNumber == info.hit }
                let evidence = accepted ? (.ownProxy, "") : classify(info.hit, point: info.point, proxy: ownProxies[pet])
                counts[evidence.0, default: 0] += 1
                if evidence.0.explained {
                    if evidence.0 == .externalCover, counts[.externalCover, default: 0] < 8 {
                        emit("external cover pet=\(pet): \(evidence.1)")
                    }
                    if let start = unexplainedSince[pet] {
                        longestUnexplained = max(longestUnexplained, now() - start)
                    }
                    unexplainedSince[pet] = nil
                } else {
                    lost += 1
                    if unexplainedSince[pet] == nil {
                        unexplainedSince[pet] = now()
                        emit("unexplained hit pet=\(pet) \(evidence.0.rawValue) at \(info.point): \(evidence.1)")
                    }
                    precondition(now() - unexplainedSince[pet]! < 0.44,
                                 "consecutive unexplained hit loss: \(evidence.0.rawValue) \(evidence.1)")
                }
            }
        }
        let timer = Timer(timeInterval:0.15,repeats:true) { timer in
            MainActor.assumeIsolated {
                watchPixels()
                if observePixels {
                    precondition(now() - lastPixelRead < 10, "test canvas could no longer be captured")
                    if !saving {
                        precondition(now() - lastPixelProgress < 22, "WindowServer canvas stayed static for at least 22 seconds")
                    }
                }
                if !saving { precondition(now() - lastActiveTime < 22, "render callback unexpectedly stopped") }
                if previousView !== stage.renderSurface { restored += 1; previousView = stage.renderSurface }
                if stage.visible { checkHits() }
                guard scene.presentationPaused == false else {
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
                let pos = scene.children[0].position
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
                    if explicitSaving {
                        saving = (transitions % 2) == 1
                        scene.setEnergySaving(saving)
                        lastActiveTime = now()
                        lastPixelProgress = now()
                    }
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
        keepSampling = false
        precondition(!observePixels || (pixelReads > 10 && pixelChanges > 3 && now() - lastPixelProgress < 22),
                     "the long run did not provide ongoing visible pixel changes")
        if observePixels {
            func pump(_ seconds: Double) {
                let end = now() + seconds
                while now() < end { CFRunLoopRunInMode(.defaultMode, 0.04, false) }
            }
            scene.setEnergySaving(false)
            scene.setBehavior(.quiet)
            pump(4.5)
            precondition(scene.presentationPaused)
            // Use the same stand-alone capture queue as the soak. Running
            // screencapture.waitUntilExit() on AppKit's thread starves the
            // renderer we are trying to observe and obscures failure diagnosis.
            func terminalCapture(until deadline: TimeInterval) -> SHA256.Digest? {
                var completed = false
                var pixels: SHA256.Digest?
                pixelQueue.async {
                    let result = capture(windowID)
                    DispatchQueue.main.async {
                        pixels = result
                        completed = true
                    }
                }
                while !completed && now() < deadline { pump(0.02) }
                return pixels
            }
            guard let resting = terminalCapture(until: now() + 0.8) else {
                fatalError("final resting canvas missing")
            }
            let menu = NSMenu()
            desktop.menuNeedsUpdate(menu)
            let duets = menu.items.compactMap(\.submenu).first {
                ($0.items.first?.representedObject as? [Int])?.first == 2
            }!
            let echo = duets.item(at: 1)!
            precondition(echo.isEnabled && echo.target === desktop && echo.action != nil)
            let before = scene.completedFrames
            let originalView = stage.renderSurface
            duets.performActionForItem(at: 1)
            precondition(scene.awaitingFrames && !scene.presentationPaused,
                         "the native menu did not start rendering the requested duet")
            var changed = Set<SHA256.Digest>()
            var captureOK = 0, unchanged = 0, missed = 0
            let deadline = now() + 2.5
            for _ in 0..<12 where changed.count < 2 && now() < deadline {
                pump(0.12)
                guard let frame = terminalCapture(until: min(deadline, now() + 0.55)) else { missed += 1; continue }
                captureOK += 1
                if frame == resting { unchanged += 1 } else { changed.insert(frame) }
            }
            let made = scene.completedFrames - before
            emit("terminal action: native frames=\(made), valid captures=\(captureOK), unchanged=\(unchanged), missing=\(missed), distinct new pixels=\(changed.count), renderer replaced=\(stage.renderSurface !== originalView), occlusionVisible=\(canvas.occlusionState.contains(.visible))")
            precondition(made > 2 && changed.count >= 2, "after soak, a native menu action must visibly advance through multiple frames")
            func awaitOwn(_ pet: Int) -> (NSWindow, CGPoint) {
                // AppKit reports the new frame immediately. WindowServer confirms
                // only after the caller yields to the display server.
                let end = now() + 0.20
                var consecutive = 0
                repeat {
                    let info = hitInfo(pet)
                    if ownProxies[pet].isVisible &&
                        info.hit == ownProxies[pet].windowNumber {
                        consecutive += 1
                        if consecutive == 2 { return (ownProxies[pet], info.point) }
                    } else { consecutive = 0 }
                    pump(0.02)
                } while now() < end
                let missed = hitInfo(pet)
                let evidence = classify(missed.hit, point: missed.point, proxy: ownProxies[pet])
                fatalError("pet \(pet) did not converge to own hit: \(evidence.0.rawValue) \(evidence.1)")
            }
            let (local, from) = awaitOwn(0)
            let x = from.x > screen.midX ? -32.0 : 32.0
            let to = CGPoint(x: from.x + x, y: from.y + 32)
            let origin = canvas.frame.origin
            mouse(.leftMouseDown, local, from); mouse(.leftMouseDragged, local, to); mouse(.leftMouseUp, local, to)
            precondition(canvas.frame.origin == CGPoint(x: origin.x + x, y: origin.y + 32),
                         "after soak, the visible pet no longer moves with an ordinary drag")
            for pet in 0..<2 {
                let (target, point) = awaitOwn(pet)
                let priorClicks = clicks
                mouse(.leftMouseDown, target, point)
                mouse(.leftMouseUp, target, point)
                precondition(clicks == priorClicks + 1, "a visually present pet must accept its own click")
                let (dragWindow, dragStart) = awaitOwn(pet)
                let dragEnd = CGPoint(x: dragStart.x + 18, y: dragStart.y + 12)
                let old = canvas.frame.origin
                mouse(.leftMouseDown, dragWindow, dragStart)
                mouse(.leftMouseDragged, dragWindow, dragEnd)
                mouse(.leftMouseUp, dragWindow, dragEnd)
                precondition(canvas.frame.origin == CGPoint(x: old.x + 18, y: old.y + 12),
                             "visually present pet could not move by own drag")
                _ = awaitOwn(pet)
            }
            emit("both independent WindowServer proxy hits, primary clicks and stage drags verified")
            emit("WindowServer samples=\(pixelReads) changes=\(pixelChanges) captureFailures=\(captureFailures) maxPixelGap=\(maxPixelGap)s; final menu changed at least two frames, native drag moved 32pt")
        }
        stage.hide()
        defaults.removePersistentDomain(forName:suite)
        emit("done: updates=\(count) moving=\(motions) idle=\(waits) mismatch=\(lost) clicks=\(clicks) interactions=\(crossed) max stationary burst=\(staleWorst) bursts=\(starts) estimated max gap=\(maxFrameGap)s replaced view=\(restored) memory MiB=\(minFootprint/1_048_576)…\(maxFootprint/1_048_576)")
        emit("hit classes=\(counts.map { "\($0.key.rawValue)=\($0.value)" }.sorted().joined(separator: ",")); longest recovered unexplained sample=\(longestUnexplained)s")
        precondition(count > 0 && motions > 0 && waits > 0 && counts[.ownProxy, default: 0] > 100)
        precondition(unexplainedSince.allSatisfy { $0 == nil }, "unexplained hit gap still present at end of test")
        // A brief and measured late server frame is classified, not unexplained.
        // Do not otherwise turn unknown, missing or bypassed proxies into a pass.
        let unknown = counts.filter { !$0.key.explained && $0.key != .delayedGeometry }.values.reduce(0, +)
        precondition(unknown == 0, "isolated unexplained hits must be investigated before acceptance")
    }
}
