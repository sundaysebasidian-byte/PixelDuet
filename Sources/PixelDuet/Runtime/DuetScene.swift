#if os(macOS)
import SpriteKit
import AppKit
import QuartzCore

/// A small fixed stage; physics stays in points, but drawings snap to integer pixels.
@MainActor final class DuetScene: SKScene {
    static let duoNames = DuetScore.all.map(\.name)
    static let soloNames = DuetScore.solos
    var onHitRegionsChanged: ((CGRect?, CGRect?) -> Void)?
    private let actors = [SKNode(), SKNode()]
    private let drawings = [SKSpriteNode(), SKSpriteNode()]
    private var poses = ["idle","idle"]
    private var rendered = ["",""], lastFrame = [-1,-1], goals = [CGFloat?](repeating:nil,count:2)
    private var lastRects = [CGRect?](repeating:nil,count:2)
    private var beats: [DuetBeat] = [], beatIndex = 0, elapsed = 0.0, settle = 0.0
    private var prevTime: TimeInterval?, animationTime = [0.0, 0.0]
    private var reduced = false, visible = true, ready = false, freePet: Int?, dragged: Int?
    private var saving = false, restPending = false
    private static let breathKey = "restingBreath"
    private var dragOffset = CGPoint.zero
    private var holdRest = DuetHoldRest()
    private var breathTask: DispatchWorkItem?, idleTask: DispatchWorkItem?, idleCycle = 0, duoCycle = 0, soloCycle = [13,13]
    private var latch = DuetVitalsLatch(), condition = DuetVitalsLatch.Condition.neutral
    private var latestShown = DuetVitalsLatch.Condition.neutral, lastReaction = -Double.infinity
    private var floorY: CGFloat { 4 }
    private var restY: CGFloat { floorY + 24 }
    private func px(_ fraction: Double) -> CGFloat { 32 + CGFloat(fraction) * max(0, size.width - 64) }
    private func bounded(_ p: CGPoint) -> CGPoint {
        CGPoint(x:min(max(32,p.x),max(32,size.width-32)),y:min(max(restY,p.y),max(restY,size.height-28)))
    }
    override func didMove(to view: SKView) {
        super.didMove(to:view)
        view.wantsLayer = true; view.allowsTransparency = true; backgroundColor = .clear
        if !ready {
            ready = true
            scaleMode = .resizeFill
            physicsWorld.gravity = CGVector(dx:0,dy:-7.3)
            installBounds()
            for i in 0..<2 {
                let n = actors[i], drawing = drawings[i]
                drawing.size = CGSize(width:64,height:56); drawing.zPosition = CGFloat(i + 2)
                n.addChild(drawing); addChild(n)
                n.position = CGPoint(x:px(i == 0 ? 0.27 : 0.73),y:restY)
                let b = SKPhysicsBody(rectangleOf:CGSize(width:38,height:44),center:CGPoint(x:0,y:-2))
                b.allowsRotation = false; b.mass = 0.10; b.restitution = 0.12; b.friction = 0.52
                b.linearDamping = 0.38; b.categoryBitMask = 1; b.collisionBitMask = 3
                n.physicsBody = b
            }
        }
        paint(0); notifyRects(); if visible { wake() } else { view.isPaused = true }
    }
    override func willMove(from view: SKView) {
        cancelBreath(in: view)
        idleTask?.cancel(); idleTask = nil; prevTime = nil; super.willMove(from:view)
    }
    private func installBounds() {
        let bounds = CGRect(x:0,y:floorY,width:max(1,size.width),height:max(1,size.height-floorY))
        let b = SKPhysicsBody(edgeLoopFrom:bounds); b.categoryBitMask = 2; b.collisionBitMask = 1; b.restitution = 0.1
        physicsBody = b
    }
    override func didChangeSize(_ oldSize: CGSize) {
        super.didChangeSize(oldSize); guard ready else { return }; installBounds()
        for n in actors { n.position = bounded(n.position) }
        notifyRects()
    }
    private func refreshPacing() {
        guard let v = view else { return }
        let moving = freePet != nil || goals.enumerated().contains { i, x in
            x.map { abs($0 - actors[i].position.x) > 2 } ?? false
        } || beats.indices.contains(beatIndex) && (beats[beatIndex].orange.hop > 0 || beats[beatIndex].cat.hop > 0)
        let wanted = DuetPacing.fps(reduced: reduced, dragging: dragged != nil, moving: moving, saving: saving)
        if v.preferredFramesPerSecond != wanted { v.preferredFramesPerSecond = wanted }
    }
    private func wake() {
        restPending = false
        cancelBreath(in: view)
        idleTask?.cancel(); idleTask = nil; settle = 0
        guard visible, let v = view else { return }
        refreshPacing()
        if v.isPaused { prevTime = nil }
        v.isPaused = false
    }
    private func rest() {
        let pair = DuetSpace.settled(Double(actors[0].position.x), Double(actors[1].position.x), width:Double(size.width))
        for i in 0..<2 {
            actors[i].physicsBody?.velocity = .zero
            actors[i].position = CGPoint(x:CGFloat(i == 0 ? pair.0 : pair.1).rounded(),y:restY)
            drawings[i].position = .zero
            poses[i] = restingPoses[i]
        }
        paint(0); notifyRects()
        prevTime = nil; idleTask?.cancel(); idleTask = nil
        // Present the rest pose for one frame before suspending SpriteKit.
        restPending = true
    }
    private func startRest() {
        restPending = false
        guard let v = view else { return }
        v.isPaused = true
        guard visible, !reduced, !saving else { return }
        breathe()
        idleCycle = (idleCycle + 1) % 120
        let task = DispatchWorkItem { [weak self] in self?.ambient() }
        idleTask = task; DispatchQueue.main.asyncAfter(deadline:.now() + Double(12 + idleCycle % 9),execute:task)
    }
    private func breathe() {
        guard visible, !reduced, !saving, let v = view, v.isPaused else { return }
        // Two seconds of gentle movement, three seconds at rest. No permanent compositor
        // animation; SpriteKit stays paused throughout both parts of the cycle.
        let breath = CABasicAnimation(keyPath:"transform.translation.y")
        breath.fromValue = 0; breath.toValue = 1; breath.duration = 1
        breath.timingFunction = CAMediaTimingFunction(name:.easeInEaseOut)
        breath.autoreverses = true
        v.layer?.add(breath, forKey:Self.breathKey)
        let task = DispatchWorkItem { [weak self] in self?.breathe() }
        breathTask = task; DispatchQueue.main.asyncAfter(deadline:.now() + 5,execute:task)
    }
    private func cancelBreath(in view: SKView?) {
        breathTask?.cancel(); breathTask = nil
        view?.layer?.removeAnimation(forKey:Self.breathKey)
    }
    private var restingPoses: [String] {
        switch condition {
        case .unplugSoon: return ["lowPower","sleep"]
        case .crowded: return ["focus","sit"]
        case .busy: return ["hot","wave"]
        case .neutral: return ["idle","idle"]
        }
    }
    private func ambient() {
        guard visible, !reduced, dragged == nil else { return }
        // Mix short facial beats and an occasional walk with the quiet resting motion.
        if idleCycle % 4 == 0 { triggerDuo() }
        else { triggerSolo(pet:idleCycle % 2,index:[1,20,21,27,29,38,2,36][(idleCycle / 2) % 8]) }
    }
    func setVisible(_ enabled: Bool) {
        guard visible != enabled else { return }
        visible = enabled
        if enabled { wake() }
        else {
            cancelBreath(in: view); restPending = false
            idleTask?.cancel(); idleTask = nil; view?.isPaused = true; prevTime = nil
            if let i = dragged { actors[i].physicsBody?.isDynamic = true }; dragged = nil
            beats.removeAll(); goals = [nil,nil]; freePet = nil; poses = restingPoses
        }
    }
    func setEnergySaving(_ enabled: Bool) {
        guard saving != enabled else { return }
        saving = enabled
        if ready { wake() }
    }
    func setReducedMotion(_ enabled: Bool) {
        guard reduced != enabled else { return }; reduced = enabled
        if enabled {
            freePet = nil; goals = [nil,nil]
            for n in actors { n.physicsBody?.velocity = .zero; n.position = CGPoint(x:n.position.x,y:restY) }
        }
        rendered = ["",""]; if ready { paint(0); wake() }
    }
    func triggerDuo() {
        let i = duoCycle; duoCycle = (duoCycle + 7) % DuetScore.all.count; triggerDuo(index:i)
    }
    func triggerDuo(index: Int) {
        guard DuetScore.all.indices.contains(index) else { return }
        play(DuetScore.all[index].beats)
    }
    func triggerSolo(pet: Int) {
        guard (0..<2).contains(pet) else { return }
        let i = soloCycle[pet]; soloCycle[pet] = DuetScore.nextSolo(i)
        triggerSolo(pet:pet,index:i)
    }
    func triggerSolo(pet: Int,index: Int) {
        guard (0..<2).contains(pet), Self.soloNames.indices.contains(index), ready else { return }
        let fractions = actors.map { Double(($0.position.x - 32) / max(1,size.width-64)) }
        let direction = fractions[pet] < 0.50 ? 1.0 : -1.0
        var cues = (0..<2).map { PetCue(restingPoses[$0],fractions[$0]) }
        let pose = Self.soloNames[index]
        cues[pet] = PetCue(pose, min(1,max(0,fractions[pet] + DuetPacing.walk(pose) * direction)),
                           pose == "jump" || pose == "pounce" ? 230 : pose == "celebrate" || pose == "prance" ? 155 : 0)
        play([DuetBeat(pose == "blink" ? 0.45 : 1.50,cues[0],cues[1])])
    }
    private func play(_ score: [DuetBeat]) {
        guard ready, visible, dragged == nil, !score.isEmpty else { return }
        beats = score; beatIndex = 0; elapsed = 0; freePet = nil
        wake(); enter(beats[0])
    }
    private func enter(_ beat: DuetBeat) {
        let cues = [beat.orange,beat.cat]
        for i in 0..<2 {
            if poses[i] != cues[i].pose { animationTime[i] = 0; poses[i] = cues[i].pose }
            goals[i] = reduced ? nil : px(cues[i].x)
            if !reduced, cues[i].hop > 0, let body = actors[i].physicsBody {
                body.velocity = CGVector(dx:body.velocity.dx,dy:CGFloat(cues[i].hop))
            }
        }
        refreshPacing(); paint()
    }
    func updateVitals(cpuPercent: Double?, memoryPercent: Double?, batteryPercent: Double?) {
        let next = latch.sample(cpu:cpuPercent,memory:memoryPercent,battery:batteryPercent)
        let changed = next != condition; condition = next
        guard visible, ready else { return }
        if next == .neutral { latestShown = .neutral; if changed && beats.isEmpty && dragged == nil { wake() }; return }
        guard next != latestShown, dragged == nil, beats.isEmpty, freePet == nil,
              ProcessInfo.processInfo.systemUptime - lastReaction >= 45 else { return }
        latestShown = next; lastReaction = ProcessInfo.processInfo.systemUptime
        triggerDuo(index:next == .unplugSoon ? 14 : next == .crowded ? 12 : 11)
    }
    func currentHitRegions() -> (CGRect?, CGRect?) { (rect(0),rect(1)) }
    private func rect(_ i: Int) -> CGRect? {
        guard ready else { return nil }; let p = actors[i].position
        return PetSpritePixels.hitBounds[i].offsetBy(dx:p.x.rounded(),dy:p.y.rounded())
    }
    private func notifyRects() {
        let (a,b) = currentHitRegions()
        guard a != lastRects[0] || b != lastRects[1] else { return }
        lastRects[0] = a; lastRects[1] = b; onHitRegionsChanged?(a,b)
    }
    func beginDrag(pet: Int,at p: CGPoint) {
        guard ready, visible, (0..<2).contains(pet), dragged == nil else { return }
        let n = actors[pet]
        holdRest.reset()
        dragOffset = CGPoint(x:n.position.x-p.x,y:n.position.y-p.y)
        beats.removeAll(); goals = [nil,nil]; freePet = nil; dragged = pet
        n.physicsBody?.velocity = .zero; n.physicsBody?.isDynamic = false; poses = restingPoses
        animationTime = [0,0]; poses[pet] = "curious"; wake(); paint(0)
    }
    func moveDrag(to p: CGPoint) {
        guard let i = dragged else { return }
        let next = bounded(CGPoint(x:p.x+dragOffset.x,y:p.y+dragOffset.y))
        guard next != actors[i].position else { return }
        holdRest.reset(); if view?.isPaused == true { wake() }
        actors[i].position = next
        notifyRects()
    }
    func endDrag(velocity: CGVector = .zero) {
        guard let i = dragged else { return }; dragged = nil
        let n = actors[i]; n.physicsBody?.isDynamic = true
        if reduced { n.position = CGPoint(x:n.position.x,y:restY); n.physicsBody?.velocity = .zero }
        else { n.physicsBody?.velocity = CGVector(dx:min(260,max(-260,velocity.dx)),dy:min(280,max(-280,velocity.dy))) }
        poses[i] = (!reduced && n.position.y > restY+3) ? "jump" : "land"; freePet = i
        animationTime[i] = 0; wake(); paint(0)
    }
    override func update(_ currentTime: TimeInterval) {
        guard ready, visible, !restPending else { return }
        let dt = DuetPacing.step(currentTime-(prevTime ?? currentTime),reduced:reduced); prevTime = currentTime
        for i in 0..<2 { animationTime[i] += dt }
        if !beats.isEmpty {
            elapsed += dt
            if elapsed >= beats[beatIndex].seconds {
                elapsed -= beats[beatIndex].seconds; beatIndex += 1
                if beatIndex < beats.count { enter(beats[beatIndex]) }
                else { beats.removeAll(keepingCapacity:true); goals = [nil,nil]; poses = restingPoses; settle = 0; refreshPacing() }
            }
        }
        if dragged == nil {
            for i in 0..<2 {
                guard let body = actors[i].physicsBody else { continue }
                if let target = goals[i] {
                    let delta = target - actors[i].position.x
                    if abs(delta) <= 0.35 && abs(body.velocity.dx) <= 4 {
                        goals[i] = nil
                        body.velocity = CGVector(dx:0,dy:body.velocity.dy)
                        refreshPacing()
                        continue
                    }
                    body.velocity = CGVector(dx:DuetPacing.horizontal(body.velocity.dx,distance:delta,dt:dt),dy:body.velocity.dy)
                } else if freePet != i { body.velocity = CGVector(dx:0,dy:body.velocity.dy) }
            }
        }
        if beats.isEmpty { settle += dt }
        paint()
    }
    override func didFinishUpdate() {
        guard ready, visible else { return }
        if restPending { startRest(); return }
        var onFloor = true
        for i in 0..<2 {
            let n = actors[i], p = bounded(n.position)
            if p != n.position {
                if let b = n.physicsBody {
                    b.velocity = CGVector(dx:p.x == n.position.x ? b.velocity.dx : 0,dy:p.y == n.position.y ? b.velocity.dy : 0)
                }
                n.position = p
            }
            drawings[i].position = CGPoint(x:p.x.rounded()-p.x,y:p.y.rounded()-p.y)
            if p.y > restY + 1.25 { onFloor = false }
            if freePet == i && p.y <= restY + 1.25 && poses[i] == "jump" { poses[i] = "land"; animationTime[i] = 0 }
        }
        notifyRects()
        // The upper bound also prevents an unlucky stacked collision running indefinitely.
        if let held = dragged {
            let other = actors[1-held], velocity = other.physicsBody?.velocity ?? .zero
            if holdRest.stationary(other.position, at:settle, speed:hypot(velocity.dx,velocity.dy)) {
                view?.isPaused = true; prevTime = nil
            }
        } else if beats.isEmpty && ((onFloor && settle >= 0.36) || settle > 1.8) {
            freePet = nil; rest()
        }
    }
    private func paint(_ fixedFrame: Int? = nil) {
        for i in 0..<2 {
            let frame = fixedFrame ?? (reduced ? 0 : Int(animationTime[i] * 8) & 3)
            guard poses[i] != rendered[i] || frame != lastFrame[i] else { continue }
            drawings[i].texture = PetSpriteArt.texture(character:i == 0 ? "orange" : "cat",pose:poses[i],frame:frame,reducedMotion:reduced)
            rendered[i] = poses[i]; lastFrame[i] = frame
        }
    }
}
#endif
