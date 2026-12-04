import CoreGraphics
import Foundation
import SpriteKit

/// Original pixel sprites. Cache is populated only for poses that are actually displayed.
@MainActor
enum PetSpriteArt {
    static let poseIDs = PetSpritePixels.poses
    private static let indices = Dictionary(uniqueKeysWithValues: poseIDs.enumerated().map { ($1, $0) })
    // Public reduced-motion contract: a single expressive representative frame, phase independent.
    private static let stillFrames = [0,2,1,1,2,1,0,0,2,0,0,0,1,1,2,1,1,0,1,1,2,0,2,1,2,0,2,2,2,2,2,1,1,2,1,2,0,2,2,2,1,0,1,1,2,0,1,2]
    private static let colorSpace = CGColorSpaceCreateDeviceRGB()
    private static let pixelColors = PetSpritePixels.colors.map(\.bigEndian)
    private static var cache = [(outfit: PetOutfit, texture: SKTexture)?](repeating: nil, count: PetSpritePixels.offsets.count - 1)

    static func texture(character: String, pose: String, frame: Int, reducedMotion: Bool = false, outfit: PetOutfit = .original) -> SKTexture {
        texture(pet: character == "cat" ? 1 : 0, action: indices[pose] ?? 0,
                frame: frame, reducedMotion: reducedMotion, outfit: outfit)
    }

    /// Swatches and previews: the same pixels, without replacing a cached live texture.
    static func image(character: String, pose: String, frame: Int, outfit: PetOutfit) -> CGImage {
        let pet = character == "cat" ? 1 : 0, a = indices[pose] ?? 0
        let key = Int(PetSpritePixels.slots[((pet == 1 ? poseIDs.count : 0) + a) * 4 + (frame & 3)])
        return image(slot: key, cat: pet == 1, outfit: outfit)
    }

    private static func image(slot key: Int, cat: Bool, outfit: PetOutfit) -> CGImage {
        let w = PetSpritePixels.width, h = PetSpritePixels.height
        // Every run is a packed RGBA color, decoded straight into the buffer the
        // CGImage keeps, so no intermediate copy is made.
        var pixels = Data(count: w * h * MemoryLayout<UInt32>.stride)
        pixels.withUnsafeMutableBytes { raw in
            let rgba = raw.bindMemory(to: UInt32.self)
            let buffer = rgba.baseAddress!
            var dst = 0
            for run in PetSpritePixels.runs[PetSpritePixels.offsets[key]..<PetSpritePixels.offsets[key + 1]] {
                let count = Int(run >> 4) + 1
                precondition(dst <= rgba.count - count)
                buffer.advanced(by: dst).update(repeating: pixelColors[Int(run & 15)], count: count)
                dst += count
            }
            precondition(dst == rgba.count)
            if outfit != .original { outfit.stitch(into: rgba, slot: key, cat: cat) }
        }
        // CGImage interprets a top-first scanline buffer consistently, unlike raw GL textures.
        let provider = CGDataProvider(data: pixels as CFData)!
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: w * 4, space: colorSpace,
                       bitmapInfo: info, provider: provider, decode: nil,
                       shouldInterpolate: false, intent: .defaultIntent)!
    }

    private static func texture(pet: Int, action: Int, frame: Int, reducedMotion: Bool = false, outfit: PetOutfit = .original) -> SKTexture {
        let a = poseIDs.indices.contains(action) ? action : 0
        let f = reducedMotion ? stillFrames[a] : frame & 3
        let key = Int(PetSpritePixels.slots[((pet == 1 ? poseIDs.count : 0) + a) * 4 + f])
        if let hit = cache[key], hit.outfit == outfit { return hit.texture }
        let tex = SKTexture(cgImage: image(slot: key, cat: pet == 1, outfit: outfit))
        tex.filteringMode = .nearest
        // At most one texture per atlas slot, independent of outfit count.
        cache[key] = (outfit, tex)
        return tex
    }
}
