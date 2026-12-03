#if os(macOS)
import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let desktop = DesktopApp()
    let sampling = DesktopSampling { [weak desktop] value in desktop?.accept(value) }
    desktop.onSamplerState = { [weak sampling] enabled, expanded in
        sampling?.set(enabled: enabled, expanded: expanded)
    }
    app.delegate = desktop
    withExtendedLifetime((desktop, sampling)) { app.run() }
}
#else
import Foundation
FileHandle.standardError.write(Data("Pixel Duet requires macOS 14 or later.\n".utf8))
#endif
