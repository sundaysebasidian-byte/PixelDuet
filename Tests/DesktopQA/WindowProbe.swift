#if os(macOS)
import AppKit
import SwiftUI

/// These are private, never-ordered test windows, not screenshots or a GUI test runner.
@main enum WindowProbe {
    @MainActor static func main() {
        _ = NSApplication.shared
        let app = DesktopApp()
        let menu = NSMenu()
        app.menuNeedsUpdate(menu)
        let actions = menu.items.compactMap(\.submenu).flatMap(\.items)
        precondition(actions.count >= 48)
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
}
#endif
