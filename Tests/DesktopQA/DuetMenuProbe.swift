import AppKit
import SpriteKit
import CryptoKit

/// Real AppKit menu targets, SpriteKit display link, WindowServer hit panels. Events are
/// delivered only to this test's own windows; no global mouse posting or system permissions.
@main enum DuetMenuProbe {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let suite = "PixelDuet.DuetMenuProbe." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let desktop = DesktopApp(behaviorDefaults: defaults)
        let stage = desktop.stage, scene = stage.scene
        stage.show()
        defer { stage.hide() }
        scene.setBehavior(.quiet)
        let menu = NSMenu()
        menu.delegate = desktop
        desktop.menuNeedsUpdate(menu)
        let duets = menu.items.compactMap(\.submenu).first {
            ($0.items.first?.representedObject as? [Int])?.first == 2
        }!
        let random = menu.items.first { $0.action == NSSelectorFromString("randomDuet") }!
        let canvas = stage.renderSurface.window!
        let area = canvas.screen!.visibleFrame
        // Avoid both the status bar and the location of an installed copy.
        canvas.setFrameOrigin(CGPoint(x: area.minX + 10, y: min(area.maxY - canvas.frame.height, area.midY + 32)))
        stage.syncHitPanels()
        func pump(_ seconds: Double) {
            let until = Date(timeIntervalSinceNow: seconds)
            while Date() < until {
                if let event = app.nextEvent(matching: .any, until:until, inMode:.default, dequeue:true) {
                    app.sendEvent(event)
                }
            }
        }
        func choose(_ group:NSMenu, _ n:Int) { group.performActionForItem(at:n) }
        func center(_ i:Int) -> CGPoint { let r = stage.anchor(for:i); return CGPoint(x:r.midX,y:r.midY) }
        func panel(_ i:Int) -> NSWindow { NSApp.windows.first { $0.isVisible && $0.frame == stage.anchor(for:i) }! }
        func mouse(_ type:NSEvent.EventType, _ w:NSWindow, _ p:CGPoint, option:Bool = false) {
            let e = NSEvent.mouseEvent(with:type, location:w.convertPoint(fromScreen:p),
                modifierFlags:option ? .option : [], timestamp:ProcessInfo.processInfo.systemUptime,
                windowNumber:w.windowNumber, context:nil, eventNumber:1, clickCount:1, pressure:1)!
            w.sendEvent(e)
        }
        // Optional WindowServer proof: capture only this process's transparent canvas,
        // and do not prompt for capture permission. PNG metadata is excluded from the digest.
        func canvasPixels() -> SHA256.Digest? {
            guard CommandLine.arguments.contains("--pixels"), CGPreflightScreenCaptureAccess() else { return nil }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("duet-\(UUID()).png")
            defer { try? FileManager.default.removeItem(at:url) }
            let process = Process()
            process.executableURL = URL(fileURLWithPath:"/usr/sbin/screencapture")
            process.arguments = ["-x","-o","-l",String(canvas.windowNumber),url.path]
            do { try process.run(); process.waitUntilExit() } catch { return nil }
            guard process.terminationStatus == 0, let data = try? Data(contentsOf:url), let image = NSBitmapImageRep(data:data),
                  let bytes = image.bitmapData else { return nil }
            return SHA256.hash(data:Data(bytes:bytes,count:image.bytesPerRow * image.pixelsHigh))
        }
        let baseline = scene.children.map(\.position)
        var samples = Set<String>()
        func sample(_ count:Int) {
            for _ in 0..<count {
                pump(0.075)
                samples.insert(scene.children.map { "\(Int($0.position.x)),\(Int($0.position.y))" }.joined(separator:";"))
            }
        }
        pump(1.1)
        precondition(scene.presentationPaused,"test did not reach idle")
        let still = canvasPixels()
        if CommandLine.arguments.contains("--pixels") { precondition(still != nil, "cannot capture test canvas") }
        choose(duets, 1) // Echo jump has an unmistakable first beat.
        if let still {
            var active: SHA256.Digest?
            for _ in 0..<6 {
                sample(2)
                let digest = canvasPixels()
                if let digest, digest != still { active = digest; break }
            }
            guard let active else {
                fatalError("WindowServer canvas pixels remained unchanged after menu action; actor samples=\(samples.count)")
            }
            print("isolated WindowServer pixels: idle \(still), menu action \(active)")
        }
        sample(12)
        print("named duet positions after idle: \(samples.count), initial \(baseline), current \(scene.children.map(\.position))")
        precondition(samples.count >= 3, "A menu action from idle must produce native frame-to-frame motion")
        for _ in 0..<6 { choose(duets, 1); choose(menu, menu.index(of:random)) }
        samples.removeAll(); sample(12)
        precondition(samples.count >= 3,"repeated named and random duets must keep animating")
        let window = panel(0), a = center(0), p = CGPoint(x:a.x + 45,y:a.y + 35)
        let origin = canvas.frame.origin
        mouse(.leftMouseDown,window,a); mouse(.leftMouseDragged,window,p); mouse(.leftMouseUp,window,p)
        precondition(canvas.frame.origin == CGPoint(x:origin.x + 45,y:origin.y + 35),"menu playback lost stage drag")
        // A release may belong to AppKit's menu tracking rather than the old pet window.
        let grabbed = panel(0), at = center(0), up = CGPoint(x:at.x,y:at.y + 28)
        mouse(.leftMouseDown,grabbed,at,option:true); mouse(.leftMouseDragged,grabbed,up,option:true)
        precondition(scene.children[0].physicsBody?.isDynamic == false)
        choose(duets, 1)
        precondition(scene.children[0].physicsBody?.isDynamic == true,
                     "menu command stranded behind a previous drag with a missing mouseUp")
        samples.removeAll(); sample(8)
        precondition(samples.count >= 3)
        // An old mouseUp delivered after the menu must not perform a solo or cancel the new command.
        var clicks = 0
        stage.onClick = { _ in clicks += 1 }
        mouse(.leftMouseUp,grabbed,up,option:true)
        precondition(clicks == 0)
        // Opening then dismissing a menu (no command) must also release its orphaned drag.
        let held = panel(1), from = center(1)
        let lift = CGPoint(x:from.x,y:from.y + 16)
        mouse(.leftMouseDown,held,from,option:true); mouse(.leftMouseDragged,held,lift,option:true)
        precondition(scene.children[1].physicsBody?.isDynamic == false)
        menu.perform(#selector(NSMenu.cancelTrackingWithoutAnimation), with:nil, afterDelay:0.12,
                     inModes:[.eventTracking,.default])
        let selection = menu.popUp(positioning:nil, at:CGPoint(x:20,y:30), in:held.contentView)
        precondition(!selection && scene.children[1].physicsBody?.isDynamic == true,
                     "cancelled native menu stranded its pointer capture")
        let hide = menu.items.first { $0.action == NSSelectorFromString("togglePets") }!
        choose(menu,menu.index(of:hide))
        precondition(!stage.visible)
        choose(menu,menu.index(of:random))
        precondition(stage.visible)
        samples.removeAll(); sample(12)
        precondition(samples.count >= 3)
        let next = panel(1), b = center(1)
        mouse(.leftMouseDown,next,b); mouse(.leftMouseUp,next,b)
        precondition(clicks == 1)
        choose(duets, 1)
        let limit = ProcessInfo.processInfo.systemUptime + 8
        while !scene.presentationPaused && ProcessInfo.processInfo.systemUptime < limit {
            pump(0.05)
        }
        precondition(scene.presentationPaused, "the final named duet did not settle back to quiet idle")
        choose(menu, menu.index(of: hide))
        precondition(!stage.visible)
        choose(menu, menu.index(of: hide))
        precondition(stage.visible, "the explicit Show command did not restore the pets")
        for pet in [0, 1] {
            let pointed = panel(pet), point = center(pet), before = clicks
            mouse(.leftMouseDown, pointed, point); mouse(.leftMouseUp, pointed, point)
            precondition(clicks == before + 1, "pet did not respond to its next click")
            let dragging = panel(pet), anchor = center(pet), origin = canvas.frame.origin
            let moved = CGPoint(x: anchor.x + 18, y: anchor.y + 14)
            mouse(.leftMouseDown, dragging, anchor); mouse(.leftMouseDragged, dragging, moved)
            mouse(.leftMouseUp, dragging, moved)
            precondition(canvas.frame.origin == CGPoint(x: origin.x + 18, y: origin.y + 14),
                         "pet did not respond to its next drag")
        }
        print("native menu: named/random replay, stage drag, interrupted Option-drag, stale release, restart from hidden, settled idle and both pets responsive")
    }
}
