#if os(macOS)
import AppKit

struct PixelDuetVersion: Comparable {
    private let core: [Substring]
    private let prerelease: [Substring]
    let display: String

    private static let pattern = #/^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(?:-([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$/#
    init?(_ value: String) {
        // A tag is used as a single path segment. Only ASCII SemVer characters are valid.
        guard value.utf8.count <= 128, let match = value.wholeMatch(of: Self.pattern) else { return nil }
        let identifiers = match.4?.split(separator: ".") ?? []
        guard !identifiers.contains(where: { $0.count > 1 && $0.first == "0" && Self.numeric($0) })
        else { return nil }
        core = [match.1, match.2, match.3]
        prerelease = identifiers
        display = value
    }

    private static func numeric(_ value: Substring) -> Bool { value.utf8.allSatisfy { 48...57 ~= $0 } }
    private static func numericLess(_ lhs: Substring, _ rhs: Substring) -> Bool {
        lhs.utf8.count == rhs.utf8.count ? lhs < rhs : lhs.utf8.count < rhs.utf8.count
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.core == rhs.core && lhs.prerelease == rhs.prerelease
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        for (a, b) in zip(lhs.core, rhs.core) where a != b { return numericLess(a, b) }
        if lhs.prerelease.isEmpty != rhs.prerelease.isEmpty { return !lhs.prerelease.isEmpty }
        for (a, b) in zip(lhs.prerelease, rhs.prerelease) where a != b {
            let an = numeric(a), bn = numeric(b)
            if an != bn { return an }
            return an ? numericLess(a, b) : a < b
        }
        return lhs.prerelease.count < rhs.prerelease.count
    }
}

struct PixelDuetRelease: Equatable {
    let version: PixelDuetVersion
    // Constructed solely from a validated upstream tag, never from API-provided URLs.
    let page: URL

    private struct Entry: Decodable {
        struct Asset: Decodable {
            let isMacArchive: Bool
            private enum CodingKeys: String, CodingKey { case name, state }
            init(from decoder: Decoder) {
                let fields = try? decoder.container(keyedBy: CodingKeys.self)
                isMacArchive = (try? fields?.decode(String.self, forKey: .name)) == "Pixel-Duet-macOS.zip"
                    && (try? fields?.decode(String.self, forKey: .state)) == "uploaded"
            }
        }

        let tag: String?
        let isPublished: Bool
        let assets: [Asset]
        private enum CodingKeys: String, CodingKey { case tagName = "tag_name", draft, assets }

        init(from decoder: Decoder) {
            let fields = try? decoder.container(keyedBy: CodingKeys.self)
            tag = try? fields?.decode(String.self, forKey: .tagName)
            isPublished = (try? fields?.decode(Bool.self, forKey: .draft)) == false
            assets = (try? fields?.decode([Asset].self, forKey: .assets)) ?? []
        }

        var eligible: PixelDuetRelease? {
            guard isPublished, let tag, tag.first == "v",
                  let version = PixelDuetVersion(String(tag.dropFirst())),
                  assets.contains(where: \.isMacArchive)
            else { return nil }
            let base = URL(string: "https://github.com/sundaysebasidian-byte/PixelDuet/releases/tag")!
            return PixelDuetRelease(version: version, page: base.appendingPathComponent(tag))
        }
    }

    static let endpoint = URL(string: "https://api.github.com/repos/sundaysebasidian-byte/PixelDuet/releases?per_page=12")!
    static var request: URLRequest {
        var request = URLRequest(url: endpoint, timeoutInterval: 10)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("PixelDuet", forHTTPHeaderField: "User-Agent")
        return request
    }

    static func newest(in data: Data, after installed: PixelDuetVersion) throws -> Self? {
        let entries = try JSONDecoder().decode([Entry].self, from: data)
        return entries.lazy.compactMap(\.eligible).filter { $0.version > installed }.max { $0.version < $1.version }
    }

    static func fetch(after installed: PixelDuetVersion) async throws -> Self? {
        guard let data = try await PixelUpdateTransfer.get(request,
            policy: .init(origin: endpoint, limit: 1_048_576, timeout: 15))
        else { throw URLError(.badServerResponse) }
        return try newest(in: data, after: installed)
    }
}

@MainActor final class PixelDuetUpdater: NSObject {
    private enum Result { case notChecked, checking, current, failed, available(PixelDuetRelease), ready(String, Int), installing }
    private enum MenuTag: Int { case root = 0x504455, check, release, automatic, result, install }
    private static let automaticKey = "pixelDuet.automaticUpdateChecks"
    private static let lastCheckKey = "pixelDuet.lastUpdateCheck"
    private static let period: TimeInterval = 24 * 60 * 60
    private let installed = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)
        .flatMap(PixelDuetVersion.init)
    private let defaults = UserDefaults.standard
    private var automatic = true
    private var result = Result.notChecked
    private var requestTask: Task<Void, Never>?
    private var requestWasAutomatic = false
    private var backgroundTask: Task<Void, Never>?
    #if PIXEL_SIGNED_UPDATES && canImport(Sparkle)
    private let trust = PixelUpdateTrust.operating()
    private var staged: PixelUpdateTrust.Staged?
    private var installer: PixelSparkleInstall?
    private var updateNotice: NSPanel?
    private var lastAnnouncedBuild: Int?
    #endif

    override init() {
        super.init()
        automatic = defaults.object(forKey: Self.automaticKey) == nil || defaults.bool(forKey: Self.automaticKey)
    }

    func start() {
        PixelSolverTrace.lifecycle("updater_start")
        guard installed != nil, automatic, backgroundTask == nil else { return }
        backgroundTask = Task { [weak self] in
            // Delay startup I/O, then wait instead of polling. Persist cadence across relaunches.
            // Hour-scale waits need no precision; tolerance lets macOS coalesce the wakeups.
            try? await Task.sleep(for: .seconds(25), tolerance: .seconds(5))
            while !Task.isCancelled, let delay = self?.backgroundDelay() {
                PixelSolverTrace.lifecycle("updater_schedule_wake")
                if delay <= 0 {
                    self?.beginCheck(automatically: true)
                    try? await Task.sleep(for: .seconds(Self.period), tolerance: .seconds(60))
                } else {
                    try? await Task.sleep(for: .seconds(delay), tolerance: .seconds(min(60, delay / 10)))
                }
            }
        }
    }

    func stop() {
        PixelSolverTrace.lifecycle("updater_stop")
        backgroundTask?.cancel()
        backgroundTask = nil
        cancelCheck()
    }

    private func cancelCheck() {
        requestTask?.cancel()
        requestTask = nil
        requestWasAutomatic = false
        if case .checking = result { result = .notChecked }
    }

    private func backgroundDelay(now: Date = .now) -> TimeInterval {
        guard let last = defaults.object(forKey: Self.lastCheckKey) as? Date, last <= now else { return 0 }
        return max(0, Self.period - now.timeIntervalSince(last))
    }

    @objc private func check() { beginCheck(automatically: false) }

    private func beginCheck(automatically: Bool) {
        // Fail before any external request: this QA uses an isolated recent-check schedule.
        preconditionFailure("QA_UNEXPECTED_NETWORK_UPDATE_CHECK")
        #if PIXEL_SIGNED_UPDATES && canImport(Sparkle)
        guard installer == nil else { return }
        if let trust {
            checkSigned(trust, automatically: automatically)
            return
        }
        // Bad production metadata is not a preview; refuse to use a weaker channel.
        if Bundle.main.infoDictionary?["SUFeedURL"] != nil {
            result = .failed
            return
        }
        #endif
        guard let installed, requestTask == nil else { return }
        defaults.set(Date.now, forKey: Self.lastCheckKey)
        result = .checking
        requestWasAutomatic = automatically
        requestTask = Task { [weak self] in
            let result: Result
            do {
                result = try await PixelDuetRelease.fetch(after: installed).map(Result.available) ?? .current
            } catch {
                result = .failed
            }
            guard !Task.isCancelled, let self else { return }
            self.result = result
            self.requestTask = nil
            self.requestWasAutomatic = false
        }
    }

    #if PIXEL_SIGNED_UPDATES && canImport(Sparkle)
    private func checkSigned(_ trust: PixelUpdateTrust, automatically: Bool) {
        guard requestTask == nil else { return }
        if staged == nil { result = .checking }
        requestWasAutomatic = automatically
        let verifiedRelease = staged?.release
        requestTask = Task { [weak self] in
            do {
                let next = try await trust.prefetch(newerThan: verifiedRelease)
                guard !Task.isCancelled, let self else { return }
                if let next { self.staged = next }
                // A later empty or stale feed cannot discard the signed version already offered.
                if let staged = self.staged {
                    self.defaults.removeObject(forKey: Self.lastCheckKey)
                    self.result = .ready(staged.release.version, staged.release.build)
                    if self.lastAnnouncedBuild != staged.release.build {
                        self.lastAnnouncedBuild = staged.release.build
                        self.showUpdateReady(staged.release)
                    }
                } else {
                    self.defaults.set(Date.now, forKey: Self.lastCheckKey)
                    self.result = .current
                    self.closeUpdateNotice()
                }
                self.requestTask = nil
                self.requestWasAutomatic = false
            } catch {
                guard !Task.isCancelled, let self else { return }
                // A previously verified archive remains usable even if subsequent network checks fail.
                if let staged = self.staged { self.result = .ready(staged.release.version, staged.release.build) }
                else {
                    self.defaults.removeObject(forKey: Self.lastCheckKey)
                    self.result = .failed
                }
                self.requestTask = nil
                self.requestWasAutomatic = false
            }
        }
    }

    @objc private func closeUpdateNotice() {
        updateNotice?.orderOut(nil)
        updateNotice = nil
    }

    private func showUpdateReady(_ release: PixelUpdateTrust.Release) {
        let version = release.version
        let pick = DuetCopy.pick
        closeUpdateNotice()
        let view = NSStackView()
        view.orientation = .vertical
        view.alignment = .leading
        view.spacing = 14
        view.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        let title = NSTextField(labelWithString: pick("Pixel Duet \(version) is ready", "Pixel Duet \(version) 已下载"))
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        let subtitle = NSTextField(labelWithString: pick("Restart when you’re ready.", "准备好后即可重启。"))
        subtitle.textColor = .secondaryLabelColor
        let actions = NSStackView()
        actions.spacing = 8
        let later = NSButton(title: pick("Later", "稍后"), target: self, action: #selector(closeUpdateNotice))
        let install = NSButton(title: pick("Install and Restart", "安装并重启"), target: self, action: #selector(installUpdate(_:)))
        install.tag = release.build
        install.keyEquivalent = ""  // Only an explicit button or menu selection consents.
        actions.addArrangedSubview(later)
        actions.addArrangedSubview(install)
        for item in [title, subtitle, actions] as [NSView] { view.addArrangedSubview(item) }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 138),
                            styleMask: [.titled, .nonactivatingPanel, .utilityWindow],
                            backing: .buffered, defer: false)
        panel.title = pick("Update Ready", "更新已就绪")
        panel.contentView = view
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        if let frame = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.maxX - panel.frame.width - 20, y: frame.maxY - panel.frame.height - 20))
        }
        panel.orderFrontRegardless()
        updateNotice = panel
    }

    @objc private func installUpdate(_ sender: Any) {
        let shownBuild = (sender as? NSButton)?.tag ?? (sender as? NSMenuItem)?.representedObject as? Int
        guard installer == nil, let staged, shownBuild == staged.release.build else { return }
        closeUpdateNotice()
        cancelCheck()
        do {
            let install = try PixelSparkleInstall(stage: staged) { [weak self] in
                guard let self else { return }
                self.installer = nil
                self.result = .ready(staged.release.version, staged.release.build)
                let alert = NSAlert()
                alert.messageText = DuetCopy.pick("The update could not be installed.", "更新未能安装。")
                alert.informativeText = DuetCopy.pick("Try again from Updates.", "请从更新菜单重试。")
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
            }
            installer = install
            result = .installing
            Task { [weak self] in
                do { try await install.start() }
                catch {
                    self?.installer = nil
                    self?.result = .ready(staged.release.version, staged.release.build)
                }
            }
        } catch {
            result = .ready(staged.release.version, staged.release.build)
        }
    }
    #else
    @objc private func installUpdate(_ sender: Any) {}
    #endif

    @objc private func toggleAutomatic() {
        automatic.toggle()
        defaults.set(automatic, forKey: Self.automaticKey)
        if automatic { start() }
        else {
            backgroundTask?.cancel()
            backgroundTask = nil
            if requestWasAutomatic {
                defaults.removeObject(forKey: Self.lastCheckKey)
                cancelCheck()
            }
        }
    }

    @objc private func openRelease() {
        if case .available(let release) = result { NSWorkspace.shared.open(release.page) }
    }

    func makeMenuItem() -> NSMenuItem {
        let title = DuetCopy.pick("Updates", "更新")
        let root = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        root.tag = MenuTag.root.rawValue
        let menu = NSMenu(title: title)
        menu.autoenablesItems = false

        func add(_ tag: MenuTag, _ title: String, _ action: Selector?) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.tag = tag.rawValue
            item.target = self
            menu.addItem(item)
        }

        add(.result, "", nil)
        add(.check, DuetCopy.pick("Check for Updates", "检查更新"), #selector(check))
        add(.release, DuetCopy.pick("View Release on GitHub…", "在 GitHub 查看新版…"), #selector(openRelease))
        add(.install, DuetCopy.pick("Install and Restart…", "安装并重启…"), #selector(installUpdate(_:)))
        menu.addItem(.separator())
        add(.automatic, DuetCopy.pick("Check Automatically", "自动检查"), #selector(toggleAutomatic))
        root.submenu = menu
        return root
    }

    func refreshMenuItem(in menu: NSMenu) {
        guard let root = menu.item(withTag: MenuTag.root.rawValue), let submenu = root.submenu else { return }
        let pick = DuetCopy.pick
        let status = submenu.item(withTag: MenuTag.result.rawValue)
        status?.isEnabled = false
        root.title = pick("Updates", "更新")
        status?.isHidden = false
        submenu.item(withTag: MenuTag.release.rawValue)?.isHidden = true
        submenu.item(withTag: MenuTag.install.rawValue)?.isHidden = true
        submenu.item(withTag: MenuTag.check.rawValue)?.isEnabled = installed != nil && requestTask == nil
        submenu.item(withTag: MenuTag.automatic.rawValue)?.isEnabled = installed != nil
        submenu.item(withTag: MenuTag.automatic.rawValue)?.state = automatic ? .on : .off
        switch result {
        case .notChecked: status?.isHidden = true
        case .checking: status?.title = pick("Checking…", "正在检查…")
        case .current: status?.title = pick("No New Version", "没有新版本")
        case .failed: status?.title = pick("Couldn’t Check. Try Again.", "检查失败，请重试")
        case .available(let release):
            let version = release.version.display
            root.title = pick("Update Available: \(version)", "可更新至 \(version)")
            status?.isHidden = true
            submenu.item(withTag: MenuTag.release.rawValue)?.isHidden = false
        case .ready(let version, let build):
            root.title = pick("Update Ready: \(version)", "新版已下载：\(version)")
            status?.isHidden = true
            submenu.item(withTag: MenuTag.install.rawValue)?.representedObject = build
            submenu.item(withTag: MenuTag.install.rawValue)?.isHidden = false
        case .installing:
            status?.title = pick("Installing…", "正在安装…")
            submenu.item(withTag: MenuTag.check.rawValue)?.isEnabled = false
        }
    }
}
#endif
