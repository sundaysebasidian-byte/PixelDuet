#if os(macOS)
import AppKit
import SpriteKit

@MainActor private final class SurfacePanel: NSPanel {
    init(size: NSSize, passThrough: Bool) {
        super.init(contentRect: .init(origin: .zero, size: size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        // Entirely clear NSWindows may be dropped by WindowServer hit-testing.
        // Only the two pet-sized proxies have this nearly invisible hit-test surface.
        backgroundColor = passThrough ? .clear : NSColor(white: 0.5, alpha: 0.016)
        hasShadow = false
        ignoresMouseEvents = passThrough
        level = .floating
        hidesOnDeactivate = false
        animationBehavior = .none
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
    }
    var onOcclusionChange: (() -> Void)?

    func observeOcclusion() {
        NotificationCenter.default.addObserver(self, selector: #selector(occlusionChanged),
                                               name: NSWindow.didChangeOcclusionStateNotification, object: self)
    }

    @objc private func occlusionChanged() { onOcclusionChange?() }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor private final class PetInput: NSView {
    var down: ((NSEvent) -> Void)?
    var drag: ((NSEvent) -> Void)?
    var up: ((NSEvent) -> Void)?
    var primaryAction: (() -> Bool)?
    var hover: ((Bool) -> Void)?
    private var tracking: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard tracking == nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        tracking = area
        addTrackingArea(area)
    }
    override func mouseEntered(with event: NSEvent) { hover?(true) }
    override func mouseExited(with event: NSEvent) { hover?(false) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { down?(event) }
    override func mouseDragged(with event: NSEvent) { drag?(event) }
    override func mouseUp(with event: NSEvent) { up?(event) }
    override func accessibilityPerformPress() -> Bool {
        primaryAction?() ?? false
    }
}

/// A click-through render surface and two moving pet-sized input panels. No keyboard,
/// screen recording, accessibility or global mouse monitors are installed.
@MainActor final class DesktopStage {
    static let size = NSSize(width: 308, height: 132)
    let scene = DuetScene(size: DesktopStage.size)
    private let pixelCanvas: PixelCanvas?
    private var fallback: SKView?
    var renderSurface: NSView { pixelCanvas as NSView? ?? fallback! }
    private let canvas = SurfacePanel(size: DesktopStage.size, passThrough: true)
    private let inputPanels = [SurfacePanel(size: .zero, passThrough: false),
                               SurfacePanel(size: .zero, passThrough: false)]
    private(set) var visible = false
    var onClick: ((Int) -> Void)?
    var onMove: (() -> Void)?
    var onHover: ((Int, Bool) -> Void)?
    var onDragStarted: (() -> Void)?
    private struct Gesture {
        let pet: Int
        let start: NSPoint
        var time: TimeInterval
        let origin: NSPoint
        let moveStage: Bool
        var dragging = false
        var fling = DuetThrow()
    }
    private var gesture: Gesture?
    private var inputRecovery: DispatchWorkItem?
    private var needsSurfaceRefresh = false
    private var renderCheck: DispatchWorkItem?
    private var replacingRenderer = false
    private let primaryIsPressed: () -> Bool

    init(preferPixels: Bool = true, primaryIsPressed: @escaping () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }) {
        self.primaryIsPressed = primaryIsPressed
        let frame = NSRect(origin: .zero, size: Self.size)
        pixelCanvas = preferPixels ? PixelCanvas(frame:frame,scene:scene) : nil
        if let pixelCanvas {
            canvas.contentView = pixelCanvas
        } else {
            let sk = SKView(frame:frame)
            fallback = sk
            attachRenderView(sk)
        }
        canvas.onOcclusionChange = { [weak self] in
            guard let self else { return }
            self.updateRenderCheck(self.scene.awaitingFrames)
        }
        canvas.observeOcclusion()
        scene.onRenderDemand = { [weak self] requested in self?.updateRenderCheck(requested) }
        for (index, panel) in inputPanels.enumerated() {
            let hit = PetInput()
            hit.setAccessibilityElement(true)
            hit.setAccessibilityRole(.button)
            hit.setAccessibilityLabel(index == 0 ? DuetCopy.pick("Orange pet", "橙色小宠")
                                             : DuetCopy.pick("Purple cat", "紫色猫猫"))
            hit.setAccessibilityHelp(DuetCopy.pick("Click to change expression; drag to move the pets.", "点按变换表情，拖动移动桌宠。"))
            hit.primaryAction = { [weak self] in
                guard let self, self.visible, let onClick = self.onClick else { return false }
                onClick(index)
                return true
            }
            hit.down = { [weak self] event in self?.begin(index, event) }
            hit.drag = { [weak self] event in self?.drag(index, event) }
            hit.up = { [weak self] event in self?.end(index, event) }
            hit.hover = { [weak self] inside in
                guard let self, self.visible, self.gesture?.dragging != true else { return }
                self.onHover?(index, inside)
            }
            panel.contentView = hit
        }
        scene.onHitRegionsChanged = { [weak self] first, second in self?.update(first, second) }
        scene.setVisible(false)
        if let pixelCanvas {
            scene.pixelSurface = pixelCanvas
            scene.prepareForPresentation()
        } else { fallback?.presentScene(scene) }
        centerOnPreferredDisplay()
    }

    private func attachRenderView(_ renderer: SKView) {
        // Configure before attachment; replacing a surface never replaces the scene.
        renderer.allowsTransparency = true
        renderer.ignoresSiblingOrder = true
        renderer.autoresizingMask = [.width, .height]
        canvas.contentView = renderer
    }

    private var isPresentedForRendering: Bool {
        visible && canvas.isVisible && canvas.screen != nil && canvas.isOnActiveSpace
    }

    private func canRecoverRenderSurface() -> Bool {
        if canvas.occlusionState.contains(.visible) { return true }
        // On some displays a transparent panel reports itself occluded while
        // its sprites still render and the pet windows are still mouse targets.
        // A real cover over both pets is a reason not to renew their surface.
        let ownHitWindows = inputPanels.filter(\.isVisible).map(\.windowNumber)
        return inputPanels.contains { panel in
            let frame = panel.frame
            return panel.isVisible && ownHitWindows.contains(NSWindow.windowNumber(
                at: CGPoint(x: frame.midX, y: frame.midY), belowWindowWithWindowNumber: 0))
        }
    }

    private func updateRenderCheck(_ requested: Bool) {
        let probeToken = PixelSolverTrace.begin("stage_watchdog_schedule"); defer { PixelSolverTrace.end(probeToken) }
        guard !replacingRenderer else { return }
        // The window's Space can still be settling in the same callback that
        // orders it in. Check that state at the deadline, not before queueing.
        guard requested, visible else {
            renderCheck?.cancel()
            renderCheck = nil
            return
        }
        guard renderCheck == nil else { return }
        checkRenderProgress(after: scene.completedFrames)
    }

    private func checkRenderProgress(after completed: UInt64) {
        let check = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let probeToken = PixelSolverTrace.begin("stage_watchdog_fire"); defer { PixelSolverTrace.end(probeToken) }
            self.renderCheck = nil
            guard self.isPresentedForRendering, self.scene.awaitingFrames else { return }
            if self.scene.completedFrames != completed {
                self.checkRenderProgress(after: self.scene.completedFrames)
                return
            }
            // A visible, requested SpriteKit surface can stop supplying frames after
            // its display link is lost. Exchange the view once, keeping the score,
            // bodies, outfits, and both WindowServer hit targets.
            guard self.canRecoverRenderSurface() else { return }
            self.replacingRenderer = true
            if let canvas = self.pixelCanvas {
                canvas.restartClock()
                self.replacingRenderer = false
                self.updateRenderCheck(self.scene.awaitingFrames)
                return
            }
            guard let old = self.fallback else { self.replacingRenderer = false; return }
            let next = SKView(frame: old.frame)
            old.presentScene(nil)
            self.fallback = next
            self.attachRenderView(next)
            next.presentScene(self.scene)
            self.replacingRenderer = false
        }
        renderCheck = check
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.85, execute: check)
    }

    func installContextMenus(_ makeMenu: () -> NSMenu) {
        // Independent menu instances: AppKit permits only one owning view per NSMenu.
        for panel in inputPanels { panel.contentView?.menu = makeMenu() }
    }
    func show() {
        guard !visible else { return }
        validatePosition()
        visible = true
        scene.setVisible(true)
        canvas.orderFrontRegardless()
        syncHitPanels()
        // Initial pose installation can already have ordered the hit proxies.
        // Always put them in front of the just-raised presentation window.
        for panel in inputPanels where panel.isVisible { panel.orderFrontRegardless() }
        updateRenderCheck(scene.awaitingFrames)
    }
    func hide() {
        guard visible else { return }
        needsSurfaceRefresh = false
        cancelInputRecovery()
        cancelGesture()
        visible = false
        scene.setVisible(false)
        for panel in inputPanels { panel.orderOut(nil) }
        canvas.orderOut(nil)
    }
    /// Re-register the entire surface after WindowServer changes Spaces or displays.
    /// Defer reordering during any press, including one begun in a different application.
    /// There is no idle polling; the one queued retry exists only for this transition.
    func refreshInputPresentation() {
        guard visible else { return }
        needsSurfaceRefresh = true
        finishSurfaceRefresh()
    }

    private func finishSurfaceRefresh() {
        guard visible, needsSurfaceRefresh else { return }
        if primaryIsPressed() {
            guard inputRecovery == nil else { return }
            let retry = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.inputRecovery = nil
                self.finishSurfaceRefresh()
            }
            inputRecovery = retry
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: retry)
            return
        }
        needsSurfaceRefresh = false
        cancelGesture()
        validatePosition()
        canvas.orderFrontRegardless()
        syncHitPanels()
        for panel in inputPanels where panel.isVisible { panel.orderFrontRegardless() }
        updateRenderCheck(scene.awaitingFrames)
    }

    func isPointerOverPet(_ pet: Int, at location: CGPoint = NSEvent.mouseLocation) -> Bool {
        let panel = inputPanels[pet]
        return visible && panel.isVisible && panel.frame.contains(location)
    }

    func syncHitPanels() {
        let (a, b) = scene.currentHitRegions()
        update(a, b)
    }
    private func update(_ a: CGRect?, _ b: CGRect?) {
        let probeToken = PixelSolverTrace.begin("stage_hit_update"); defer { PixelSolverTrace.end(probeToken) }
        guard visible else { return }
        let canvasFrame = canvas.frame
        place(inputPanels[0], DesktopPlacement.inputFrame(a, canvas: canvasFrame))
        place(inputPanels[1], DesktopPlacement.inputFrame(b, canvas: canvasFrame))
    }
    private func place(_ panel: NSPanel, _ frame: CGRect?) {
        let probeToken = PixelSolverTrace.begin("stage_panel_place"); defer { PixelSolverTrace.end(probeToken) }
        guard let frame else {
            if panel.isVisible { panel.orderOut(nil) }
            return
        }
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }
    func anchor(for pet: Int) -> NSRect {
        let p = inputPanels[pet == 1 ? 1 : 0]
        return p.isVisible ? p.frame : NSRect(x: canvas.frame.midX, y: canvas.frame.midY, width: 1, height: 1)
    }
    /// Keep the card outside the pets' entire motion envelope, not just their pose
    /// when the card opened. A pet can land underneath that old position seconds later.
    func vitalsAnchor(for pet: Int) -> NSRect {
        let petFrame = anchor(for: pet)
        return NSRect(x: petFrame.minX, y: canvas.frame.minY,
                      width: petFrame.width, height: canvas.frame.height)
    }

    func usableScreen(near point: NSPoint) -> NSRect {
        (NSScreen.screens.first { $0.frame.contains(point) } ?? canvas.screen ?? NSScreen.main)?.visibleFrame ?? canvas.frame
    }

    func validatePosition() {
        let areas = NSScreen.screens.map(\.visibleFrame)
        if areas.contains(where: { $0.contains(canvas.frame) }) { return }
        if let area = DesktopPlacement.survivingArea(for: canvas.frame, among: areas) {
            moveCanvas(to: canvas.frame.origin, in: area)
        } else {
            centerOnPreferredDisplay()
        }
    }
    func centerOnPreferredDisplay() {
        guard let s = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        let f = s.visibleFrame
        moveCanvas(to: .init(x: f.maxX - canvas.frame.width - 40, y: f.minY + 10), in: f)
    }
    private func moveCanvas(to p: NSPoint, in f: NSRect) {
        let origin = DesktopPlacement.clamp(p, size: canvas.frame.size, inside: f)
        guard canvas.frame.origin != origin else { return }
        canvas.setFrameOrigin(origin)
        syncHitPanels()
        onMove?()
    }

    private func pointInScene(_ location: NSPoint) -> CGPoint {
        let local = renderSurface.convert(canvas.convertPoint(fromScreen: location), from: nil)
        return pixelCanvas == nil ? scene.convertPoint(fromView: local) : local
    }
    private func eventPoint(_ event: NSEvent) -> NSPoint {
        event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
    }
    /// A menu tracking loop can consume the release that belonged to a pet.
    /// Retire both the AppKit press and any SpriteKit drag; late events are then ignored.
    func cancelGesture() {
        if !needsSurfaceRefresh { cancelInputRecovery() }
        if gesture?.dragging == true && gesture?.moveStage == false { scene.endDrag() }
        gesture = nil
    }

    private func cancelInputRecovery() {
        inputRecovery?.cancel(); inputRecovery = nil
    }

    private func begin(_ pet: Int, _ event: NSEvent) {
        guard visible else { return }
        let p = eventPoint(event)
        // A space switch or click into another window can consume the previous
        // release. Clear that held pose before the next press starts a gesture.
        cancelGesture()
        syncHitPanels()
        gesture = Gesture(pet: pet, start: p, time: event.timestamp, origin: canvas.frame.origin,
                          moveStage: !event.modifierFlags.contains(.option))
    }
    private func drag(_ pet: Int, _ event: NSEvent) {
        guard var g = gesture, g.pet == pet else { return }
        let p = eventPoint(event)
        let dx = p.x - g.start.x, dy = p.y - g.start.y
        if !g.dragging {
            guard DesktopPlacement.isDrag(from:g.start,to:p) else { return }
            g.dragging = true
            gesture = g
            onDragStarted?()
            if !g.moveStage {
                scene.beginDrag(pet: g.pet, at: pointInScene(g.start))
                if let held = scene.dragPosition { g.fling.add(held, at: g.time) }
            }
        }
        if g.moveStage {
            let f = usableScreen(near: p)
            moveCanvas(to: NSPoint(x: g.origin.x + dx, y: g.origin.y + dy), in: f)
        } else {
            scene.moveDrag(to: pointInScene(p))
            // Sample the accepted (wall-clamped, unrounded) position for the throw.
            if let held = scene.dragPosition { g.fling.add(held, at: event.timestamp) }
        }
        g.time = event.timestamp
        gesture = g
    }
    private func end(_ pet: Int, _ event: NSEvent) {
        guard var g = gesture, g.pet == pet else { return }
        gesture = nil
        defer { finishSurfaceRefresh() }
        if g.dragging {
            if !g.moveStage {
                let age = event.timestamp - g.time
                // A pause before letting go has no drag events; sample it so it damps the throw.
                if let held = scene.dragPosition { g.fling.add(held, at: event.timestamp) }
                scene.endDrag(velocity: (0..<0.10).contains(age) ? g.fling.velocity : .zero)
            }
        } else if !DesktopPlacement.isDrag(from:g.start,to:eventPoint(event)) {
            onClick?(g.pet)
        }
    }
}
#endif
