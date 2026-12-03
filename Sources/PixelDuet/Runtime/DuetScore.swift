import Foundation

/// A stage direction for each actor: drawing, destination in the usable stage
/// (0 = left, 1 = right), and optional takeoff speed in points per second.
struct PetCue: Equatable {
    let pose: String, x: Double, hop: Double
    init(_ pose: String, _ x: Double, _ hop: Double = 0) {
        self.pose = pose; self.x = x; self.hop = hop
    }
}
struct DuetBeat: Equatable {
    let seconds: Double
    let orange: PetCue, cat: PetCue
    init(_ seconds: Double, _ orange: PetCue, _ cat: PetCue) {
        self.seconds = seconds; self.orange = orange; self.cat = cat
    }
}
struct DuetScore {
    let name: String, beats: [DuetBeat]
    init(_ name: String, _ beats: [DuetBeat]) { self.name = name; self.beats = beats }
    static let solos = ["idle","blink","walk","run","jump","land","sit","sleep","wake","happy","sad","curious","startled","wave","stretch","focus","hot","lowPower","celebrate","yawn"]
    static let all: [DuetScore] = {
        typealias C = PetCue
        typealias B = DuetBeat
        return [
            .init("First hello", [B(0.60,C("wave",0.28),C("curious",0.72)), B(0.58,C("happy",0.32),C("wave",0.68)), B(0.72,C("blink",0.32),C("happy",0.68))]),
            .init("Echo jump", [B(0.43,C("jump",0.26,230),C("focus",0.73)), B(0.50,C("land",0.31),C("jump",0.69,230)), B(0.66,C("happy",0.31),C("land",0.69))]),
            .init("Night watch", [B(0.70,C("yawn",0.24),C("sit",0.68)),B(1.30,C("sleep",0.24),C("focus",0.70)),B(0.76,C("sleep",0.24),C("wave",0.76))]),
            .init("Tag, you're it", [B(0.34,C("curious",0.30),C("startled",0.69)),B(0.54,C("run",0.52),C("run",0.93)),B(0.52,C("land",0.54),C("jump",0.94,180)),B(0.48,C("wave",0.50),C("happy",0.91))]),
            .init("Head bump", [B(0.68,C("walk",0.37),C("walk",0.63)),B(0.38,C("curious",0.40),C("blink",0.60)),B(0.50,C("startled",0.26,135),C("startled",0.74,135)),B(0.72,C("happy",0.27),C("happy",0.73))]),
            .init("Slapstick scare", [B(0.68,C("sleep",0.28),C("walk",0.63)),B(0.28,C("wake",0.28),C("wave",0.64)),B(0.60,C("startled",0.16,245),C("sit",0.70)),B(0.64,C("sad",0.19),C("happy",0.69))]),
            .init("Secret exchange", [B(0.70,C("walk",0.34),C("focus",0.69)),B(0.72,C("focus",0.37),C("curious",0.66)),B(0.72,C("blink",0.34),C("focus",0.66)),B(0.60,C("wave",0.25),C("walk",0.80))]),
            .init("Warm-up class", [B(0.70,C("stretch",0.27),C("curious",0.74)),B(0.70,C("sit",0.27),C("stretch",0.74)),B(0.56,C("jump",0.27,200),C("jump",0.74,160)),B(0.50,C("land",0.27),C("land",0.74))]),
            .init("Curtain call", [B(0.53,C("run",0.27),C("run",0.73)),B(0.48,C("celebrate",0.30,160),C("celebrate",0.70,160)),B(0.59,C("sit",0.33),C("sit",0.67)),B(0.68,C("wave",0.25),C("wave",0.75))]),
            .init("Sunrise relay", [B(0.60,C("wake",0.30),C("sleep",0.71)),B(0.55,C("stretch",0.31),C("yawn",0.71)),B(0.75,C("walk",0.16),C("wake",0.68)),B(0.60,C("focus",0.16),C("run",0.58))]),
            .init("Hide and peek", [B(0.62,C("sit",0.09),C("focus",0.83)),B(0.56,C("curious",0.16),C("walk",0.65)),B(0.43,C("jump",0.28,180),C("startled",0.76)),B(0.72,C("happy",0.27),C("blink",0.73))]),
            .init("Cool-down fan", [B(0.70,C("hot",0.32),C("curious",0.76)),B(0.76,C("sit",0.31),C("wave",0.65)),B(0.63,C("blink",0.31),C("stretch",0.71)),B(0.67,C("happy",0.31),C("sit",0.71))]),
            .init("Quiet company", [B(0.85,C("sad",0.28),C("curious",0.82)),B(0.74,C("sit",0.28),C("walk",0.63)),B(0.85,C("blink",0.28),C("sit",0.59)),B(0.78,C("happy",0.28),C("happy",0.59))]),
            .init("Passing parade", [B(0.62,C("walk",0.18),C("walk",0.58)),B(0.54,C("wave",0.24),C("run",0.81)),B(0.65,C("run",0.52),C("wave",0.91)),B(0.64,C("sit",0.50),C("sit",0.90))]),
            .init("Battery break", [B(0.68,C("lowPower",0.30),C("startled",0.77)),B(0.60,C("yawn",0.30),C("walk",0.62)),B(1.10,C("sleep",0.29),C("lowPower",0.61))]),
            .init("Double detective", [B(0.72,C("focus",0.15),C("curious",0.86)),B(0.76,C("walk",0.30),C("walk",0.72)),B(0.62,C("curious",0.36),C("focus",0.64)),B(0.52,C("celebrate",0.29,130),C("happy",0.72))]),
            .init("Hurdle lesson", [B(0.65,C("sit",0.25),C("run",0.55)),B(0.55,C("focus",0.25),C("jump",0.83,245)),B(0.58,C("jump",0.33,205),C("land",0.89)),B(0.58,C("land",0.34),C("wave",0.83))]),
            .init("Sleepy contagion", [B(0.62,C("sit",0.26),C("yawn",0.74)),B(0.68,C("yawn",0.26),C("blink",0.71)),B(0.71,C("blink",0.29),C("sleep",0.68)),B(0.93,C("sleep",0.30),C("sleep",0.67))])
        ]
    }()
}

struct DuetVitalsLatch {
    enum Condition: Equatable { case neutral, busy, crowded, unplugSoon }
    private var busy = false, crowded = false, low = false
    mutating func sample(cpu: Double?, memory: Double?, battery: Double?) -> Condition {
        // Missing sources (including a desktop with no battery) do not imply trouble.
        func latch(_ reading: Double?, _ previous: Bool, _ enter: Double, _ leave: Double, low: Bool = false) -> Bool {
            guard let value = reading, value.isFinite, (0...100).contains(value) else { return false }
            return low ? (previous ? value < leave : value <= enter) : (previous ? value > leave : value >= enter)
        }
        busy = latch(cpu,busy,80,62); crowded = latch(memory,crowded,88,77); low = latch(battery,low,15,22,low:true)
        return low ? .unplugSoon : crowded ? .crowded : busy ? .busy : .neutral
    }
}

/// Settle both bodies on the floor without putting one pet underneath the other.
enum DuetSpace {
    static func settled(_ a: Double, _ b: Double, width: Double) -> (Double,Double) {
        let left = min(32,width/2), right = max(left,width-32)
        let gap = min(42,right-left), lo = min(right,max(left,min(a,b))), hi = min(right,max(left,max(a,b)))
        if hi-lo >= gap { return a <= b ? (lo,hi) : (hi,lo) }
        let lower = max(left,min(right-gap,(lo+hi-gap)/2)), upper = lower + gap
        return a <= b ? (lower,upper) : (upper,lower)
    }
}

/// Stop rendering when the free pet has really settled, including on top of a held pet.
/// Use displacement from an anchor, not per-frame movement, so slow slides stay awake.
struct DuetHoldRest {
    private var anchor: CGPoint?
    private var since = 0.0
    mutating func reset() { anchor = nil }
    mutating func stationary(_ point: CGPoint, at time: Double, speed: CGFloat) -> Bool {
        if let anchor, speed <= 2, abs(anchor.x-point.x) <= 0.5, abs(anchor.y-point.y) <= 0.5 {
            return time-since >= 0.4
        }
        anchor = point; since = time
        return false
    }
}

/// Reduced motion has no moving poses between score changes; direct dragging remains responsive.
enum DuetPacing {
    static func fps(reduced: Bool, dragging: Bool) -> Int { reduced && !dragging ? 10 : 30 }
    static func step(_ delta: TimeInterval, reduced: Bool) -> TimeInterval {
        // A 10 fps view advances in 100 ms steps. The normal 80 ms ceiling would
        // stretch a 2 s score to 2.5 s or longer, even on an unloaded computer.
        min(reduced ? 0.25 : 0.080, max(0,delta))
    }
}
