import AppKit
import SpriteKit
import CryptoKit
@main enum ArtBench {
    @MainActor static func main() {
        _ = NSApplication.shared
        let start = DispatchTime.now().uptimeNanoseconds
        var textures: [SKTexture] = []
        for pet in ["orange", "cat"] {
            for pose in PetSpriteArt.poseIDs {
                for frame in 0..<4 { textures.append(PetSpriteArt.texture(character:pet,pose:pose,frame:frame)) }
            }
        }
        let elapsed = DispatchTime.now().uptimeNanoseconds - start
        var hash = SHA256()
        for tex in textures {
            guard let canonical = tex.cgImage().dataProvider?.data else { fatalError("no sprite data") }
            hash.update(data:canonical as Data)
        }
        print(elapsed, hash.finalize())
    }
}
