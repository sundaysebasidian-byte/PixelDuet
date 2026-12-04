import AppKit
import SpriteKit

@main enum WardrobeProbe {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        var minimum = Int.max
        for (pet,k) in ["orange","cat"].enumerated() {
            for (a,pose) in PetSpriteArt.poseIDs.enumerated() {
                for f in 0..<4 {
                    let slot = Int(PetSpritePixels.slots[(pet * PetSpriteArt.poseIDs.count + a)*4 + f])
                    var original: [UInt32] = []
                    for r in PetSpritePixels.runs[PetSpritePixels.offsets[slot]..<PetSpritePixels.offsets[slot+1]] {
                        original += Array(repeating:PetSpritePixels.colors[Int(r & 15)].bigEndian,count:Int(r >> 4)+1)
                    }
                    var variants = Set<Data>()
                    for look in PetOutfit.allCases {
                        var art = original
                        art.withUnsafeMutableBufferPointer { look.stitch(into:$0,slot:slot,cat:pet == 1) }
                        let body = PetSpritePixels.colors[pet == 0 ? 3 : 8].bigEndian
                        var diff = 0
                        for i in art.indices where art[i] != original[i] {
                            precondition(original[i] == body || original[i] == 0, "Expression covered")
                            let p = CGPoint(x:2*(i%32)-31,y:27-2*(i/32))
                            precondition(PetSpritePixels.hitBounds[pet].contains(p), "Outside stable hit area")
                            diff += 1
                        }
                        if look == .original { precondition(diff == 0) }
                        else { minimum = min(minimum,diff); precondition(diff >= 18, "Tiny/absent outfit") }
                        let texture = PetSpriteArt.texture(character:k,pose:pose,frame:f,outfit:look)
                        precondition(texture.filteringMode == .nearest)
                        let bytes = texture.cgImage().dataProvider!.data! as Data
                        precondition(variants.insert(bytes).inserted, "Duplicate displayed outfit")
                    }
                }
                for look in PetOutfit.allCases {
                    let fixed = PetSpriteArt.texture(character:k,pose:pose,frame:0,reducedMotion:true,outfit:look)
                    for f in 1..<4 {
                        precondition(PetSpriteArt.texture(character:k,pose:pose,frame:f,reducedMotion:true,outfit:look) === fixed)
                    }
                }
            }
        }
        if CommandLine.arguments.count == 2 {
            let file = URL(fileURLWithPath:CommandLine.arguments[1])
            try preview().write(to:file)
        }
        print("Wardrobe: 1,600 native textures; every style distinct in every frame, faces and click bounds preserved. Minimum \(minimum) changed pixels; reduced-motion frames stable.")
    }

    @MainActor private static func preview() -> Data {
        let w = 860, h = 354
        let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:w,pixelsHigh:h,bitsPerSample:8,samplesPerPixel:4,
            hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        let ctx = NSGraphicsContext(bitmapImageRep:bitmap)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .none
        NSColor(calibratedRed:0.10,green:0.10,blue:0.14,alpha:1).setFill()
        NSRect(x:0,y:0,width:w,height:h).fill()
        let names = [["Original","Skipper cap","Glacier scarf","Letter satchel","Comet crown"],
                     ["Original","Station cap","Berry scarf","Pocket camera","Crescent tiara"]]
        let par = NSMutableParagraphStyle(); par.alignment = .center
        let attributes: [NSAttributedString.Key:Any] = [.font:NSFont.systemFont(ofSize:15,weight:.medium),
            .foregroundColor:NSColor(white:0.92,alpha:1),.paragraphStyle:par]
        for (pet,k) in ["orange","cat"].enumerated() {
            let y = h - (pet+1)*172 + 4
            for (col,look) in PetOutfit.allCases.enumerated() {
                let texture = PetSpriteArt.texture(character:k,pose:"idle",frame:0,outfit:look)
                let x = 10 + col*168
                ctx.cgContext.interpolationQuality = .none
                ctx.cgContext.draw(texture.cgImage(),in:CGRect(x:x+20,y:y+34,width:128,height:112))
                (names[pet][col] as NSString).draw(in:NSRect(x:x,y:y+8,width:168,height:22),withAttributes:attributes)
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using:.png,properties:[:])!
    }
}
