import AppKit
import SpriteKit

/// This process owns all test windows. It simulates notifications and button state,
/// never logs out, changes focus, posts global mouse events, or alters system settings.
@main enum LifecycleProbe {
    private final class BlockFrames: NSObject, SKViewDelegate {
        nonisolated func view(_ view: SKView, shouldRenderAtTime time: TimeInterval) -> Bool { false }
    }

    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        func pump(_ delay: Double) {
            let end = Date(timeIntervalSinceNow: delay)
            while Date() < end {
                if let event = app.nextEvent(matching: .any, until: end, inMode: .default, dequeue: true) {
                    app.sendEvent(event)
                }
            }
        }
        func atCenter(_ frame: CGRect) -> CGPoint { CGPoint(x: frame.midX, y: frame.midY) }
        func hitWindow(_ frame: CGRect) -> Int {
            NSWindow.windowNumber(at: atCenter(frame), belowWindowWithWindowNumber: 0)
        }
        func petWindow(_ stage: DesktopStage, _ pet: Int) -> NSWindow {
            let frame = stage.anchor(for: pet)
            return NSApp.windows.first { $0.isVisible && $0.frame == frame && $0 != stage.renderSurface.window }!
        }
        var pressed = false, polls = 0
        let first = DesktopStage { polls += 1; return pressed }
        first.scene.setBehavior(.quiet)
        first.show()
        let firstCanvas = first.renderSurface.window!
        let area = firstCanvas.screen!.visibleFrame
        firstCanvas.setFrameOrigin(CGPoint(x: area.minX + 12, y: area.minY + 12))
        first.syncHitPanels()
        pump(0.5)
        let firstInput = petWindow(first, 0)
        let blocker = NSPanel(contentRect: firstInput.frame, styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
        blocker.isReleasedWhenClosed = false
        blocker.backgroundColor = .darkGray
        blocker.level = firstInput.level
        blocker.orderFrontRegardless()
        pump(0.12)
        precondition(hitWindow(firstInput.frame) == blocker.windowNumber)
        pressed = true
        let prior = polls
        first.refreshInputPresentation()
        first.refreshInputPresentation()
        pump(0.19)
        precondition(hitWindow(firstInput.frame) == blocker.windowNumber, "must not reorder during a foreign press")
        precondition((1...3).contains(polls - prior), "rapid lifecycle notifications should coalesce into one retry")
        pressed = false
        pump(0.30)
        precondition(hitWindow(firstInput.frame) == firstInput.windowNumber,
                     "a desktop transition during a foreign press left the pet unreachable after button-up")
        let completed = polls
        pump(0.18)
        precondition(polls == completed, "no polling should remain after the deferred refresh")
        pressed = true
        first.refreshInputPresentation()
        first.hide()
        let hidden = polls
        pump(0.24)
        precondition(polls == hidden, "hiding must cancel pending recovery")
        blocker.orderOut(nil)
        print("desktop transition: deferred hit refresh survives foreign button-down, coalesces, stops and cancels when hidden")

        let suite = "PixelDuet.LifecycleProbe." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let checkPixelClock = CommandLine.arguments.contains("--pixels")
        let desktop = DesktopApp(preferPixels: checkPixelClock, behaviorDefaults: defaults, pointerLocation: { CGPoint(x: -9000, y: -9000) })
        let stage = desktop.stage
        let scene = stage.scene
        let launch = Notification(name: NSApplication.didFinishLaunchingNotification, object: app)
        desktop.applicationDidFinishLaunching(launch)
        defer { desktop.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: app)) }
        scene.setReducedMotion(false)
        scene.setBehavior(.quiet)
        let canvas = stage.renderSurface.window!
        let work = canvas.screen!.visibleFrame
        canvas.setFrameOrigin(CGPoint(x: work.midX - DesktopStage.size.width / 2,
                                      y: work.maxY - DesktopStage.size.height))
        stage.syncHitPanels()
        pump(0.8)
        let pet = petWindow(stage, 0)
        precondition(hitWindow(pet.frame) == pet.windowNumber)
        let origin = scene.children[0].position
        scene.beginDrag(pet: 0, at: origin)
        scene.moveDrag(to: CGPoint(x: origin.x, y: scene.size.height - 32))
        _ = desktop.perform(NSSelectorFromString("toggleVitals"))
        let card = app.windows.first { $0 is GlassVitalsWindow && $0.isVisible }!
        scene.endDrag()
        pump(2.2)
        precondition(!card.frame.intersects(pet.frame) && hitWindow(pet.frame) == pet.windowNumber,
                     "the pinned glass card covered the pet after it landed")
        print("vitals: card stays out of the playable stage after a drop from a raised pose")

        let nc = NSWorkspace.shared.notificationCenter
        func workspace(_ name: Notification.Name) { nc.post(name: name, object: NSWorkspace.shared) }
        for _ in 0..<6 {
            workspace(NSWorkspace.sessionDidResignActiveNotification)
            precondition(!stage.visible && !card.isVisible)
            workspace(NSWorkspace.screensDidSleepNotification)
            workspace(NSWorkspace.willSleepNotification)
            workspace(NSWorkspace.sessionDidBecomeActiveNotification)
            precondition(!stage.visible, "session activation must not undo display or system sleep")
            workspace(NSWorkspace.didWakeNotification)
            precondition(!stage.visible)
            workspace(NSWorkspace.screensDidWakeNotification)
            precondition(stage.visible)
        }
        _ = desktop.perform(NSSelectorFromString("togglePets"))
        workspace(NSWorkspace.sessionDidResignActiveNotification)
        workspace(NSWorkspace.sessionDidBecomeActiveNotification)
        precondition(!stage.visible, "session activation must not undo manual hide")
        _ = desktop.applicationShouldHandleReopen(app, hasVisibleWindows: false)
        precondition(stage.visible)
        scene.triggerDuo(index: 1)
        let at = scene.children[0].position
        // The reopened view may need a few frames before it renders; movement must still start promptly.
        var moved = false
        for _ in 0..<12 where !moved { pump(0.1); moved = scene.children[0].position != at }
        precondition(moved, "native movement did not return after workspace transitions: \(at), \(scene.children.map(\.position)), paused \(scene.presentationPaused)")
        print("session: repeated switch-out/sleep/wake/return restores movement but respects manual hide")
        if checkPixelClock {
            precondition(stage.renderSurface is PixelCanvas, "PixelCanvas recovery test must not silently fall back to SKView")
            precondition(!scene.presentationPaused && scene.completedFrames > 2)
            return
        }

        // Simulate a lost display link by withholding frames on the original view.
        // The real replacement SpriteKit view must paint and move the same scene.
        pump(3.0)
        let originalView = scene.view!
        let originalPet = petWindow(stage, 0)
        let frameCount = scene.completedFrames
        let blocked = BlockFrames()
        originalView.delegate = blocked
        scene.triggerDuo(index: 1)
        pump(0.32)
        precondition(scene.view === originalView && scene.completedFrames == frameCount,
                     "fault injection did not block native frame delivery")
        pump(1.25)
        let recoveredView = scene.view!
        precondition(recoveredView !== originalView && scene.completedFrames > frameCount + 2 &&
                     scene.children[0].position != at && petWindow(stage, 0) === originalPet,
                     "a requested, visible scene did not resume after losing its renderer")
        pump(3.2)
        precondition(scene.view === recoveredView && recoveredView.isPaused)
        let restCount = scene.completedFrames
        pump(1.0)
        precondition(scene.view === recoveredView && scene.completedFrames == restCount,
                     "recovery must not replace a healthy, intentionally sleeping renderer")
        // Secondary displays can legitimately report a non-visible occlusion
        // state for a transparent stage which is visible, animating and hit-testable.
        // Test that an injected stall here still recovers, and that a truly
        // covered or explicitly hidden stage does not renew its renderer.
        let external = NSScreen.screens.dropFirst().first?.visibleFrame ?? work
        canvas.setFrameOrigin(CGPoint(x: external.midX - canvas.frame.width / 2, y: external.minY + 105))
        stage.syncHitPanels()
        pump(0.25)
        precondition(canvas.isVisible && canvas.isOnActiveSpace)
        let extView = scene.view!
        extView.delegate = blocked
        let extFrames = scene.completedFrames
        let extOcclusion = canvas.occlusionState.contains(.visible)
        scene.triggerDuo(index: 1)
        pump(1.45)
        precondition(scene.view !== extView && scene.completedFrames > extFrames + 2,
                     "a current-Space stage with native hit targets must recover even when reported occluded")
        print("renderer on another display: recovered after forced frame loss; occlusionVisible=\(extOcclusion)")
        pump(3.5)

        let cover = NSPanel(contentRect: canvas.frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        cover.isReleasedWhenClosed = false
        cover.backgroundColor = .black
        cover.level = NSWindow.Level(canvas.level.rawValue + 1)
        cover.orderFrontRegardless()
        pump(0.20)
        precondition((0..<2).allSatisfy { hitWindow(stage.anchor(for: $0)) == cover.windowNumber })
        let coveredView = scene.view!
        coveredView.delegate = blocked
        scene.triggerDuo(index: 1)
        pump(1.05)
        precondition(scene.view === coveredView, "a real cover over the scene must not cause unnecessary renderer renewal")
        stage.hide()
        cover.orderOut(nil)
        pump(1.05)
        precondition(scene.view === coveredView && !stage.visible,
                     "a deliberately hidden stage must not renew the renderer")
        print("renderer does not renew under a real opaque cover or after explicit hide")
        withExtendedLifetime(blocked) {}
        print("renderer: deliberate native frame loss heals once, keeping scene and input; healthy idle stays inactive")
    }
}
