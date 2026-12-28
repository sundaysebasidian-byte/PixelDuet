import CoreGraphics
import Foundation
import SpriteKit

/// An eight-bit permutation of fixed cache slots, ordered oldest to newest.
/// Each two-bit field is one index in 0..<4. Touch removes that index and
/// appends it without moving any object records or growing cache storage.
struct FourFrameRecency {
    private var order: UInt8 = 0b11_10_01_00
    var oldest: Int { Int(order & 3) }
    mutating func touch(_ index: Int) {
        let slot = UInt8(index)
        assert(slot < 4)
        if order >> 6 == slot { return }
        // Preserve fields older than the touched slot; shift newer fields down.
        let lowerMask: UInt8
        if order & 3 == slot { lowerMask = 0 }
        else if (order >> 2) & 3 == slot { lowerMask = 3 }
        else { lowerMask = 15 }
        order = (order & lowerMask) | ((order >> 2) & ~lowerMask) | (slot << 6)
    }
}

/// Original pixel sprites. Cache is populated only for poses that are actually displayed.
@MainActor
enum PetSpriteArt {
    static let poseIDs = PetSpritePixels.poses
    private static let indices = Dictionary(uniqueKeysWithValues: poseIDs.enumerated().map { ($1, $0) })
    // Public reduced-motion contract: a single expressive representative frame, phase independent.
    private static let stillFrames = [0,2,1,1,2,1,0,0,2,0,0,0,1,1,2,1,1,0,1,1,2,0,2,1,2,0,2,2,2,2,2,1,1,2,1,2,0,2,2,2,1,0,1,1,2,0,1,2]
    private static let colorSpace = CGColorSpaceCreateDeviceRGB()
    private static let pixelColors = PetSpritePixels.colors.map(\.bigEndian)
    // Four phases per pet fit twice over. Keep only the recently used textures;
    // the original compact atlas remains the authoritative source for a cache miss.
    // Independent fixed-cost rings stop a long session from pinning every GPU allocation.
    private struct RecentFrames {
        var entries = [(slot: Int, outfit: PetOutfit, texture: SKTexture)?](repeating: nil, count: 8)
        var next = 0
        mutating func texture(slot: Int, outfit: PetOutfit, make: () -> SKTexture) -> SKTexture {
            if let i = entries.firstIndex(where: { $0?.slot == slot }) {
                if let hit = entries[i], hit.outfit == outfit { return hit.texture }
                let texture = make()
                entries[i] = (slot, outfit, texture)
                return texture
            }
            let texture = make()
            entries[next] = (slot, outfit, texture)
            next = (next + 1) % entries.count
            return texture
        }
    }
    private static var cache = [RecentFrames(), RecentFrames()]
    // PixelCanvas uses CGImage directly, not the SKTexture fallback above.
    // Keep just one animation cycle per pet; release old-outfit frames together.
    // A warmed four-phase loop does not decode the immutable atlas again.
    @MainActor private struct RecentImages {
        var entries = [(slot: Int, image: CGImage)?](repeating: nil, count: 4)
        var outfit: PetOutfit?
        private var recency = FourFrameRecency()
        mutating func image(slot: Int, outfit selected: PetOutfit, make: () -> CGImage) -> CGImage {
            if outfit != selected {
                PixelCacheTrace.note("raw_outfit_reset")
                for i in entries.indices { entries[i] = nil }
                recency = FourFrameRecency()
                outfit = selected
            }
            // Preserve exact LRU eviction without moving the strong CGImage records.
            for i in entries.indices {
                if let hit = entries[i], hit.slot == slot {
                    PixelCacheTrace.note("raw_lru_hit")
                    recency.touch(i)
                    return hit.image
                }
            }
            PixelCacheTrace.note("raw_lru_miss")
            let result = make()
            let i = recency.oldest
            entries[i] = (slot, result)
            recency.touch(i)
            return result
        }
    }
    private static var recentImages = [RecentImages(), RecentImages()]

    static func texture(character: String, pose: String, frame: Int, reducedMotion: Bool = false, outfit: PetOutfit = .original) -> SKTexture {
        texture(pet: character == "cat" ? 1 : 0, action: indices[pose] ?? 0,
                frame: frame, reducedMotion: reducedMotion, outfit: outfit)
    }

    static func frameImage(pet: Int, pose: String, frame: Int, reducedMotion: Bool, outfit: PetOutfit) -> CGImage {
        let traceStart = PixelCacheTrace.begin(); defer { PixelCacheTrace.end("raw_frame_request", traceStart) }
        let action = indices[pose] ?? 0
        let phase = reducedMotion ? stillFrames[action] : frame & 3
        let slot = Int(PetSpritePixels.slots[(pet * poseIDs.count + action) * 4 + phase])
        return recentImages[pet].image(slot: slot, outfit: outfit) {
            image(slot: slot, cat: pet == 1, outfit: outfit)
        }
    }

    /// Swatches and previews: the same pixels, without replacing a cached live texture.
    static func image(character: String, pose: String, frame: Int, outfit: PetOutfit) -> CGImage {
        let pet = character == "cat" ? 1 : 0, a = indices[pose] ?? 0
        let key = Int(PetSpritePixels.slots[((pet == 1 ? poseIDs.count : 0) + a) * 4 + (frame & 3)])
        return image(slot: key, cat: pet == 1, outfit: outfit)
    }

    private static func image(slot key: Int, cat: Bool, outfit: PetOutfit) -> CGImage {
        let traceStart = PixelCacheTrace.begin(); defer { PixelCacheTrace.end("raw_decode_stitch", traceStart) }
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
        return cache[pet].texture(slot: key, outfit: outfit) {
            let texture = SKTexture(cgImage: image(slot: key, cat: pet == 1, outfit: outfit))
            texture.filteringMode = .nearest
            return texture
        }
    }
}
