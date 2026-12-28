#if os(macOS)
import AppKit
import SpriteKit
import QuartzCore
import Metal
import CoreFoundation

/// Bounded color-profile relabel cache; ownership is the main actor/surface.
@MainActor struct PixelColorRelabelCache {
    private struct Entry {
        let original: CGImage
        let output: CGImage
    }
    private var entries: [Entry?] = .init(repeating: nil, count: 4)
    private var profile: CGColorSpace?
    mutating func reset() {
        for i in entries.indices { entries[i] = nil }
        profile = nil
    }
    mutating func image(_ original: CGImage, destination: CGColorSpace?) -> CGImage {
        let sameProfile: Bool
        switch (profile, destination) {
        case (nil, nil): sameProfile = true
        case let (a?, b?): sameProfile = PixelCacheTrace.timed("profile_equality") { CFEqual(a, b) }
        default: sameProfile = false
        }
        if !sameProfile {
            PixelCacheTrace.note("profile_reset")
            reset()
            profile = destination
        }
        guard let destination else { return original }
        for i in entries.indices {
            if let hit = entries[i], hit.original === original {
                PixelCacheTrace.note("color_lru_hit")
                for j in i..<(entries.count - 1) { entries[j] = entries[j + 1] }
                entries[entries.count - 1] = hit
                return hit.output
            }
        }
        // A failed relabel is not cached; preserve the original retry semantics.
        PixelCacheTrace.note("color_lru_miss")
        let relabeled = PixelCacheTrace.timed("relabel_copy") { original.copy(colorSpace: destination) }
        guard let output = relabeled else { PixelCacheTrace.note("color_relabel_failure"); return original }
        for j in 0..<(entries.count - 1) { entries[j] = entries[j + 1] }
        entries[entries.count - 1] = Entry(original: original, output: output)
        return output
    }
}

/// SpriteKit still steps the original scene, contacts and score. Two small layers
/// show the original pixel data without allocating a Metal drawable per frame.
@MainActor final class PixelCanvas: NSView, DuetFrameClock {
    private let solver: SKRenderer
    private let sprites = [CALayer(), CALayer()]
    private var originals: [CGImage?] = [nil, nil]
    private var colorCaches = [PixelColorRelabelCache(), PixelColorRelabelCache()]
    private var displayed: [CGImage?] = [nil,nil]
    private var ticker: DispatchSourceTimer?
    private var simulatedTime: TimeInterval = 1
    private var previousTick: TimeInterval?
    var preferredFramesPerSecond = 30 {
        didSet { if oldValue != preferredFramesPerSecond && !isPaused { restartClock() } }
    }
    var isPaused = true {
        didSet {
            guard oldValue != isPaused else { return }
            previousTick = nil
            if isPaused { ticker?.cancel(); ticker = nil }
            else { restartClock() }
        }
    }
    init?(frame: NSRect, scene: DuetScene) {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        solver = SKRenderer(device: device)
        super.init(frame: frame)
        // Layer-hosting, not layer-backing: this transparent container never
        // draws a 308×132 backing image; only the two original sprite layers do.
        let container = CALayer()
        container.frame = bounds
        self.layer = container
        wantsLayer = true
        for sprite in sprites {
            sprite.bounds = CGRect(x:0,y:0,width:64,height:56)
            sprite.magnificationFilter = .nearest
            sprite.minificationFilter = .nearest
            sprite.actions = ["contents":NSNull(),"position":NSNull(),"bounds":NSNull(),"orderIn":NSNull(),"orderOut":NSNull()]
            layer?.addSublayer(sprite)
        }
        autoresizingMask = [.width,.height]
        solver.scene = scene
    }
    required init?(coder: NSCoder) { return nil }
    // SpriteKit interprets the atlas RGB bytes in the screen's native profile.
    // Relabel (not convert) the same immutable bytes; otherwise a wide-gamut
    // external screen desaturates the characters noticeably after this change.
    private func refreshColor(_ pet: Int) {
        let traceStart = PixelCacheTrace.begin(); defer { PixelCacheTrace.end("refresh_color", traceStart) }
        guard let image = originals[pet] else { return }
        let destination = PixelCacheTrace.timed("screen_profile_lookup") { window?.screen?.colorSpace?.cgColorSpace }
        PixelCacheTrace.note(destination == nil ? "destination_nil" : "destination_present")
        let output = PixelCacheTrace.timed("color_cache_request") { colorCaches[pet].image(image, destination: destination) }
        if displayed[pet] !== output {
            displayed[pet] = output
            PixelCacheTrace.timed("contents_write") { sprites[pet].contents = output }
        }
    }
    func show(_ image: CGImage, for pet: Int) {
        originals[pet] = image
        refreshColor(pet)
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        PixelCacheTrace.note("backing_changed")
        for pet in originals.indices {
            colorCaches[pet].reset()
            displayed[pet] = nil
            refreshColor(pet)
        }
    }
    func place(_ pet: Int, at point: CGPoint) {
        let snapped = CGPoint(x:point.x.rounded(),y:point.y.rounded())
        if sprites[pet].position != snapped { sprites[pet].position = snapped }
    }
    func restartClock() {
        ticker?.cancel()
        guard !isPaused else { ticker = nil; return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        let period = DispatchTimeInterval.nanoseconds(1_000_000_000 / max(preferredFramesPerSecond,1))
        timer.schedule(deadline:.now(),repeating:period,leeway:.milliseconds(1))
        timer.setEventHandler { [weak self] in
            guard let self, !self.isPaused else { return }
            let now = CACurrentMediaTime()
            // Never integrate hours of sleep or the elapsed span of a paused score.
            // Use exactly the scene's normal wall-clock intervals during playback.
            if let last = self.previousTick { self.simulatedTime += max(0,min(now-last,0.25)) }
            self.previousTick = now
            PixelCacheTrace.timed("solver_update") { self.solver.update(atTime: self.simulatedTime) }
        }
        ticker = timer; timer.resume()
    }
    deinit { ticker?.cancel() }
}
#endif
