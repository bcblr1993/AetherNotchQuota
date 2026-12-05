import AppKit
import QuartzCore

/// Dedicated lightweight layer-backed view for the decoupled floating desktop companion (`128×128pt`).
final class LivingCompanionSurface: NSView {
    var entered: (() -> Void)?
    var exited: (() -> Void)?
    var mouseDownHandler: ((NSEvent) -> Void)?
    var contextMenuHandler: ((NSEvent, NSView) -> Void)?
    var backingScaleChanged: ((CGFloat) -> Void)?
    var laidOut: (() -> Void)?
    private var tracking: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        laidOut?()
        CATransaction.commit()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if let scale = window?.backingScaleFactor { backingScaleChanged?(scale) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        tracking = NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self)
        addTrackingArea(tracking!)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { entered?() }
    override func mouseExited(with event: NSEvent) { exited?() }
    override func mouseDown(with event: NSEvent) { mouseDownHandler?(event) }
    override func rightMouseDown(with event: NSEvent) { contextMenuHandler?(event, self) }
}

/// Decoupled, mode-independent floating living companion runtime (works alongside Sidebar, MenuBar, or Top Pill).
/// Preserves strict dual-tier discipline: 0 Hz timers / 0 idle wakeups/s at rest, off-main-thread HEIC decoding, capacity-1 GPU cache.
@MainActor final class LivingCompanionHost {
    static let enabledPreferenceKey = "desktopCompanionEnabled"

    let panel: LivingFloatingPanel
    let surface = LivingCompanionSurface(frame: NSRect(origin: .zero, size: DesktopBounds.defaultPetPanelSize))
    let reminder = ThoughtReminder()

    private let livingStage = LivingCompanionStage(spirit: .kitsune, atlas: nil)
    private let livingBrain: LivingCompanionBrain
    private var livingInteraction = CompanionInteractionController()
    private var quotaMoodObserver = LivingQuotaMoodObserver()

    private var frameTimer: Timer?
    private var wakeTimer: Timer?
    private var longPressWork: DispatchWorkItem?
    private var singleTapWork: DispatchWorkItem?
    private var toyPanel: LivingFloatingPanel?
    private var toyView: LivingToyView?
    private var toyDragMonitor: Any?
    private var dragMonitor: Any?
    private var bubblePanel: LivingFloatingPanel?
    private var bubbleDismissWork: DispatchWorkItem?
    private var reminderTask: Task<Void, Never>?
    private var reminderCycle = ReminderCycle()
    private var pendingRecoveryCelebration = false
    private var livingPositionInitialized = false
    private var lastTickUptime: TimeInterval = 0
    private var cachedDesktopBoundsValue: DesktopBounds?
    private var atlasLoadGeneration: UInt64 = 0

    private var dragStart = NSPoint.zero
    private var dragOrigin = NSPoint.zero
    private var dragging = false
    private var pointerInPet = false
    private var suppressMotion = false
    private var motion: TimeInterval = 0.2
    private var accounts: [OverviewAccount] = []
    private var screenID: UInt32?
    private var right = true
    private var docked = true
    private var floatingCenter: NSPoint?

    private(set) var enabled: Bool = false
    private(set) var appearance: SidebarAppearance = .kitsune
    private(set) var roamMode: CompanionRoamMode = .edgeRoam
    private(set) var companionActivitiesEnabled = true
    private(set) var interactiveCompanionEnabled = true
    let persist: Bool
    var acceptsInput = true { didSet { reminder.view.acceptsInput = acceptsInput } }

    var onOpenDashboard: (() -> Void)?
    var onSelectAccount: ((String) -> Void)?
    var onMenu: ((NSEvent?, NSView) -> Void)?
    var onReminderRefresh: ((String) async -> OverviewAccount?)?

    // MARK: - QA Observability (Mirrors v0.2.0 Contract)
    var hasActiveFrameTimer: Bool { frameTimer != nil }
    var hasScheduledWakeTimer: Bool { wakeTimer != nil }
    var hasToyPanel: Bool { toyPanel?.isVisible == true }
    var livingState: CompanionBehaviorState { livingBrain.state }
    var livingAtlasDecodedBytes: Int { LivingCompanionAtlas.decodedBytes }
    var hasCompanionWork: Bool { hasActiveFrameTimer || hasScheduledWakeTimer }
    var hasCompanionCaption: Bool { bubblePanel?.isVisible == true }
    var companionActivity: CompanionActivity? {
        guard enabled && appearance.isCharacter else { return nil }
        switch livingBrain.state {
        case .restingSit, .edgePerched, .quotaFlopped: return nil
        case .curledSleep: return .sleep
        case .walkingFloor, .curiousApproach: return .walk
        case .climbingWall, .edgePeeking: return .look
        case .petting, .bellyUnwind, .pokeReact: return .pet
        case .carriedDangle: return .pickup
        case .landingRecover: return .land
        case .eatingTreat: return .snack
        case .wakeStretch: return .stretch
        case .sniffing: return .greet
        default: return .play
        }
    }

    var canPlayCompanion: Bool {
        enabled && appearance.isCharacter && panel.isVisible && !dragging &&
            motion > 0 && !suppressMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    private var livingMotionAllowed: Bool {
        enabled && appearance.isCharacter && panel.isVisible &&
            !reminder.panel.isVisible && motion > 0 && !suppressMotion &&
            !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    private var canRemind: Bool {
        enabled && appearance.isCharacter && panel.isVisible && !dragging && !pointerInPet
    }

    private var visibleScreen: NSScreen {
        let screens = NSScreen.screens
        let ids = screens.compactMap { $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 }
        let initial = screenID == nil ? screens.first { $0.frame.contains(NSEvent.mouseLocation) }
            .flatMap { $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 } : nil
        let resolved = SidebarLayout.displayID(saved: screenID, available: ids, initial: initial)
        if resolved != screenID {
            screenID = resolved
            cachedDesktopBoundsValue = nil
            if persist { UserDefaults.standard.set(resolved, forKey: "companionScreen") }
        }
        return screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32) == resolved } ?? screens[0]
    }

    private var currentDesktopBounds: DesktopBounds {
        if let cached = cachedDesktopBoundsValue { return cached }
        let bounds = DesktopBounds(visibleFrame: visibleScreen.visibleFrame, petPanelSize: DesktopBounds.defaultPetPanelSize)
        cachedDesktopBoundsValue = bounds
        return bounds
    }

    private func snapOrigin(_ pt: CGPoint, for window: NSWindow) -> CGPoint {
        let s = max(1.0, window.backingScaleFactor)
        return CGPoint(x: (pt.x * s).rounded() / s, y: (pt.y * s).rounded() / s)
    }

    init(persist: Bool) {
        self.persist = persist
        let petPanel = LivingFloatingPanel(
            frame: NSRect(origin: .zero, size: DesktopBounds.defaultPetPanelSize),
            title: L10n.text("桌面灵宠")
        )
        panel = petPanel

        let initialBounds = DesktopBounds(
            visibleFrame: (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? CGRect(x: 0, y: 40, width: 1440, height: 860),
            petPanelSize: DesktopBounds.defaultPetPanelSize
        )
        livingBrain = LivingCompanionBrain(spirit: .kitsune, bounds: initialBounds)

        if persist {
            let d = UserDefaults.standard
            if let explicit = d.object(forKey: Self.enabledPreferenceKey) as? Bool {
                enabled = explicit
            } else {
                // Upgrade migration from v0.2.0: keep desktop companion alive if user was in sidebar with a living spirit
                let oldMode = d.string(forKey: "displayMode")
                let oldStyle = SidebarAppearance.restored(d.string(forKey: SidebarAppearance.preferenceKey))
                enabled = (oldMode == "sidebar" && oldStyle.isCharacter)
            }
            right = d.object(forKey: "sidebarRight") as? Bool ?? true
            docked = d.object(forKey: "sidebarDocked") as? Bool ?? true
            screenID = (d.object(forKey: "companionScreen") as? UInt32) ?? (d.object(forKey: "sidebarScreen") as? UInt32)
            if let x = (d.object(forKey: "companionAnchorX") as? Double) ?? (d.object(forKey: "sidebarAnchorX") as? Double),
               let y = (d.object(forKey: "companionAnchorY") as? Double) ?? (d.object(forKey: "sidebarAnchorY") as? Double) {
                floatingCenter = NSPoint(x: x, y: y)
            }
            companionActivitiesEnabled = d.object(forKey: "sidebarCompanionActivities") as? Bool ?? true
            interactiveCompanionEnabled = d.object(forKey: "sidebarInteractiveCompanion") as? Bool ?? true
            roamMode = CompanionRoamMode.restored(d.string(forKey: CompanionRoamMode.preferenceKey))
            appearance = .restored(d.string(forKey: SidebarAppearance.preferenceKey))
        }
        livingBrain.spirit = appearance.resolvedLivingSpirit
        livingBrain.roamMode = roamMode

        panel.contentView = surface
        surface.layer?.backgroundColor = nil
        surface.layer?.addSublayer(livingStage)
        surface.laidOut = { [weak self] in
            guard let self else { return }
            self.livingStage.syncToContainerBounds(self.surface.bounds, spriteSize: DesktopBounds.defaultSpriteDisplaySize)
        }
        surface.backingScaleChanged = { [weak self] scale in
            self?.livingStage.updateBackingScale(scale)
        }
        surface.entered = { [weak self] in
            guard let self, self.acceptsInput else { return }
            self.pointerInPet = true
            self.reminderTask?.cancel(); self.reminder.hide()
            if self.interactiveCompanionEnabled && self.livingMotionAllowed {
                self.livingBrain.handle(.glanceAt(x: Double(NSEvent.mouseLocation.x)), bounds: self.currentDesktopBounds)
                self.livingStage.apply(self.livingBrain.currentRestingRenderState(bounds: self.currentDesktopBounds))
            }
        }
        surface.exited = { [weak self] in
            guard let self else { return }
            self.pointerInPet = false
            self.syncLivingTimers()
        }
        surface.mouseDownHandler = { [weak self] event in
            if self?.acceptsInput == true { self?.beginLivingPetInteraction(event) }
        }
        surface.contextMenuHandler = { [weak self] event, view in
            guard let self, self.acceptsInput else { return }
            self.pauseLivingForOverlay()
            self.onMenu?(event, view)
            self.syncLivingTimers()
        }

        reminder.view.companion = appearance
        reminder.didDismiss = { [weak self] in
            guard let self else { return }
            if self.pendingRecoveryCelebration {
                self.pendingRecoveryCelebration = false
                if self.livingMotionAllowed && self.companionActivitiesEnabled {
                    self.livingBrain.handle(.reactToQuota(.full), bounds: self.currentDesktopBounds)
                    self.drainLivingEffects()
                }
            }
            self.syncLivingTimers()
        }
        reminder.onClickAccount = { [weak self] id in
            guard let self, self.acceptsInput else { return }
            self.onSelectAccount?(id)
        }
    }

    deinit {
        frameTimer?.invalidate()
        wakeTimer?.invalidate()
        if let dragMonitor { NSEvent.removeMonitor(dragMonitor) }
        if let toyDragMonitor { NSEvent.removeMonitor(toyDragMonitor) }
    }

    // MARK: - Controls & Lifecycle

    func setEnabled(_ value: Bool) {
        guard enabled != value else { return }
        enabled = value
        if persist { UserDefaults.standard.set(value, forKey: Self.enabledPreferenceKey) }
        if !value {
            hide()
        } else if !accounts.isEmpty {
            show()
        }
    }

    func setAppearance(_ value: SidebarAppearance) {
        let resolved = value.resolvedLivingSpirit
        guard appearance != resolved else { return }
        pauseLivingForOverlay()
        reminderTask?.cancel(); reminderTask = nil; reminder.hide()
        appearance = resolved
        livingBrain.spirit = resolved
        reminder.view.companion = resolved
        if enabled && panel.isVisible {
            ensureLivingAtlasLoaded()
            livingStage.apply(livingBrain.currentRestingRenderState(bounds: currentDesktopBounds))
        }
        syncLivingTimers()
        if persist { UserDefaults.standard.set(resolved.rawValue, forKey: SidebarAppearance.preferenceKey) }
    }

    func setRoamMode(_ mode: CompanionRoamMode) {
        roamMode = mode
        livingBrain.roamMode = mode
        if persist { UserDefaults.standard.set(mode.rawValue, forKey: CompanionRoamMode.preferenceKey) }
        if mode == .stayPut {
            livingBrain.forceStopAndRest(bounds: currentDesktopBounds, preserveFlop: true)
            livingStage.apply(livingBrain.currentRestingRenderState(bounds: currentDesktopBounds))
        } else if livingMotionAllowed && companionActivitiesEnabled && !livingBrain.state.isActive {
            livingBrain.triggerAutonomousBurst(bounds: currentDesktopBounds)
            drainLivingEffects()
        }
        syncLivingTimers()
    }

    func toggleInteractiveCompanion() {
        interactiveCompanionEnabled.toggle()
        if !interactiveCompanionEnabled {
            pauseLivingForOverlay()
        }
        syncLivingTimers()
        if persist { UserDefaults.standard.set(interactiveCompanionEnabled, forKey: "sidebarInteractiveCompanion") }
    }

    func toggleCompanionActivities() {
        companionActivitiesEnabled.toggle()
        if !companionActivitiesEnabled {
            invalidateWakeTimer()
            if !livingBrain.state.isActive { invalidateFrameTimer() }
        }
        syncLivingTimers()
        if persist { UserDefaults.standard.set(companionActivitiesEnabled, forKey: "sidebarCompanionActivities") }
    }

    func show() {
        guard enabled, !accounts.isEmpty else { hide(); return }
        initializePositionIfNeeded()
        let bounds = currentDesktopBounds
        livingBrain.body.clamp(to: bounds)
        panel.setFrame(NSRect(origin: snapOrigin(livingBrain.body.origin, for: panel), size: DesktopBounds.defaultPetPanelSize), display: true)
        livingStage.syncToContainerBounds(surface.bounds, spriteSize: DesktopBounds.defaultSpriteDisplaySize)
        livingStage.isHidden = false
        ensureLivingAtlasLoaded()
        livingStage.apply(livingBrain.currentRestingRenderState(bounds: bounds))
        panel.orderFrontRegardless()
        syncReminder()
        syncLivingTimers()
    }

    func hide() {
        pendingRecoveryCelebration = false
        pauseLivingForOverlay()
        reminderTask?.cancel(); reminderTask = nil
        reminder.stop()
        if let dragMonitor { NSEvent.removeMonitor(dragMonitor); self.dragMonitor = nil }
        dragging = false
        pointerInPet = false
        panel.orderOut(nil)
        atlasLoadGeneration &+= 1
        livingStage.detachTextures()
        LivingCompanionAtlas.clearCache()
    }

    func update(_ values: [OverviewAccount], duration: TimeInterval, reduceMotion: Bool = false) {
        motion = duration
        suppressMotion = reduceMotion
        let prevIDs = accounts.map(\.id)
        accounts = values
        if prevIDs != values.map(\.id) { reminder.hide() }
        if duration == 0 || reduceMotion {
            pauseLivingForOverlay()
        }
        guard enabled, !values.isEmpty else {
            hide()
            return
        }
        let becameVisible = !panel.isVisible
        if becameVisible {
            show()
            let now = ProcessInfo.processInfo.systemUptime
            for acc in values {
                _ = quotaMoodObserver.observe(accountID: acc.id, remaining: acc.headlineRemaining, stale: acc.state.stale, hasError: acc.state.error != nil, now: now)
            }
        } else {
            observeCachedQuotaMood(values)
            syncReminder()
            syncLivingTimers()
        }
    }

    func screenChanged() {
        cachedDesktopBoundsValue = nil
        guard enabled && panel.isVisible else { return }
        let bounds = currentDesktopBounds
        livingBrain.body.clamp(to: bounds)
        let snapped = snapOrigin(livingBrain.body.origin, for: panel)
        if panel.frame.origin != snapped { panel.setFrameOrigin(snapped) }
        if livingBrain.body.y > bounds.floorY + 2 && livingBrain.body.surface == .floor {
            livingBrain.body.surface = .air
            livingBrain.handle(.released(velocity: .zero, nearWall: 0), bounds: bounds)
        }
        syncLivingTimers()
    }

    func place(at point: NSPoint, screen: NSScreen) {
        pauseLivingForOverlay()
        screenID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32
        cachedDesktopBoundsValue = nil
        let vis = screen.visibleFrame
        right = point.x >= vis.midX
        docked = SidebarLayout.shouldDock(center: point, screen: vis)
        floatingCenter = NSPoint(x: min(1, max(0, (point.x - vis.minX) / max(1, vis.width))),
                                 y: min(1, max(0, (point.y - vis.minY) / max(1, vis.height))))
        let bounds = DesktopBounds(visibleFrame: vis, petPanelSize: DesktopBounds.defaultPetPanelSize)
        livingPositionInitialized = true
        let origin = bounds.origin(forFootCenter: point)
        livingBrain.body.x = Double(origin.x)
        livingBrain.body.y = Double(origin.y)
        if docked {
            livingBrain.body.x = right ? bounds.maxX : bounds.minX
            livingBrain.body.surface = right ? .rightWall : .leftWall
        } else {
            livingBrain.body.surface = livingBrain.body.y <= bounds.floorY + 1 ? .floor : .air
        }
        livingBrain.forceStopAndRest(bounds: bounds)
        if enabled && !accounts.isEmpty { show() }
        if persist {
            let d = UserDefaults.standard
            d.set(screenID, forKey: "companionScreen")
            d.set(floatingCenter?.x, forKey: "companionAnchorX")
            d.set(floatingCenter?.y, forKey: "companionAnchorY")
        }
    }

    // MARK: - Actions & Mood Triggers

    func throwToy(_ kind: LivingCompanionToyKind) {
        guard canPlayCompanion else { return }
        ensureLivingAtlasLoaded()
        let vis = currentDesktopBounds.visibleFrame
        let petX = panel.frame.midX
        let throwRight = petX < vis.midX
        let spawnX = throwRight ? min(vis.maxX - 90, petX + 180) : max(vis.minX + 90, petX - 180)
        let spawnY = vis.minY + (kind == .orb ? 210 : 160)
        let vx: CGFloat = throwRight ? 260 : -260
        let vy: CGFloat = kind == .orb ? 240 : 120
        livingBrain.handle(.spawnToy(kind: kind, at: CGPoint(x: spawnX, y: spawnY), velocity: CGVector(dx: vx, dy: vy)), bounds: currentDesktopBounds)
        drainLivingEffects()
        syncLivingTimers()
    }

    func triggerClimbAndPeek() {
        guard canPlayCompanion else { return }
        ensureLivingAtlasLoaded()
        livingBrain.triggerClimbAndPeek(bounds: currentDesktopBounds)
        drainLivingEffects(); syncLivingTimers()
    }

    func triggerEdgePeek() {
        guard canPlayCompanion else { return }
        ensureLivingAtlasLoaded()
        livingBrain.triggerEdgePeekABoo(bounds: currentDesktopBounds)
        drainLivingEffects(); syncLivingTimers()
    }

    func triggerNapNow() {
        guard enabled && appearance.isCharacter && panel.isVisible else { return }
        ensureLivingAtlasLoaded()
        livingBrain.triggerNapNow(bounds: currentDesktopBounds)
        drainLivingEffects(); syncLivingTimers()
    }

    func triggerRecall() {
        guard canPlayCompanion else { return }
        ensureLivingAtlasLoaded()
        livingBrain.triggerRecall(near: Double(NSEvent.mouseLocation.x), bounds: currentDesktopBounds)
        drainLivingEffects(); syncLivingTimers()
    }

    func triggerQuotaMood(_ mood: LivingQuotaMood) {
        guard enabled && appearance.isCharacter && panel.isVisible else { return }
        ensureLivingAtlasLoaded()
        livingBrain.handle(.reactToQuota(mood), bounds: currentDesktopBounds)
        drainLivingEffects(); syncLivingTimers()
    }

    func handleSystemWake() {
        guard livingMotionAllowed && companionActivitiesEnabled && roamMode != .stayPut else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.livingMotionAllowed, self.companionActivitiesEnabled, !self.livingBrain.state.isActive else { return }
            self.livingBrain.triggerWakeStretch(bounds: self.currentDesktopBounds)
            self.drainLivingEffects(); self.syncLivingTimers()
        }
    }

    func interactWithCompanion(clickCount: Int = 1, at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard enabled && interactiveCompanionEnabled && panel.isVisible else { return }
        if clickCount >= 2 {
            pauseLivingForOverlay()
            onOpenDashboard?()
        } else if canPlayCompanion {
            ensureLivingAtlasLoaded()
            let cmd = livingInteraction.confirmSingleTap(at: Double(panel.frame.midX), now: time)
            if cmd != .none {
                livingBrain.handle(cmd, bounds: currentDesktopBounds)
                drainLivingEffects(); syncLivingTimers()
            }
        }
    }

    func showQuotaRecovery(accountID: String, windows: [String], style: RecoveryStyle? = nil) {
        guard canRemind, let account = accounts.first(where: { $0.id == accountID }), !windows.isEmpty else { return }
        pauseLivingForOverlay()
        reminderTask?.cancel(); reminderTask = nil
        pendingRecoveryCelebration = true
        let chosen = style ?? RecoveryStyle.allCases.randomElement()!
        reminder.showRecovery(account: account, windows: windows, style: chosen,
                              anchor: panel.frame, screen: visibleScreen.visibleFrame, animated: motion > 0)
    }

    func showThoughtReminder() {
        guard canRemind, reminderTask == nil, !reminder.panel.isVisible else { return }
        let ids = accounts.map(\.id)
        reminderTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.reminderTask = nil }
            for _ in ids {
                guard !Task.isCancelled, self.canRemind, let id = self.reminderCycle.next(in: ids) else { return }
                guard let account = await self.onReminderRefresh?(id) else { continue }
                guard !Task.isCancelled, self.canRemind, self.accounts.contains(where: { $0.id == id }) else { return }
                self.pauseLivingForOverlay()
                self.reminder.showNext(accounts: [account], anchor: self.panel.frame,
                                       screen: self.visibleScreen.visibleFrame, animated: self.motion > 0)
                return
            }
        }
    }

    // MARK: - Internal Engine (Atlas, Dual-Tier Timers, Physics, Toys, Bubbles)

    private func initializePositionIfNeeded() {
        guard !livingPositionInitialized else { return }
        livingPositionInitialized = true
        let bounds = currentDesktopBounds
        if !docked, let anchor = floatingCenter {
            let screen = bounds.visibleFrame
            let pt = CGPoint(x: screen.minX + anchor.x * screen.width, y: screen.minY + anchor.y * screen.height)
            let origin = bounds.origin(forFootCenter: pt)
            livingBrain.body.x = Double(origin.x)
            livingBrain.body.y = roamMode == .stayPut ? Double(origin.y) : bounds.floorY
            livingBrain.body.surface = livingBrain.body.y <= bounds.floorY + 1 ? .floor : .air
        } else {
            livingBrain.body.x = right ? bounds.maxX - 36 : bounds.minX + 36
            livingBrain.body.y = bounds.floorY
            livingBrain.body.surface = .floor
            livingBrain.body.facing = right ? .left : .right
        }
        livingBrain.body.clamp(to: bounds)
    }

    private func ensureLivingAtlasLoaded() {
        guard enabled && appearance.isCharacter else { return }
        let spirit = appearance.resolvedLivingSpirit
        if livingStage.atlas?.spirit == spirit && livingStage.spriteLayer.contents != nil { return }
        if let cached = LivingCompanionAtlas.cached(for: spirit) {
            livingStage.configure(spirit: spirit, atlas: cached)
            livingStage.updateBackingScale(panel.backingScaleFactor)
            return
        }
        if livingStage.spirit != spirit || livingStage.atlas != nil {
            livingStage.configure(spirit: spirit, atlas: nil)
        }
        atlasLoadGeneration &+= 1
        let gen = atlasLoadGeneration
        LivingCompanionAtlas.decodeOffMain(for: spirit) { [weak self] loaded in
            guard let loaded else { return }
            Task { @MainActor [weak self] in
                guard let self,
                      self.atlasLoadGeneration == gen,
                      self.enabled,
                      self.appearance.resolvedLivingSpirit == spirit,
                      self.panel.isVisible else { return }
                self.livingStage.configure(spirit: spirit, atlas: loaded)
                self.livingStage.updateBackingScale(self.panel.backingScaleFactor)
                if !self.livingBrain.state.isActive {
                    self.livingStage.apply(self.livingBrain.currentRestingRenderState(bounds: self.currentDesktopBounds))
                }
            }
        }
    }

    private func syncReminder() {
        if enabled && appearance.isCharacter && panel.isVisible && persist {
            reminder.tick = { [weak self] in self?.showThoughtReminder() }
            reminder.start()
        } else {
            reminder.stop()
        }
    }

    private func observeCachedQuotaMood(_ values: [OverviewAccount]) {
        let now = ProcessInfo.processInfo.systemUptime
        var triggered: LivingQuotaMood?
        for acc in values {
            if let mood = quotaMoodObserver.observe(
                accountID: acc.id,
                remaining: acc.headlineRemaining,
                stale: acc.state.stale,
                hasError: acc.state.error != nil,
                now: now
            ) {
                if triggered == nil || mood == .zero { triggered = mood }
            }
        }
        if let first = values.first {
            if first.state.stale || first.state.error != nil || first.headlineRemaining == nil {
                livingBrain.quotaMood = .unknown
            } else if let rem = first.headlineRemaining {
                if rem == 0 { livingBrain.quotaMood = .zero }
                else if rem <= 20 { livingBrain.quotaMood = .low }
                else if rem >= 80 { livingBrain.quotaMood = .full }
                else { livingBrain.quotaMood = .normal }
            }
        }
        if let mood = triggered, livingMotionAllowed, companionActivitiesEnabled, livingInteraction.pointerPhase == .idle {
            livingBrain.handle(.reactToQuota(mood), bounds: currentDesktopBounds)
            drainLivingEffects()
        }
    }

    func syncLivingTimers() {
        guard livingMotionAllowed else {
            invalidateFrameTimer(); invalidateWakeTimer(); return
        }
        let pointerHeldActive: Bool
        switch livingInteraction.pointerPhase {
        case .dragging, .petting: pointerHeldActive = true
        default: pointerHeldActive = false
        }
        let needsBurst = livingBrain.state.isActive || livingBrain.toy != nil || !livingBrain.particles.isEmpty || pointerHeldActive
        if needsBurst {
            invalidateWakeTimer()
            ensureLivingAtlasLoaded()
            if frameTimer == nil {
                lastTickUptime = ProcessInfo.processInfo.systemUptime
                let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.stepLivingFrame() }
                }
                timer.tolerance = 0.004
                RunLoop.main.add(timer, forMode: .common)
                frameTimer = timer
            }
        } else {
            invalidateFrameTimer()
            ensureLivingAtlasLoaded()
            livingStage.apply(livingBrain.currentRestingRenderState(bounds: currentDesktopBounds))
            scheduleNextLivingWakeupIfNeeded()
        }
    }

    private func invalidateFrameTimer() { frameTimer?.invalidate(); frameTimer = nil }
    private func invalidateWakeTimer() { wakeTimer?.invalidate(); wakeTimer = nil }

    private func scheduleNextLivingWakeupIfNeeded() {
        guard livingMotionAllowed, companionActivitiesEnabled, roamMode != .stayPut else {
            invalidateWakeTimer(); return
        }
        if case .quotaFlopped = livingBrain.state { invalidateWakeTimer(); return }
        guard wakeTimer == nil else { return }
        let delay: TimeInterval = (roamMode == .followCursor) ? 2.5 : (interactiveCompanionEnabled ? Double.random(in: 20.0...38.0) : Double.random(in: 35.0...65.0))
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.wakeTimer = nil
                guard self.livingMotionAllowed, self.companionActivitiesEnabled else { return }
                if self.roamMode == .followCursor {
                    self.livingBrain.followCursorIfNeeded(cursorPt: NSEvent.mouseLocation, bounds: self.currentDesktopBounds)
                    self.syncLivingTimers()
                } else {
                    self.livingBrain.triggerAutonomousBurst(bounds: self.currentDesktopBounds)
                    self.drainLivingEffects(); self.syncLivingTimers()
                }
            }
        }
        timer.tolerance = min(2.0, delay * 0.10)
        RunLoop.main.add(timer, forMode: .common)
        wakeTimer = timer
    }

    private func stepLivingFrame() {
        guard livingMotionAllowed else { syncLivingTimers(); return }
        let now = ProcessInfo.processInfo.systemUptime
        let dt = min(0.05, max(0.004, now - lastTickUptime))
        lastTickUptime = now
        let bounds = currentDesktopBounds

        if interactiveCompanionEnabled {
            if livingInteraction.pointerPhase == .idle {
                let cursorCmd = livingInteraction.sampleCursor(
                    screenPoint: NSEvent.mouseLocation,
                    petFootCenter: livingBrain.body.footCenter(panelSize: bounds.petPanelSize),
                    floorY: Double(bounds.visibleFrame.minY),
                    roamMode: roamMode,
                    now: now
                )
                if cursorCmd != .none { livingBrain.handle(cursorCmd, bounds: bounds) }
                else if roamMode == .followCursor { livingBrain.followCursorIfNeeded(cursorPt: NSEvent.mouseLocation, bounds: bounds) }
            } else {
                let holdCmd = livingInteraction.tickHold(now: now)
                if holdCmd != .none { livingBrain.handle(holdCmd, bounds: bounds) }
            }
        }

        let renderState = livingBrain.step(dt: dt, bounds: bounds)
        livingStage.apply(renderState)
        let snapped = snapOrigin(livingBrain.body.origin, for: panel)
        if panel.frame.origin != snapped {
            panel.setFrameOrigin(snapped)
            repositionBubbleIfVisible()
        }
        syncToyPanel()
        drainLivingEffects()

        let pointerHeldActive: Bool
        switch livingInteraction.pointerPhase {
        case .dragging, .petting: pointerHeldActive = true
        default: pointerHeldActive = false
        }
        if !livingBrain.state.isActive && livingBrain.toy == nil && livingBrain.particles.isEmpty && !pointerHeldActive {
            syncLivingTimers()
        }
    }

    private func drainLivingEffects() {
        for effect in livingBrain.drainSideEffects() {
            switch effect {
            case .bubble(let text, let duration): showBubble(text, duration: duration)
            case .haptic(let pattern): NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .default)
            case .toySpawned(let kind): ensureToyPanel(kind: kind)
            case .toyDismissed: dismissToyPanel()
            }
        }
    }

    private func pauseLivingForOverlay() {
        longPressWork?.cancel(); longPressWork = nil
        singleTapWork?.cancel(); singleTapWork = nil
        livingInteraction.cancelAll()
        invalidateFrameTimer(); invalidateWakeTimer()
        dismissToyPanel(); hideBubble()
        livingBrain.forceStopAndRest(bounds: currentDesktopBounds, preserveFlop: true)
        if enabled && panel.isVisible {
            livingStage.apply(livingBrain.currentRestingRenderState(bounds: currentDesktopBounds))
        }
    }

    // MARK: - Ephemeral Toy & Speech Bubble

    private func ensureToyPanel(kind: LivingCompanionToyKind) {
        guard let img = LivingCompanionAtlas.toyImage(for: kind) else { return }
        if let tv = toyView, let tp = toyPanel, let toy = livingBrain.toy {
            tv.update(image: img, rotation: toy.rotation, opacity: 1.0)
            let snapped = snapOrigin(toy.panelOrigin, for: tp)
            if tp.frame.origin != snapped { tp.setFrameOrigin(snapped) }
            tp.orderFrontRegardless()
            return
        }
        let view = LivingToyView(image: img)
        view.onMouseDown = { [weak self] _ in self?.handleToyMouseDown() }
        let origin = livingBrain.toy?.panelOrigin ?? CGPoint(x: panel.frame.midX, y: panel.frame.midY + 60)
        let tp = LivingFloatingPanel(
            frame: CGRect(origin: origin, size: CGSize(width: CompanionToyBody.panelSize, height: CompanionToyBody.panelSize)),
            title: "AetherNotchQuota Toy"
        )
        tp.contentView = view; tp.orderFrontRegardless()
        toyView = view; toyPanel = tp
    }

    private func syncToyPanel() {
        guard let toy = livingBrain.toy else {
            if toyPanel != nil { dismissToyPanel() }
            return
        }
        if toyPanel == nil { ensureToyPanel(kind: toy.kind) }
        guard let img = LivingCompanionAtlas.toyImage(for: toy.kind) else { return }
        let alpha = toy.fadingOut ? max(0, 1.0 - toy.fadeProgress) : 1.0
        toyView?.update(image: img, rotation: toy.rotation, opacity: alpha)
        if let tp = toyPanel {
            let snapped = snapOrigin(toy.panelOrigin, for: tp)
            if tp.frame.origin != snapped { tp.setFrameOrigin(snapped) }
        }
    }

    private func dismissToyPanel() {
        if let m = toyDragMonitor { NSEvent.removeMonitor(m); toyDragMonitor = nil }
        toyPanel?.orderOut(nil); toyPanel = nil; toyView = nil
        LivingCompanionAtlas.releaseToys()
    }

    private func handleToyMouseDown() {
        guard var t = livingBrain.toy else { return }
        t.heldByUser = true; t.carriedByPet = false; t.fadingOut = false; t.fadeProgress = 0; t.roundsPlayed = 0
        livingBrain.toy = t
        var tracker = LivingDragVelocityTracker()
        tracker.reset(at: NSEvent.mouseLocation, time: ProcessInfo.processInfo.systemUptime)
        if let m = toyDragMonitor { NSEvent.removeMonitor(m) }
        toyDragMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] next in
            guard let self else { return next }
            let pt = NSEvent.mouseLocation; let now = ProcessInfo.processInfo.systemUptime
            tracker.push(pt, time: now)
            if next.type == .leftMouseDragged {
                if var toy = self.livingBrain.toy {
                    toy.x = Double(pt.x); toy.y = Double(pt.y); self.livingBrain.toy = toy
                    if let tp = self.toyPanel {
                        let snapped = self.snapOrigin(toy.panelOrigin, for: tp)
                        if tp.frame.origin != snapped { tp.setFrameOrigin(snapped) }
                    }
                }
            } else if next.type == .leftMouseUp {
                if let m = self.toyDragMonitor { NSEvent.removeMonitor(m); self.toyDragMonitor = nil }
                let vel = tracker.velocity(maxSpeed: 900)
                if var toy = self.livingBrain.toy {
                    toy.heldByUser = false; toy.vx = Double(vel.dx); toy.vy = max(120, Double(vel.dy))
                    self.livingBrain.toy = toy
                    self.livingBrain.handle(.spawnToy(kind: toy.kind, at: pt, velocity: CGVector(dx: toy.vx, dy: toy.vy)), bounds: self.currentDesktopBounds)
                    self.drainLivingEffects(); self.syncLivingTimers()
                }
            }
            return nil
        }
    }

    private func showBubble(_ text: String, duration: Double = 2.5) {
        guard enabled && panel.isVisible && !reminder.panel.isVisible else { return }
        bubbleDismissWork?.cancel(); bubbleDismissWork = nil
        let bp = bubblePanel ?? LivingFloatingPanel(frame: .zero, title: L10n.text("额度思考泡泡"), ignoresMouse: true)
        bubblePanel = bp
        let lbl = NSTextField(labelWithString: text)
        lbl.font = .systemFont(ofSize: 11.5, weight: .medium)
        lbl.textColor = NSColor(srgbRed: 0.22, green: 0.19, blue: 0.27, alpha: 1); lbl.sizeToFit()
        let pillW = ceil(lbl.frame.width) + 22; let pillH: CGFloat = 28; let totalH = pillH + 7
        let root = NSView(frame: CGRect(x: 0, y: 0, width: pillW, height: totalH)); root.wantsLayer = true
        let accent = appearance.accent; let fill = accent.blended(withFraction: 0.90, of: .white) ?? .white
        let border = accent.withAlphaComponent(0.38).cgColor
        let card = CALayer(); card.frame = CGRect(x: 0, y: 7, width: pillW, height: pillH)
        card.backgroundColor = fill.withAlphaComponent(0.96).cgColor; card.cornerRadius = pillH * 0.5
        card.borderColor = border; card.borderWidth = 1.0; root.layer?.addSublayer(card)
        let dot = CALayer(); dot.frame = CGRect(x: pillW * 0.5 - 2.5, y: 1, width: 5, height: 5)
        dot.cornerRadius = 2.5; dot.backgroundColor = fill.withAlphaComponent(0.96).cgColor
        dot.borderColor = border; dot.borderWidth = 0.8; root.layer?.addSublayer(dot)
        lbl.frame.origin = CGPoint(x: 11, y: 7 + (pillH - lbl.frame.height) * 0.5); root.addSubview(lbl)
        bp.contentView = root; bp.setContentSize(root.frame.size)
        repositionBubbleIfVisible(); bp.alphaValue = 1; bp.orderFrontRegardless()
        if motion > 0 {
            let fadeIn = CABasicAnimation(keyPath: "opacity"); fadeIn.fromValue = 0; fadeIn.toValue = 1; fadeIn.duration = 0.16
            root.layer?.add(fadeIn, forKey: "in")
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self, let p = self.bubblePanel else { return }
            self.bubbleDismissWork = nil
            guard self.motion > 0 else { p.orderOut(nil); return }
            NSAnimationContext.runAnimationGroup({ ctx in ctx.duration = 0.18; p.animator().alphaValue = 0 },
                completionHandler: { [weak p] in Task { @MainActor in p?.orderOut(nil) } })
        }
        bubbleDismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    private func repositionBubbleIfVisible() {
        guard let bp = bubblePanel else { return }
        let vis = currentDesktopBounds.visibleFrame; let anchor = panel.frame; let sz = bp.frame.size
        let aboveY = anchor.maxY - 6
        let y = (aboveY + sz.height <= vis.maxY - 6) ? aboveY : max(vis.minY + 6, anchor.minY - sz.height - 2)
        let x = min(vis.maxX - sz.width - 8, max(vis.minX + 8, anchor.midX - sz.width * 0.5))
        let snapped = snapOrigin(CGPoint(x: x, y: y), for: bp)
        if bp.frame.origin != snapped { bp.setFrameOrigin(snapped) }
    }

    private func hideBubble() {
        bubbleDismissWork?.cancel(); bubbleDismissWork = nil
        bubblePanel?.orderOut(nil); bubblePanel?.alphaValue = 1
    }

    // MARK: - Pointer Handling

    private func beginLivingPetInteraction(_ event: NSEvent) {
        reminderTask?.cancel(); reminder.hide()
        longPressWork?.cancel(); longPressWork = nil
        singleTapWork?.cancel(); singleTapWork = nil
        guard !dragging else { return }

        let now = ProcessInfo.processInfo.systemUptime
        let startScreenPt = NSEvent.mouseLocation; let startOrigin = panel.frame.origin
        dragStart = startScreenPt; dragOrigin = startOrigin
        livingInteraction.pointerDown(screenPoint: startScreenPt, now: now)
        if motion > 0 { livingBrain.body.impulseSquash(-1.8); syncLivingTimers() }

        let clickCount = event.clickCount
        let optionHeld = event.modifierFlags.contains(.option)
        if clickCount == 1 && !optionHeld && motion > 0 {
            let lpWork = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.longPressWork = nil
                let cmd = self.livingInteraction.triggerLongPressLock(now: ProcessInfo.processInfo.systemUptime)
                if cmd != .none { self.livingBrain.handle(cmd, bounds: self.currentDesktopBounds); self.drainLivingEffects(); self.syncLivingTimers() }
            }
            longPressWork = lpWork
            DispatchQueue.main.asyncAfter(deadline: .now() + LivingInteractionConfig.longPressThreshold, execute: lpWork)
        }

        if let dragMonitor { NSEvent.removeMonitor(dragMonitor) }
        dragMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] next in
            guard let self else { return next }
            let pt = NSEvent.mouseLocation; let t = ProcessInfo.processInfo.systemUptime
            if next.type == .leftMouseDragged {
                let cmd = self.livingInteraction.pointerDragged(screenPoint: pt, now: t)
                if case .grabbed = cmd { self.longPressWork?.cancel(); self.longPressWork = nil; self.dragging = true }
                if self.livingInteraction.pointerPhase == .dragging {
                    let dx = pt.x - startScreenPt.x; let dy = pt.y - startScreenPt.y
                    let newOrigin = CGPoint(x: startOrigin.x + dx, y: startOrigin.y + dy)
                    self.livingBrain.body.x = Double(newOrigin.x); self.livingBrain.body.y = Double(newOrigin.y)
                    self.panel.setFrameOrigin(newOrigin); self.repositionBubbleIfVisible()
                    if let hoveredScreen = NSScreen.screens.first(where: { $0.frame.contains(pt) }),
                       let sid = hoveredScreen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32,
                       self.screenID != sid {
                        self.screenID = sid; self.cachedDesktopBoundsValue = nil
                        if self.persist { UserDefaults.standard.set(sid, forKey: "companionScreen") }
                    }
                }
                if cmd != .none { self.livingBrain.handle(cmd, bounds: self.currentDesktopBounds); self.drainLivingEffects(); self.syncLivingTimers() }
            } else if next.type == .leftMouseUp {
                self.longPressWork?.cancel(); self.longPressWork = nil
                if let m = self.dragMonitor { NSEvent.removeMonitor(m); self.dragMonitor = nil }
                self.dragging = false
                let (immediate, shouldScheduleTap) = self.livingInteraction.pointerUp(
                    screenPoint: pt, clickCount: clickCount, optionHeld: optionHeld,
                    bounds: self.currentDesktopBounds, petOrigin: self.panel.frame.origin, now: t
                )
                if immediate == .expandQuotaStrip {
                    self.pauseLivingForOverlay()
                    self.onOpenDashboard?()
                } else if immediate != .none {
                    if self.motion > 0 {
                        self.livingBrain.handle(immediate, bounds: self.currentDesktopBounds)
                        self.drainLivingEffects(); self.syncLivingTimers()
                    } else {
                        self.livingBrain.body.clamp(to: self.currentDesktopBounds)
                        self.panel.setFrameOrigin(self.livingBrain.body.origin)
                    }
                    self.persistAnchor()
                } else if shouldScheduleTap {
                    let tapX = Double(pt.x)
                    let work = DispatchWorkItem { [weak self] in
                        guard let self else { return }
                        self.singleTapWork = nil; guard self.motion > 0 else { return }
                        let tapCmd = self.livingInteraction.confirmSingleTap(at: tapX, now: ProcessInfo.processInfo.systemUptime)
                        if tapCmd != .none { self.livingBrain.handle(tapCmd, bounds: self.currentDesktopBounds); self.drainLivingEffects(); self.syncLivingTimers() }
                    }
                    self.singleTapWork = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + LivingInteractionConfig.doubleClickDisambig, execute: work)
                }
            }
            return nil
        }
    }

    private func persistAnchor() {
        let vis = visibleScreen.visibleFrame
        let center = livingBrain.body.center(panelSize: DesktopBounds.defaultPetPanelSize)
        right = center.x >= vis.midX
        docked = SidebarLayout.shouldDock(center: center, screen: vis)
        floatingCenter = NSPoint(x: min(1, max(0, (center.x - vis.minX) / max(1, vis.width))),
                                 y: min(1, max(0, (center.y - vis.minY) / max(1, vis.height))))
        if persist {
            let d = UserDefaults.standard
            d.set(screenID, forKey: "companionScreen")
            d.set(floatingCenter?.x, forKey: "companionAnchorX")
            d.set(floatingCenter?.y, forKey: "companionAnchorY")
        }
    }
}
