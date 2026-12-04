#if os(macOS)
import AppKit
import SwiftUI

/// Immutable presentation data: nil means unavailable, never a synthetic zero.
struct DisplayVitals: Equatable {
    var cpu: Double?
    var memory: Double?
    var battery: Double?
    var batteryCaption: String?
    var onBatteryPower = false
}

@MainActor final class VitalsPresentation: ObservableObject {
    @Published private(set) var values = DisplayVitals()
    func accept(_ next: DisplayVitals) {
        let displayed = DisplayVitals(cpu: Self.percent(next.cpu), memory: Self.percent(next.memory),
                                     battery: Self.percent(next.battery), batteryCaption: next.batteryCaption)
        if displayed != values { values = displayed }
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

struct VitalsCard: View {
    @ObservedObject var state: VitalsPresentation
    var close: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    private var foreground: Color { scheme == .dark ? .white : Color(white: 0.095) }
    private var tint: Color { scheme == .dark ? Color(white: 0.09) : Color(white: 0.98) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "waveform.path.ecg").font(.system(size: 14, weight: .semibold))
                    .accessibilityHidden(true)
                Text(DuetCopy.pick("Mac vitals", "Mac 状态"))
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                        .frame(width: 24, height: 24)
                        .background(foreground.opacity(0.10), in: Circle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel(DuetCopy.pick("Close vitals", "关闭状态面板"))
            }
            VStack(spacing: 11) {
                meter("CPU", "cpu", state.values.cpu, accent: .init(red: 0.79, green: 0.41, blue: 0.24))
                meter(DuetCopy.pick("Memory", "内存"), "memorychip", state.values.memory,
                      accent: .init(red: 0.60, green: 0.49, blue: 0.83))
                meter(DuetCopy.pick("Battery", "电量"), VitalsPresentation.batterySymbol(state.values.battery), state.values.battery,
                      accent: .init(red: 0.70, green: 0.56, blue: 0.30), missing: state.values.batteryCaption)
            }
        }
        .foregroundStyle(foreground).padding(15)
        .frame(width: 248, height: 145)
        .background(tint.opacity(opaque || contrast == .increased ? 1 : (scheme == .dark ? 0.33 : 0.41)),
                    in: RoundedRectangle(cornerRadius: 21, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 21, style: .continuous)
                .strokeBorder(foreground.opacity(contrast == .increased ? 0.48 : 0.15), lineWidth: 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func meter(_ name: String, _ icon: String, _ percent: Double?,
                       accent: Color, missing: String? = nil) -> some View {
        let value = percent
        let text = value.map { "\(Int($0))%" } ?? missing ?? "—"
        return HStack(spacing: 7) {
            Image(systemName: icon).font(.system(size: 12)).frame(width: 15)
            Text(name).font(.system(size: 11, weight: .medium)).frame(width: 45, alignment: .leading)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(foreground.opacity(0.13))
                    if let value, value > 0 {
                        Capsule().fill(accent).frame(width: proxy.size.width * CGFloat(value) / 100.0)
                    }
                }
            }.frame(height: 4)
            Text(text).font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.84)
                .frame(width: 48, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(name))
        .accessibilityValue(Text(value == nil && missing == nil ? DuetCopy.pick("Unavailable", "暂无读数") : text))
    }
}

/// Nonactivating glass card: the pets never have to steal focus just to show local readings.
@MainActor final class GlassVitalsWindow: NSPanel {
    static let cardSize = NSSize(width: 248, height: 145)
    private let glassRadius: CGFloat = 21
    private let closeVitals: () -> Void
    private let host: NSHostingView<VitalsCard>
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
        host = NSHostingView(rootView: VitalsCard(state: state, close: onClose))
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
