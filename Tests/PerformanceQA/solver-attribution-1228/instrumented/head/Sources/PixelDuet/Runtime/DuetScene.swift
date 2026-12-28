#if os(macOS)
import SpriteKit
import AppKit

/// A small fixed stage; physics stays in points, but drawings snap to integer pixels.
@MainActor protocol DuetFrameClock: AnyObject {
    var preferredFramesPerSecond: Int { get set }
    var isPaused: Bool { get set }
}
extension SKView: DuetFrameClock {}

@MainActor final class DuetScene: SKScene {
    static let duoNames = DuetScore.all.map(\.name)
    static let soloNames = DuetScore.solos
    /// Short gestures between rests, by name so atlas changes can't swap them.
    static let ambientSolos = ["blink","nod","shake","listen","blush","pounce"].compactMap(soloNames.firstIndex(of:))
    private(set) var behavior: DuetBehavior = .balanced
    var onHitRegionsChanged: ((CGRect?, CGRect?) -> Void)?
    var onRenderDemand: ((Bool) -> Void)?
    private(set) var completedFrames: UInt64 = 0
    private(set) var awaitingFrames = false
    private let actors = [SKNode(), SKNode()]
    private let drawings = [SKSpriteNode(), SKSpriteNode()]
    private(set) var outfits = [PetOutfit.original, .original]
    private var poses = ["idle","idle"]
    private var rendered = ["",""], lastFrame = [-1,-1], goals = [CGFloat?](repeating:nil,count:2)
    private var lastRects = [CGRect?](repeating:nil,count:2)
    private var drawingOffsets = [CGPoint](repeating:.zero,count:2)
    private var beats: [DuetBeat] = [], beatIndex = 0, elapsed = 0.0, settle = 0.0
    private var prevTime: TimeInterval?, animationTime = [0.0, 0.0]
    private var reduced = false, visible = true, ready = false, freePet: Int?, dragged: Int?
    private var saving = false, restPending = false
    private var restPause: DispatchWorkItem?
    private var dragOffset = CGPoint.zero
    private var fallSpeed: [CGFloat] = [0, 0]
    private var holdRest = DuetHoldRest()
    private var shouldPlayAutomatically: Bool { visible && !reduced && !saving && behavior != .quiet }
    private var idleTask: DispatchWorkItem?, idleCycle = 0, duoCycle = 0, soloCycle = [13,13]
    private var latch = DuetVitalsLatch(), condition = DuetVitalsLatch.Condition.neutral
    private var latestShown = DuetVitalsLatch.Condition.neutral, lastReaction = -Double.infinity
    private var floorY: CGFloat { 4 }
    private var restY: CGFloat { floorY + 24 }
    private func px(_ fraction: Double) -> CGFloat { 32 + CGFloat(fraction) * max(0, size.width - 64) }
    private func bounded(_ p: CGPoint) -> CGPoint {
        CGPoint(x:min(max(32,p.x),max(32,size.width-32)),y:min(max(restY,p.y),max(restY,size.height-28)))
    }
    weak var pixelSurface: PixelCanvas?
    private var clock: (any DuetFrameClock)? {
        if let pixelSurface { return pixelSurface }
        return view
    }
    var presentationPaused: Bool { clock?.isPaused ?? true }
    override func didMove(to view: SKView) {
        super.didMove(to:view)
        // Leave the native SpriteKit surface in charge of frame presentation.
        view.allowsTransparency = true
        prepareForPresentation()
    }
    func prepareForPresentation() {
        backgroundColor = .clear
        if !ready {
            ready = true
            // A solver has no render target from which to infer a viewport size.
            // Preserve the physical stage; SKView still follows its native window.
            scaleMode = pixelSurface == nil ? .resizeFill : .aspectFit
            physicsWorld.gravity = CGVector(dx:0,dy:-7.3)
            installBounds()
            for i in 0..<2 {
                let n = actors[i], drawing = drawings[i]
                drawing.size = CGSize(width:64,height:56); drawing.zPosition = CGFloat(i + 2)
                n.addChild(drawing); addChild(n)
                n.position = CGPoint(x:px(i == 0 ? 0.27 : 0.73),y:restY)
                let b = SKPhysicsBody(rectangleOf:CGSize(width:38,height:44),center:CGPoint(x:0,y:-2))
                b.allowsRotation = false; b.mass = 0.10; b.restitution = 0.12; b.friction = 0.52
                // Air drag and floor friction come from DuetPhysics, not uniform damping.
                b.linearDamping = 0; b.categoryBitMask = 1; b.collisionBitMask = 3
                n.physicsBody = b
            }
        }
        paint(0); notifyRects(); if visible { wake() } else { clock?.isPaused = true }
    }
    override func willMove(from view: SKView) {
        cancelRestPause()
        idleTask?.cancel(); idleTask = nil; prevTime = nil; super.willMove(from:view)
    }
    private func installBounds() {
        let bounds = CGRect(x:0,y:floorY,width:max(1,size.width),height:max(1,size.height-floorY))
        let b = SKPhysicsBody(edgeLoopFrom:bounds); b.categoryBitMask = 2; b.collisionBitMask = 1
        b.restitution = 0; b.friction = 0
        physicsBody = b
    }
    override func didChangeSize(_ oldSize: CGSize) {
        super.didChangeSize(oldSize); guard ready else { return }; installBounds()
        for n in actors { n.position = bounded(n.position) }
        notifyRects()
    }
    private func refreshPacing() {
        let probeToken = PixelSolverTrace.begin("scene_refresh_pacing"); defer { PixelSolverTrace.end(probeToken) }
        guard let v = clock else { return }
        let moving = freePet != nil || goals.enumerated().contains { i, x in
            x.map { abs($0 - actors[i].position.x) > 2 } ?? false
        } || beats.indices.contains(beatIndex) && (beats[beatIndex].orange.hop > 0 || beats[beatIndex].cat.hop > 0)
        let wanted = DuetPacing.fps(reduced: reduced, dragging: dragged != nil, moving: moving, saving: saving)
        if v.preferredFramesPerSecond != wanted { v.preferredFramesPerSecond = wanted }
    }
    private func wake() {
        cancelRestPause()
        restPending = false
        idleTask?.cancel(); idleTask = nil; settle = 0
        guard visible, let v = clock else { return }
        physicsWorld.speed = 1
        refreshPacing()
        if v.isPaused { prevTime = nil }
        v.isPaused = false
        requestFrames(true)
    }
    private func requestFrames(_ requested: Bool) {
        awaitingFrames = requested
        onRenderDemand?(requested)
    }

    private func prepareRest() {
        let probeToken = PixelSolverTrace.begin("scene_prepare_rest"); defer { PixelSolverTrace.end(probeToken) }
        physicsWorld.speed = 0
        let pair = DuetSpace.settled(Double(actors[0].position.x), Double(actors[1].position.x), width:Double(size.width))
        for i in 0..<2 {
            if let body = actors[i].physicsBody {
                body.velocity = .zero
                if !body.isDynamic { body.isDynamic = true }
            }
            actors[i].position = CGPoint(x: CGFloat(i == 0 ? pair.0 : pair.1).rounded(), y: restY)
            positionDrawing(i, at: .zero)
        }
        poses = restingPoses
    }
    private func rest() {
        prepareRest()
        paint(0); notifyRects()
        prevTime = nil
        // Freeze physics for the last drawn frame: the click proxy and sprite
        // must remain aligned even if the pair ended a beat in a collision.
        restPending = true
    }
    private func refreshRestingFace() {
        guard restPending || clock?.isPaused == true else { return }
        poses = restingPoses
        paint(0)
        presentRestingFrame()
    }
    private func presentRestingFrame() {
        guard let v = clock, restPending || v.isPaused else { return }
        cancelRestPause()
        restPending = true
        v.isPaused = false
        requestFrames(true)
    }
    private func cancelRestPause() {
        restPause?.cancel()
        restPause = nil
    }
    private func finishRestAfterFrame() {
        let probeToken = PixelSolverTrace.begin("scene_finalize_rest"); defer { PixelSolverTrace.end(probeToken) }
        guard restPause == nil else { return }
        // SpriteKit calls didFinishUpdate before rendering. Do not pause within
        // that callback: it can suppress the frame that contains the final pose.
        let pause = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.restPause = nil
            guard self.visible, self.restPending, let v = self.clock else { return }
            self.restPending = false
            v.isPaused = true
            self.requestFrames(false)
            self.scheduleAmbient()
        }
        restPause = pause
        DispatchQueue.main.async(execute: pause)
    }
    private func scheduleAmbient() {
        idleTask?.cancel(); idleTask = nil
        guard shouldPlayAutomatically, dragged == nil, clock?.isPaused == true,
              let delay = behavior.delay(cycle:idleCycle) else { return }
        let task = DispatchWorkItem { [weak self] in self?.ambient() }
        idleTask = task; DispatchQueue.main.asyncAfter(deadline:.now() + delay,execute:task)
    }
    private var restingPoses: [String] {
        switch condition {
        case .unplugSoon: return ["lowPower","sleep"]
        case .crowded: return ["focus","sit"]
        case .busy: return ["hot","wave"]
        case .neutral: return ["idle","idle"]
        }
    }
    func ambient() {
        guard shouldPlayAutomatically, dragged == nil, clock?.isPaused == true else { return }
        idleCycle = (idleCycle + 1) % 120
        // Short native draws between rest periods; enough time for every keyframe
        // without asking the desktop compositor to animate the rendering surface.
        if behavior.playsDuet(cycle:idleCycle) { triggerDuo() }
        else { triggerSolo(pet:idleCycle % 2,index:Self.ambientSolos[(idleCycle / 2) % Self.ambientSolos.count],duration:0.54) }
    }
    func setVisible(_ enabled: Bool) {
        guard visible != enabled else { return }
        visible = enabled
        if enabled {
            // Visibility and accessibility can change while the surface sleeps.
            // Bind the current resting pose before the first visible frame.
            if ready { poses = restingPoses; paint(0); notifyRects() }
            wake()
        } else {
            cancelRestPause()
            restPending = false
            idleTask?.cancel(); idleTask = nil; clock?.isPaused = true; prevTime = nil
            requestFrames(false)
            dragged = nil; beats.removeAll(keepingCapacity:true); goals = [nil,nil]; freePet = nil
            if ready { prepareRest() }
        }
    }
    func setBehavior(_ newBehavior: DuetBehavior) {
        guard behavior != newBehavior else { return }
        behavior = newBehavior
        // Changing a preference doesn't interrupt an explicit action or spend a frame.
        scheduleAmbient()
    }
    func setEnergySaving(_ enabled: Bool) {
        guard saving != enabled else { return }
        saving = enabled
        if clock?.isPaused == true { scheduleAmbient() } else { refreshPacing() }
    }
    func setReducedMotion(_ enabled: Bool) {
        guard reduced != enabled else { return }
        reduced = enabled
        rendered = ["",""]
        guard ready, visible else { return }
        if enabled {
            freePet = nil; goals = [nil,nil]
            for (i,n) in actors.enumerated() where i != dragged {
                n.physicsBody?.velocity = .zero; n.position = CGPoint(x:n.position.x,y:restY)
            }
        }
        paint(0); wake()
    }
    func triggerDuo() {
        guard ready, visible, dragged == nil else { return }
        let i = duoCycle; duoCycle = DuetScore.nextDuet(i); triggerDuo(index:i)
    }
    func triggerDuo(index: Int) {
        guard DuetScore.all.indices.contains(index) else { return }
        play(DuetScore.all[index].beats)
    }
    func triggerSolo(pet: Int) {
        guard (0..<2).contains(pet), ready, visible, dragged == nil else { return }
        let i = soloCycle[pet]; soloCycle[pet] = DuetScore.nextSolo(i)
        triggerSolo(pet:pet,index:i)
    }
    func triggerSolo(pet: Int,index: Int) {
        triggerSolo(pet:pet,index:index,duration:nil)
    }
    private func triggerSolo(pet: Int,index: Int,duration: Double?) {
        guard (0..<2).contains(pet), Self.soloNames.indices.contains(index), ready, visible, dragged == nil else { return }
        let span = max(1, size.width - 64)
        let orangeX = Double((actors[0].position.x - 32) / span)
        let catX = Double((actors[1].position.x - 32) / span)
        let origin = pet == 0 ? orangeX : catX
        let pose = Self.soloNames[index]
        let goal = min(1, max(0, origin + DuetPacing.walk(pose) * (origin < 0.5 ? 1 : -1)))
        let cue = PetCue(pose, goal, pose == "jump" || pose == "pounce" ? 230 : pose == "celebrate" || pose == "prance" ? 155 : 0)
        let resting = restingPoses
        play([DuetBeat(duration ?? (pose == "blink" ? 0.45 : 1.50),
                      pet == 0 ? cue : PetCue(resting[0], orangeX),
                      pet == 1 ? cue : PetCue(resting[1], catX))])
    }
    private func play(_ score: [DuetBeat]) {
        guard ready, visible, dragged == nil, !score.isEmpty else { return }
        beats = score; beatIndex = 0; elapsed = 0; freePet = nil
        animationTime[0] = 0; animationTime[1] = 0
        wake(); enter(beats[0])
    }
    private func enter(_ beat: DuetBeat, phase: TimeInterval = 0) {
        for i in 0..<2 {
            let cue = i == 0 ? beat.orange : beat.cat
            if poses[i] != cue.pose { animationTime[i] = phase; poses[i] = cue.pose }
            goals[i] = reduced ? nil : px(cue.x)
            // Take off only from support (floor or the other pet), never mid-air.
            if !reduced, cue.hop > 0, let body = actors[i].physicsBody,
               DuetPhysics.standing(actors[i].position, vy: body.velocity.dy, floor: restY, partner: actors[1-i].position) {
                body.velocity = CGVector(dx:body.velocity.dx,dy:CGFloat(cue.hop))
            }
        }
        refreshPacing(); paint()
    }
    func updateVitals(cpuPercent: Double?, memoryPercent: Double?, batteryPercent: Double?) {
        let next = latch.sample(cpu:cpuPercent,memory:memoryPercent,battery:batteryPercent)
        let changed = next != condition; condition = next
        guard visible, ready else { return }
        if next == .neutral || !shouldPlayAutomatically { latestShown = next }
        guard dragged == nil, beats.isEmpty, freePet == nil else { return }
        let time = ProcessInfo.processInfo.systemUptime
        if next != latestShown && time - lastReaction >= 45 {
            latestShown = next; lastReaction = time
            if let reaction = DuetScore.reaction(to:next) { triggerDuo(index:reaction) }
        } else if changed {
            // Quiet and low-power modes keep their expressive face, not an automatic dance.
            refreshRestingFace()
        }
    }
    func currentHitRegions() -> (CGRect?, CGRect?) { (rect(0),rect(1)) }
    var dragPosition: CGPoint? { dragged.map { actors[$0].position } }
    private func rect(_ i: Int) -> CGRect? {
        guard ready else { return nil }; let p = actors[i].position
        return PetSpritePixels.hitBounds[i].offsetBy(dx:p.x.rounded(),dy:p.y.rounded())
    }
    private func notifyRects() {
        let probeToken = PixelSolverTrace.begin("scene_notify_rects"); defer { PixelSolverTrace.end(probeToken) }
        if let pixelSurface {
            for i in actors.indices { pixelSurface.place(i, at: actors[i].position) }
        }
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
        holdRest.reset(); if clock?.isPaused == true { wake() }
        actors[i].position = next
        notifyRects()
    }
    func endDrag(velocity: CGVector = .zero) {
        guard let i = dragged else { return }; dragged = nil
        let n = actors[i]; n.physicsBody?.isDynamic = true
        if reduced { n.position = CGPoint(x:n.position.x,y:restY); n.physicsBody?.velocity = .zero }
        else {
            let cap = DuetThrow.limit
            n.physicsBody?.velocity = CGVector(dx:min(cap.dx,max(-cap.dx,velocity.dx)),dy:min(cap.dy,max(-cap.dy,velocity.dy)))
        }
        poses[i] = (!reduced && n.position.y > restY+3) ? "jump" : "land"; freePet = i
        animationTime[i] = 0; wake(); paint(0)
    }
    override func update(_ currentTime: TimeInterval) {
        let probeToken = PixelSolverTrace.begin("scene_update"); defer { PixelSolverTrace.end(probeToken) }
        guard ready, visible, !restPending else { return }
        let delta = currentTime - (prevTime ?? currentTime)
        prevTime = currentTime
        let dt = DuetPacing.step(delta, reduced: reduced)
        let wall = DuetPacing.scoreStep(delta)
        if !reduced {
            animationTime[0] += wall
            animationTime[1] += wall
        }
        if !beats.isEmpty {
            let old = beatIndex
            elapsed += wall
            while beats.indices.contains(beatIndex), elapsed >= beats[beatIndex].seconds {
                elapsed -= beats[beatIndex].seconds
                beatIndex += 1
            }
            if beatIndex != old {
                if beatIndex < beats.count { enter(beats[beatIndex], phase: elapsed) }
                else { beats.removeAll(keepingCapacity:true); goals = [nil,nil]; poses = restingPoses; settle = 0; refreshPacing() }
            }
        }
        // The held pet is kinematic; the other keeps drag and friction while it is pushed.
        for i in 0..<2 where i != dragged {
            guard let body = actors[i].physicsBody else { continue }
            let airborne = actors[i].position.y > restY + 1.25
            if !reduced && airborne { body.velocity = DuetPhysics.airDrag(PixelSolverTrace.read("native_velocity_get", body.velocity), dt: dt) }
            fallSpeed[i] = PixelSolverTrace.read("native_velocity_get", body.velocity).dy
            if let target = goals[i] {
                let delta = target - actors[i].position.x
                if abs(delta) <= 0.35 && abs(PixelSolverTrace.read("native_velocity_get", body.velocity).dx) <= 4 {
                    goals[i] = nil
                    body.velocity = CGVector(dx:0,dy:PixelSolverTrace.read("native_velocity_get", body.velocity).dy)
                    refreshPacing()
                    continue
                }
                body.velocity = CGVector(dx:DuetPacing.horizontal(PixelSolverTrace.read("native_velocity_get", body.velocity).dx,distance:delta,dt:dt),dy:PixelSolverTrace.read("native_velocity_get", body.velocity).dy)
            } else if freePet != i && !beats.isEmpty && PixelSolverTrace.read("native_velocity_get", body.velocity).dx != 0 {
                // A running score owns horizontal placement.
                body.velocity = CGVector(dx:0,dy:PixelSolverTrace.read("native_velocity_get", body.velocity).dy)
            } else if !airborne && PixelSolverTrace.read("native_velocity_get", body.velocity).dx != 0 {
                // Otherwise a pet bumped by a throw slides and stops by friction.
                body.velocity = CGVector(dx:DuetPhysics.slide(PixelSolverTrace.read("native_velocity_get", body.velocity).dx,dt:dt),dy:PixelSolverTrace.read("native_velocity_get", body.velocity).dy)
            }
        }
        if beats.isEmpty { settle += wall }
        paint()
    }
    override func didFinishUpdate() {
        let probeToken = PixelSolverTrace.begin("scene_finish"); defer { PixelSolverTrace.end(probeToken) }
        guard ready, visible else { return }
        completedFrames &+= 1
        if restPending { finishRestAfterFrame(); return }
        var onFloor = true
        for i in 0..<2 {
            let n = actors[i], p = bounded(PixelSolverTrace.read("native_position_get", n.position))
            let thrown = freePet == i && dragged == nil && !reduced
            let wasFalling = fallSpeed[i] < -1
            if p != PixelSolverTrace.read("native_position_get", n.position) {
                if let b = n.physicsBody {
                    var v = PixelSolverTrace.read("native_velocity_get", b.velocity)
                    if p.x != PixelSolverTrace.read("native_position_get", n.position).x {
                        v.dx = thrown ? DuetPhysics.rebound(v.dx,intoPositive:p.x < PixelSolverTrace.read("native_position_get", n.position).x,restitution:DuetPhysics.wallRestitution) : 0
                    }
                    if p.y < PixelSolverTrace.read("native_position_get", n.position).y {
                        v.dy = thrown ? DuetPhysics.rebound(v.dy,intoPositive:true,restitution:DuetPhysics.ceilingRestitution) : 0
                    } else if p.y > PixelSolverTrace.read("native_position_get", n.position).y { v.dy = 0 }
                    b.velocity = v
                }
                n.position = p
            }
            // A hard landing bounces; SpriteKit's contact already stopped the fall.
            if thrown, fallSpeed[i] < -1, p.y <= restY + 1.25, let b = n.physicsBody, PixelSolverTrace.read("native_velocity_get", b.velocity).dy > fallSpeed[i] * 0.5 {
                b.velocity = CGVector(dx:PixelSolverTrace.read("native_velocity_get", b.velocity).dx,dy:DuetPhysics.landing(fallSpeed[i]))
                fallSpeed[i] = 0
            }
            positionDrawing(i, at: CGPoint(x: p.x.rounded() - p.x, y: p.y.rounded() - p.y))
            if p.y > restY + 1.25 { onFloor = false }
            // Landing on the other pet's head counts too: the fall stopped on support.
            let supported = p.y <= restY + 1.25 || (wasFalling && (n.physicsBody?.velocity.dy ?? 0) >= -1)
            if freePet == i && supported && poses[i] == "jump" { poses[i] = "land"; animationTime[i] = 0 }
        }
        notifyRects()
        // The upper bound also prevents an unlucky stacked collision running indefinitely.
        if let held = dragged {
            let other = actors[1-held], velocity = other.physicsBody?.velocity ?? .zero
            if holdRest.stationary(other.position, at:settle, speed:hypot(velocity.dx,velocity.dy)) {
                clock?.isPaused = true; prevTime = nil
                requestFrames(false)
            }
        } else if beats.isEmpty {
            let slidingSpeed = freePet.flatMap { actors[$0].physicsBody?.velocity.dx } ?? 0
            if DuetPacing.shouldRest(onFloor: onFloor, horizontalSpeed: slidingSpeed, elapsed: settle) {
                freePet = nil; rest()
            }
        }
    }
    private func positionDrawing(_ pet: Int, at offset: CGPoint) {
        let probeToken = PixelSolverTrace.begin("scene_position_drawing"); defer { PixelSolverTrace.end(probeToken) }
        guard drawingOffsets[pet] != offset else { return }
        drawingOffsets[pet] = offset
        drawings[pet].position = offset
    }
    func setOutfit(_ outfit: PetOutfit, pet: Int) {
        guard outfits.indices.contains(pet), outfits[pet] != outfit else { return }
        outfits[pet] = outfit
        rendered[pet] = ""
        guard ready, visible else { return }
        paint(max(0,lastFrame[pet]), only: pet)
        // A sleeping surface needs one presentation, not a new performance.
        presentRestingFrame()
    }
    private func paint(_ fixedFrame: Int? = nil, only pet: Int? = nil) {
        let probeToken = PixelSolverTrace.begin("scene_paint"); defer { PixelSolverTrace.end(probeToken) }
        for i in 0..<2 where pet == nil || pet == i {
            let frame = fixedFrame ?? (reduced ? 0 : Int(animationTime[i] * 8) & 3)
            guard poses[i] != rendered[i] || frame != lastFrame[i] else { continue }
            if let pixelSurface {
                pixelSurface.show(PetSpriteArt.frameImage(pet:i,pose:poses[i],frame:frame,reducedMotion:reduced,outfit:outfits[i]), for:i)
            } else {
                drawings[i].texture = PetSpriteArt.texture(character:i == 0 ? "orange" : "cat",pose:poses[i],frame:frame,reducedMotion:reduced,outfit:outfits[i])
            }
            rendered[i] = poses[i]; lastFrame[i] = frame
        }
    }
}
#endif
