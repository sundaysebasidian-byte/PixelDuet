import CoreGraphics
import Foundation
import SpriteKit

/// Original pixel sprites. Cache is populated only for poses that are actually displayed.
@MainActor
enum PetSpriteArt {
    static let poseIDs = PetSpritePixels.poses
    private static let indices = Dictionary(uniqueKeysWithValues: poseIDs.enumerated().map { ($1, $0) })
    // Public reduced-motion contract: a single expressive representative frame, phase independent.
    private static let stillFrames = [0,2,1,1,2,1,0,0,2,0,0,0,1,1,2,1,1,0,1,1]
    private static var cache = [SKTexture?](repeating: nil, count: PetSpritePixels.offsets.count - 1)

    static func texture(character: String, pose: String, frame: Int, reducedMotion: Bool = false) -> SKTexture {
        texture(pet: character == "cat" ? 1 : 0, action: indices[pose] ?? 0,
                frame: frame, reducedMotion: reducedMotion)
    }

    static func texture(pet: Int, action: Int, frame: Int, reducedMotion: Bool = false) -> SKTexture {
        let a = poseIDs.indices.contains(action) ? action : 0
        let f = reducedMotion ? stillFrames[a] : frame & 3
        let key = Int(PetSpritePixels.slots[((pet == 1 ? poseIDs.count : 0) + a) * 4 + f])
        if let texture = cache[key] { return texture }
        let w = PetSpritePixels.width, h = PetSpritePixels.height
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        var dst = 0
        for run in PetSpritePixels.runs[PetSpritePixels.offsets[key]..<PetSpritePixels.offsets[key + 1]] {
            let count = Int(run >> 4) + 1
            let color = PetSpritePixels.colors[Int(run & 15)]
            for _ in 0..<count {
                rgba[dst] = UInt8(truncatingIfNeeded: color >> 24)
                rgba[dst+1] = UInt8(truncatingIfNeeded: color >> 16)
                rgba[dst+2] = UInt8(truncatingIfNeeded: color >> 8)
                rgba[dst+3] = UInt8(truncatingIfNeeded: color)
                dst += 4
            }
        }
        // CGImage interprets a top-first scanline buffer consistently, unlike raw GL textures.
        let provider = CGDataProvider(data: Data(rgba) as CFData)!
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        let bitmap = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32,
                             bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                             bitmapInfo: info, provider: provider, decode: nil,
                             shouldInterpolate: false, intent: .defaultIntent)!
        let tex = SKTexture(cgImage: bitmap)
        tex.filteringMode = .nearest
        cache[key] = tex
        return tex
    }
}

@MainActor
enum PetArt {
    static func texture(pet: Int, actionIndex: Int, frame: Int) -> SKTexture {
        PetSpriteArt.texture(pet: pet, action: actionIndex, frame: frame)
    }
}
