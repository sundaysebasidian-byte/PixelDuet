import AppKit
import SpriteKit

/// Native SpriteKit graph with no ordered windows or dependence on display-link timing.
@main enum SceneProbe {
    @MainActor static func main() {
        _ = NSApplication.shared
        func makeScene() -> (SKView, DuetScene) {
            let size = CGSize(width: 308, height: 132)
            let view = SKView(frame: CGRect(origin: .zero, size: size))
            let scene = DuetScene(size: size)
            view.presentScene(scene)
            return (view, scene)
        }
        if CommandLine.arguments.contains("--bench") {
            let (view, scene) = makeScene()
            scene.triggerSolo(pet: 0, index: 0)
            var measurements = [Double]()
            for i in 0..<10 {
                let start = ProcessInfo.processInfo.systemUptime
                // Render completions with a grounded pair in a face-only beat.
                for _ in 0..<30_000 { scene.didFinishUpdate() }
                if i > 0 { measurements.append((ProcessInfo.processInfo.systemUptime - start) * 1000) }
            }
            precondition(scene.currentHitRegions().0 != nil && scene.currentHitRegions().1 != nil)
            print("30,000 native grounded render completions, median ms: \(measurements.sorted()[4])")
            withExtendedLifetime(view) {}
            return
        }

        func tick(_ scene: DuetScene, _ t: Double) {
            scene.update(t)
            scene.didFinishUpdate()
        }
        func orange(_ scene: DuetScene) -> SKSpriteNode {
            scene.children[0].children[0] as! SKSpriteNode
        }
        func texture(_ pose: String, _ frame: Int = 0) -> SKTexture {
            PetSpriteArt.texture(character: "orange", pose: pose, frame: frame)
        }
        let selected = CommandLine.arguments.dropFirst().first
        func runs(_ name: String) -> Bool { selected == nil || selected == name }
        if runs("settle") {
            let (view, scene) = makeScene()
            tick(scene, 0); tick(scene, 0.2); tick(scene, 0.4)
            precondition(!view.isPaused && scene.physicsWorld.speed == 0, "physics must freeze before the last resting frame")
            tick(scene, 0.41)
            precondition(!view.isPaused, "the final frame must reach SpriteKit before pausing")
            RunLoop.main.run(until:Date().addingTimeInterval(0.02))
            precondition(view.isPaused)
        }
        if runs("rest-race") {
            let (view, scene) = makeScene()
            tick(scene, 0); tick(scene, 0.2); tick(scene, 0.4); tick(scene, 0.41)
            scene.triggerDuo(index: 1)
            RunLoop.main.run(until:Date().addingTimeInterval(0.02))
            precondition(!view.isPaused && scene.physicsWorld.speed == 1,
                         "an old rest request must not pause a fresh cue")
        }
        if runs("quiet") {
            let (view, scene) = makeScene()
            scene.setBehavior(.quiet)
            tick(scene, 0); tick(scene, 0.2); tick(scene, 0.4)
            scene.updateVitals(cpuPercent: 99, memoryPercent: nil, batteryPercent: nil)
            precondition(orange(scene).texture === texture("hot"), "rest-pending sample stranded an old face")
            tick(scene, 0.41)
            RunLoop.main.run(until:Date().addingTimeInterval(0.02))
            precondition(view.isPaused)
            scene.updateVitals(cpuPercent: 1, memoryPercent: nil, batteryPercent: nil)
            precondition(orange(scene).texture === texture("idle") && !view.isPaused)
            tick(scene, 0.48)
            RunLoop.main.run(until:Date().addingTimeInterval(0.02))
            precondition(view.isPaused, "resting telemetry requires just one frame")
        }
        if runs("visibility") {
            let (view, scene) = makeScene()
            let origin = scene.children[0].position
            scene.beginDrag(pet: 0, at: origin)
            scene.moveDrag(to: CGPoint(x: origin.x, y: origin.y + 25))
            precondition(scene.children[0].position.y > origin.y)
            scene.setVisible(false)
            scene.setVisible(true)
            precondition(scene.children[0].position.y == origin.y && scene.children[0].physicsBody?.velocity == .zero,
                         "a hidden mid-drag pet returned still suspended in the air")
            withExtendedLifetime(view) {}
        }
        if runs("sequence") {
            let (view, scene) = makeScene()
            scene.setVisible(false)
            scene.triggerSolo(pet: 0)
            scene.setVisible(true)
            scene.triggerSolo(pet: 0)
            precondition(orange(scene).texture === texture(DuetScore.solos[13]), "an invisible cue consumed the first action")
            withExtendedLifetime(view) {}
        }
        if runs("hidden-style") {
            let (view, scene) = makeScene()
            scene.beginDrag(pet: 0, at: scene.children[0].position)
            let held = orange(scene).texture
            precondition(held === texture("curious"))
            scene.setVisible(false)
            scene.setReducedMotion(true)
            precondition(view.isPaused && orange(scene).texture === held, "hidden accessibility toggle changed the sprite texture")
            scene.setVisible(true)
            let first = PetSpriteArt.texture(character: "orange", pose: "idle", frame: 0, reducedMotion: true)
            precondition(orange(scene).texture === first, "the first shown frame should reflect the deferred accessibility change")
        }
        if runs("repeat") {
            let (view, scene) = makeScene()
            let pose = DuetScore.solos.first { texture($0, 0) !== texture($0, 1) }!
            let index = DuetScore.solos.firstIndex(of: pose)!
            scene.triggerSolo(pet: 0, index: index)
            tick(scene, 0); tick(scene, 0.07); tick(scene, 0.14)
            precondition(orange(scene).texture === texture(pose, 1))
            scene.triggerSolo(pet: 0, index: index)
            precondition(orange(scene).texture === texture(pose, 0), "repeated explicit action didn't restart the animation")
            withExtendedLifetime(view) {}
        }
        print("native scene: one-frame resting faces, frozen final pose, hidden drag cleanup, click order, repeat phase")
    }
}
