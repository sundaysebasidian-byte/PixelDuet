#if os(macOS)
import AppKit

// Runs on its own native test windows. No events are posted to the user's desktop.
@main enum InputProbe {
    @MainActor static func main() {
        _ = NSApplication.shared
        precondition(!NSScreen.screens.isEmpty, "A WindowServer session is needed")
        var pressed = true, polls = 0
        let stage = DesktopStage { polls += 1; return pressed }
        var clicks = [Int]()
        stage.onClick = { clicks.append($0) }
        stage.scene.setEnergySaving(true)
        stage.show()
        func target(_ i:Int) -> (NSWindow,NSView) {
            let frame = stage.anchor(for:i)
            let windows = NSApp.windows.filter { $0.isVisible && $0 != stage.scene.view?.window &&
                                                abs($0.frame.midX-frame.midX)<0.5 && abs($0.frame.midY-frame.midY)<0.5 }
            precondition(windows.count == 1, "expected one native input window at a pet")
            return (windows[0],windows[0].contentView!)
        }
        let (w0,p0) = target(0), (w1,p1) = target(1)
        let at = w0.convertPoint(toScreen:CGPoint(x:25,y:25))
        let t = ProcessInfo.processInfo.systemUptime
        func event(_ type:NSEvent.EventType,_ w:NSWindow,_ point:CGPoint,_ age:Double,_ flags:NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.mouseEvent(with:type,location:w.convertPoint(fromScreen:point),modifierFlags:flags,
                              timestamp:t+age,windowNumber:w.windowNumber,context:nil,eventNumber:0,
                              clickCount:1,pressure:1)!
        }
        func point(_ dx:CGFloat,_ dy:CGFloat) -> CGPoint { CGPoint(x:at.x+dx,y:at.y+dy) }
        let initial = w0.frame
        p0.updateTrackingAreas()
        let tracking = p0.trackingAreas.last!
        for _ in 0..<100 { p0.updateTrackingAreas() }
        precondition(p0.trackingAreas.last === tracking, "size changes must not churn .inVisibleRect")
        print("1. Native tracking area identity survives 100 update callbacks")

        p0.mouseDown(with:event(.leftMouseDown,w0,at,0))
        p1.mouseDragged(with:event(.leftMouseDragged,w1,point(-80,20),0.005))
        precondition(w0.frame == initial, "unowned drag must not move the stage")
        p1.mouseUp(with:event(.leftMouseUp,w1,at,0.01))
        precondition(clicks.isEmpty, "old proxy must not consume another pet's press")
        p0.mouseUp(with:event(.leftMouseUp,w0,at,0.02))
        precondition(clicks == [0], "owner's up must still click exactly once")
        p0.mouseDown(with:event(.leftMouseDown,w0,at,0.1))
        p0.mouseUp(with:event(.leftMouseUp,w0,point(-20,0),0.2))
        precondition(clicks == [0], "far release without drag callbacks is not a click")
        print("2. AppKit events reject wrong-proxy callbacks and outside release")

        p0.mouseDown(with:event(.leftMouseDown,w0,at,0.3,.option))
        p0.mouseDragged(with:event(.leftMouseDragged,w0,point(-20,15),0.31,.option))
        let body = stage.scene.children[0].physicsBody!
        precondition(!body.isDynamic)
        stage.refreshInputPresentation()
        precondition(!body.isDynamic, "Space event must not drop a genuinely held pet")
        let check = polls
        pressed = false  // Workspace swallowed release: do not deliver mouseUp.
        RunLoop.main.run(until:Date().addingTimeInterval(0.36))
        precondition(body.isDynamic && polls > check)
        let released = polls
        RunLoop.main.run(until:Date().addingTimeInterval(0.26))
        precondition(polls == released, "release check must stop, never remain as idle polling")
        print("3. Timed release recovery works after a swallowed mouse-up and stops")

        let edge = CGRect(x:32,y:28,width:64,height:52)
        precondition(DesktopPlacement.releaseVelocity(from:edge,to:edge,elapsed:0.012) == .zero)
        let moved = edge.offsetBy(dx:10,dy:-10)
        precondition(DesktopPlacement.releaseVelocity(from:edge,to:moved,elapsed:0.01) == CGVector(dx:260,dy:-280))
        precondition(DesktopPlacement.releaseVelocity(from:edge,to:moved,elapsed:-0.01) == .zero)
        print("4. Moving finger at a clamped edge injects no velocity; real travel preserves capped fling")

        stage.hide()
        precondition(!p0.accessibilityPerformPress() && clicks == [0])
        print("5. A hidden proxy cannot fire a stale accessibility click")

        let desktop = DesktopApp()
        desktop.stage.show()
        defer { desktop.stage.hide() }
        func direct(_ name:String) {
            let cmd = NSSelectorFromString(name)
            precondition(desktop.responds(to:cmd))
            _ = desktop.perform(cmd)
        }
        desktop.accept(DisplayVitals(cpu:42,memory:60,battery:17))
        let staleHover = (0..<2).first { !desktop.stage.isPointerOverPet($0) }!
        desktop.hover(pet:staleHover,inside:true)  // Tracking event preceded a layout or pointer change.
        RunLoop.main.run(until:Date().addingTimeInterval(0.23))
        precondition(desktop.presentation.values == DisplayVitals(), "stale hover must not open stats")
        print("6. A delayed hover for a moved pet cannot open the status card")
        direct("toggleVitals")
        precondition(desktop.presentation.values.battery == 17)
        direct("screensSleep")
        precondition(!desktop.stage.visible && desktop.presentation.values == DisplayVitals())
        desktop.accept(DisplayVitals(cpu:44,memory:66,battery:13))
        direct("screensWake")
        precondition(desktop.stage.visible && desktop.presentation.values == DisplayVitals(),
                     "the pinned card must not redisplay pre-sleep or late telemetry")
        desktop.accept(DisplayVitals(cpu:6,memory:61,battery:29))
        precondition(desktop.presentation.values.battery == 29)
        direct("toggleVitals")
        print("7. Native pinned card sleep/wake clears old values and ignores late suspended delivery")
    }
}
#endif
