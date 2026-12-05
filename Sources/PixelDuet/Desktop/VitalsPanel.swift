#if os(macOS)
import AppKit

/// Immutable presentation data: nil means unavailable, never a synthetic zero.
struct DisplayVitals: Equatable {
    var cpu: Double?
    var memory: Double?
    var battery: Double?
    var batteryCaption: String?
    var onBatteryPower = false
}

@MainActor final class VitalsPresentation {
    private(set) var values = DisplayVitals()
    var didChange: ((DisplayVitals) -> Void)?
    func accept(_ next: DisplayVitals) {
        let displayed = DisplayVitals(cpu: Self.percent(next.cpu), memory: Self.percent(next.memory),
                                     battery: Self.percent(next.battery), batteryCaption: next.batteryCaption)
        if displayed != values { values = displayed; didChange?(displayed) }
    }
    private static func percent(_ value: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        return min(max(0, value), 100).rounded()
    }
    static func batterySymbol(_ percent: Double?) -> String {
        guard let percent else { return "minus" }
        return "battery.\(Int((percent / 25).rounded()) * 25)percent"
    }
}

enum DuetCopy {
    // Resolved once: menus and the card call this for every string they build,
    // and macOS relaunches apps to apply a new language anyway.
    private static let prefersChinese = Locale.preferredLanguages.first?.hasPrefix("zh") == true
    static func pick(_ english: String, _ chinese: String) -> String {
        prefersChinese ? chinese : english
    }
}

/// Nonactivating glass card: the pets never have to steal focus just to show local readings.
@MainActor final class GlassVitalsWindow: NSPanel {
    static let cardSize = NSSize(width: 248, height: 145)
    private let glassRadius: CGFloat = 21
    private let closeVitals: () -> Void
    private let host: NativeVitalsCard
    private var solidBackdrop: Bool?
    var onHover: ((Bool) -> Void)?
    private var hoverTracking: NSTrackingArea?
    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { closeVitals() }

    init(state: VitalsPresentation, onClose: @escaping () -> Void) {
        closeVitals = onClose
        host = NativeVitalsCard(state: state, close: onClose)
        super.init(contentRect: NSRect(origin: .zero, size: Self.cardSize),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = DuetCopy.pick("Mac vitals", "Mac 状态")
        level = .floating
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        animationBehavior = .utilityWindow
        host.autoresizingMask = [.width, .height]
        refreshAccessibilityAppearance()
    }

    func refreshAccessibilityAppearance() {
        let workspace = NSWorkspace.shared
        applyBackdrop(solid: workspace.accessibilityDisplayShouldReduceTransparency ||
                             workspace.accessibilityDisplayShouldIncreaseContrast)
    }

    /// A solid preference removes the compositing view itself, not just its tint.
    func applyBackdrop(solid: Bool) {
        guard solidBackdrop != solid else { return }
        solidBackdrop = solid
        if let hoverTracking { contentView?.removeTrackingArea(hoverTracking) }
        defer {
            let tracking = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                          owner: self, userInfo: nil)
            hoverTracking = tracking
            contentView?.addTrackingArea(tracking)
        }
        host.removeFromSuperview()
        host.frame = NSRect(origin: .zero, size: Self.cardSize)
        if solid {
            contentView = host
            return
        }
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: host.frame)
            glass.style = .clear
            glass.cornerRadius = glassRadius
            glass.contentView = host
            contentView = glass
            return
        }
        #endif
        let material = NSVisualEffectView(frame: host.frame)
        material.material = .popover
        material.blendingMode = .behindWindow
        material.state = .active
        material.wantsLayer = true
        material.layer?.cornerRadius = glassRadius
        material.layer?.masksToBounds = true
        material.addSubview(host)
        contentView = material
    }

    func show(near anchor: NSRect, in visibleFrame: NSRect) {
        align(near: anchor, in: visibleFrame)
        if !isVisible { orderFrontRegardless() }
    }

    func align(near anchor: NSRect, in visibleFrame: NSRect) {
        let origin = DesktopPlacement.cardOrigin(near: anchor, size: frame.size, inside: visibleFrame)
        if frame.origin != origin { setFrameOrigin(origin) }
    }
}
#endif
