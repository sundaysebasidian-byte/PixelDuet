import CryptoKit
import Foundation
import AppKit
import os

enum DuetCopy { static func pick(_ english: String, _ chinese: String) -> String { english } }


private final class UpdateProtocolFixture: URLProtocol, @unchecked Sendable {
    static let stalled = OSAllocatedUnfairLock(initialState: false)
    static let cancelled = OSAllocatedUnfairLock(initialState: false)
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "pixel-transfer.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!, path = url.path
        let status = path == "/missing" ? 404 : 200
        let headers = path == "/oversized-header" ? ["Content-Length": "999"] : [:]
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if path == "/stall" {
            Self.stalled.withLock { $0 = true }
            return
        }
        client?.urlProtocol(self, didLoad: Data("abc".utf8))
        client?.urlProtocol(self, didLoad: Data("def".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {
        if request.url?.path == "/stall" { Self.cancelled.withLock { $0 = true } }
    }
}

@main struct UpdateProbe {
    // RFC 8032 test vector #1. Public fixture only; never accepted by or stored in a production app.
    static let key: Curve25519.Signing.PrivateKey = {
        let hex = "9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60"
        let bytes = stride(from: 0, to: hex.count, by: 2).map {
            let i = hex.index(hex.startIndex, offsetBy: $0)
            return UInt8(hex[i..<hex.index(i, offsetBy: 2)], radix: 16)!
        }
        return try! Curve25519.Signing.PrivateKey(rawRepresentation: Data(bytes))
    }()
    static let download = URL(string: "https://github.com/sundaysebasidian-byte/PixelDuet/releases/download/v0.1.4/Pixel-Duet-macOS.zip")!
    static let archive = Data([0x50, 0x4b, 0x03, 0x04]) + Data("fixture only; intentionally not an executable".utf8)
    static let metadata: [String: Any] = [
        "CFBundleIdentifier": PixelUpdateTrust.bundleID, "CFBundleVersion":"4",
        "CFBundleShortVersionString":"0.1.3", "PixelUpdateTeamIdentifier":"1234567890",
        "SUFeedURL":PixelUpdateTrust.feedURL.absoluteString, "SURequireSignedFeed":true,
        "SUVerifyUpdateBeforeExtraction":true, "SUSignedFeedFailureExpirationInterval":0,
        "SUAllowsAutomaticUpdates":false, "SUAutomaticallyUpdate":false, "SUEnableAutomaticChecks":false,
        "SUEnableSystemProfiling":false, "SUPublicEDKey":key.publicKey.rawRepresentation.base64EncodedString()
    ]
    static func rss(url: URL = download, build: String = "5", version: String = "0.1.4") throws -> Data {
        let signature = try key.signature(for: archive).base64EncodedString()
        return Data("""
            <?xml version="1.0" encoding="utf-8"?>
            <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
            <channel><title>Pixel Duet</title><item><title>Pixel Duet \(version)</title>
            <sparkle:version>\(build)</sparkle:version><sparkle:shortVersionString>\(version)</sparkle:shortVersionString>
            <enclosure type="application/octet-stream" sparkle:installationType="application" url="\(url.absoluteString)" length="\(archive.count)" sparkle:edSignature="\(signature)"/>
            </item></channel></rss>
            """.utf8)
    }
    static func sign(_ feed: Data) throws -> Data {
        let signature = try key.signature(for: feed).base64EncodedString()
        return feed + Data("<!-- sparkle-signatures:\nedSignature: \(signature)\nlength: \(feed.count)\n-->\n".utf8)
    }
    static func reject(_ message: String, block: () throws -> Void) {
        do { try block(); fatalError("Unexpected acceptance: \(message)") }
        catch { print("PASS \(message)") }
    }
    static func transferProbe() async throws {
        let host = URL(string: "https://pixel-transfer.invalid")!
        @Sendable func request(_ path: String, limit: Int, allowMissing: Bool = false) async throws -> Data? {
            let url = host.appendingPathComponent(path)
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [UpdateProtocolFixture.self]
            return try await PixelUpdateTransfer.get(URLRequest(url: url),
                policy: .init(origin: url, limit: limit, timeout: 5, allowMissing: allowMissing), configuration: config)
        }
        let received = try await request("exact", limit: 6)
        precondition(received == Data("abcdef".utf8))
        for (path, limit) in [("oversized-header", 6), ("overflowing-chunks", 5)] {
            do { _ = try await request(path, limit: limit); fatalError("Oversize transfer accepted: \(path)") }
            catch let error as URLError { precondition(error.code == .dataLengthExceedsMaximum) }
        }
        let missing = try await request("missing", limit: 6, allowMissing: true)
        precondition(missing == nil)
        do { _ = try await request("missing", limit: 6); fatalError("Missing required feed accepted") }
        catch let error as URLError { precondition(error.code == .badServerResponse) }
        print("PASS chunked transfer preserves bytes, enforces response and streaming bounds, and recognizes only optional 404")

        let transfer = Task { try await request("stall", limit: 6) }
        for _ in 0..<100 where !UpdateProtocolFixture.stalled.withLock({ $0 }) {
            try await Task.sleep(for: .milliseconds(5))
        }
        precondition(UpdateProtocolFixture.stalled.withLock({ $0 }))
        transfer.cancel()
        do { _ = try await transfer.value; fatalError("Cancelled transport accepted") }
        catch is CancellationError {}
        for _ in 0..<100 where !UpdateProtocolFixture.cancelled.withLock({ $0 }) {
            try await Task.sleep(for: .milliseconds(5))
        }
        precondition(UpdateProtocolFixture.cancelled.withLock({ $0 }), "Base session was not cancelled")
        print("PASS cancelling the caller stops a stalled in-flight HTTP transfer")
        let fixed = URL(string: "https://github.com/sundaysebasidian-byte/PixelDuet/releases/download/v0.1.4/Pixel-Duet-local-macOS.zip")!
        let cdn = URL(string: "https://release-assets.githubusercontent.com/test")!
        let preview = PixelUpdateTransfer.Policy(origin: fixed, limit: 1, timeout: 1)
        let asset = PixelUpdateTransfer.Policy(origin: fixed, limit: 1, timeout: 1, allowAssetCDN: true)
        precondition(preview.accepts(fixed) && !preview.accepts(cdn) && asset.accepts(cdn))
        for invalid in ["https://example.org/test", "http://release-assets.githubusercontent.com/test",
                        "https://user@release-assets.githubusercontent.com/test",
                        "https://release-assets.githubusercontent.com:443/test",
                        "https://github.com/elsewhere"] {
            precondition(!asset.accepts(URL(string: invalid)!))
        }
        print("PASS redirect policy denies all feed hops and any non-asset HTTPS authority or credentials")
    }

    static func runBufferBenchmark() throws {
        let payload = Data(repeating: 0xa7, count: 8 * 1024 * 1024)
        let chunks = stride(from: 0, to: payload.count, by: 16_384).map { payload[$0..<($0 + 16_384)] }
        func old() -> Data {
            var data = Data()
            data.reserveCapacity(payload.count)
            for chunk in chunks { for byte in chunk { data.append(byte) } }
            return data
        }
        func current() throws -> Data {
            var buffer = PixelUpdateBuffer(limit: payload.count)
            try buffer.prepare(expected: Int64(payload.count))
            for chunk in chunks { try buffer.append(chunk) }
            return buffer.data
        }
        var a: [Double] = [], b: [Double] = []
        for _ in 0..<7 {
            let start = DispatchTime.now().uptimeNanoseconds
            let first = old()
            let mid = DispatchTime.now().uptimeNanoseconds
            let second = try current()
            let end = DispatchTime.now().uptimeNanoseconds
            precondition(first == second && second == payload)
            a.append(Double(mid - start) / 1_000_000)
            b.append(Double(end - mid) / 1_000_000)
        }
        let prior = a.sorted()[3], present = b.sorted()[3]
        print(String(format: "BENCHMARK 8 MiB buffer accumulation (7-run median): %.2f ms → %.2f ms (%.1f×)", prior, present, prior / present))
    }

    static func main() async throws {
        try await transferProbe()
        try runBufferBenchmark()
        let trust = PixelUpdateTrust(info: metadata)!
        precondition(PixelUpdateTrust.production() == nil, "Test harness must never enable production updates")
        var badInfo = metadata
        badInfo["SUAllowsAutomaticUpdates"] = true
        precondition(PixelUpdateTrust(info: badInfo) == nil)
        badInfo = metadata
        badInfo["SUFeedURL"] = "https://example.org/appcast.xml"
        precondition(PixelUpdateTrust(info: badInfo) == nil)
        print("PASS fail-closed registration, no automatic Sparkle installer defaults")

        let feed = try sign(rss())
        let release = try trust.release(in: feed)!
        precondition(release.url == download)
        let staged = try trust.stage(feed: feed, release: release, archive: archive)
        precondition(staged.feed == feed && staged.archive == archive)
        print("PASS trusted appcast and original archive staged byte-for-byte, correct version/build")

        var localMeta = metadata
        localMeta.removeValue(forKey: "PixelUpdateTeamIdentifier")
        localMeta["PixelUpdateLocalChannel"] = true
        localMeta["SUFeedURL"] = PixelUpdateTrust.localFeedURL.absoluteString
        let local = PixelUpdateTrust(info: localMeta)!
        let localDownload = URL(string: "https://github.com/sundaysebasidian-byte/PixelDuet/releases/download/v0.1.4/Pixel-Duet-local-macOS.zip")!
        let localFeed = try sign(rss(url: localDownload))
        let localRelease = try local.release(in: localFeed)!
        precondition(localRelease.url == localDownload)
        _ = try local.stage(feed: localFeed, release: localRelease, archive: archive)
        reject("production channel cannot consume a local ZIP") { _ = try trust.release(in: localFeed) }
        reject("local channel cannot consume a production ZIP") { _ = try local.release(in: feed) }
        localMeta["PixelUpdateTeamIdentifier"] = "1234567890"
        precondition(PixelUpdateTrust(info: localMeta) == nil)
        localMeta.removeValue(forKey: "PixelUpdateTeamIdentifier")
        localMeta.removeValue(forKey: "SUPublicEDKey")
        precondition(PixelUpdateTrust(info: localMeta) == nil)
        print("PASS local channel asset/feed are exclusive and missing enrollment fails closed")


        reject("unsigned appcast") { _ = try trust.release(in: rss()) }
        var modified = feed
        modified[15] ^= 1
        reject("altered signed appcast") { _ = try trust.release(in: modified) }
        var different = archive
        different[different.count - 1] ^= 1
        reject("altered same-length ZIP") { _ = try trust.stage(feed: feed, release: release, archive: different) }
        reject("valid signature but third-party asset URL") {
            _ = try trust.release(in: sign(rss(url: URL(string: "https://example.org/Pixel-Duet-macOS.zip")!)))
        }
        reject("valid signature but incorrect byte count") {
            let invalid = try sign(rss().replacing(Data("length=\"\(archive.count)\"".utf8), with: Data("length=\"1\"".utf8)))
            _ = try trust.stage(feed: invalid, release: trust.release(in: invalid)!, archive: archive)
        }

        let downgrade = try trust.release(in: sign(rss(build: "3")))
        precondition(downgrade == nil)
        print("PASS downgrade refused")
        let advancedURL = URL(string: "https://github.com/sundaysebasidian-byte/PixelDuet/releases/download/v0.1.5/Pixel-Duet-macOS.zip")!
        let advancedFeed = try sign(rss(url: advancedURL, build: "6", version: "0.1.5"))
        let advanced = try trust.release(in: advancedFeed, newerThan: release)!
        precondition(advanced.build == 6)
        let seenAgain = try trust.release(in: advancedFeed, newerThan: advanced)
        let older = try trust.release(in: feed, newerThan: advanced)
        let raisedBuildOnly = try trust.release(in: sign(rss(build: "9")), newerThan: advanced)
        let raisedVersionOnly = try trust.release(in: sign(rss(url: advancedURL, build: "5", version: "0.1.5")), newerThan: release)
        precondition(seenAgain == nil && older == nil && raisedBuildOnly == nil && raisedVersionOnly == nil)
        print("PASS ready updates do not redownload or regress after equal, stale, or inconsistently numbered signed feeds")


        let relay = try PixelUpdateRelay(stage: staged)
        precondition(relay.base == nil, "Staging cannot start a relay")
        try await relay.start()
        let base = relay.base!
        precondition(base.host == "127.0.0.1" && base.scheme == "http")
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let (relayedFeed, response) = try await session.data(from: base.appendingPathComponent("appcast.xml"))
        precondition((response as? HTTPURLResponse)?.statusCode == 200 && relayedFeed == feed)
        let (localFile, fileResponse) = try await session.download(from: base.appendingPathComponent("Pixel-Duet-macOS.zip"))
        let relayedArchive = try Data(contentsOf: localFile)
        precondition((fileResponse as? HTTPURLResponse)?.statusCode == 200 && relayedArchive == archive)
        let reread = try trust.stage(feed: relayedFeed, release: release, archive: relayedArchive)
        precondition(reread.release == release)
        print("PASS explicit relay start, feed and download offline via v4 loopback only, same signed release after transfer")

        let (_, wrongRoute) = try await session.data(from: base.appendingPathComponent("hello"))
        precondition((wrongRoute as? HTTPURLResponse)?.statusCode == 404)
        let wrongPrefix = URL(string: "http://127.0.0.1:\(base.port!)/other/appcast.xml")!
        let (_, noToken) = try await session.data(from: wrongPrefix)
        precondition((noToken as? HTTPURLResponse)?.statusCode == 404)
        print("PASS no arbitrary routes")

        relay.stop()
        precondition(relay.base == nil, "Stop must remove the active route immediately")
        do { try await relay.start(); fatalError("Stopped relay accepted a second start") }
        catch { print("PASS stopped relay rejects reuse and cannot fall through to a remote source") }
        try await Task.sleep(for: .milliseconds(150))
        do { _ = try await session.data(from: base.appendingPathComponent("appcast.xml")); fatalError("Relay still served bytes after stop") }
        catch { print("PASS stop closes the update handoff") }

        // Preparing the appcast does not construct or start Sparkle; releasing the staged bytes is a normal quit.
        print("PASS test used no installed app, external hosts, production signing identity or reusable credential")
    }
}

extension Data {
    fileprivate func replacing(_ old: Data, with new: Data) -> Data {
        var output = self
        output.replaceSubrange(output.range(of: old)!, with: new)
        return output
    }
}
