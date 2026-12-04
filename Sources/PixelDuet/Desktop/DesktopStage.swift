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
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor private final class PetInput: NSView {
    var down: ((NSEvent) -> Void)?
    var drag: ((NSEvent) -> Void)?
    var up: ((NSEvent) -> Void)?
    var primaryAction: (() -> Void)?
    var hover: ((Bool) -> Void)?
    private var tracking: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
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
        guard let primaryAction else { return false }
        primaryAction()
        return true
    }
}

/// A click-through render surface and two moving pet-sized input panels. No keyboard,
/// screen recording, accessibility or global mouse monitors are installed.
@MainActor final class DesktopStage {
    static let size = NSSize(width: 308, height: 132)
    let scene = DuetScene(size: DesktopStage.size)
    private let view = SKView(frame: NSRect(origin: .zero, size: DesktopStage.size))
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
        var last: NSPoint
        var time: TimeInterval
        let origin: NSPoint
        let moveStage: Bool
        var dragging = false
        var velocity = CGVector.zero
    }
    private var gesture: Gesture?

    init() {
        // Configure the native surface before AppKit attaches it to the window.
        view.allowsTransparency = true
        canvas.contentView = view
        view.ignoresSiblingOrder = true
        view.autoresizingMask = [.width, .height]
        for (index, panel) in inputPanels.enumerated() {
            let hit = PetInput()
            hit.setAccessibilityElement(true)
            hit.setAccessibilityRole(.button)
            hit.setAccessibilityLabel(index == 0 ? DuetCopy.pick("Orange pet", "橙色小宠")
                                             : DuetCopy.pick("Purple cat", "紫色猫猫"))
            hit.setAccessibilityHelp(DuetCopy.pick("Click to change expression; drag to move the pets.", "点按变换表情，拖动移动桌宠。"))
            hit.primaryAction = { [weak self] in self?.onClick?(index) }
            hit.down = { [weak self] event in self?.begin(index, event) }
            hit.drag = { [weak self] event in self?.drag(event) }
            hit.up = { [weak self] event in self?.end(event) }
            hit.hover = { [weak self] inside in
                guard let self, self.visible, self.gesture?.dragging != true else { return }
                self.onHover?(index, inside)
            }
            panel.contentView = hit
        }
        scene.onHitRegionsChanged = { [weak self] first, second in self?.update(first, second) }
        scene.setVisible(false)
        view.presentScene(scene)
        centerOnPreferredDisplay()
    }

    func installContextMenus(_ makeMenu: () -> NSMenu) {
        // Independent menu instances: AppKit permits only one owning view per NSMenu.
        for panel in inputPanels { panel.contentView?.menu = makeMenu() }
    }
    func show() {
        guard !visible else { return }
        visible = true
        validatePosition()
        scene.setVisible(true)
        canvas.orderFrontRegardless()
        syncHitPanels()
    }
    func hide() {
        guard visible else { return }
        cancelGesture()
        visible = false
        scene.setVisible(false)
        for panel in inputPanels { panel.orderOut(nil) }
        canvas.orderOut(nil)
    }
    /// Re-register hit targets when WindowServer changes Spaces or displays.
    /// Don't keep forcing them above system overlays or run a background poll.
    func refreshInputPresentation() {
        guard visible else { return }
        // A live drag owns the tracking session until mouse-up; a switch can
        // also consume that event, so only keep it while the button is held.
        guard NSEvent.pressedMouseButtons & 1 == 0 else { return }
        cancelGesture()
        syncHitPanels()
        for panel in inputPanels where panel.isVisible {
            panel.orderFrontRegardless()
        }
    }

    func syncHitPanels() {
        let (a, b) = scene.currentHitRegions()
        update(a, b)
    }
    private func update(_ a: CGRect?, _ b: CGRect?) {
        guard visible else { return }
        let canvasFrame = canvas.frame
        place(inputPanels[0], DesktopPlacement.inputFrame(a, canvas: canvasFrame))
        place(inputPanels[1], DesktopPlacement.inputFrame(b, canvas: canvasFrame))
    }
    private func place(_ panel: NSPanel, _ frame: CGRect?) {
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
        scene.convertPoint(fromView: view.convert(canvas.convertPoint(fromScreen: location), from: nil))
    }
    private func eventPoint(_ event: NSEvent) -> NSPoint {
        event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
    }
    private func cancelGesture() {
        if gesture?.dragging == true && gesture?.moveStage == false { scene.endDrag() }
        gesture = nil
    }

    private func begin(_ pet: Int, _ event: NSEvent) {
        // A space switch or click into another window can consume the previous
        // release. Clear that held pose before the next press starts a gesture.
        cancelGesture()
        syncHitPanels()
        let p = eventPoint(event)
        gesture = Gesture(pet: pet, start: p, last: p, time: event.timestamp, origin: canvas.frame.origin,
                          moveStage: !event.modifierFlags.contains(.option))
    }
    private func drag(_ event: NSEvent) {
        guard var g = gesture else { return }
        let p = eventPoint(event)
        let dx = p.x - g.start.x, dy = p.y - g.start.y
        if !g.dragging {
            guard hypot(dx, dy) >= 3 else { return }
            g.dragging = true
            gesture = g
            onDragStarted?()
            if !g.moveStage { scene.beginDrag(pet: g.pet, at: pointInScene(g.start)) }
        }
        if g.moveStage {
            let f = usableScreen(near: p)
            moveCanvas(to: NSPoint(x: g.origin.x + dx, y: g.origin.y + dy), in: f)
        } else {
            let now = pointInScene(p), before = pointInScene(g.last)
            let dt = CGFloat(max(event.timestamp - g.time, 1.0 / 240))
            g.velocity = CGVector(dx: max(-400, min(400, (now.x - before.x) / dt)),
                                  dy: max(-400, min(400, (now.y - before.y) / dt)))
            scene.moveDrag(to: now)
        }
        g.last = p
        g.time = event.timestamp
        gesture = g
    }
    private func end(_ event: NSEvent) {
        guard let g = gesture else { return }
        gesture = nil
        if g.dragging {
            if !g.moveStage { scene.endDrag(velocity: event.timestamp - g.time < 0.10 ? g.velocity : .zero) }
        } else { onClick?(g.pet) }
    }
}
#endif
