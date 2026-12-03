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
    static let size = NSSize(width: 230, height: 118)
    let scene = DuetScene(size: DesktopStage.size)
    private let view = SKView(frame: NSRect(origin: .zero, size: DesktopStage.size))
    private let canvas = SurfacePanel(size: DesktopStage.size, passThrough: true)
    private let inputPanels = [SurfacePanel(size: .zero, passThrough: false),
                               SurfacePanel(size: .zero, passThrough: false)]
    private(set) var visible = false
    var onClick: ((Int) -> Void)?
    var onMove: (() -> Void)?
    var menus: (() -> NSMenu)?
    var onVisibility: ((Bool) -> Void)?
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
        canvas.contentView = view
        view.allowsTransparency = true
        view.ignoresSiblingOrder = true
        view.autoresizingMask = [.width, .height]
        for (index, panel) in inputPanels.enumerated() {
            let hit = PetInput()
            hit.setAccessibilityElement(true)
            hit.setAccessibilityRole(.button)
            hit.setAccessibilityLabel(index == 0 ? DuetCopy.pick("Orange pet", "橙色小宠")
                                             : DuetCopy.pick("Purple cat", "紫色猫猫"))
            hit.setAccessibilityHelp(DuetCopy.pick("Show Mac vitals and change expression.", "查看 Mac 状态并变换表情。"))
            hit.primaryAction = { [weak self] in self?.onClick?(index) }
            hit.down = { [weak self] event in self?.begin(index, event) }
            hit.drag = { [weak self] event in self?.drag(event) }
            hit.up = { [weak self] event in self?.end(event) }
            panel.contentView = hit
        }
        scene.onHitRegionsChanged = { [weak self] first, second in self?.update(first, second) }
        view.presentScene(scene)
        centerOnPreferredDisplay()
    }

    func installContextMenus() {
        // Independent menu instances: AppKit permits only one owning view per NSMenu.
        for panel in inputPanels { panel.contentView?.menu = menus?() }
    }
    func show() {
        guard !visible else { return }
        visible = true
        validatePosition()
        canvas.orderFrontRegardless()
        scene.setVisible(true)
        syncHitPanels()
        onVisibility?(true)
    }
    func hide() {
        guard visible else { return }
        if gesture?.dragging == true && gesture?.moveStage == false { scene.endDrag() }
        gesture = nil
        visible = false
        scene.setVisible(false)
        for panel in inputPanels { panel.orderOut(nil) }
        canvas.orderOut(nil)
        onVisibility?(false)
    }
    func syncHitPanels() {
        let (a, b) = scene.currentHitRegions()
        update(a, b)
    }
    private func update(_ a: CGRect?, _ b: CGRect?) {
        guard visible else { return }
        for (i, rect) in [a, b].enumerated() {
            let panel = inputPanels[i]
            guard let rect, !rect.isNull, !rect.isEmpty,
                  rect.minX.isFinite, rect.minY.isFinite, rect.maxX.isFinite, rect.maxY.isFinite else {
                if panel.isVisible { panel.orderOut(nil) }
                continue
            }
            let p = scene.convertPoint(toView: NSPoint(x: rect.minX, y: rect.minY))
            let q = scene.convertPoint(toView: NSPoint(x: rect.maxX, y: rect.maxY))
            let local = NSRect(x: min(p.x, q.x), y: min(p.y, q.y), width: abs(q.x-p.x), height: abs(q.y-p.y))
            let clipped = local.intersection(view.bounds)
            guard !clipped.isEmpty else { if panel.isVisible { panel.orderOut(nil) }; continue }
            let screen = canvas.convertToScreen(view.convert(clipped, to: nil)).integral
            if panel.frame != screen { panel.setFrame(screen, display: false) }
            if !panel.isVisible { panel.orderFrontRegardless() }
        }
    }
    func anchor(for pet: Int) -> NSRect {
        let p = inputPanels[pet == 1 ? 1 : 0]
        return p.isVisible ? p.frame : NSRect(x: canvas.frame.midX, y: canvas.frame.midY, width: 1, height: 1)
    }
    var usableScreen: NSRect {
        (canvas.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? canvas.frame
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
    private func begin(_ pet: Int, _ event: NSEvent) {
        let p = eventPoint(event)
        gesture = Gesture(pet: pet, start: p, last: p, time: event.timestamp, origin: canvas.frame.origin,
                          moveStage: event.modifierFlags.contains(.option))
    }
    private func drag(_ event: NSEvent) {
        guard var g = gesture else { return }
        let p = eventPoint(event)
        let dx = p.x - g.start.x, dy = p.y - g.start.y
        if !g.dragging {
            guard hypot(dx, dy) >= 3 else { return }
            g.dragging = true
            if !g.moveStage { scene.beginDrag(pet: g.pet, at: pointInScene(g.start)) }
        }
        if g.moveStage {
            let f = NSScreen.screens.first(where: { $0.frame.contains(p) })?.visibleFrame ?? usableScreen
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
