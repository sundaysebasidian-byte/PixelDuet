#if os(macOS)
import AppKit
import SwiftUI
import SpriteKit
import Combine

/// The optional lifecycle probe briefly orders only this process’s synthetic pet windows.
@main enum WindowProbe {
    @MainActor static func main() {
        _ = NSApplication.shared
        verifyPresentation()
        verifyInputGeometry()
        if CommandLine.arguments.contains("--lifecycle") { verifyPresence() }
        let app = DesktopApp()
        let menu = NSMenu()
        app.menuNeedsUpdate(menu)
        let groups = menu.items.compactMap(\.submenu).map(\.items)
        precondition(groups.map(\.count) == [40, 40, 36], "missing selectable expressions/duets")
        precondition(groups.allSatisfy { Set($0.map(\.title)).count == $0.count })
        let actions = groups.flatMap { $0 }
        precondition(actions.allSatisfy { $0.action != nil && $0.target === app })
        for _ in 0..<20 {
            app.menuNeedsUpdate(menu)
            let now = menu.items.compactMap(\.submenu).flatMap(\.items)
            precondition(now.count == actions.count && zip(now, actions).allSatisfy { $0.0 === $0.1 })
        }
        let card = GlassVitalsWindow(state: VitalsPresentation(), onClose: {})
        card.applyBackdrop(solid: true)
        guard let host = card.contentView as? NSHostingView<VitalsCard> else {
            fatalError("Reduce Transparency must remove the blur/compositing view")
        }
        card.applyBackdrop(solid: false)
        guard let glass = card.contentView else { fatalError("missing glass") }
        precondition(glass !== host && host.isDescendant(of: glass))
        card.applyBackdrop(solid: false)
        precondition(card.contentView === glass)
        card.applyBackdrop(solid: true)
        precondition(card.contentView === host)
        precondition(!card.isVisible)
        print("desktop windows: stable \(actions.count) menu actions, 20 reopens; blur off/on/off, host preserved")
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

    @MainActor private static func verifyPresentation() {
        let state = VitalsPresentation()
        var updates = 0
        let subscription = state.objectWillChange.sink { updates += 1 }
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
        withExtendedLifetime(subscription) {}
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
