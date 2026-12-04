#if PIXEL_SIGNED_UPDATES && canImport(Sparkle)
import AppKit
import Network
import os
import Security
import Sparkle

extension PixelUpdateTrust {
    static func operating(bundle: Bundle = .main) -> Self? {
        #if PIXEL_LOCAL_UPDATE_CHANNEL
        return local(bundle: bundle)
        #else
        return production(bundle: bundle)
        #endif
    }

    static func production(bundle: Bundle = .main) -> Self? {
        guard let trust = Self(info: bundle.infoDictionary),
              case .developerID(let team) = trust.channel,
              verifiesDeveloperID(at: bundle.bundleURL, team: team)
        else { return nil }
        return trust
    }

    #if PIXEL_LOCAL_UPDATE_CHANNEL
    private static func local(bundle: Bundle) -> Self? {
        guard let trust = Self(info: bundle.infoDictionary), case .local = trust.channel,
              trust.key.rawRepresentation == Data(base64Encoded: PixelLocalEnrollment.publicKey)
        else { return nil }
        var requirement: SecRequirement?
        var code: SecStaticCode?
        var info: CFDictionary?
        let rule = "identifier \"\(bundleID)\""
        guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
              SecStaticCodeCreateWithPath(bundle.bundleURL as CFURL, [], &code) == errSecSuccess,
              let code, let requirement,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate), requirement) == errSecSuccess,
              SecCodeCopySigningInformation(code, [], &info) == errSecSuccess,
              let details = info as? [String: Any],
              let flags = details[kSecCodeInfoFlags as String] as? NSNumber,
              flags.uint32Value & UInt32(0x0002 /* CS_ADHOC in Security/CSCommon.h */) != 0
        else { return nil }
        return trust
    }
    #endif

    private static func verifiesDeveloperID(at url: URL, team: String) -> Bool {
        var requirement: SecRequirement?
        var code: SecStaticCode?
        let rule = "anchor apple generic and identifier \"\(bundleID)\" and certificate leaf[subject.OU] = \"\(team)\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
        guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
              SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess,
              let code, let requirement else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate), requirement) == errSecSuccess
    }
}

// Sparkle's downloaded update request demands HTTP(S), including local files. Serve only the two
// already-verified public objects to Sparkle from an anonymous, loopback-only, short-lived port.
final class PixelUpdateRelay: @unchecked Sendable {  // Mutable connection state is confined to queue.
    private let listener: NWListener
    private let queue = DispatchQueue(label: "PixelDuet.verified-update")
    private let route = UUID().uuidString
    private let stage: PixelUpdateTrust.Staged
    private var connections: [UUID: NWConnection] = [:]
    private enum State { case idle, starting, ready, stopped }
    private let state = OSAllocatedUnfairLock(initialState: State.idle)
    var base: URL? {
        guard state.withLock({ $0 == .ready }), let port = listener.port, port.rawValue > 0 else { return nil }
        return URL(string: "http://127.0.0.1:\(port)/\(route)/")
    }
    enum Failure: Error { case unavailable }

    init(stage: PixelUpdateTrust.Staged) throws {
        self.stage = stage
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    func start() async throws {
        guard state.withLock({ current in
            guard current == .idle else { return false }
            current = .starting
            return true
        }) else { throw Failure.unavailable }
        try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Void, Error>) in
            let completed = OSAllocatedUnfairLock(initialState: false)
            let claim: @Sendable () -> Bool = {
                completed.withLock { fired in
                    guard !fired else { return false }
                    fired = true
                    return true
                }
            }
            self.listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    guard claim() else { return }
                    let ready = self?.state.withLock { current in
                        guard current == .starting else { return false }
                        current = .ready
                        return true
                    } == true
                    if ready { reply.resume() } else { reply.resume(throwing: Failure.unavailable) }
                case .failed, .cancelled:
                    if claim() { reply.resume(throwing: Failure.unavailable) }
                default: break
                }
            }
            self.listener.newConnectionHandler = { [weak self] connection in
                guard let self else { connection.cancel(); return }
                self.accept(connection)
            }
            self.listener.start(queue: self.queue)
            self.queue.asyncAfter(deadline: .now() + 3) { [weak self] in
                guard claim() else { return }
                self?.stop()
                reply.resume(throwing: Failure.unavailable)
            }
        }
    }

    func stop() {
        state.withLock { $0 = .stopped }
        queue.async {
            self.listener.cancel()
            self.connections.values.forEach { $0.cancel() }
            self.connections.removeAll()
        }
    }

    private func accept(_ connection: NWConnection) {
        guard state.withLock({ $0 == .ready }), connections.count < 4 else { connection.cancel(); return }
        let id = UUID()
        connections[id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            if case .cancelled = state { self?.connections[id] = nil }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 8) { [weak connection] in connection?.cancel() }
        read(connection, Data())
    }

    private func read(_ connection: NWConnection, _ previous: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 2_048) { [weak self] bytes, _, finished, error in
            guard let self, let bytes, error == nil, previous.count + bytes.count <= 8_192 else { connection.cancel(); return }
            let request = previous + bytes
            guard request.range(of: Data([13, 10, 13, 10])) != nil else {
                if finished { connection.cancel() } else { self.read(connection, request) }
                return
            }
            let text = String(decoding: request, as: UTF8.self)
            guard let firstLine = text.components(separatedBy: "\r\n").first else { connection.cancel(); return }
            switch firstLine {
            case "GET /\(route)/appcast.xml HTTP/1.1":
                send(connection, stage.feed, type: "application/rss+xml")
            case "GET /\(route)/Pixel-Duet-macOS.zip HTTP/1.1":
                send(connection, stage.archive, type: "application/zip")
            default:
                connection.send(content: Data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8),
                                completion: .contentProcessed { _ in connection.cancel() })
            }
        }
    }

    private func send(_ connection: NWConnection, _ data: Data, type: String) {
        let headers = Data("HTTP/1.1 200 OK\r\nContent-Type: \(type)\r\nContent-Length: \(data.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n".utf8)
        connection.send(content: headers, completion: .contentProcessed { error in
            guard error == nil else { connection.cancel(); return }
            connection.send(content: data, isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
        })
    }
}

// Constructed only after the user chooses Install & Restart on a particular staged release.
@MainActor final class PixelSparkleInstall: NSObject, SPUUserDriver, SPUUpdaterDelegate {
    private let stage: PixelUpdateTrust.Staged
    private let relay: PixelUpdateRelay
    private let onFailure: () -> Void
    private var updater: SPUUpdater?
    private var localBase: URL?
    private var approved = false

    init(stage: PixelUpdateTrust.Staged, onFailure: @escaping () -> Void) throws {
        self.stage = stage
        self.relay = try PixelUpdateRelay(stage: stage)
        self.onFailure = onFailure
    }

    func start() async throws {
        guard !approved else { throw PixelUpdateTrust.Failure.configuration }
        try await relay.start()
        guard let base = relay.base, !Task.isCancelled else {
            relay.stop()
            throw PixelUpdateTrust.Failure.transport
        }
        localBase = base  // Freeze the exact bound URL; a nil delegate response would fall back to remote config.
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
        self.updater = updater
        approved = true
        // Runtime settings also disable previously persisted opt-ins before Sparkle's first run-loop cycle.
        do {
            try updater.start()
            updater.automaticallyChecksForUpdates = false
            updater.automaticallyDownloadsUpdates = false
            updater.sendsSystemProfile = false
            updater.checkForUpdates()
        } catch {
            approved = false
            relay.stop()
            throw error
        }
    }

    private func accepts(_ item: SUAppcastItem) -> Bool {
        approved && item.signingValidationStatus == .succeeded &&
            item.versionString == String(stage.release.build) && item.displayVersionString == stage.release.version &&
            item.fileURL == stage.release.url && item.contentLength == UInt64(stage.release.length) && !item.isInformationOnlyUpdate
    }

    func feedURLString(for updater: SPUUpdater) -> String? {
        localBase?.appendingPathComponent("appcast.xml").absoluteString ?? "about:blank"
    }

    func updater(_ updater: SPUUpdater, shouldProceedWithUpdate item: SUAppcastItem, updateCheck: SPUUpdateCheck) throws {
        guard accepts(item) else { throw PixelUpdateTrust.Failure.feed }
    }

    func updater(_ updater: SPUUpdater, willDownloadUpdate item: SUAppcastItem, with request: NSMutableURLRequest) {
        // Never fall back to the network at install time. Nil also ensures Sparkle rejects the request.
        request.url = accepts(item) ? localBase?.appendingPathComponent("Pixel-Duet-macOS.zip") : nil
    }

    func updater(_ updater: SPUUpdater, shouldDownloadReleaseNotesForUpdate item: SUAppcastItem) -> Bool { false }

    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: false, sendSystemProfile: false))
    }
    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {}
    func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        reply(state.userInitiated && state.stage == .notDownloaded && accepts(item) ? .install : .skip)
    }
    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {}
    func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        relay.stop()
        onFailure()
        acknowledgement()
    }
    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        relay.stop()
        onFailure()
        acknowledgement()
    }
    func showDownloadInitiated(cancellation: @escaping () -> Void) {}
    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {}
    func showDownloadDidReceiveData(ofLength length: UInt64) {}
    func showDownloadDidStartExtractingUpdate() { relay.stop() }
    func showExtractionReceivedProgress(_ progress: Double) {}
    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) { reply(approved ? .install : .skip) }
    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void) {}
    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) { acknowledgement() }
    func dismissUpdateInstallation() { relay.stop() }
}
#endif
