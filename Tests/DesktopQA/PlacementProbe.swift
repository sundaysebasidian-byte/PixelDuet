import Foundation
import CoreGraphics

@main enum PlacementProbe {
    static func main() {
        let west = CGRect(x: -1280, y: 0, width: 1280, height: 800)
        let main = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let changed = CGRect(x: -1280, y: 68, width: 1280, height: 732)
        let stage = CGRect(x: -270, y: 10, width: 230, height: 118)
        precondition(DesktopPlacement.survivingArea(for: stage, among: [main, changed]) == changed)
        precondition(DesktopPlacement.clamp(stage.origin, size: stage.size, inside: changed) == CGPoint(x: -270, y: 68))
        precondition(DesktopPlacement.survivingArea(for: stage, among: [main]) == nil)
        precondition(DesktopPlacement.survivingArea(for: CGRect(x: -40, y: 22, width: 230, height: 118), among: [west, main]) == main)
        let card = CGSize(width: 248, height: 145)
        let pet = CGRect(x: -275, y: 650, width: 38, height: 42)
        let origin = DesktopPlacement.cardOrigin(near: pet, size: card, inside: west)
        precondition(west.contains(CGRect(origin: origin, size: card)) && origin.y + card.height <= pet.minY - 8)
        let small = CGRect(x: -80, y: 40, width: 110, height: 100)
        precondition(DesktopPlacement.cardOrigin(near: small, size: card, inside: small) == small.origin)
        // With neither side fitting, use the side that covers the pet least.
        let smallY = CGRect(x: 0, y: 0, width: 640, height: 250)
        let lowerPet = CGRect(x: 40, y: 90, width: 40, height: 36)
        precondition(DesktopPlacement.cardOrigin(near: lowerPet, size: card, inside: smallY).y == 105)
        print("desktop placement: passed")
    }
}
