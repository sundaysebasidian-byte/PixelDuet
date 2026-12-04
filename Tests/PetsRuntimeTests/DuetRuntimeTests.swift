import XCTest
@testable import PixelDuet

final class DuetRuntimeTests: XCTestCase {
    func testEveryChoreographyHasDistinctTimedActorDirections() {
        let scores = DuetScore.all
        XCTAssertEqual(scores.count,42)
        XCTAssertEqual(Set(scores.map(\.name)).count,scores.count)
        XCTAssertEqual(Set(DuetScore.solos).count,48)
        for (i,score) in scores.enumerated() {
            XCTAssertTrue((3...8).contains(score.beats.count),score.name)
            XCTAssertGreaterThan(score.beats.reduce(0){$0+$1.seconds},1.5)
            XCTAssertTrue(score.beats.contains{$0.orange != $0.cat})
            XCTAssertFalse(scores[..<i].contains{$0.beats == score.beats})
            for beat in score.beats {
                XCTAssertTrue((0.2...1.5).contains(beat.seconds))
                for cue in [beat.orange,beat.cat] {
                    XCTAssertTrue(DuetScore.solos.contains(cue.pose)); XCTAssertTrue((0...1).contains(cue.x))
                    XCTAssertTrue((0...280).contains(cue.hop))
                }
            }
        }
    }
    func testBothRolesHaveMaterialOverlappingRepertoiresButDifferentTiming() {
        let scores = DuetScore.all
        let all = scores.flatMap(\.beats)
        XCTAssertGreaterThanOrEqual(Set(all.map(\.orange.pose)).count,16)
        XCTAssertGreaterThanOrEqual(Set(all.map(\.cat.pose)).count,16)
        XCTAssertTrue(all.contains{$0.orange.hop > 0 && $0.cat.hop == 0})
        XCTAssertTrue(all.contains{$0.cat.hop > 0 && $0.orange.hop == 0})
        XCTAssertTrue(all.contains{$0.orange.hop > 0 && $0.cat.hop > 0})
    }
    func testClickCyclesThroughEveryDisplayedActionBeforeRepeating() {
        var seen = Set<Int>(), index = 13
        for _ in DuetScore.solos { XCTAssertTrue(seen.insert(index).inserted); index = DuetScore.nextSolo(index) }
        XCTAssertEqual(index,13)
        XCTAssertEqual(DuetScore.solos,PetSpritePixels.poses)
    }
    @MainActor func testAmbientGesturesAllExist() {
        XCTAssertEqual(DuetScene.ambientSolos.map { DuetScore.solos[$0] },["blink","nod","shake","listen","blush","pounce"])
    }
    func testMoveMenuShowsReadableDistinctTitles() {
        XCTAssertEqual(DuetScore.title(solo:"lowPower"),"Low power")
        XCTAssertEqual(DuetScore.title(solo:"idle"),"Idle")
        let titles = DuetScore.solos.map(DuetScore.title(solo:))
        XCTAssertEqual(Set(titles).count,titles.count)
    }
    func testVitalReactionsAreTheIntendedScores() {
        func name(_ c: DuetVitalsLatch.Condition) -> String? { DuetScore.reaction(to:c).map { DuetScore.all[$0].name } }
        XCTAssertEqual(name(.busy),"Cool-down fan")
        XCTAssertEqual(name(.crowded),"Quiet company")
        XCTAssertEqual(name(.unplugSoon),"Battery break")
        XCTAssertNil(name(.neutral))
    }
    func testAutomaticDuetsVisitEveryChoreographyBeforeRepeating() {
        var seen = Set<Int>(), index = 0
        for _ in DuetScore.all { XCTAssertTrue(seen.insert(index).inserted); index = DuetScore.nextDuet(index) }
        XCTAssertEqual(index,0)
        XCTAssertEqual(DuetScore.cycleStep(count:42,preferred:7),11)
        XCTAssertEqual(DuetScore.cycleStep(count:36,preferred:7),7)
        XCTAssertEqual(DuetScore.cycleStep(count:1,preferred:7),1)
    }
    func testMotionEasesIntoWiderTravelAndHonorsEnergySaving() {
        XCTAssertEqual(DuetPacing.fps(reduced:false,dragging:false,moving:true),24)
        XCTAssertEqual(DuetPacing.fps(reduced:false,dragging:false,moving:true,saving:true),20)
        XCTAssertEqual(DuetPacing.fps(reduced:false,dragging:false,saving:true),15)
        XCTAssertEqual(DuetPacing.fps(reduced:true,dragging:false,moving:true),10)
        XCTAssertGreaterThan(DuetPacing.walk("run"),0.21)
        let v = DuetPacing.horizontal(0,distance:100,dt:1.0/60)
        XCTAssertGreaterThan(v,0); XCTAssertLessThan(v,50)
        XCTAssertEqual(DuetPacing.horizontal(v,distance:100,dt:1.0/60),
                       DuetPacing.horizontal(0,distance:100,dt:1.0/30),accuracy:0.000001)
    }
    func testHopsTakeOffOnlyFromSupport() {
        let floor: CGFloat = 28, far = CGPoint(x: 300, y: floor)
        XCTAssertTrue(DuetPhysics.standing(CGPoint(x: 80, y: floor), vy: 0, floor: floor, partner: far))
        // The apex of a hop has near-zero vertical speed but nothing underneath.
        XCTAssertFalse(DuetPhysics.standing(CGPoint(x: 80, y: floor + 30), vy: 0.4, floor: floor, partner: far))
        let below = CGPoint(x: 90, y: floor)
        XCTAssertTrue(DuetPhysics.standing(CGPoint(x: 80, y: floor + 44), vy: 0, floor: floor, partner: below))
        XCTAssertFalse(DuetPhysics.standing(CGPoint(x: 80, y: floor + 44), vy: -60, floor: floor, partner: below))
        XCTAssertFalse(DuetPhysics.standing(CGPoint(x: 130, y: floor + 44), vy: 0, floor: floor, partner: below))
    }

    func testAirDragIsQuadraticAndFrameRateIndependentEnough() {
        let fast = DuetPhysics.airDrag(CGVector(dx:280,dy:0),dt:0.1)
        let slow = DuetPhysics.airDrag(CGVector(dx:28,dy:0),dt:0.1)
        XCTAssertLessThan(fast.dx/280,slow.dx/28)
        var stepped = CGVector(dx:200,dy:-150)
        for _ in 0..<6 { stepped = DuetPhysics.airDrag(stepped,dt:1.0/60) }
        let once = DuetPhysics.airDrag(CGVector(dx:200,dy:-150),dt:0.1)
        XCTAssertEqual(stepped.dx,once.dx,accuracy:1.5)
        XCTAssertEqual(stepped.dx/stepped.dy,once.dx/once.dy,accuracy:0.0001)
        XCTAssertEqual(DuetPhysics.airDrag(.zero,dt:1),.zero)
    }
    func testFloorFrictionStopsWithoutReversing() {
        var dx: CGFloat = 260, t = 0.0
        while dx > 0 { dx = DuetPhysics.slide(dx,dt:1.0/60); t += 1.0/60; XCTAssertGreaterThanOrEqual(dx,0) }
        XCTAssertEqual(t,0.43,accuracy:0.05)
        XCTAssertEqual(DuetPhysics.slide(-3,dt:1.0/60),0)
    }
    func testLandingsBounceOnlyWhenHard() {
        XCTAssertEqual(DuetPhysics.landing(-120),0)
        XCTAssertEqual(DuetPhysics.landing(40),0)
        let hard = DuetPhysics.landing(-450), harder = DuetPhysics.landing(-900)
        XCTAssertGreaterThan(hard,0); XCTAssertLessThan(hard,450*0.43)
        XCTAssertEqual(harder,900*0.42,accuracy:0.001)
        XCTAssertEqual(DuetPhysics.rebound(200,intoPositive:true,restitution:0.35),-70,accuracy:0.001)
        XCTAssertEqual(DuetPhysics.rebound(-200,intoPositive:true,restitution:0.35),-200)
    }
    func testThrowUsesRecentAcceptedTravelNotOneNoisyEvent() {
        var fling = DuetThrow()
        // Whole-point jitter at 120 Hz around a steady 90 pt/s drag.
        for k in 0..<12 {
            let t = Double(k)/120
            fling.add(CGPoint(x:(90*t + (k % 2 == 0 ? 0.4 : -0.4)).rounded(),y:50),at:t)
        }
        XCTAssertEqual(fling.velocity.dx,90,accuracy:25)
        XCTAssertEqual(fling.velocity.dy,0)
        var paused = fling
        paused.add(CGPoint(x:90*11.0/120,y:50),at:11.0/120 + 0.05)
        XCTAssertLessThan(paused.velocity.dx,fling.velocity.dx*0.7,"holding still before release damps the throw")
        fling.add(CGPoint(x:500,y:500),at:1)
        XCTAssertEqual(fling.velocity,.zero,"a lone late sample is not a throw")
        fling.add(CGPoint(x:400,y:500),at:0.5)
        XCTAssertEqual(fling.velocity,.zero,"time going backwards starts over")
    }
    func testPackedSpriteAtlasDecompressesEveryFrameWithoutOverrun() {
        let bytes = PetSpritePixels.runs
        XCTAssertEqual(PetSpritePixels.offsets.last,bytes.count)
        for (a,b) in zip(PetSpritePixels.offsets,PetSpritePixels.offsets.dropFirst()) {
            XCTAssertEqual(bytes[a..<b].reduce(0) { $0 + Int($1 >> 4) + 1 },32*28)
        }
    }
    func testCpuHysteresisAndRelease() {
        var l = DuetVitalsLatch()
        let sequence: [(Double,DuetVitalsLatch.Condition)] = [(79,.neutral),(80,.busy),(68,.busy),(62,.neutral),(77,.neutral)]
        for (cpu,expected) in sequence {
            XCTAssertEqual(l.sample(cpu:cpu,memory:nil,battery:nil),expected)
        }
    }
    func testPressurePriorityAndMissingOrInvalidSensor() {
        var l = DuetVitalsLatch()
        XCTAssertEqual(l.sample(cpu:94,memory:91,battery:11),.unplugSoon)
        XCTAssertEqual(l.sample(cpu:94,memory:82,battery:21),.unplugSoon)
        XCTAssertEqual(l.sample(cpu:70,memory:80,battery:22),.crowded)
        XCTAssertEqual(l.sample(cpu:70,memory:77,battery:nil),.busy)
        XCTAssertEqual(l.sample(cpu:.nan,memory:101,battery:-1),.neutral)
    }
    func testReducedMotionPacingPreservesScoreTimeAndInteractiveDrags() {
        XCTAssertEqual(DuetPacing.fps(reduced:true,dragging:false),10)
        XCTAssertEqual(DuetPacing.fps(reduced:true,dragging:true),60)
        XCTAssertEqual(DuetPacing.fps(reduced:false,dragging:false),15)
        let twoSeconds = (0..<20).reduce(0.0) { elapsed,_ in elapsed + DuetPacing.step(0.1,reduced:true) }
        XCTAssertEqual(twoSeconds,2,accuracy:0.00001)
        XCTAssertEqual(DuetPacing.step(-1,reduced:true),0)
        XCTAssertLessThan(DuetPacing.step(15,reduced:true),0.3)
    }
    func testTenHertzChoreographyDoesNotInheritTheNormalPhysicsClamp() {
        let deltas = Array(repeating: 0.1, count: 20)
        XCTAssertEqual(deltas.reduce(0) { $0 + DuetPacing.scoreStep($1) }, 2, accuracy: 0.000001)
        XCTAssertEqual(deltas.reduce(0) { $0 + DuetPacing.step($1, reduced: false) }, 1.6, accuracy: 0.000001)
        XCTAssertEqual(DuetPacing.scoreStep(25), 0.25)
        XCTAssertEqual(DuetPacing.scoreStep(-1), 0)
    }

    func testReleaseDoesNotTeleportASlidingPetToRest() {
        XCTAssertFalse(DuetPacing.shouldRest(onFloor: true, horizontalSpeed: 110, elapsed: 0.37))
        XCTAssertFalse(DuetPacing.shouldRest(onFloor: true, horizontalSpeed: -110, elapsed: 0.37))
        XCTAssertFalse(DuetPacing.shouldRest(onFloor: false, horizontalSpeed: 0, elapsed: 0.37))
        XCTAssertTrue(DuetPacing.shouldRest(onFloor: true, horizontalSpeed: -10, elapsed: 0.37))
        XCTAssertTrue(DuetPacing.shouldRest(onFloor: false, horizontalSpeed: 110, elapsed: 1.8))
    }

    func testHeldStackCanSleepWithoutFreezingASlidingOrFallingPartner() {
        var hold = DuetHoldRest()
        let stacked = CGPoint(x:110,y:72)
        XCTAssertFalse(hold.stationary(stacked,at:0,speed:0))
        XCTAssertFalse(hold.stationary(stacked,at:0.35,speed:0))
        XCTAssertTrue(hold.stationary(stacked,at:0.41,speed:0))
        hold.reset()
        for i in 0..<100 {
            XCTAssertFalse(hold.stationary(CGPoint(x:110+Double(i)*0.1,y:72),at:Double(i)/30,speed:1))
        }
        for i in 0..<100 { XCTAssertFalse(hold.stationary(stacked,at:Double(i)/30,speed:12)) }
        hold.reset()
        XCTAssertFalse(hold.stationary(stacked,at:20,speed:0))
    }
    func testEveryPossibleDropSettlesSeparatedInsideTheStage() {
        for a in stride(from:-30.0, through:260.0, by:5) {
            for b in stride(from:-30.0, through:260.0, by:5) {
                let (x,y) = DuetSpace.settled(a,b,width:230)
                XCTAssertTrue((32...198).contains(x) && (32...198).contains(y))
                XCTAssertGreaterThanOrEqual(abs(x-y),42)
                XCTAssertEqual(x < y,a <= b)
            }
        }
        let tiny = DuetSpace.settled(10,10,width:32)
        XCTAssertEqual(tiny.0,16); XCTAssertEqual(tiny.1,16)
    }
}
