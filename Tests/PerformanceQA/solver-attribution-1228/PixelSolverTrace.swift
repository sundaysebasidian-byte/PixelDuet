import Foundation
import Darwin

// QA ONLY. Never linked into uninstrumented acceptance or distributed app.
// Exclusive values remove nested measured spans; trace overhead remains.
@MainActor enum PixelSolverTrace {
    private struct Span {
        let tag: String
        let wall: UInt64
        let cpu: UInt64
        var childWall: UInt64 = 0
        var childCPU: UInt64 = 0
    }
    private struct Row {
        var count: UInt64 = 0
        var wall: UInt64 = 0
        var cpu: UInt64 = 0
        var selfWall: UInt64 = 0
        var selfCPU: UInt64 = 0
        var json: [String:UInt64] { ["count":count,"inclusiveWallNs":wall,"inclusiveMainThreadCPUNs":cpu,
                                    "exclusiveWallNs":selfWall,"exclusiveMainThreadCPUNs":selfCPU] }
    }
    private static var phase: String?
    private static var stack: [Span] = []
    private static var rows: [String:Row] = [:]
    private static var counts: [String:UInt64] = [:]
    private static var life: [String:UInt64] = [:]
    static func reset(_ name: String) {
        precondition(phase == nil && stack.isEmpty)
        rows.removeAll(keepingCapacity: true); counts.removeAll(keepingCapacity: true)
        phase = name
        PixelSamplerTrace.shared.reset(name)
    }
    static func begin(_ tag: String) -> Int? {
        guard phase != nil else { return nil }
        let token = stack.count
        let path = stack.last.map { $0.tag + "/" + tag } ?? tag
        stack.append(Span(tag:path,wall:DispatchTime.now().uptimeNanoseconds,cpu:threadCPU()))
        return token
    }
    static func end(_ token: Int?) {
        guard let token else { return }
        let cpu = threadCPU(), wall = DispatchTime.now().uptimeNanoseconds
        precondition(stack.count == token + 1 && phase != nil)
        let span = stack.removeLast()
        let w = wall - span.wall, c = cpu - span.cpu
        precondition(w >= span.childWall && c >= span.childCPU, "TRACE_NON_NESTED")
        var row = rows[span.tag,default:Row()]
        row.count += 1; row.wall += w; row.cpu += c
        row.selfWall += w - span.childWall; row.selfCPU += c - span.childCPU
        rows[span.tag] = row
        if !stack.isEmpty {
            stack[stack.count-1].childWall += w
            stack[stack.count-1].childCPU += c
        }
    }
    static func note(_ tag: String) { if phase != nil { counts[tag,default:0] += 1 } }
    static func read<T>(_ tag: String, _ value: T) -> T { note(tag); return value }
    static func lifecycle(_ tag: String) { life[tag,default:0] += 1; note(tag) }
    static func lifecycleCounts() -> [String:UInt64] { life }
    static func report(_ name: String) -> [String:Any] {
        precondition(phase == name && stack.isEmpty, "TRACE_UNBALANCED_AT_BOUNDARY")
        phase = nil
        return ["phase":name,"spans":rows.mapValues { $0.json },"counts":counts,
                "sampler":PixelSamplerTrace.shared.finish(name)]
    }
    fileprivate static func threadCPU() -> UInt64 { pixelProbeThreadCPU() }
}
private func pixelProbeThreadCPU() -> UInt64 {
    var t = timespec()
    precondition(clock_gettime(CLOCK_THREAD_CPUTIME_ID,&t) == 0)
    return UInt64(t.tv_sec) * 1_000_000_000 + UInt64(t.tv_nsec)
}

// SamplingSource is a different actor; only the synchronous VitalSampler.sample
// span is measured here. No cross-await main-thread timing, no mixed span trees.
final class PixelSamplerTrace: @unchecked Sendable {
    struct Token { let generation: UInt64; let wall: UInt64; let cpu: UInt64 }
    static let shared = PixelSamplerTrace()
    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var phase: String?
    private var count: UInt64 = 0, wall: UInt64 = 0, cpu: UInt64 = 0, inFlight: UInt64 = 0
    func reset(_ name: String) {
        lock.lock(); defer { lock.unlock() }
        generation &+= 1; phase = name; count = 0; wall = 0; cpu = 0; inFlight = 0
    }
    func begin() -> Token? {
        lock.lock(); defer { lock.unlock() }
        guard phase != nil else { return nil }
        inFlight += 1
        return Token(generation:generation,wall:DispatchTime.now().uptimeNanoseconds,cpu:pixelProbeThreadCPU())
    }
    func end(_ token: Token?) {
        guard let token else { return }
        let c = pixelProbeThreadCPU(), w = DispatchTime.now().uptimeNanoseconds
        lock.lock(); defer { lock.unlock() }
        guard token.generation == generation else { return }
        precondition(inFlight > 0); inFlight -= 1
        guard phase != nil else { return }
        count += 1; wall += w-token.wall; cpu += c-token.cpu
    }
    func finish(_ name: String) -> [String:UInt64] {
        lock.lock(); defer { lock.unlock() }
        precondition(phase == name)
        phase = nil
        return ["completed":count,"wallNs":wall,"threadCPUNs":cpu,"inFlightAtFinish":inFlight]
    }
}
