import Foundation
import CoreGraphics

/// Screen-space geometry only. Coordinates may be negative on secondary displays.
enum DesktopPlacement {
    static func clamp(_ origin: CGPoint, size: CGSize, inside area: CGRect) -> CGPoint {
        CGPoint(x: min(max(origin.x, area.minX), max(area.minX, area.maxX - size.width)),
                y: min(max(origin.y, area.minY), max(area.minY, area.maxY - size.height)))
    }

    /// Changing Dock position, work area or resolution must not teleport the pets
    /// to whichever display happens to contain the pointer. A disconnected display
    /// with no overlap returns nil so the caller can choose a safe new home.
    static func survivingArea(for frame: CGRect, among areas: [CGRect]) -> CGRect? {
        var winner: CGRect?
        var best: CGFloat = 0
        for area in areas {
            let overlap = area.intersection(frame)
            guard !overlap.isNull, !overlap.isEmpty else { continue }
            let score = overlap.width * overlap.height
            if score > best { winner = area; best = score }
        }
        return winner
    }

    static func cardOrigin(near pet: CGRect, size: CGSize, inside area: CGRect) -> CGPoint {
        let gap: CGFloat = 8
        let above = area.maxY - pet.maxY - gap
        let below = pet.minY - area.minY - gap
        let y = above >= size.height || above >= below ? pet.maxY + gap : pet.minY - size.height - gap
        return clamp(CGPoint(x: pet.midX - size.width / 2, y: y), size: size, inside: area)
    }
}
