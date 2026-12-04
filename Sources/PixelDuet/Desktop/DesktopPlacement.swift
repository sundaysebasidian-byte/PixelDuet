import Foundation
import CoreGraphics

/// Screen-space geometry only. Coordinates may be negative on secondary displays.
enum DesktopPlacement {
    static func clamp(_ origin: CGPoint, size: CGSize, inside area: CGRect) -> CGPoint {
        CGPoint(x: min(max(origin.x, area.minX), max(area.minX, area.maxX - size.width)),
                y: min(max(origin.y, area.minY), max(area.minY, area.maxY - size.height)))
    }

    static func isDrag(from start:CGPoint,to end:CGPoint) -> Bool {
        let dx = end.x - start.x, dy = end.y - start.y
        return dx*dx + dy*dy >= 9
    }

    /// Measure movement the pet actually accepted, not pointer travel beyond a wall.
    static func releaseVelocity(from before:CGRect?,to after:CGRect?,elapsed:TimeInterval) -> CGVector {
        guard let before, let after, elapsed.isFinite, elapsed >= 0 else { return .zero }
        let dt = max(elapsed,1.0/240)
        return CGVector(dx: max(-260,min(260,(after.midX-before.midX)/dt)),
                        dy: max(-280,min(280,(after.midY-before.midY)/dt)))
    }

    /// The transparent borderless canvas is the content rectangle, the SpriteKit
    /// scene uses resizeFill and a bottom-left anchor. Both use logical points,
    /// including Retina and negative-origin screens. Clip before outward rounding.
    static func inputFrame(_ region: CGRect?, canvas: CGRect) -> CGRect? {
        guard let region, !region.isNull, !region.isInfinite,
              region.origin.x.isFinite, region.origin.y.isFinite,
              region.width.isFinite, region.height.isFinite else { return nil }
        let clipped = region.intersection(CGRect(origin: .zero, size: canvas.size))
        guard !clipped.isNull, !clipped.isEmpty else { return nil }
        return clipped.offsetBy(dx: canvas.minX, dy: canvas.minY).integral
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
