import Foundation

/// Stored identifiers are independent of display language and artwork colors.
enum PetOutfit: String, CaseIterable {
    case original, rail, winter, field, night, polar, record, bloom, chef, party, aviator

    private static let keys = ["PixelDuet.outfit.orange", "PixelDuet.outfit.cat"]
    static func load(pet: Int, from defaults: UserDefaults) -> Self {
        defaults.string(forKey: keys[pet]).flatMap(Self.init(rawValue:)) ?? .original
    }
    func save(pet: Int, to defaults: UserDefaults) { defaults.set(rawValue, forKey: Self.keys[pet]) }

    /// Four-ink, integer-grid embroidery. Geometry is taken from the exact atlas slot
    /// (including reduced motion), not a screen coordinate or a guessed animation phase.
    func stitch(into pixels: UnsafeMutableBufferPointer<UInt32>, slot: Int, cat: Bool) {
        guard self != .original else { return }
        let rect = PetSpritePixels.bodyRects, i = slot * 4
        let left = Int(rect[i]), top = Int(rect[i+1]), width = Int(rect[i+2]), height = Int(rect[i+3])
        let bottom = top + height - 1, right = left + width - 1
        let body = PetSpritePixels.colors[cat ? 8 : 3].bigEndian
        func stamp(_ piece: PixelPatch, _ x: Int, _ y: Int, flipped: Bool = false, behind: Bool = false) {
            for dot in piece.dots {
                let px = x + (flipped ? piece.width - 1 - dot.x : dot.x), py = y + dot.y
                // The original click bounds include clear air above the face;
                // never place a visible accessory beyond the stable hit region.
                guard px >= 1, px < 31, py >= (cat ? 1 : 2), py <= 26 else { continue }
                let j = py * PetSpritePixels.width + px
                // Eye strokes, cheeks, paws and pose effects always stay on top.
                if pixels[j] == 0 || (!behind && pixels[j] == body) { pixels[j] = dot.ink }
            }
        }
        switch self {
        case .original: break
        case .rail:
            let hat = cat ? PixelPatch.station : .skipper
            stamp(hat, left + (width - hat.width)/2, top - 4)
        case .winter:
            let scarf = cat ? PixelPatch.berry : .glacier
            stamp(scarf, left + (width - scarf.width)/2, bottom - 2)
        case .field:
            let bag = cat ? PixelPatch.camera : .satchel
            stamp(bag, right - bag.width + 2, bottom - 3)
            let strap = cat ? PixelPatch.grayStrap : .tanStrap
            // Short bodies keep the strap below the eyes even when crouching.
            let count = min(5, height/2)
            for n in 0..<count { stamp(strap, right - bag.width + 2 - n, bottom - 3 - n) }
        case .night:
            let crown = cat ? PixelPatch.crescent : .comet
            stamp(crown, left + (width - crown.width)/2, top - 4)
        case .polar:
            // Draw wings behind the sprite. The arm, ears and tail naturally occlude
            // the feathering as they move, without recoloring any character pixels.
            let wing = cat ? PixelPatch.moth : .prism
            let y = top - 1
            stamp(wing, left - wing.width + 2, y, behind: true)
            stamp(wing, right - 1, y, flipped: true, behind: true)
        case .record:
            if cat {
                let pin = PixelPatch.vinyl
                stamp(pin, left + (width - pin.width)/2 + 1, bottom - 3)
            } else {
                // Telescoping band: the two cups remain at the sides on wide poses.
                for x in (left + 3)...(right - 3) { stamp(.headband, x, top - 2) }
                stamp(.headphone, left - 2, top - 1)
                stamp(.headphone, right - 3, top - 1, flipped: true)
            }
        case .bloom:
            let crown = cat ? PixelPatch.clover : .daisy
            stamp(crown, left + (width - crown.width)/2, top - (cat ? 5 : 3))
        case .chef:
            if cat {
                let scarf = PixelPatch.kerchief
                stamp(scarf, left + (width - scarf.width)/2, bottom - 2)
            } else {
                let hat = PixelPatch.toque
                stamp(hat, left + (width - hat.width)/2, top - 6)
            }
        case .party:
            if cat {
                stamp(.bow, right - PixelPatch.bow.width - 2, top - 2)
            } else {
                let hat = PixelPatch.cone
                stamp(hat, left + (width - hat.width)/2, top - 6)
            }
        case .aviator:
            if cat {
                let cap = PixelPatch.flight
                stamp(cap, left + (width - cap.width)/2, top - 4)
            } else {
                // Strap first so the lenses sit on top of it at any body width.
                for x in (left + 1)..<right { stamp(.strap, x, top - 1) }
                stamp(.lens, left + 3, top - 2)
                stamp(.lens, right - 6, top - 2)
            }
        }
    }
}

/// Tiny original transparent motifs, compiled once and only when selected.
private struct PixelPatch {
    let width: Int
    let dots: [(x: Int, y: Int, ink: UInt32)]
    init(_ rows: [String], _ inks: [UInt32]) {
        width = rows.map(\.utf8.count).max() ?? 0
        dots = rows.enumerated().flatMap { y,row in
            row.utf8.enumerated().compactMap { x,c in
                c == 46 ? nil : (x, y, inks[Int(c)-49].bigEndian)
            }
        }
    }
    private static let marine: [UInt32] = [0x293552FF,0x506486FF,0xB5CEF0FF,0xFFDB94FF]
    private static let ice: [UInt32] = [0x344665FF,0x5879A4FF,0x9CC8E7FF,0xDFEEF5FF]
    private static let berryInk: [UInt32] = [0x612E4EFF,0xA94F77FF,0xE596AFFF,0xFADBD8FF]
    private static let saddle: [UInt32] = [0x563749FF,0x946149FF,0xD29B6FFF,0xFFE0A3FF]
    private static let cameraInk: [UInt32] = [0x32374EFF,0x596681FF,0x9BAFC4FF,0xC6EBF6FF]
    private static let moon: [UInt32] = [0x504563FF,0x9989BBFF,0xD2C7EBFF,0xFFF0CCFF]
    // Polar night: arrowhead ice facets vs. the eyed, scalloped wings of a moon moth.
    private static let fjord: [UInt32] = [0x354669FF,0x637CA9FF,0xA6D7E8FF,0xEDF9F9FF]
    private static let frost: [UInt32] = [0x4D456BFF,0x8980B5FF,0xC1B5DFFF,0xF3E8C5FF]
    static let prism = Self(["13......","143.....",".243....","12243...","122343..",".123343.","..122231","..132221","...1322.","....12.."],fjord)
    static let moth  = Self(["..333...","132233..","2344332.","23432321",".2332221","..212211",".133221.",".23421..","..231...","..21...."],frost)
    // Record shop: metal yoke and padded copper drivers; a notched midnight
    // record with its own cream label, steel-blue grooves and silver spindle.
    private static let stereo: [UInt32] = [0x333044FF,0x72586AFF,0xDA926AFF,0xF9DEABFF]
    static let headphone = Self(["....22","...21.","..21..",".112..","13321.","14321.","13321.",".112.."],stereo)
    static let headband = Self(["3","1"],stereo)
    static let vinyl = Self(["..1111..",".133221.","13211121","12144311","11143221",".121121.","..1111.."],[0x343447FF,0x586580FF,0x9BB9CAFF,0xF3D498FF])
    static let skipper = Self(["...333333...",".3333333333.",".3333343333.","..111111111.","111111111..."],marine)
    static let station = Self(["...222222...",".2223332222.",".2222422222.","..111111111.","...111111111"],marine)
    static let glacier = Self([".2233422334223.", "122334223342231", ".1111111111332.", ".........2332..", ".........3311..", "........232...."],ice)
    static let berry   = Self([".2322232223222.", "123222322232221", ".2321111111111.", "..223..........", "..322..........", "...32.........."],berryInk)
    static let satchel = Self([".111111.", "13333331", "12244221", "12344321", "12322221", ".111111."],saddle)
    static let camera  = Self([".11..22.", "13333331", "12213431", "12234321", "12223221", ".111111."],cameraInk)
    static let tanStrap = Self(["23"],saddle)
    static let grayStrap = Self(["21"],cameraInk)
    static let comet = Self([".....4.....", ".4..444..4.", ".34..4..43.", ".333333333.", "..2222222.."],[0x61476CFF,0x976686FF,0xEDAD75FF,0xFFE8A8FF])
    // Spring, kitchen, party and flight looks; each pet gets its own silhouette.
    static let daisy = Self(["..4.....4.....4..",".434...434...434.","2141222414222141.",".1111111111111111"],[0x2F5132FF,0x4E8A43FF,0xF6D365FF,0xFFFFFFFF])
    static let clover = Self(["..22.22..",".2332332.",".2333332.","..23432..","....1....","....1...."],[0x2D5A2EFF,0x4F9A4BFF,0x8FD07AFF,0xF4A6C0FF])
    static let toque = Self(["..233332..",".23444432.","2344444432","2344444432",".23444432.",".11111111.",".12222221."],[0x8C8A9BFF,0xC9C6D3FF,0xEDEBF2FF,0xFFFFFFFF])
    static let kerchief = Self([".2424242424242.","124242424242421",".1242424242421.","...12424241....",".....1241......","......11......."],[0x6B2333FF,0xC2414BFF,0xF7E7D6FF,0xE8848EFF])
    static let cone = Self(["...4...","..434..","..232..",".22332.",".33222.","2223332","1111111"],[0x5A3C6BFF,0xE86A92FF,0xF4CE58FF,0xFFF6D8FF])
    static let bow = Self(["22...22","2332332","2344432","2332332","22...22"],[0x8E2F52FF,0xD9577FFF,0xF59BB5FF,0xFFE1EAFF])
    private static let goggle: [UInt32] = [0x3B2A24FF,0x7A5236FF,0x8FC7E0FF,0xEAF6FBFF]
    static let strap = Self(["2","1"],goggle)
    static let lens = Self([".11.","1341","1331",".11."],goggle)
    static let flight = Self(["...2222...",".22333322.",".23343332.","2333333332","1111111111"],[0x4A3226FF,0x8A5A3BFF,0xB07B50FF,0xF2C45AFF])
    static let crescent = Self(["..43.......", ".43.....4..", ".43..4.434.", "..44333333.", "...222222.."],moon)
}
