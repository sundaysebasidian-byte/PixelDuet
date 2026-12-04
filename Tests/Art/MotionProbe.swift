import AppKit
import SpriteKit

// Exercise SpriteKit itself without opening a window or disturbing an installed pet.
@main enum MotionProbe {
    @MainActor static func main() {
        _ = NSApplication.shared
        let view = SKView(frame: NSRect(x: 0, y: 0, width: 308, height: 132))
        let nativeLayerPreference = view.wantsLayer
        let scene = DuetScene(size: view.bounds.size)
        scene.setVisible(false)
        view.presentScene(scene)
        precondition(view.isPaused)
        var clock = 5.0
        func advance(_ frames: Int) {
            for _ in 0..<frames where !view.isPaused {
                scene.update(clock); scene.didFinishUpdate(); clock += 1.0/30
            }
        }
        precondition(view.wantsLayer == nativeLayerPreference, "Do not replace SpriteKit's own renderer setup")
        precondition(view.allowsTransparency && scene.backgroundColor.alphaComponent == 0)
        func verifyNativePixels() {
            guard let texture = view.texture(from:scene,crop:CGRect(origin:.zero,size:scene.size)) else {
                fatalError("SpriteKit did not produce a frame")
            }
            let image = texture.cgImage()
            let width = image.width, height = image.height
            var pixels = [UInt8](repeating:0,count:width*height*4)
            pixels.withUnsafeMutableBytes { bytes in
                let context = CGContext(data:bytes.baseAddress,width:width,height:height,
                    bitsPerComponent:8,bytesPerRow:width*4,space:CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
                context.draw(image,in:CGRect(x:0,y:0,width:width,height:height))
            }
            var orange = 0, lavender = 0, clear = 0
            for i in stride(from:0,to:pixels.count,by:4) {
                let r = Int(pixels[i]), g = Int(pixels[i+1]), b = Int(pixels[i+2]), a = pixels[i+3]
                if a < 5 { clear += 1 }
                if a > 240 && r > b+40 && r > g+30 { orange += 1 }
                if a > 240 && b > r+25 && b > g+35 { lavender += 1 }
            }
            precondition(orange >= 100 && lavender >= 100 && clear > width*height*2/3,
                         "Expected transparent stage and both pet colors, found orange=\(orange), lavender=\(lavender), clear=\(clear) / \(width*height)")
        }
        let pets = scene.children
        precondition(pets.count == 2)
        let sprites = pets.map { $0.children[0] as! SKSpriteNode }
        func verifyRestTextures(reduced: Bool = false) {
            for (i, character) in ["orange","cat"].enumerated() {
                let idle = PetSpriteArt.texture(character:character,pose:"idle",frame:0,reducedMotion:reduced)
                precondition(sprites[i].texture === idle, "rest must retain exact frame-zero idle sprite")
            }
        }
        scene.setVisible(true)
        precondition(!view.isPaused)
        verifyNativePixels()
        advance(40)
        precondition(view.isPaused, "Quiet periods must pause frame updates")
        verifyRestTextures()
        verifyNativePixels()
        scene.ambient()
        precondition(!view.isPaused, "resting ambient cue must wake the renderer")
        advance(40)
        precondition(view.isPaused, "short ambient cue must settle and pause again")
        verifyRestTextures()
        verifyNativePixels()
        scene.setVisible(false)
        scene.ambient()
        precondition(view.isPaused)
        scene.setVisible(true); scene.setEnergySaving(true); advance(40)
        scene.ambient()
        precondition(view.isPaused, "battery saving suspends decorative motion")
        scene.triggerSolo(pet: 0, index: DuetScore.solos.firstIndex(of:"pounce")!)
        precondition(!view.isPaused && view.preferredFramesPerSecond == 20)
        scene.setEnergySaving(false)
        precondition(view.preferredFramesPerSecond == 24)
        scene.setReducedMotion(true); advance(150)
        scene.ambient()
        precondition(view.isPaused, "Reduce Motion suspends decorative motion")
        verifyRestTextures(reduced:true)
        scene.setReducedMotion(false); advance(40)
        precondition(view.isPaused)
        let pickup = pets[0].position
        scene.beginDrag(pet:0,at:pickup)
        precondition(!view.isPaused && view.preferredFramesPerSecond == 60)
        precondition(pets[0].physicsBody?.isDynamic == false)
        let moved = CGPoint(x:pickup.x+45,y:pickup.y+40)
        scene.moveDrag(to:moved)
        precondition(pets[0].position == moved && scene.currentHitRegions().0?.contains(moved) == true)
        advance(20)
        precondition(view.isPaused, "stable held pair should not keep drawing")
        let target = CGPoint(x:pickup.x+48,y:pickup.y+44)
        scene.moveDrag(to:target)
        precondition(!view.isPaused && pets[0].position == target, "move after held pause must wake")
        scene.endDrag(velocity:CGVector(dx:300,dy:305))
        precondition(pets[0].physicsBody?.isDynamic == true)
        precondition(pets[0].physicsBody?.velocity.dx == 260 && pets[0].physicsBody?.velocity.dy == 280)
        precondition(!view.isPaused && view.preferredFramesPerSecond == 24)
        advance(100)
        precondition(view.isPaused)
        verifyRestTextures()
        scene.triggerDuo(index: DuetScore.all.count-1)
        precondition(!view.isPaused)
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
        print("SpriteKit: 320 frames; both pet colors and transparency; native ambient wake/rest, hide/show, saving, Reduce Motion and drag passed")
    }
}
