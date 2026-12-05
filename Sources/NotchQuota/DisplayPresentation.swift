import AppKit
import SwiftUI

enum DisplayMode: String, CaseIterable {
    case island, menuBar, sidebar
    var title: String {
        switch self {
        case .island: return L10n.text("灵动岛模式")
        case .menuBar: return L10n.text("菜单栏模式")
        case .sidebar: return L10n.text("侧边栏模式")
        }
    }
    static func restored(_ saved: String?, majorVersion: Int) -> Self {
        saved.flatMap(Self.init(rawValue:)) ?? (majorVersion >= 27 ? .menuBar : .island)
    }
}

enum OverviewLayout {
    static let width: CGFloat = 320
    static let dashboardWidth: CGFloat = 360

    static func height(windowCount: Int, hasNotice: Bool = false, availableHeight: CGFloat, hasSecondarySection: Bool = false) -> CGFloat {
        min(max(160, availableHeight - 40),
            86 + CGFloat(max(1, windowCount)) * 50 + (hasNotice ? 48 : 0) + (hasSecondarySection ? 32 : 0))
    }

    static func dashboardHeight(accountCount: Int, hasRecommendation: Bool, availableHeight: CGFloat) -> CGFloat {
        let base: CGFloat = 46 + (hasRecommendation ? 64 : 0)
        let cards = CGFloat(max(1, accountCount)) * 84 + 24
        return min(max(220, availableHeight - 60), base + cards)
    }
}

enum MenuBarArtwork {
    // A small quota meter. Template rendering follows the system menu-bar appearance.
    static let icon: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setFill()
            for (x, height) in [(3.0, 5.0), (7.5, 9.0), (12.0, 13.0)] {
                NSBezierPath(roundedRect: NSRect(x: x, y: 2.5, width: 3, height: height), xRadius: 1.5, yRadius: 1.5).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }()

    /// Renders up to 4 tools side-by-side onto one compact multi-slot status bar image.
    @MainActor static func multiToolImage(accounts: [OverviewAccount]) -> NSImage {
        let items = Array(accounts.prefix(4))
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        let iconSize: CGFloat = 14
        let iconTextGap: CGFloat = 3
        let slotGap: CGFloat = 8
        let horizontalPad: CGFloat = 2

        struct SlotMeasure {
            let icon: NSImage
            let attr: NSAttributedString
            let textSize: NSSize
            let slotWidth: CGFloat
        }

        let measured: [SlotMeasure] = items.map { acc in
            let stale = acc.state.stale || acc.state.error != nil
            let rem = acc.headlineRemaining
            let pct = rem.map { "\(Int($0.rounded()))%" } ?? "—"
            let color = QuotaTint.color(stale ? nil : rem)
            let attr = NSAttributedString(string: pct, attributes: [.font: font, .foregroundColor: color])
            let tSize = attr.size()
            let w = iconSize + iconTextGap + ceil(tSize.width)
            return SlotMeasure(icon: acc.image, attr: attr, textSize: tSize, slotWidth: w)
        }

        let totalWidth = max(24, horizontalPad * 2 + measured.reduce(0) { $0 + $1.slotWidth } + CGFloat(max(0, measured.count - 1)) * slotGap)
        let totalHeight: CGFloat = 20
        let image = NSImage(size: NSSize(width: totalWidth, height: totalHeight), flipped: false) { _ in
            var x = horizontalPad
            for slot in measured {
                let iconRect = NSRect(x: x, y: (totalHeight - iconSize) * 0.5, width: iconSize, height: iconSize)
                slot.icon.draw(in: iconRect)
                let textX = x + iconSize + iconTextGap
                let textY = (totalHeight - slot.textSize.height) * 0.5
                slot.attr.draw(at: NSPoint(x: textX, y: textY))
                x += slot.slotWidth + slotGap
            }
            return true
        }
        image.isTemplate = false
        return image
    }
}

extension AppDelegate: NSPopoverDelegate {
    func loadDisplayMode(from defaults: UserDefaults = .standard) {
        let major = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        displayMode = .restored(defaults.string(forKey: "displayMode"), majorVersion: major)
        islandPlacement = .restored(defaults.string(forKey: IslandPlacement.preferenceKey), majorVersion: major)
        menuBarStyle = .restored(defaults.string(forKey: MenuBarStyle.preferenceKey))
    }

    func setDisplayMode(_ mode: DisplayMode) {
        activeMenu?.cancelTracking()
        closeOverview(); closeDashboard(); sidebar?.hide()
        overviewModel.sidebarMode = mode == .sidebar
        hoverWork?.cancel(); hoverWork = nil; collapseWork?.cancel()
        idleTimer?.invalidate(); idleTimer = nil; idle.active = false
        quotaView.expanded = false; panel.orderOut(nil)
        displayMode = mode
        if !demo && !testMode { UserDefaults.standard.set(mode.rawValue, forKey: "displayMode") }
        updateRecoveryItem(); updateView(); rest(); scheduleRotation()
    }

    func setIslandPlacement(_ placement: IslandPlacement) {
        islandPlacement = placement
        if !demo && !testMode { UserDefaults.standard.set(placement.rawValue, forKey: IslandPlacement.preferenceKey) }
        if displayMode == .island { updateView(animated: true) }
    }

    func setMenuBarStyle(_ style: MenuBarStyle) {
        menuBarStyle = style
        if !demo && !testMode { UserDefaults.standard.set(style.rawValue, forKey: MenuBarStyle.preferenceKey) }
        multiMenuSignature = nil
        if displayMode == .menuBar { updateMenuBarPresentation() }
    }

    @objc func selectDisplayMode(_ item: NSMenuItem) {
        guard let raw = item.representedObject as? String, let mode = DisplayMode(rawValue: raw) else { return }
        setDisplayMode(mode)
    }

    func appendDisplayModeItems(to menu: NSMenu) {
        for mode in DisplayMode.allCases {
            let item = NSMenuItem(title: mode.title, action: #selector(selectDisplayMode(_:)), keyEquivalent: "")
            item.target = self; item.representedObject = mode.rawValue
            item.state = mode == displayMode ? .on : .off; menu.addItem(item)
        }
        menu.addItem(.separator())
    }

    func headlineRemaining(for candidate: QuotaTarget) -> Double? {
        focusPreferences.headlineRemaining(for: candidate.id, snapshot: states[candidate]?.snapshot)
    }

    func overviewAccount(for candidate: QuotaTarget) -> OverviewAccount {
        let custom = accountAliases[candidate.id].flatMap { $0.isEmpty ? nil : $0 }
        let state = states[candidate] ?? DisplayState()
        let pinnedID = focusPreferences.pinnedID(for: candidate.id)
        let hiddenIDs = focusPreferences.hiddenIDs(for: candidate.id)
        let headline = focusPreferences.headlineRemaining(for: candidate.id, snapshot: state.snapshot)
        let dual = DualWindowSummary(windows: state.snapshot?.windows ?? [], pinnedWindowID: pinnedID, hiddenWindowIDs: hiddenIDs)
        return OverviewAccount(
            id: candidate.id,
            title: custom ?? candidate.title,
            subtitle: accountNames[candidate.id] ?? (candidate.provider == .antigravity ? L10n.text("账号信息读取中") : ""),
            image: accountAvatars[candidate.id] ?? candidate.provider.icon,
            state: state,
            provider: candidate.provider,
            headlineRemaining: headline,
            pinnedWindowID: pinnedID,
            hiddenWindowIDs: hiddenIDs,
            dualSummary: dual
        )
    }

    func updateMenuBarPresentation() {
        guard displayMode == .menuBar else {
            closeOverview()
            if let item = quotaStatusItem { NSStatusBar.system.removeStatusItem(item); quotaStatusItem = nil }
            multiMenuSignature = nil
            return
        }
        panel?.orderOut(nil)
        if quotaStatusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.autosaveName = "NotchQuota.Quota"
            item.button?.target = self; item.button?.action = #selector(statusItemClicked(_:))
            item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
            quotaStatusItem = item
        }
        guard let button = quotaStatusItem?.button else { return }
        if temporarilyHidden || visibleTargets.isEmpty {
            closeOverview()
            multiMenuSignature = nil
            quotaStatusItem?.length = NSStatusItem.squareLength
            button.image = NSImage(systemSymbolName: temporarilyHidden ? "eye.slash" : "slider.horizontal.3", accessibilityDescription: L10n.text("AetherNotchQuota 设置"))
            button.title = ""; button.attributedTitle = NSAttributedString(string: "")
            button.toolTip = temporarilyHidden ? L10n.text("AetherNotchQuota · 点击立即显示") : L10n.text("AetherNotchQuota · 选择显示的账号")
        } else if menuBarStyle == .multi && visibleTargets.count > 1 {
            let all = visibleTargets.map(overviewAccount(for:))
            let sig = all.prefix(4).map { "\($0.id):\(Int(($0.headlineRemaining ?? -1).rounded())):\($0.state.stale)" }.joined(separator: "|")
            quotaStatusItem?.length = NSStatusItem.variableLength
            button.title = ""; button.attributedTitle = NSAttributedString(string: "")
            button.imagePosition = .imageOnly
            if sig != multiMenuSignature || button.image == nil {
                multiMenuSignature = sig
                button.image = MenuBarArtwork.multiToolImage(accounts: all)
            }
            button.toolTip = all.prefix(4).map { acc in
                let pct = acc.headlineRemaining.map { "\(Int($0.rounded()))%" } ?? "—"
                return "\(acc.title) \(pct)"
            }.joined(separator: " · ")
        } else {
            multiMenuSignature = nil
            quotaStatusItem?.length = 74
            button.image = MenuBarArtwork.icon
            button.imagePosition = .imageLeading
            let value = headlineRemaining(for: target)
            let text = value.map { "\(Int($0.rounded()))%" } ?? "—"
            button.attributedTitle = NSAttributedString(string: text, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium), .foregroundColor: QuotaTint.color(value)])
            button.toolTip = L10n.format("{0} · {1} · 点击查看账号详情", String(describing: displayTitle(target)), String(describing: text))
        }
        button.setAccessibilityLabel(button.toolTip)
        if overviewPopover?.isShown == true { updateOverview() }
        if dashboardPanel?.isVisible == true { updateOverview() }
    }

    @objc func statusItemClicked(_ sender: Any?) {
        if NSApp.currentEvent?.type == .rightMouseUp || visibleTargets.isEmpty {
            showStatusSettings(); return
        }
        if temporarilyHidden { restoreTemporaryVisibility(); return }
        if overviewPopover?.isShown == true { closeOverview() }
        else { showOverview() }
    }

    func updateOverview() {
        overviewModel.now = Date()
        overviewModel.total = visibleTargets.count
        overviewModel.position = (visibleTargets.firstIndex(of: target) ?? 0) + 1
        // Avoid rebuilding 7x DualWindowSummary + SwiftUI allAccounts diffing during rapid sidebar cell hover!
        if !overviewModel.sidebarMode || dashboardPanel?.isVisible == true || overviewModel.allAccounts.map(\.id) != visibleTargets.map(\.id) {
            let all = visibleTargets.map(overviewAccount(for:))
            overviewModel.allAccounts = all
            overviewModel.accounts = all.filter { $0.id == target.id }
        } else {
            overviewModel.accounts = [overviewAccount(for: target)]
        }
        if let sid = companion?.appearance { overviewModel.sidebarAppearance = sid }
        else if let bar = sidebar { overviewModel.sidebarAppearance = bar.appearance }
        wireOverviewCallbacks()
        if displayMode == .menuBar { resizeOverview() }
        if dashboardPanel?.isVisible == true { resizeDashboard() }
    }

    private func wireOverviewCallbacks() {
        overviewModel.next = { [weak self] in
            guard let self, self.visibleTargets.count > 1 else { return }
            self.next()
        }
        overviewModel.refresh = { [weak self] in self?.manualRefresh() }
        overviewModel.settings = { [weak self] in
            guard let self else { return }
            if self.dashboardPanel?.isVisible == true {
                self.closeDashboard()
                self.openPreferences()
            } else if self.displayMode == .menuBar {
                self.showStatusSettings()
            } else if let bar = self.sidebar {
                bar.showMenu(nil, bar.detailSurface)
            }
        }
        overviewModel.openDashboard = { [weak self] in
            self?.showDashboard()
        }
        overviewModel.selectAccount = { [weak self] id in
            guard let self, let match = self.visibleTargets.first(where: { $0.id == id }) else { return }
            self.target = match
            self.updateOverview()
            self.updateView()
        }
        overviewModel.togglePinWindow = { [weak self] accountID, windowID in
            guard let self else { return }
            self.focusPreferences.togglePin(windowID: windowID, accountID: accountID)
            if !self.demo && !self.testMode { self.focusPreferences.save() }
            self.updateOverview()
            self.updateView()
        }
        overviewModel.toggleHideWindow = { [weak self] accountID, windowID in
            guard let self else { return }
            self.focusPreferences.toggleHidden(windowID: windowID, accountID: accountID)
            if !self.demo && !self.testMode { self.focusPreferences.save() }
            self.updateOverview()
            self.updateView()
        }
    }

    func resizeOverview() {
        let state = states[target] ?? DisplayState()
        let available = quotaStatusItem?.button?.window?.screen?.visibleFrame.height ?? 700
        if overviewModel.showAllOverview && visibleTargets.count > 1 {
            let rec = overviewModel.recommendation
            let h = OverviewLayout.dashboardHeight(
                accountCount: visibleTargets.count,
                hasRecommendation: rec.mostAmple != nil || rec.soonestReset != nil,
                availableHeight: available
            )
            overviewPopover?.contentSize = NSSize(width: OverviewLayout.dashboardWidth, height: h)
        } else {
            let hidden = focusPreferences.hiddenIDs(for: target.id)
            let visibleCount = max(0, (state.snapshot?.windows.count ?? 0) - hidden.count)
            overviewPopover?.contentSize = NSSize(
                width: OverviewLayout.width,
                height: OverviewLayout.height(
                    windowCount: visibleCount,
                    hasNotice: state.error != nil || state.stale,
                    availableHeight: available,
                    hasSecondarySection: !hidden.isEmpty
                )
            )
        }
    }

    func showOverview() {
        guard displayMode == .menuBar, !temporarilyHidden, let button = quotaStatusItem?.button else { return }
        overviewModel.isDashboardPanel = false
        overviewModel.sidebarMode = false
        updateOverview()
        if overviewPopover == nil {
            let popover = NSPopover(); popover.behavior = .transient; popover.delegate = self
            wireOverviewCallbacks()
            popover.contentViewController = NSHostingController(rootView: QuotaOverview(model: overviewModel))
            overviewPopover = popover
        }
        resizeOverview()
        overviewPopover?.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        overviewTimer?.invalidate()
        overviewTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in if self?.overviewPopover?.isShown == true { self?.updateOverview() } }
        }
        overviewTimer?.tolerance = 5
    }

    func closeOverview() {
        overviewTimer?.invalidate(); overviewTimer = nil
        overviewPopover?.close()
    }

    // MARK: - Unified All-in-One AI Quota Dashboard Panel (Hotkey / Double-Click Pet / Sidebar Grid)

    func toggleDashboardPanel() {
        if dashboardPanel?.isVisible == true { closeDashboard() }
        else { showDashboard() }
    }

    func showDashboard() {
        guard !temporarilyHidden, !visibleTargets.isEmpty else { return }
        closeOverview()
        sidebar?.dismiss(animated: false)
        overviewModel.isDashboardPanel = true
        overviewModel.sidebarMode = false
        overviewModel.showAllOverview = visibleTargets.count > 1
        updateOverview()

        if dashboardPanel == nil {
            let dp = LivingFloatingPanel(frame: NSRect(x: 0, y: 0, width: OverviewLayout.dashboardWidth, height: 320), title: L10n.text("AI 额度总览"))
            dp.allowKey = true
            let host = NSHostingView(rootView: QuotaOverview(model: overviewModel).preferredColorScheme(.dark))
            host.wantsLayer = true; host.layer?.cornerRadius = 16; host.layer?.masksToBounds = true
            dp.contentView = host
            dashboardPanel = dp
            dashboardObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: dp, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.closeDashboard() }
            }
        }
        resizeDashboard()
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main ?? NSScreen.screens[0]
        if let dp = dashboardPanel {
            let vis = screen.visibleFrame
            let sz = dp.frame.size
            dp.setFrameOrigin(CGPoint(x: vis.midX - sz.width * 0.5, y: vis.midY - sz.height * 0.5))
            dp.makeKeyAndOrderFront(nil)
            if !testMode { NSApp.activate(ignoringOtherApps: true) }
        }
    }

    func resizeDashboard() {
        guard let dp = dashboardPanel else { return }
        let vis = dp.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        if overviewModel.showAllOverview && visibleTargets.count > 1 {
            let rec = overviewModel.recommendation
            let h = OverviewLayout.dashboardHeight(accountCount: visibleTargets.count, hasRecommendation: rec.mostAmple != nil || rec.soonestReset != nil, availableHeight: vis.height)
            dp.setContentSize(NSSize(width: OverviewLayout.dashboardWidth, height: h))
        } else {
            let state = states[target] ?? DisplayState()
            let hidden = focusPreferences.hiddenIDs(for: target.id)
            let visibleCount = max(0, (state.snapshot?.windows.count ?? 0) - hidden.count)
            let h = OverviewLayout.height(windowCount: visibleCount, hasNotice: state.error != nil || state.stale, availableHeight: vis.height, hasSecondarySection: !hidden.isEmpty)
            dp.setContentSize(NSSize(width: OverviewLayout.width, height: h))
        }
    }

    func closeDashboard() {
        dashboardPanel?.orderOut(nil)
        overviewModel.isDashboardPanel = false
        overviewModel.sidebarMode = (displayMode == .sidebar)
    }

    func popoverWillClose(_ notification: Notification) { overviewTimer?.invalidate(); overviewTimer = nil }
    func popoverDidClose(_ notification: Notification) { overviewTimer?.invalidate(); overviewTimer = nil }

    func showStatusSettings() {
        closeOverview()
        guard let button = quotaStatusItem?.button else { return }
        let menu = makeMenu(); activeMenu = menu
        // A native status-item menu stays anchored even inside the system overflow area.
        quotaStatusItem?.menu = menu
        button.performClick(nil)
        quotaStatusItem?.menu = nil; activeMenu = nil
    }
}

@MainActor extension AppDelegate {
    func sidebarAccounts() -> [OverviewAccount] {
        visibleTargets.map(overviewAccount(for:))
    }

    func updateSidebar() {
        guard displayMode == .sidebar else {
            sidebar?.hide()
            return
        }
        panel?.orderOut(nil)
        guard !temporarilyHidden, !refreshSuspended, !visibleTargets.isEmpty else {
            sidebar?.hide()
            return
        }
        if sidebar == nil {
            let controller = SidebarController(model: overviewModel, persist: !demo && !testMode)
            controller.acceptsInput = !testMode
            controller.onSelect = { [weak self] id in
                guard let self, let selected = self.visibleTargets.first(where: { $0.id == id }) else { return }
                self.target = selected; self.updateOverview()
            }
            controller.onMenu = { [weak self] event, view in
                guard let self else { return }
                let menu = self.makeMenu(); self.activeMenu = menu
                guard let window = view.window else { self.activeMenu = nil; return }
                let screen = window.screen ?? self.sidebar?.panel.screen ?? NSScreen.main
                guard let screen else { self.activeMenu = nil; return }
                let clickY = event.map { window.convertPoint(toScreen: $0.locationInWindow).y } ?? window.frame.maxY - 12
                let anchor = SidebarLayout.menuAnchor(size: menu.size, window: window.frame,
                                                      screen: screen.visibleFrame, clickY: clickY)
                menu.popUp(positioning: nil, at: anchor, in: nil)
                self.activeMenu = nil
            }
            sidebar = controller
        }
        overviewModel.sidebarMode = true
        overviewModel.pin = { [weak self] in self?.sidebar?.togglePin() }
        overviewModel.refresh = { [weak self] in self?.manualRefresh() }
        overviewModel.settings = { [weak self] in
            guard let bar = self?.sidebar else { return }
            bar.showMenu(nil, bar.detailSurface)
        }
        wireOverviewCallbacks()
        if sidebar?.detail.isVisible == true { updateOverview() }
        sidebar?.update(sidebarAccounts(), duration: motionDuration)
    }

    func ensureCompanion() -> LivingCompanionHost {
        if let companion { return companion }
        let host = LivingCompanionHost(persist: !demo && !testMode)
        host.acceptsInput = !testMode
        host.onOpenDashboard = { [weak self] in self?.toggleDashboardPanel() }
        host.onSelectAccount = { [weak self] id in
            guard let self, let selected = self.visibleTargets.first(where: { $0.id == id }) else { return }
            self.target = selected
            if self.displayMode == .sidebar {
                self.sidebar?.select(id, pin: true)
            } else {
                self.showDashboard()
                self.overviewModel.showAllOverview = false
                self.updateOverview()
            }
        }
        host.onReminderRefresh = { [weak self] id in
            guard let self, !self.refreshSuspended, !self.temporarilyHidden,
                  let candidate = self.visibleTargets.first(where: { $0.id == id }) else { return nil }
            let started = self.states[candidate]?.loading == true ? (self.lastAttempt[candidate] ?? Date()) : Date()
            self.refresh(candidate, force: true)
            await self.refreshJobs[candidate.id]?.value
            guard !Task.isCancelled, !self.refreshSuspended, !self.temporarilyHidden,
                  let state = self.states[candidate], ReminderFreshness.accepts(state, since: started) else { return nil }
            return self.overviewAccount(for: candidate)
        }
        host.onMenu = { [weak self] event, view in
            guard let self else { return }
            let menu = self.makeMenu(); self.activeMenu = menu
            guard let window = view.window else { self.activeMenu = nil; return }
            let screen = window.screen ?? self.companion?.panel.screen ?? NSScreen.main
            guard let screen else { self.activeMenu = nil; return }
            let clickY = event.map { window.convertPoint(toScreen: $0.locationInWindow).y } ?? window.frame.maxY - 12
            let anchor = SidebarLayout.menuAnchor(size: menu.size, window: window.frame,
                                                  screen: screen.visibleFrame, clickY: clickY)
            menu.popUp(positioning: nil, at: anchor, in: nil)
            self.activeMenu = nil
        }
        companion = host
        return host
    }

    func updateCompanion() {
        let host = ensureCompanion()
        guard !temporarilyHidden, !refreshSuspended, !visibleTargets.isEmpty else {
            host.hide()
            return
        }
        host.update(sidebarAccounts(), duration: motionDuration, reduceMotion: suppressMotion)
    }
}
