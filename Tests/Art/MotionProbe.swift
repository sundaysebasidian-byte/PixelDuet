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
        func breathing() -> CAAnimation? { view.layer?.animation(forKey: "restingBreath") }
        let pets = scene.children
        precondition(pets.count == 2)
        let sprites = pets.map { $0.children[0] as! SKSpriteNode }
        func verifyRestTextures(reduced: Bool = false) {
            for (i, character) in ["orange","cat"].enumerated() {
                let idle = PetSpriteArt.texture(character:character,pose:"idle",frame:0,reducedMotion:reduced)
                precondition(sprites[i].texture === idle, "rest must retain exact frame-zero idle sprite")
            }
        }
        advance(40)
        precondition(view.isPaused && breathing() != nil, "rest uses compositor, not live physics")
        precondition(breathing()?.repeatCount == 0, "compositor work must stop between breathing pulses")
        verifyRestTextures()
        scene.setVisible(false)
        precondition(view.isPaused && breathing() == nil)
        scene.setVisible(true); scene.setEnergySaving(true); advance(40)
        precondition(view.isPaused && breathing() == nil, "battery saving suspends decorative motion")
        scene.triggerSolo(pet: 0, index: DuetScore.solos.firstIndex(of:"pounce")!)
        precondition(!view.isPaused && view.preferredFramesPerSecond == 20)
        scene.setEnergySaving(false)
        precondition(view.preferredFramesPerSecond == 30)
        scene.setReducedMotion(true); advance(150)
        precondition(view.isPaused && breathing() == nil)
        verifyRestTextures(reduced:true)
        scene.setReducedMotion(false); advance(40)
        precondition(view.isPaused && breathing() != nil)
        let pickup = pets[0].position
        scene.beginDrag(pet:0,at:pickup)
        precondition(!view.isPaused && view.preferredFramesPerSecond == 60)
        precondition(pets[0].physicsBody?.isDynamic == false)
        let moved = CGPoint(x:pickup.x+45,y:pickup.y+40)
        scene.moveDrag(to:moved)
        precondition(pets[0].position == moved && scene.currentHitRegions().0?.contains(moved) == true)
        advance(20)
        precondition(view.isPaused && breathing() == nil, "stable held pair should not keep drawing")
        let target = CGPoint(x:pickup.x+48,y:pickup.y+44)
        scene.moveDrag(to:target)
        precondition(!view.isPaused && pets[0].position == target, "move after held pause must wake")
        scene.endDrag(velocity:CGVector(dx:300,dy:305))
        precondition(pets[0].physicsBody?.isDynamic == true)
        precondition(pets[0].physicsBody?.velocity.dx == 260 && pets[0].physicsBody?.velocity.dy == 280)
        precondition(!view.isPaused && view.preferredFramesPerSecond == 30)
        advance(100)
        precondition(view.isPaused)
        verifyRestTextures()
        scene.triggerDuo(index: DuetScore.all.count-1)
        precondition(!view.isPaused && breathing() == nil)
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
        print("SpriteKit: 320 frames; 80 distinct pet/action groups; rest, hide/show, saving, Reduce Motion, exact resting textures and drag/hold/wake/release passed")
    }
}
