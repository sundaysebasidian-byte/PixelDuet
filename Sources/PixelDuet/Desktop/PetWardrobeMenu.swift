#if os(macOS)
import AppKit

/// The same two independent wardrobes are accessible from the menu bar and either pet.
@MainActor enum PetWardrobeMenu {
    private static var swatches: [String: NSImage] = [:]
    static func make(target: DesktopApp, action: Selector) -> NSMenuItem {
        let pick = DuetCopy.pick
        let root = NSMenuItem(title: pick("Wardrobe", "衣橱"), action: nil, keyEquivalent: "")
        let wardrobe = NSMenu(title: root.title)
        for (pet,title) in [pick("Orange pet", "橙色小宠"),pick("Purple cat", "紫色猫猫")].enumerated() {
            let group = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let choices = NSMenu(title: title)
            for (index,look) in PetOutfit.allCases.enumerated() {
                let item = NSMenuItem(title: name(look, cat: pet == 1), action: action, keyEquivalent: "")
                item.tag = pet * PetOutfit.allCases.count + index
                item.target = target
                let key = "\(pet).\(look.rawValue)"
                if swatches[key] == nil {
                    let texture = PetSpriteArt.texture(character: pet == 1 ? "cat" : "orange", pose: "idle", frame: 0, outfit: look)
                    swatches[key] = NSImage(cgImage: texture.cgImage(), size: NSSize(width:32,height:28))
                }
                item.image = swatches[key]
                choices.addItem(item)
            }
            group.submenu = choices
            wardrobe.addItem(group)
        }
        root.submenu = wardrobe
        return root
    }

    static func refresh(_ root: NSMenuItem?, selected: [PetOutfit]) {
        for (pet,group) in (root?.submenu?.items ?? []).enumerated() {
            for (i,item) in (group.submenu?.items ?? []).enumerated() {
                item.state = PetOutfit.allCases[i] == selected[pet] ? .on : .off
            }
        }
    }

    private static func name(_ look: PetOutfit, cat: Bool) -> String {
        let pick = DuetCopy.pick
        switch look {
        case .original: return pick("Original", "原样")
        case .rail: return cat ? pick("Station cap", "站长帽") : pick("Skipper cap", "水手帽")
        case .winter: return cat ? pick("Berry scarf", "莓果围巾") : pick("Glacier scarf", "冰川围巾")
        case .field: return cat ? pick("Pocket camera", "口袋相机") : pick("Letter satchel", "邮差信包")
        case .polar: return cat ? pick("Moon moth wings", "月蛾翅") : pick("Prism wings", "冰晶帆翼")
        case .record: return cat ? pick("Vinyl pin", "黑胶胸针") : pick("Cassette headphones", "磁带耳机")
        case .night: return cat ? pick("Crescent tiara", "月牙发冠") : pick("Comet crown", "彗星王冠")
        }
    }
}
#endif
