import AppKit
import SpriteKit

@main enum WardrobeProbe {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        var minimum = Int.max, checked = 0
        // Switching a look evicts the former texture rather than multiplying the
        // atlas cache by the wardrobe size. No production diagnostics are needed.
        for k in ["orange","cat"] {
            for look in PetOutfit.allCases {
                weak var old: SKTexture?
                autoreleasepool {
                    old = PetSpriteArt.texture(character:k,pose:"idle",frame:0,outfit:look)
                    precondition(old === PetSpriteArt.texture(character:k,pose:"idle",frame:0,outfit:look))
                    let next: PetOutfit = look == .record ? .original : .record
                    _ = PetSpriteArt.texture(character:k,pose:"idle",frame:0,outfit:next)
                }
                precondition(old == nil, "Wardrobe retained an evicted idle texture")
            }
        }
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
                            if look == .polar { precondition(original[i] == 0, "Wings obscured a limb") }
                            diff += 1
                        }
                        if look == .original { precondition(diff == 0) }
                        else { minimum = min(minimum,diff); precondition(diff >= 18, "Tiny/absent outfit") }
                        checked += 1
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
        if CommandLine.arguments.count >= 2 {
            let file = URL(fileURLWithPath:CommandLine.arguments[1])
            try preview().write(to:file)
        }
        if CommandLine.arguments.count >= 3 {
            try posePreview().write(to:URL(fileURLWithPath:CommandLine.arguments[2]))
        }
        print("Wardrobe: \(checked) native textures; every style distinct in every frame, faces and click bounds preserved. Minimum \(minimum) changed pixels; reduced-motion frames stable.")
    }

    @MainActor private static func preview() -> Data {
        let names = [["Original","Skipper cap","Glacier scarf","Letter satchel","Comet crown","Prism wings","Cassette headphones","Daisy crown","Chef's toque","Party hat","Flight goggles"],
                     ["Original","Station cap","Berry scarf","Pocket camera","Crescent tiara","Moon moth wings","Vinyl pin","Clover sprout","Gingham kerchief","Ribbon bow","Aviator cap"]]
        let cell = 154, w = cell * PetOutfit.allCases.count, h = 296
        return render(w,h) { ctx in
            for (pet,k) in ["orange","cat"].enumerated() {
                for (col,look) in PetOutfit.allCases.enumerated() {
                    let x = col*cell, y = h - (pet+1)*148
                    let image = PetSpriteArt.texture(character:k,pose:"idle",frame:0,outfit:look).cgImage()
                    for dark in [false,true] {
                        let px = x + (dark ? cell/2 : 0)
                        (dark ? graphite : paper).setFill()
                        NSRect(x:px,y:y+35,width:cell/2,height:113).fill()
                        ctx.draw(image,in:CGRect(x:px+6,y:y+60,width:64,height:56))
                    }
                    NSColor(white:0.14,alpha:1).setFill()
                    NSRect(x:x,y:y,width:cell,height:35).fill()
                    label(names[pet][col], NSRect(x:x,y:y+6,width:cell,height:20))
                }
            }
        }
    }

    // Native frame-zero for every shipped action in each new outfit, on both backgrounds.
    @MainActor private static func posePreview() -> Data {
        let w = 960, h = (PetSpriteArt.poseIDs.count + 4)/5*162
        return render(w,h) { ctx in
            for (i,pose) in PetSpriteArt.poseIDs.enumerated() {
                let x = i%5*192, y = h - (i/5+1)*162
                for (s,look) in [PetOutfit.polar,.record].enumerated() {
                    for (p,k) in ["orange","cat"].enumerated() {
                        let image = PetSpriteArt.texture(character:k,pose:pose,frame:0,outfit:look).cgImage()
                        for dark in [false,true] {
                            let px = x + s*96 + p*48, py = y+26+(dark ? 0 : 68)
                            (dark ? graphite : paper).setFill()
                            NSRect(x:px,y:py,width:48,height:68).fill()
                            ctx.draw(image,in:CGRect(x:px+8,y:py+20,width:32,height:28))
                        }
                    }
                }
                NSColor(white:0.14,alpha:1).setFill(); NSRect(x:x,y:y,width:192,height:26).fill()
                label(pose, NSRect(x:x,y:y+2,width:192,height:20))
            }
        }
    }
    @MainActor private static let graphite = NSColor(calibratedRed:0.11,green:0.11,blue:0.15,alpha:1)
    @MainActor private static let paper = NSColor(calibratedRed:0.93,green:0.93,blue:0.94,alpha:1)
    @MainActor private static func label(_ value:String,_ rect:NSRect) {
        let style = NSMutableParagraphStyle(); style.alignment = .center
        (value as NSString).draw(in:rect,withAttributes:[.font:NSFont.systemFont(ofSize:13,weight:.medium),
            .foregroundColor:NSColor(white:0.95,alpha:1),.paragraphStyle:style])
    }
    @MainActor private static func render(_ w:Int,_ h:Int,_ draw:(CGContext)->Void) -> Data {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:w,pixelsHigh:h,bitsPerSample:8,samplesPerPixel:4,
            hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        let ctx = NSGraphicsContext(bitmapImageRep:bitmap)!
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .none; ctx.cgContext.interpolationQuality = .none
        draw(ctx.cgContext)
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using:.png,properties:[:])!
    }
}
