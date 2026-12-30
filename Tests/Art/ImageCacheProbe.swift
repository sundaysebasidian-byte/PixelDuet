import AppKit
import CoreGraphics
import CryptoKit

@main enum ImageCacheProbe {
    @MainActor static func main() {
        _ = NSApplication.shared
        func digest(_ image: CGImage) -> SHA256.Digest {
            SHA256.hash(data: image.dataProvider!.data! as Data)
        }
        var requests = 0
        let originalStillFrames = [0,2,1,1,2,1,0,0,2,0,0,0,1,1,2,1,1,0,1,1,2,0,2,1,2,0,2,2,2,2,2,1,1,2,1,2,0,2,2,2,1,0,1,1,2,0,1,2]
        precondition(originalStillFrames.count == PetSpriteArt.poseIDs.count)
        for pet in 0..<2 {
            let name = pet == 0 ? "orange" : "cat"
            for outfit in PetOutfit.allCases {
                for (action, pose) in PetSpriteArt.poseIDs.enumerated() {
                    let original = (0..<4).map {
                        PetSpriteArt.image(character: name, pose: pose, frame: $0, outfit: outfit)
                    }
                    let warm = (0..<4).map {
                        PetSpriteArt.frameImage(pet: pet, pose: pose, frame: $0, reducedMotion: false, outfit: outfit)
                    }
                    for phase in 0..<4 {
                        precondition(digest(warm[phase]) == digest(original[phase]))
                        requests += 1
                    }
                    for _ in 0..<3 {
                        for phase in 0..<4 {
                            let next = PetSpriteArt.frameImage(pet: pet, pose: pose, frame: phase, reducedMotion: false, outfit: outfit)
                            precondition(next === warm[phase], "warmed cycle must reuse the exact image")
                            requests += 1
                        }
                    }
                    let still = PetSpriteArt.frameImage(pet: pet, pose: pose, frame: 0, reducedMotion: true, outfit: outfit)
                    precondition(digest(still) == digest(original[originalStillFrames[action]]))
                    for phase in 1..<4 {
                        precondition(PetSpriteArt.frameImage(pet: pet, pose: pose, frame: phase, reducedMotion: true, outfit: outfit) === still)
                        requests += 1
                    }
                }
            }
        }
        // Exercise every ordered pose transition, including the old FIFO blink->nod
        // shared slot eviction. A full new cycle must be retained immediately.
        for pet in 0..<2 {
            for a in PetSpriteArt.poseIDs {
                for b in PetSpriteArt.poseIDs {
                    for phase in 0..<4 {
                        _ = PetSpriteArt.frameImage(pet: pet, pose: a, frame: phase, reducedMotion: false, outfit: .original)
                    }
                    let firstCycle = (0..<4).map {
                        PetSpriteArt.frameImage(pet: pet, pose: b, frame: $0, reducedMotion: false, outfit: .original)
                    }
                    for phase in 0..<4 {
                        precondition(PetSpriteArt.frameImage(pet: pet, pose: b, frame: phase, reducedMotion: false, outfit: .original) === firstCycle[phase], "first new cycle should be warm")
                        requests += 1
                    }
                }
            }
        }
        // The previews must use separate images, including after outfit switches.
        let pose = PetSpriteArt.poseIDs[0]
        let first = PetSpriteArt.frameImage(pet: 0, pose: pose, frame: 0, reducedMotion: false, outfit: .original)
        _ = PetSpriteArt.image(character: "orange", pose: pose, frame: 0, outfit: .rail)
        precondition(PetSpriteArt.frameImage(pet: 0, pose: pose, frame: 0, reducedMotion: false, outfit: .original) === first)
        _ = PetSpriteArt.frameImage(pet: 0, pose: pose, frame: 0, reducedMotion: false, outfit: .rail)
        let back = PetSpriteArt.frameImage(pet: 0, pose: pose, frame: 0, reducedMotion: false, outfit: .original)
        precondition(back !== first && digest(back) == digest(first))
        // Timing is a diagnostic, not a threshold that trades away correctness.
        // Same recurring pose, outfit and frame order. Preserve and compare pixels
        // outside timing; consume every returned image to keep both loops identical.
        let frames = 12_000
        func time(cached: Bool) -> (UInt64, Int) {
            var bytes = 0
            let start = DispatchTime.now().uptimeNanoseconds
            for i in 0..<frames {
                let image = cached
                    ? PetSpriteArt.frameImage(pet: 0, pose: pose, frame: i & 3, reducedMotion: false, outfit: .winter)
                    : PetSpriteArt.image(character: "orange", pose: pose, frame: i & 3, outfit: .winter)
                bytes += image.bytesPerRow
            }
            return (DispatchTime.now().uptimeNanoseconds - start, bytes)
        }
        _ = time(cached: true) // warm the bounded cache before comparison
        var before: [UInt64] = [], after: [UInt64] = []
        for i in 0..<5 {
            let a = time(cached: i % 2 != 0), b = time(cached: i % 2 == 0)
            precondition(a.1 == b.1)
            before.append(i % 2 == 0 ? a.0 : b.0)
            after.append(i % 2 == 0 ? b.0 : a.0)
        }
        print("IMAGE_CACHE_COMPONENT_ONLY before_ns=\(before) after_ns=\(after) frames=\(frames)")
        print("IMAGE_CACHE_REQUESTS=\(requests); artwork_identity_and_bounded_outfit_invalidation=PASS")
    }
}
