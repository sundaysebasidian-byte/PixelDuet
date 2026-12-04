import Foundation
import CoreGraphics

/// Frame-rate independent motion rules layered on SpriteKit's solver. SpriteKit
/// still resolves contacts between the pets; air, floor and walls are handled here
/// so their behavior is deterministic and testable without a scene.
enum DuetPhysics {
    /// Scene gravity is -7.3 m/s²; SpriteKit uses 150 points per metre.
    static let gravity: CGFloat = 7.3 * 150
    /// Quadratic drag per point: a 280 pt/s throw slows by ~0.46/s, a gentle hop barely at all.
    static let drag: CGFloat = 0.00165
    static let floorFriction: CGFloat = 0.55
    static let wallRestitution: CGFloat = 0.35
    static let ceilingRestitution: CGFloat = 0.30

    /// Exact solution of dv/dt = -k|v|v over dt for the speed; direction is kept.
    static func airDrag(_ v: CGVector, dt: Double) -> CGVector {
        let speed = hypot(v.dx, v.dy)
        guard speed > 0, dt > 0 else { return v }
        let scale = 1 / (1 + drag * speed * CGFloat(dt))
        return CGVector(dx: v.dx * scale, dy: v.dy * scale)
    }

    /// Coulomb friction while sliding on the floor: constant deceleration that stops, never reverses.
    static func slide(_ dx: CGFloat, dt: Double) -> CGFloat {
        let loss = floorFriction * gravity * CGFloat(max(0, dt))
        return abs(dx) <= loss ? 0 : dx - (dx > 0 ? loss : -loss)
    }

    /// Soft landings stick; harder impacts keep more energy, up to a lively but damped bounce.
    static func restitution(impact speed: CGFloat) -> CGFloat {
        let s = abs(speed)
        guard s > 140 else { return 0 }
        return min(0.42, 0.42 * (s - 140) / 260)
    }
    /// Upward speed after hitting the floor while falling at `vy`.
    static func landing(_ vy: CGFloat) -> CGFloat { vy < 0 ? -vy * restitution(impact: vy) : 0 }

    /// Pets are 38×44 boxes: a pet stands if it is on the floor, or at rest on top of
    /// the partner. Near-zero vertical speed alone is also the apex of a hop.
    static let body = CGSize(width: 38, height: 44)
    static func standing(_ p: CGPoint, vy: CGFloat, floor: CGFloat, partner q: CGPoint) -> Bool {
        if p.y <= floor + 1.25 { return true }
        return abs(vy) < 1 && abs(p.x - q.x) < body.width && abs(p.y - q.y - body.height) < 2
    }

    /// Velocity along an axis after the body was clamped against a wall or ceiling.
    static func rebound(_ v: CGFloat, intoPositive: Bool, restitution: CGFloat) -> CGFloat {
        let into = intoPositive ? v > 0 : v < 0
        return into ? -v * restitution : v
    }
}

/// Release velocity from the pet's recent accepted positions. One event's delta,
/// especially between whole-point hit rectangles, is too noisy to throw with.
struct DuetThrow {
    static let window: TimeInterval = 0.08
    static let limit = CGVector(dx: 260, dy: 280)
    private var samples: [(t: TimeInterval, p: CGPoint)] = []

    mutating func reset() { samples.removeAll(keepingCapacity: true) }
    mutating func add(_ p: CGPoint, at t: TimeInterval) {
        guard t.isFinite, p.x.isFinite, p.y.isFinite else { return }
        if let last = samples.last, t < last.t { samples.removeAll(keepingCapacity: true) }
        samples.removeAll { t - $0.t > Self.window }
        samples.append((t, p))
    }

    /// Least-squares slope over the window that ends at the newest sample.
    var velocity: CGVector {
        let recent = samples
        guard recent.count >= 2 else { return .zero }
        let n = Double(recent.count)
        let mt = recent.reduce(0) { $0 + $1.t } / n
        let mx = recent.reduce(0) { $0 + Double($1.p.x) } / n
        let my = recent.reduce(0) { $0 + Double($1.p.y) } / n
        var stt = 0.0, stx = 0.0, sty = 0.0
        for s in recent {
            let dt = s.t - mt
            stt += dt * dt; stx += dt * (Double(s.p.x) - mx); sty += dt * (Double(s.p.y) - my)
        }
        guard stt > 1e-9 else { return .zero }
        func cap(_ v: Double, _ m: CGFloat) -> CGFloat { max(-m, min(m, CGFloat(v))) }
        return CGVector(dx: cap(stx / stt, Self.limit.dx), dy: cap(sty / stt, Self.limit.dy))
    }
}
