#if os(macOS)
import CryptoKit
import Foundation

struct PixelUpdateTrust {
    static let feedURL = URL(string: "https://raw.githubusercontent.com/sundaysebasidian-byte/PixelDuet/trunk/updates/appcast.xml")!
    static let localFeedURL = URL(string: "https://raw.githubusercontent.com/sundaysebasidian-byte/PixelDuet/trunk/updates/local-appcast.xml")!
    static let maxFeedBytes = 128 * 1024
    static let maxArchiveBytes = 16 * 1024 * 1024
    static let bundleID = "com.sebasidian.pixelduet"

    enum Failure: Error { case configuration, feed, archive, transport }

    let key: Curve25519.Signing.PublicKey
    let build: Int
    let version: PixelDuetVersion
    enum Channel {
        case developerID(team: String), local
        var feed: URL {
            switch self {
            case .developerID: return PixelUpdateTrust.feedURL
            case .local: return PixelUpdateTrust.localFeedURL
            }
        }
        func archiveURL(version: String) -> String {
            let name: String
            switch self {
            case .developerID: name = "Pixel-Duet-macOS.zip"
            case .local: name = "Pixel-Duet-local-macOS.zip"
            }
            return "https://github.com/sundaysebasidian-byte/PixelDuet/releases/download/v\(version)/\(name)"
        }
    }

    let channel: Channel

    init?(info: [String: Any]?) {
        guard let info, info["CFBundleIdentifier"] as? String == Self.bundleID,
              info["SURequireSignedFeed"] as? Bool == true,
              info["SUVerifyUpdateBeforeExtraction"] as? Bool == true,
              info["SUSignedFeedFailureExpirationInterval"] as? Int == 0,
              info["SUAllowsAutomaticUpdates"] as? Bool == false,
              info["SUAutomaticallyUpdate"] as? Bool == false,
              info["SUEnableAutomaticChecks"] as? Bool == false,
              info["SUEnableSystemProfiling"] as? Bool == false,
              let encoded = info["SUPublicEDKey"] as? String, let publicKey = Data(base64Encoded: encoded),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey),
              let buildString = info["CFBundleVersion"] as? String, let build = Self.positiveInt(buildString),
              let versionString = info["CFBundleShortVersionString"] as? String,
              let version = PixelDuetVersion(versionString)
        else { return nil }
        self.key = key
        self.build = build
        self.version = version
        if info["PixelUpdateLocalChannel"] as? Bool == true {
            guard info["PixelUpdateTeamIdentifier"] == nil else { return nil }
            channel = .local
        } else {
            guard info["PixelUpdateLocalChannel"] == nil,
                  let team = info["PixelUpdateTeamIdentifier"] as? String,
                  team.utf8.count == 10,
                  team.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) })
            else { return nil }
            channel = .developerID(team: team)
        }
        guard info["SUFeedURL"] as? String == channel.feed.absoluteString else { return nil }
    }

    fileprivate static func positiveInt(_ text: String) -> Int? {
        guard let value = Int(text), value > 0, String(value) == text else { return nil }
        return value
    }

    struct Release: Equatable {
        let version: String
        let build: Int
        let url: URL
        let length: Int
        let signature: Data

        func isNewer(than previous: Release) -> Bool {
            guard build > previous.build, let version = PixelDuetVersion(version),
                  let priorVersion = PixelDuetVersion(previous.version) else { return false }
            return version > priorVersion
        }
    }

    struct Staged {
        let feed: Data
        let release: Release
        let archive: Data
    }

    func release(in signedFeed: Data, newerThan staged: Release? = nil) throws -> Release? {
        let marker = Data("<!-- sparkle-signatures:\n".utf8)
        guard signedFeed.count <= Self.maxFeedBytes,
              let boundary = signedFeed.range(of: marker, options: .backwards),
              let tail = String(data: signedFeed[boundary.upperBound...], encoding: .utf8)?.trimmingCharacters(in: .newlines),
              !tail.contains("\r")
        else { throw Failure.feed }
        let lines = tail.split(separator: "\n", omittingEmptySubsequences: false)
        let content = signedFeed.prefix(upTo: boundary.lowerBound)
        guard lines.count == 3, lines[0].hasPrefix("edSignature: "), lines[1].hasPrefix("length: "),
              lines[2] == "-->", String(lines[1].dropFirst(8)) == String(content.count),
              let signature = Data(base64Encoded: String(lines[0].dropFirst(13))), signature.count == 64,
              key.isValidSignature(signature, for: content)
        else { throw Failure.feed }

        let reader = ReleaseReader()
        let parser = XMLParser(data: content)
        parser.shouldProcessNamespaces = true
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = reader
        guard parser.parse(), reader.items == 1,
              let build = Self.positiveInt(reader.build),
              let version = PixelDuetVersion(reader.version), !reader.version.contains("+"),
              let enclosure = reader.enclosure, enclosure["type"] == "application/octet-stream",
              enclosure["sparkle:installationType"] == "application",
              let sizeString = enclosure["length"], let size = Self.positiveInt(sizeString), size <= Self.maxArchiveBytes,
              let sigString = enclosure["sparkle:edSignature"], let signature = Data(base64Encoded: sigString), signature.count == 64,
              let urlString = enclosure["url"], urlString == channel.archiveURL(version: reader.version),
              let url = URL(string: urlString)
        else { throw Failure.feed }
        guard build > self.build, version > self.version else { return nil }
        let release = Release(version: reader.version, build: build, url: url, length: size, signature: signature)
        if let staged, !release.isNewer(than: staged) { return nil }
        return release
    }

    func stage(feed: Data, release: Release, archive: Data) throws -> Staged {
        guard try self.release(in: feed) == release else { throw Failure.archive }
        return try stage(verifiedFeed: feed, release: release, archive: archive)
    }

    private func stage(verifiedFeed: Data, release: Release, archive: Data) throws -> Staged {
        guard archive.count == release.length, archive.starts(with: [0x50, 0x4b, 0x03, 0x04]),
              key.isValidSignature(release.signature, for: archive)
        else { throw Failure.archive }
        return Staged(feed: verifiedFeed, release: release, archive: archive)
    }

    private final class ReleaseReader: NSObject, XMLParserDelegate {
        private var elements: [String] = []
        private var appcastItem: Bool { elements == ["rss", "channel", "item"] }
        private var itemChild: Bool { elements.count == 4 && elements.dropLast() == ["rss", "channel", "item"] }
        private var text: String = ""
        private var builds = 0, versions = 0
        private static let sparkle = "http://www.andymatuschak.org/xml-namespaces/sparkle"
        var items = 0
        var build = ""
        var version = ""
        var enclosure: [String: String]?
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI namespace: String?,
                    qualifiedName: String?, attributes: [String: String]) {
            elements.append(name)
            if appcastItem { items += 1 }
            if itemChild {
                text = ""
                if name == "enclosure" {
                    guard enclosure == nil else { parser.abortParsing(); return }
                    enclosure = attributes
                }
                if name == "version", namespace == Self.sparkle { builds += 1 }
                if name == "shortVersionString", namespace == Self.sparkle { versions += 1 }
                if builds > 1 || versions > 1 || ["deltas", "criticalUpdate"].contains(name) { parser.abortParsing() }
            }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { if itemChild { text += string } }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI namespace: String?, qualifiedName: String?) {
            if itemChild && namespace == Self.sparkle {
                if name == "version" { build = text.trimmingCharacters(in: .whitespacesAndNewlines) }
                if name == "shortVersionString" { version = text.trimmingCharacters(in: .whitespacesAndNewlines) }
            }
            _ = elements.popLast()
        }
        func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) { parser.abortParsing() }
        func parser(_ parser: XMLParser, foundExternalEntityDeclarationWithName name: String, publicID: String?, systemID: String?) { parser.abortParsing() }
    }

    private static func download(_ url: URL, asset: Bool, limit: Int, absentIsCurrent: Bool = false) async throws -> Data? {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("PixelDuet", forHTTPHeaderField: "User-Agent")
        request.networkServiceType = .background
        return try await PixelUpdateTransfer.get(request,
            policy: .init(origin: url, limit: limit, timeout: asset ? 90 : 15,
                          allowAssetCDN: asset, allowMissing: absentIsCurrent))
    }

    func prefetch(newerThan staged: Release? = nil) async throws -> Staged? {
        let optionalFeed: Bool
        switch channel {
        case .developerID: optionalFeed = false
        case .local: optionalFeed = true
        }
        guard let feed = try await Self.download(channel.feed, asset: false, limit: Self.maxFeedBytes,
                                                       absentIsCurrent: optionalFeed),
              let release = try release(in: feed, newerThan: staged) else { return nil }
        guard let archive = try await Self.download(release.url, asset: true, limit: release.length)
        else { throw Failure.transport }
        try Task.checkCancellation()
        // These immutable bytes produced the selected release above; Sparkle will check both again on install.
        return try stage(verifiedFeed: feed, release: release, archive: archive)
    }
}
#endif
