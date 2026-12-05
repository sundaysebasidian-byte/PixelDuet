#if os(macOS)
import AppKit
import SwiftUI
import SpriteKit

/// The optional lifecycle probe briefly orders only this process’s synthetic pet windows.
@main enum WindowProbe {
    @MainActor static func main() {
        _ = NSApplication.shared
        verifyPresentation()
        verifyInputGeometry()
        if CommandLine.arguments.contains("--lifecycle") { verifyPresence() }
        if CommandLine.arguments.contains("--input") { verifyInput() }
        let suite = "PixelDuet.DesktopProbe." + UUID().uuidString
        let isolated = UserDefaults(suiteName: suite)!
        defer { isolated.removePersistentDomain(forName: suite) }
        let app = DesktopApp(preferPixels: false, behaviorDefaults: isolated)
        let menu = NSMenu()
        app.menuNeedsUpdate(menu)
        let submenus = menu.items.compactMap(\.submenu)
        precondition(submenus.count == 6)
        let groups = submenus.prefix(3).map(\.items)
        let wardrobe = submenus[3].items.compactMap(\.submenu).map(\.items)
        precondition(wardrobe.map(\.count) == [PetOutfit.allCases.count, PetOutfit.allCases.count] && PetOutfit.allCases.count == 11)
        precondition(wardrobe.allSatisfy { $0.first?.state == .on && $0.allSatisfy { $0.image != nil } })
        let scene = app.stage.scene
        scene.setVisible(true)
        let sprites = scene.children.map { $0.children[0] as! SKSpriteNode }
        let originalCat = sprites[1].texture
        for (i,look) in PetOutfit.allCases.enumerated() {
            let choice = wardrobe[0][i]
            precondition(NSApp.sendAction(choice.action!, to: choice.target, from: choice))
            app.menuNeedsUpdate(menu)
            precondition(wardrobe[0].filter { $0.state == .on }.count == 1 && choice.state == .on)
            // Original may have been rebound before the menu populated cached thumbnails.
            if look != .original {
                precondition(sprites[0].texture === PetSpriteArt.texture(character:"orange",pose:"idle",frame:0,outfit:look))
            }
            precondition(sprites[1].texture === originalCat)
        }
        let catCamera = wardrobe[1][3]
        precondition(NSApp.sendAction(catCamera.action!, to: catCamera.target, from: catCamera))
        precondition(sprites[1].texture === PetSpriteArt.texture(character:"cat",pose:"idle",frame:0,outfit:.field))
        precondition(DesktopApp(behaviorDefaults: isolated).stage.scene.outfits == [PetOutfit.allCases.last!, .field])
        isolated.set("not-yet-known", forKey:"PixelDuet.outfit.orange")
        precondition(DesktopApp(behaviorDefaults: isolated).stage.scene.outfits == [.original, .field])
        // Independently persist every new pairing and verify the native checkmarks.
        for orange in [PetOutfit.polar,.record] {
            for cat in [PetOutfit.polar,.record] {
                for (pet,look) in [orange,cat].enumerated() {
                    let item = wardrobe[pet][PetOutfit.allCases.firstIndex(of:look)!]
                    precondition(NSApp.sendAction(item.action!, to:item.target, from:item))
                    app.menuNeedsUpdate(menu)
                    precondition(item.state == .on && wardrobe[pet].filter { $0.state == .on }.count == 1)
                }
                precondition(DesktopApp(behaviorDefaults:isolated).stage.scene.outfits == [orange,cat])
            }
        }
        if let i = CommandLine.arguments.firstIndex(of:"--wardrobe-capture") {
            verifyWardrobeCanvas(app,wardrobe:wardrobe,output:URL(fileURLWithPath:CommandLine.arguments[i+1]))
        }
        scene.setVisible(false)
        let choices = submenus[4].items
        precondition(choices.count == 3)
        let quiet = choices.first { ($0.representedObject as? String) == DuetBehavior.quiet.rawValue }!
        precondition(NSApp.sendAction(quiet.action!, to: quiet.target, from: quiet))
        app.menuNeedsUpdate(menu)
        precondition(quiet.state == .on && app.stage.scene.behavior == .quiet)
        precondition(DesktopApp(behaviorDefaults: isolated).stage.scene.behavior == .quiet)
        precondition(submenus[5].items.contains { $0.target is PixelDuetUpdater })

        precondition(groups.map(\.count) == [48, 48, 42], "missing selectable expressions/duets")
        precondition(groups.allSatisfy { Set($0.map(\.title)).count == $0.count })
        let actions = groups.flatMap { $0 }
        precondition(actions.allSatisfy { $0.action != nil && $0.target === app })
        for _ in 0..<20 {
            app.menuNeedsUpdate(menu)
            let now = menu.items.compactMap(\.submenu).prefix(3).flatMap(\.items)
            precondition(now.count == actions.count && zip(now, actions).allSatisfy { $0.0 === $0.1 })
        }
        let card = GlassVitalsWindow(state: VitalsPresentation(), onClose: {})
        card.applyBackdrop(solid: true)
        guard let host = card.contentView as? NativeVitalsCard else {
            fatalError("Reduce Transparency must remove the blur/compositing view")
        }
        card.applyBackdrop(solid: false)
        guard let glass = card.contentView else { fatalError("missing glass") }
        precondition(glass !== host && host.isDescendant(of: glass))
        card.applyBackdrop(solid: false)
        precondition(card.contentView === glass)
        card.applyBackdrop(solid: true)
        precondition(card.contentView === host)
        let rows = (host.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
        precondition(rows.count == 3)
        let origin = card.frame.origin
        let firstFrames = rows.map { $0.accessibilityFrame() }
        precondition(firstFrames.allSatisfy { $0.width == 218 && $0.height == 20 })
        card.setFrameOrigin(NSPoint(x:origin.x+21,y:origin.y+37))
        for (row, before) in zip(rows, firstFrames) {
            precondition(row.accessibilityFrame() == before.offsetBy(dx:21,dy:37),
                         "moving the card must move its VoiceOver rows without a repaint")
        }
        precondition(!card.isVisible)
        print("desktop windows: stable \(actions.count) menu actions, 20 reopens; blur off/on/off, host preserved")
    }
    // Captures only our own transparent native render window; never the screen or
    // the installed app. Requires existing capture permission and an explicit directory.
    @MainActor private static func verifyWardrobeCanvas(_ desktop:DesktopApp,wardrobe:[[NSMenuItem]],output:URL) {
        precondition(CGPreflightScreenCaptureAccess(), "window capture not already available")
        NSApp.setActivationPolicy(.accessory)
        desktop.stage.show()
        defer { desktop.stage.hide() }
        let scene = desktop.stage.scene, canvas = desktop.stage.renderSurface.window!
        let frame = canvas.screen!.visibleFrame
        canvas.setFrameOrigin(CGPoint(x:frame.minX+16,y:frame.minY+16))
        desktop.stage.syncHitPanels()
        scene.setBehavior(.quiet)
        scene.setReducedMotion(true)
        func pump(_ seconds:Double) {
            let until = Date(timeIntervalSinceNow:seconds)
            while Date() < until {
                if let event = NSApp.nextEvent(matching:.any,until:until,inMode:.default,dequeue:true) {
                    NSApp.sendEvent(event)
                }
            }
        }
        func waitUntilPaused() {
            // Poll actual state rather than racing the display link or its on-demand
            // recovery. A stuck renderer still fails at the bounded deadline.
            let limit = ProcessInfo.processInfo.systemUptime + 4
            repeat { pump(0.06) }
            while !scene.presentationPaused && ProcessInfo.processInfo.systemUptime < limit
            precondition(scene.presentationPaused, "static outfit must not keep rendering")
        }
        waitUntilPaused()
        var halves = [Set<Data>(),Set<Data>()]
        for look in [PetOutfit.original,.polar,.record] {
            precondition(scene.presentationPaused, "test must choose an outfit from quiet idle")
            for pet in 0...1 {
                let item = wardrobe[pet][PetOutfit.allCases.firstIndex(of:look)!]
                precondition(NSApp.sendAction(item.action!,to:item.target,from:item))
            }
            waitUntilPaused()
            pump(0.12) // Let the WindowServer commit be observable to screencapture.
            let path = output.appendingPathComponent("canvas-\(look.rawValue).png")
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath:"/usr/sbin/screencapture")
            proc.arguments = ["-x","-o","-l",String(canvas.windowNumber),path.path]
            try! proc.run(); proc.waitUntilExit()
            precondition(proc.terminationStatus == 0)
            let rep = NSBitmapImageRep(data:try! Data(contentsOf:path))!
            let bytes = rep.bitmapData!, pixelStride = rep.bitsPerPixel/8
            precondition(rep.pixelsWide.isMultiple(of:2) && pixelStride >= 3)
            let span = (rep.pixelsWide/2)*pixelStride
            for pet in 0...1 {
                var side = Data()
                for y in 0..<rep.pixelsHigh {
                    side.append(bytes.advanced(by:y*rep.bytesPerRow + pet*span), count:span)
                }
                precondition(halves[pet].insert(side).inserted,
                             "real native canvas for pet \(pet) did not change to \(look)")
            }
        }
        print("WindowServer: captured three distinct isolated application canvases")
    }
    @MainActor private static func verifyPresence() {
        let app = DesktopApp()
        var sampling = [(Bool, Bool)]()
        app.onSamplerState = { sampling.append(($0, $1)) }
        func event(_ selector: String) { _ = app.perform(NSSelectorFromString(selector)) }
        func expect(_ visible: Bool, _ expanded: Bool, _ count: Int) {
            precondition(app.stage.visible == visible && sampling.count == count)
            precondition(sampling.last!.0 == visible && sampling.last!.1 == expanded)
            precondition(NSApp.windows.contains { $0 is GlassVitalsWindow && $0.isVisible } == expanded)
        }
        _ = app.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
        expect(true, false, 1)
        event("toggleVitals"); expect(true, true, 2)
        event("screensSleep"); expect(false, false, 3)
        event("macSleep"); event("screensWake"); expect(false, false, 3)
        event("macWake"); expect(true, true, 4)
        event("togglePets"); expect(false, false, 5)
        event("togglePets"); expect(true, false, 6)
        event("toggleVitals"); expect(true, true, 7)
        event("screensSleep"); expect(false, false, 8)
        event("togglePets"); expect(false, false, 8)
        event("screensWake"); expect(false, false, 8)
        event("togglePets"); expect(true, false, 9)
        event("togglePets"); expect(false, false, 10)
        print("Desktop lifecycle: open card survives overlapping display/mac sleep; manual hide clears it; no extra sampling loops")
    }

    @MainActor private static func verifyInput() {
        guard let screen = NSScreen.screens.first else { fatalError("input proof needs a display") }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let originalWindows = Set(app.windows.map(\.windowNumber))
        var pointer = CGPoint(x: -9_999, y: -9_999)
        let desktop = DesktopApp(pointerLocation: { pointer })
        let ready = Notification(name: NSApplication.didFinishLaunchingNotification, object: app)
        desktop.applicationDidFinishLaunching(ready)
        defer { desktop.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: app)) }
        desktop.stage.scene.setReducedMotion(true)
        let area = screen.visibleFrame
        let own = app.windows.filter { !originalWindows.contains($0.windowNumber) }
        let canvas = own.first { $0.ignoresMouseEvents && $0.frame.size == DesktopStage.size }!
        canvas.setFrameOrigin(CGPoint(x: area.midX - 150,y: area.midY - 70))
        desktop.stage.syncHitPanels()
        func pane(_ index: Int) -> NSWindow {
            let frame = desktop.stage.anchor(for: index)
            return own.first { !$0.ignoresMouseEvents && $0.frame == frame }!
        }
        func center(_ index: Int) -> CGPoint {
            let frame = desktop.stage.anchor(for: index)
            return CGPoint(x: frame.midX,y: frame.midY)
        }
        func advance(_ seconds: Double) {
            let end = Date(timeIntervalSinceNow: seconds)
            while let event = app.nextEvent(matching: .any, until: end, inMode: .default, dequeue: true) {
                app.sendEvent(event)
                if Date() >= end { break }
            }
        }
        func mouse(_ type: NSEvent.EventType, _ panel: NSWindow, _ screen: CGPoint, option: Bool = false) {
            let e = NSEvent.mouseEvent(with: type, location: panel.convertPoint(fromScreen: screen),
                                       modifierFlags: option ? .option : [], timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            panel.sendEvent(e)
        }
        func tracking(_ type: NSEvent.EventType, _ panel: NSWindow) -> NSEvent {
            NSEvent.enterExitEvent(with: type, location: .zero, modifierFlags: [],
                                   timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                   context: nil, eventNumber: 1, trackingNumber: 0, userData: nil)!
        }
        func card() -> GlassVitalsWindow? { app.windows.compactMap { $0 as? GlassVitalsWindow }.first { $0.isVisible } }
        var clicks = [Int]()
        let performClick = desktop.stage.onClick
        desktop.stage.onClick = { clicks.append($0); performClick?($0) }

        // The real compositor acquires both targets, including after the renderer
        // has idled, while the empty rectangle remains click-through.
        advance(1)
        precondition(desktop.stage.scene.presentationPaused)
        for i in 0..<2 {
            let panel = pane(i)
            precondition(NSWindow.windowNumber(at: center(i), belowWindowWithWindowNumber: 0) == panel.windowNumber)
            let p = center(i)
            mouse(.leftMouseDown, panel, p)
            mouse(.leftMouseUp, panel, p)
        }
        _ = desktop.perform(NSSelectorFromString("activeSpaceChanged"))
        for i in 0..<2 {
            let panel = pane(i)
            let p = center(i)
            precondition(NSWindow.windowNumber(at: p, belowWindowWithWindowNumber: 0) == panel.windowNumber)
        }
        precondition(clicks == [0,1] && card() == nil, "idle clicks must perform actions without toggling stats")
        let fallThrough = CGPoint(x: canvas.frame.midX,y: canvas.frame.maxY - 8)
        precondition(!own.contains { $0.windowNumber == NSWindow.windowNumber(at: fallThrough, belowWindowWithWindowNumber: 0) })

        let first = pane(0)
        pointer = center(0)
        first.contentView?.mouseEntered(with: tracking(.mouseEntered, first))
        advance(0.24)
        guard let glass = card() else { fatalError("hover must show vitals") }
        pointer = CGPoint(x: glass.frame.midX, y: glass.frame.midY)
        first.contentView?.mouseExited(with: tracking(.mouseExited, first))
        glass.mouseEntered(with: tracking(.mouseEntered, glass))
        // A tracking area can emit an exit while AppKit moves or relays out
        // the card. The native hit target, not the stale event, is decisive.
        glass.mouseExited(with: tracking(.mouseExited, glass))
        advance(0.32)
        precondition(card() === glass, "a stale exit must not close the card under the pointer")
        pointer = CGPoint(x: -9_999, y: -9_999)
        glass.mouseExited(with: tracking(.mouseExited, glass))
        advance(0.32)
        precondition(card() == nil)

        let start = center(0)
        let origin = canvas.frame.origin
        let target = CGPoint(x: area.maxX - 6,y: area.minY + 6)
        mouse(.leftMouseDown, first, start)
        mouse(.leftMouseDragged, first, target)
        mouse(.leftMouseUp, first, target)
        let intended = CGPoint(x: origin.x + target.x - start.x,y: origin.y + target.y - start.y)
        precondition(canvas.frame.origin == DesktopPlacement.clamp(intended, size: canvas.frame.size, inside: area))
        precondition(canvas.frame.origin != origin && clicks == [0,1], "drag isn't also a click")

        // Mimic the OS losing an individual drag's mouse-up. The next press must
        // release the stale held pose, and the other pet must be draggable.
        let a = center(0)
        mouse(.leftMouseDown, pane(0), a, option: true)
        mouse(.leftMouseDragged, pane(0), CGPoint(x:a.x,y:a.y + 25), option: true)
        let b = center(1)
        mouse(.leftMouseDown, pane(1), b, option: true)
        mouse(.leftMouseDragged, pane(1), CGPoint(x:b.x,y:b.y + 23), option: true)
        precondition(center(1).y > b.y + 10, "second pet remained stuck after the lost release")
        mouse(.leftMouseUp, pane(1), center(1), option: true)
        print("desktop input: WindowServer targets after idle, click-only action, hover truth-table, click-through empty stage, drag to edge, lost release recovery")
    }

    @MainActor private static func verifyPresentation() {
        let state = VitalsPresentation()
        var updates = 0
        state.didChange = { _ in updates += 1 }
        state.accept(DisplayVitals(cpu: 0.4, memory: 50.1, battery: 95.0))
        state.accept(DisplayVitals(cpu: 0.3, memory: 50.3, battery: 95.1))
        precondition(updates == 1 && state.values.cpu == 0 && state.values.memory == 50)
        state.accept(DisplayVitals(cpu: .nan, memory: 120, batteryCaption: "No battery"))
        precondition(updates == 2 && state.values.cpu == nil && state.values.memory == 100)
        for (p, name) in [(0,0),(21,25),(51,50),(78,75),(99,100)] {
            let symbol = VitalsPresentation.batterySymbol(Double(p))
            precondition(symbol == "battery.\(name)percent" && NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil)
        }
        precondition(VitalsPresentation.batterySymbol(nil) == "minus")
    }

    /// Compare the direct per-frame mapping against the original AppKit / SpriteKit
    /// round-trip on actual windows, including fractional motion and clipped edges.
    @MainActor private static func verifyInputGeometry() {
        let size = DesktopStage.size
        let bounds = CGRect(origin: .zero, size: size)
        let panel = NSPanel(contentRect: bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        let view = SKView(frame: bounds)
        panel.contentView = view
        let scene = SKScene(size: size)
        scene.scaleMode = .resizeFill
        view.presentScene(scene)
        func reference(_ rect: CGRect) -> CGRect? {
            let p = scene.convertPoint(toView: CGPoint(x: rect.minX, y: rect.minY))
            let q = scene.convertPoint(toView: CGPoint(x: rect.maxX, y: rect.maxY))
            let local = CGRect(x: min(p.x,q.x), y: min(p.y,q.y), width: abs(p.x-q.x), height: abs(p.y-q.y))
            let clip = local.intersection(view.bounds)
            return clip.isNull || clip.isEmpty ? nil : panel.convertToScreen(view.convert(clip, to: nil)).integral
        }
        let probes = (0..<1000).map { i in
            CGRect(x: CGFloat(i % 401) - 38.5, y: CGFloat(i % 173) - 25.25, width: 34, height: 42)
        }
        for origin in [CGPoint.zero, CGPoint(x: -900,y: -120), CGPoint(x: 800,y: 215)] {
            panel.setFrameOrigin(origin)
            let frame = panel.frame
            for rect in probes {
                let fast = DesktopPlacement.inputFrame(rect, canvas: frame)
                let expected = reference(rect)
                precondition(fast == expected, "hit projection mismatch \(String(describing: fast)) ≠ \(String(describing: expected))")
            }
        }
        if CommandLine.arguments.contains("--bench") {
            let frame = panel.frame
            func sample(_ project: (CGRect) -> CGRect?) -> (Double, Int) {
                let start = ProcessInfo.processInfo.systemUptime
                var checksum = 0
                for _ in 0..<20 { for rect in probes { checksum += Int(project(rect)?.minX ?? -999) } }
                return ((ProcessInfo.processInfo.systemUptime - start) * 1000, checksum)
            }
            var results = [[Double](), [Double]()]
            var checksum: Int?
            for i in 0..<14 {
                let order = i.isMultiple(of: 2) ? [0,1] : [1,0]
                for which in order {
                    let (ms, sum) = which == 0 ? sample(reference) : sample { DesktopPlacement.inputFrame($0, canvas: frame) }
                    if let checksum { precondition(checksum == sum) } else { checksum = sum }
                    if i > 0 { results[which].append(ms) }
                }
            }
            print("20,000 projection median ms: AppKit \(results[0].sorted()[6]), direct \(results[1].sorted()[6]); checksum \(checksum!)")
        }
        precondition(!panel.isVisible)
    }

}
#endif
