import XCTest
@testable import PixelDuet

final class DuetRuntimeTests: XCTestCase {
    func testEveryChoreographyHasDistinctTimedActorDirections() {
        let scores = DuetScore.all
        XCTAssertGreaterThanOrEqual(scores.count,16)
        XCTAssertEqual(Set(scores.map(\.name)).count,scores.count)
        XCTAssertGreaterThanOrEqual(Set(DuetScore.solos).count,16)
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
        XCTAssertEqual(DuetPacing.fps(reduced:true,dragging:true),30)
        XCTAssertEqual(DuetPacing.fps(reduced:false,dragging:false),30)
        let twoSeconds = (0..<20).reduce(0.0) { elapsed,_ in elapsed + DuetPacing.step(0.1,reduced:true) }
        XCTAssertEqual(twoSeconds,2,accuracy:0.00001)
        XCTAssertEqual(DuetPacing.step(-1,reduced:true),0)
        XCTAssertLessThan(DuetPacing.step(15,reduced:true),0.3)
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
