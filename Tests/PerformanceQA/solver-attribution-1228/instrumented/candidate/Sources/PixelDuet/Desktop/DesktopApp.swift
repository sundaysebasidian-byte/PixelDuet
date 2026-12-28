#if os(macOS)
import AppKit

@MainActor final class DesktopApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let stage: DesktopStage
    let presentation = VitalsPresentation()
    private let updates = PixelDuetUpdater()
    private let behaviorDefaults: UserDefaults
    private let pointerLocation: () -> CGPoint
    private var glass: GlassVitalsWindow?
    private var newestVitals = DisplayVitals()
    private var panelVisible: Bool { glass?.isVisible == true }
    private var statusItem: NSStatusItem?
    private var manuallyReduced = false
    private var monitorsAsleep = false
    private var macAsleep = false
    private var sessionInactive = false
    private var userHidden = false
    private var activePet = 0
    private var restorePanel = false
    private var panelPinned = false
    private var hoveredPet: Int?
    private var hoveringVitals = false
    private var hoverWork: DispatchWorkItem?
    private var powerObserver: NSObjectProtocol?
    var onSamplerState: ((Bool, Bool) -> Void)?

    init(preferPixels: Bool = true, behaviorDefaults: UserDefaults = .standard, pointerLocation: @escaping () -> CGPoint = { NSEvent.mouseLocation }) {
        self.stage = DesktopStage(preferPixels: preferPixels)
        self.behaviorDefaults = behaviorDefaults
        self.pointerLocation = pointerLocation
        super.init()
        stage.scene.setBehavior(DuetBehavior.load(from: behaviorDefaults))
        for i in 0..<2 { stage.scene.setOutfit(.load(pet: i, from: behaviorDefaults), pet: i) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        PixelSolverTrace.lifecycle("desktop_launch")
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem = item
        if let button = item.button {
            let label = "Pixel Duet"
            if let symbol = NSImage(systemSymbolName: "pawprint.fill", accessibilityDescription: label) {
                symbol.isTemplate = true
                button.image = symbol
            } else { button.title = "PD" }
            button.toolTip = label
            button.setAccessibilityLabel(label)
        }
        item.menu = makeMenu()
        stage.onClick = { [weak self] pet in self?.click(pet: pet) }
        stage.onMove = { [weak self] in self?.alignPanelIfShown() }
        stage.onHover = { [weak self] pet, inside in self?.hover(pet: pet, inside: inside) }
        stage.onDragStarted = { [weak self] in self?.didStartDrag() }
        stage.installContextMenus(makeMenu)
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        // Low Power Mode changes can be posted off the main thread; hop before touching the scene.
        powerObserver = nc.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.powerModeChanged() }
        }
        let wc = NSWorkspace.shared.notificationCenter
        wc.addObserver(self, selector: #selector(activeSpaceChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        wc.addObserver(self, selector: #selector(reduceMotionChanged), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        wc.addObserver(self, selector: #selector(screensSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        wc.addObserver(self, selector: #selector(screensWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        wc.addObserver(self, selector: #selector(macSleep), name: NSWorkspace.willSleepNotification, object: nil)
        wc.addObserver(self, selector: #selector(macWake), name: NSWorkspace.didWakeNotification, object: nil)
        wc.addObserver(self, selector: #selector(sessionResigned), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        wc.addObserver(self, selector: #selector(sessionActivated), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        powerModeChanged()
        reduceMotionChanged()
        refreshPresence()
        if CommandLine.arguments.contains("--show-stats") { showPanel() }
        updates.start()
    }
    func applicationWillTerminate(_ notification: Notification) {
        PixelSolverTrace.lifecycle("desktop_terminate")
        defer { FileHandle.standardError.write(Data("PIXEL_LIFECYCLE_TERMINATED\n".utf8)) }
        updates.stop()
        onSamplerState?(false, false)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        if let powerObserver { NotificationCenter.default.removeObserver(powerObserver) }
        hoverWork?.cancel()
        stage.hide()
        if let item = statusItem { NSStatusBar.system.removeStatusItem(item) }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        userHidden = false
        refreshPresence()
        stage.refreshInputPresentation()
        return true
    }

    func accept(_ value: DisplayVitals) {
        PixelSolverTrace.lifecycle("vitals_delivery")
        let probeToken = PixelSolverTrace.begin("desktop_vitals_accept"); defer { PixelSolverTrace.end(probeToken) }
        guard stage.visible else { return }
        newestVitals = value
        powerModeChanged()
        if panelVisible { presentation.accept(value) }
        stage.scene.updateVitals(cpuPercent: value.cpu, memoryPercent: value.memory, batteryPercent: value.onBatteryPower ? value.battery : nil)
    }
    private func refreshPresence() {
        let enabled = !userHidden && !monitorsAsleep && !macAsleep && !sessionInactive
        if userHidden { restorePanel = false }
        guard enabled != stage.visible else { return }
        if enabled {
            stage.show()
            if restorePanel { restorePanel = false; showPanel() }
            else { onSamplerState?(true, false) }
        } else {
            restorePanel = !userHidden && panelVisible && panelPinned
            hoverWork?.cancel()
            hoveredPet = nil
            hoveringVitals = false
            panelPinned = false
            stage.hide()
            glass?.orderOut(nil)
            glass = nil  // Drop hosting and blur layers while the whole stage is hidden.
            newestVitals = DisplayVitals()
            presentation.accept(newestVitals)
            powerModeChanged()
            stage.scene.updateVitals(cpuPercent:nil,memoryPercent:nil,batteryPercent:nil)
            onSamplerState?(false, false)
        }
    }
    private func click(pet: Int) {
        stage.scene.triggerSolo(pet: pet)
    }
    func hover(pet: Int, inside: Bool) {
        if inside { hoveredPet = pet }
        else if hoveredPet == pet { hoveredPet = nil }
        updateHover()
    }
    private func didStartDrag() {
        hoveredPet = nil
        hoveringVitals = false
        if !panelPinned { closePanel() }
    }
    private func updateHover() {
        hoverWork?.cancel()
        guard stage.visible, !panelPinned, hoveredPet != nil || panelVisible else { return }
        let delay = hoveredPet == nil ? 0.24 : 0.16
        let task = DispatchWorkItem { [weak self] in
            guard let self, self.stage.visible, !self.panelPinned else { return }
            if let pet = self.hoveredPet, self.stage.isPointerOverPet(pet, at: self.pointerLocation()) {
                self.activePet = pet
                self.showPanel(pinned: false)
            } else if !self.hoveringVitals && !self.pointerIsOnVisibleCard() {
                self.hoveredPet = nil
                self.closePanel()
            }
        }
        hoverWork = task
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: task)
    }
    private func pointerIsOnVisibleCard() -> Bool {
        guard let glass, glass.isVisible else { return false }
        let pointer = pointerLocation()
        return glass.frame.contains(pointer) &&
            NSWindow.windowNumber(at: pointer, belowWindowWithWindowNumber: 0) == glass.windowNumber
    }
    private func showPanel(pinned: Bool = true) {
        if userHidden { userHidden = false; refreshPresence() }
        guard stage.visible else { return }
        if glass == nil {
            let window = GlassVitalsWindow(state: presentation) { [weak self] in self?.closePanel() }
            window.onHover = { [weak self] inside in
                self?.hoveringVitals = inside
                self?.updateHover()
            }
            glass = window
        }
        panelPinned = pinned
        let wasVisible = panelVisible
        let anchor = stage.vitalsAnchor(for: activePet)
        presentation.accept(newestVitals)
        glass?.show(near: anchor, in: stage.usableScreen(near: NSPoint(x: anchor.midX, y: anchor.midY)))
        if !wasVisible { onSamplerState?(true, true) }
    }
    private func closePanel() {
        hoverWork?.cancel()
        hoveredPet = nil
        hoveringVitals = false
        panelPinned = false
        guard panelVisible else { return }
        glass?.orderOut(nil)
        glass = nil
        onSamplerState?(stage.visible, false)
    }
    private func alignPanelIfShown() {
        guard panelVisible else { return }
        let anchor = stage.vitalsAnchor(for: activePet)
        glass?.align(near: anchor, in: stage.usableScreen(near: NSPoint(x: anchor.midX, y: anchor.midY)))
    }
    private func powerModeChanged() {
        let lowBattery = newestVitals.onBatteryPower && (newestVitals.battery.map { $0 <= 20 } ?? false)
        stage.scene.setEnergySaving(ProcessInfo.processInfo.isLowPowerModeEnabled || lowBattery)
    }
    @objc private func screensChanged() { activeSpaceChanged() }
    @objc private func activeSpaceChanged() { stage.refreshInputPresentation(); alignPanelIfShown() }
    @objc private func reduceMotionChanged() {
        stage.scene.setReducedMotion(manuallyReduced || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        glass?.refreshAccessibilityAppearance()
    }
    @objc private func screensSleep() { monitorsAsleep = true; refreshPresence() }
    @objc private func screensWake() { monitorsAsleep = false; restoreDesktopPresentation() }
    @objc private func macSleep() { macAsleep = true; refreshPresence() }
    @objc private func macWake() { macAsleep = false; restoreDesktopPresentation() }
    @objc private func sessionResigned() { sessionInactive = true; refreshPresence() }
    @objc private func sessionActivated() { sessionInactive = false; restoreDesktopPresentation() }

    private func restoreDesktopPresentation() {
        let wasVisible = stage.visible
        refreshPresence()
        // If one notification already restored the stage, a later wake notification
        // can still mean WindowServer replaced its surface registrations.
        if wasVisible && stage.visible { activeSpaceChanged() }
    }
    @objc private func togglePets() { userHidden.toggle(); refreshPresence() }
    @objc private func toggleVitals() { if panelVisible { closePanel() } else { showPanel() } }
    @objc private func resetLocation() { userHidden = false; refreshPresence(); stage.centerOnPreferredDisplay() }
    @objc private func toggleReduce() { manuallyReduced.toggle(); reduceMotionChanged() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func play(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? [Int], action.count == 2 else { return }
        prepareMenuPlayback()
        if action[0] == 2 { stage.scene.triggerDuo(index: action[1]) }
        else { stage.scene.triggerSolo(pet: action[0], index: action[1]) }
    }
    @objc private func randomDuet() { prepareMenuPlayback(); stage.scene.triggerDuo() }

    private func prepareMenuPlayback() {
        // Accessibility and programmatic selection need not open a tracking menu.
        stage.cancelGesture()
        userHidden = false
        refreshPresence()
    }

    func menuWillOpen(_ menu: NSMenu) {
        // Menu tracking owns the pointer even if the menu is later dismissed.
        stage.cancelGesture()
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu(title: "Pixel Duet")
        menu.autoenablesItems = false
        menu.delegate = self
        return menu
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu.items.isEmpty { buildMenu(menu) }
        updates.refreshMenuItem(in: menu)
        PetWardrobeMenu.refresh(menu.item(withTag: MenuTag.wardrobe.rawValue), selected: stage.scene.outfits)
        if let choices = menu.item(withTag: MenuTag.behavior.rawValue)?.submenu?.items {
            for choice in choices {
                choice.state = choice.representedObject as? String == stage.scene.behavior.rawValue ? .on : .off
            }
        }
        let pick = DuetCopy.pick
        menu.item(withTag: MenuTag.vitals.rawValue)?.title = panelVisible
            ? pick("Close Mac vitals", "关闭 Mac 状态") : pick("Show Mac vitals", "查看 Mac 状态")
        menu.item(withTag: MenuTag.pets.rawValue)?.title = userHidden
            ? pick("Show pets", "显示桌宠") : pick("Hide pets", "隐藏桌宠")
        if let reduced = menu.item(withTag: MenuTag.motion.rawValue) {
            let system = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            reduced.state = manuallyReduced || system ? .on : .off
            reduced.isEnabled = !system
            reduced.toolTip = system ? pick("Enabled in macOS Accessibility.", "已在 macOS 辅助功能中启用。") : nil
        }
    }

    private enum MenuTag: Int { case vitals = 1, pets, motion, behavior, wardrobe }

    @objc private func chooseOutfit(_ sender: NSMenuItem) {
        let looks = PetOutfit.allCases, pet = sender.tag / looks.count
        guard sender.tag >= 0, pet < 2 else { return }
        let look = looks[sender.tag % looks.count]
        stage.scene.setOutfit(look, pet: pet)
        look.save(pet: pet, to: behaviorDefaults)
    }

    @objc private func chooseBehavior(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let choice = DuetBehavior(rawValue: raw) else { return }
        stage.scene.setBehavior(choice)
        choice.save(to: behaviorDefaults)
    }

    private func createBehaviorMenu() -> NSMenuItem {
        let title = DuetCopy.pick("Activity", "活跃度")
        let root = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: title)
        for choice in DuetBehavior.allCases {
            let label: String
            switch choice {
            case .balanced: label = DuetCopy.pick("Balanced", "均衡")
            case .quiet: label = DuetCopy.pick("Quiet", "安静")
            case .playful: label = DuetCopy.pick("Playful", "活泼")
            }
            let item = NSMenuItem(title: label, action: #selector(chooseBehavior(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = choice.rawValue
            submenu.addItem(item)
        }
        root.tag = MenuTag.behavior.rawValue
        root.submenu = submenu
        return root
    }
    private func buildMenu(_ menu: NSMenu) {
        func entry(_ title: String, _ selector: Selector, _ key: String = "") -> NSMenuItem {
            let it = NSMenuItem(title: title, action: selector, keyEquivalent: key)
            it.target = self
            menu.addItem(it)
            return it
        }
        let pick = DuetCopy.pick
        entry("", #selector(toggleVitals)).tag = MenuTag.vitals.rawValue
        _ = entry(pick("Play together", "来个双宠动作"), #selector(randomDuet))
        menu.addItem(.separator())
        for (idx, label) in [pick("Orange pet", "橙色小宠"), pick("Purple cat", "紫色猫猫"), pick("Duets", "双宠联动")].enumerated() {
            let sub = NSMenu(title: label)
            let names = idx == 2 ? DuetScene.duoNames : DuetScene.soloNames.map(DuetScore.title(solo:))
            for (actionIndex, name) in names.enumerated() {
                let it = NSMenuItem(title: name, action: #selector(play(_:)), keyEquivalent: "")
                it.target = self
                it.representedObject = [idx, actionIndex]
                sub.addItem(it)
            }
            let item = NSMenuItem(title: label, action: nil, keyEquivalent: "")
            item.submenu = sub
            menu.addItem(item)
        }
        menu.addItem(.separator())
        entry("", #selector(togglePets)).tag = MenuTag.pets.rawValue
        _ = entry(pick("Move pets to this display", "移到当前显示器"), #selector(resetLocation))
        entry(pick("Reduce motion", "减弱动态效果"), #selector(toggleReduce)).tag = MenuTag.motion.rawValue
        menu.addItem(.separator())
        let wardrobe = PetWardrobeMenu.make(target: self, action: #selector(chooseOutfit(_:)))
        wardrobe.tag = MenuTag.wardrobe.rawValue
        menu.addItem(wardrobe)
        menu.addItem(createBehaviorMenu())
        menu.addItem(updates.makeMenuItem())
        menu.addItem(.separator())
        _ = entry(pick("Quit Pixel Duet", "退出 Pixel Duet"), #selector(quit), "q")
    }
}
#endif
