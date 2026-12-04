import AppKit
import SpriteKit

// Exercise SpriteKit itself without opening a window or disturbing an installed pet.
@main enum MotionProbe {
    @MainActor static func main() {
        _ = NSApplication.shared
        let view = SKView(frame: NSRect(x: 0, y: 0, width: 308, height: 132))
        let scene = DuetScene(size: view.bounds.size)
        view.presentScene(scene)
        var clock = 5.0
        func advance(_ frames: Int) {
            for _ in 0..<frames where !view.isPaused {
                scene.update(clock); scene.didFinishUpdate(); clock += 1.0/30
            }
        }
        func breathing() -> Bool { view.layer?.animation(forKey: "restingBreath") != nil }
        advance(40)
        precondition(view.isPaused && breathing(), "rest uses compositor, not live physics")
        scene.setVisible(false)
        precondition(view.isPaused && !breathing())
        scene.setVisible(true); scene.setEnergySaving(true); advance(40)
        precondition(view.isPaused && !breathing(), "battery saving suspends decorative motion")
        scene.triggerSolo(pet: 0, index: DuetScore.solos.firstIndex(of:"pounce")!)
        precondition(!view.isPaused && view.preferredFramesPerSecond == 30)
        scene.setEnergySaving(false)
        precondition(view.preferredFramesPerSecond == 60)
        scene.setReducedMotion(true); advance(150)
        precondition(view.isPaused && !breathing())
        scene.setReducedMotion(false); advance(40)
        precondition(view.isPaused && breathing())
        scene.triggerDuo(index: DuetScore.all.count-1)
        precondition(!view.isPaused && !breathing())
        precondition(scene.currentHitRegions().0 != nil && scene.currentHitRegions().1 != nil)
        for name in DuetScore.solos {
            for pet in ["orange","cat"] {
                let still = PetSpriteArt.texture(character:pet,pose:name,frame:1,reducedMotion:true)
                let stable = PetSpriteArt.texture(character:pet,pose:name,frame:3,reducedMotion:true)
                precondition(still === stable, "reduce motion must return same texture across phases")
                let frames = (0..<4).map { PetSpriteArt.texture(character:pet,pose:name,frame:$0) }
                precondition(Set(frames.map(ObjectIdentifier.init)).count >= 2)
                precondition(frames.allSatisfy { $0.size() == CGSize(width:32,height:28) && $0.filteringMode == .nearest })
            }
        }
        print("SpriteKit: 320 frames; 80 distinct pet/action groups; rest, hide/show, saving, Reduce Motion and active gestures passed")
    }
}
