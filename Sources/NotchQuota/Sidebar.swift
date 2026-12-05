import AppKit
import SwiftUI
import QuartzCore

/// Geometry is independent of mouse tracking and quota fetching.
enum SidebarLayout {
    // Once bound, focus/pointer changes must never choose a different display.
    static func displayID(saved: UInt32?, available: [UInt32], initial: UInt32?) -> UInt32? {
        if let saved, available.contains(saved) { return saved }
        if saved == nil, let initial, available.contains(initial) { return initial }
        return available.first
    }
    static let width: CGFloat = 52
    static let rowHeight: CGFloat = 54
    static let inset: CGFloat = 0
    static func frame(count: Int, screen: NSRect, right: Bool, fraction: Double) -> NSRect {
        let height = min(max(40, screen.height - 24), CGFloat(count) * rowHeight + 20)
        let y = screen.minY + 12 + max(0, screen.height - height - 24) * CGFloat(min(1, max(0, fraction)))
        return NSRect(x: right ? screen.maxX - width - inset : screen.minX + inset, y: y, width: width, height: height)
    }
    static func floatingFrame(count: Int, screen: NSRect, xFraction: Double, yFraction: Double) -> NSRect {
        var result = frame(count: count, screen: screen, right: false, fraction: yFraction)
        result.origin.x = screen.minX + 10 + max(0, screen.width - width - 20) * CGFloat(min(1, max(0, xFraction)))
        return result
    }
    static func floatingFrame(count: Int, screen: NSRect, center: NSPoint) -> NSRect {
        var result = frame(count: count, screen: screen, right: false, fraction: 0.5)
        result.origin.x = min(screen.maxX - result.width, max(screen.minX, center.x - result.width / 2))
        result.origin.y = min(screen.maxY - result.height, max(screen.minY, center.y - result.height / 2))
        return result
    }
    /// Smartly expands the vertical quota strip right next to the roaming companion's
    /// current screen position, always clamped cleanly inside `screen` (never clipped at Dock/corners).
    static func smartExpandedFrame(near petFrame: NSRect, count: Int, screen: NSRect) -> (frame: NSRect, right: Bool) {
        let height = min(max(40, screen.height - 24), CGFloat(count) * rowHeight + 20)
        let isRightHalf = petFrame.midX >= screen.midX
        let desiredX: CGFloat
        if petFrame.maxX >= screen.maxX - 12 {
            desiredX = screen.maxX - width
        } else if petFrame.minX <= screen.minX + 12 {
            desiredX = screen.minX
        } else {
            desiredX = petFrame.midX - width / 2
        }
        let x = min(screen.maxX - width, max(screen.minX, desiredX))
        let desiredY = petFrame.midY - height / 2
        let y = min(screen.maxY - height - 12, max(screen.minY + 12, desiredY))
        return (NSRect(x: x, y: y, width: width, height: height), isRightHalf)
    }
    static func shouldDock(center: NSPoint, screen: NSRect) -> Bool {
        min(abs(center.x - screen.minX), abs(center.x - screen.maxX)) <= 52
    }
    static func collapsedFrame(expanded: NSRect, screen: NSRect, docked: Bool, right: Bool, peeking: Bool = false, scale: CGFloat = 1, halfHidden: Bool = false, gesturePadding: CGFloat = 0) -> NSRect {
        let padding = docked ? 0 : gesturePadding
        let width: CGFloat = (docked && halfHidden ? 22 : 40) * scale + 2 * padding
        let height: CGFloat = 40 * scale + 2 * padding
        return NSRect(x: docked ? (right ? screen.maxX - width : screen.minX) : min(screen.maxX - width, max(screen.minX, expanded.midX - width / 2)),
                      y: min(screen.maxY - height, max(screen.minY, expanded.midY - height / 2)), width: width, height: height)
    }
    /// Native popup menus use screen coordinates. Keep their root on the inside
    /// of the source window rather than trusting a context click at the display edge.
    static func menuAnchor(size: NSSize, window: NSRect, screen: NSRect, clickY: CGFloat) -> NSPoint {
        let inset: CGFloat = 8
        let desiredX = window.midX >= screen.midX ? window.minX - size.width - inset : window.maxX + inset
        let x = min(max(screen.minX + inset, desiredX), max(screen.minX + inset, screen.maxX - size.width - inset))
        let y = min(max(screen.minY + size.height + inset, clickY), screen.maxY - inset)
        return NSPoint(x: x, y: y)
    }
    static func detailFrame(bar: NSRect, rowY: CGFloat, size: NSSize, screen: NSRect, right: Bool) -> NSRect {
        let width = min(size.width, screen.width - 24), height = min(size.height, screen.height - 24)
        let x = right ? bar.minX - width - 8 : bar.maxX + 8
        return NSRect(x: min(max(screen.minX + 8, x), screen.maxX - width - 8),
                      y: min(max(screen.minY + 8, rowY - height / 2), screen.maxY - height - 8), width: width, height: height)
    }
}

/// Non-activating panel that never steals focus while roaming as a desktop companion.
final class LivingFloatingPanel: NSPanel {
    var allowKey = false
    override var canBecomeKey: Bool { allowKey }
    override var canBecomeMain: Bool { false }

    init(frame: NSRect, title: String, ignoresMouse: Bool = false) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        self.title = title
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        level = .floating
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        ignoresMouseEvents = ignoresMouse
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        appearance = NSAppearance(named: .darkAqua)
    }
}

/// Ephemeral interactive toy view (48×48pt); user can catch and re-throw the orb/treat.
final class LivingToyView: NSView {
    let iconLayer = CALayer()
    var onMouseDown: ((NSEvent) -> Void)?
    private var lastImage: CGImage?
    private var lastRotation: Double = .nan
    private var lastOpacity: Double = .nan

    init(image: CGImage) {
        super.init(frame: CGRect(x: 0, y: 0, width: CompanionToyBody.panelSize, height: CompanionToyBody.panelSize))
        wantsLayer = true
        lastImage = image
        iconLayer.bounds = CGRect(x: 0, y: 0, width: 38, height: 38)
        iconLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        iconLayer.contents = image
        iconLayer.contentsGravity = .resizeAspect
        iconLayer.minificationFilter = .trilinear
        iconLayer.actions = ["transform": NSNull(), "opacity": NSNull(), "contents": NSNull()]
        layer?.addSublayer(iconLayer)
    }

    required init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onMouseDown?(event) }

    func update(image: CGImage, rotation: Double, opacity: Double) {
        if lastImage === image,
           abs(rotation - lastRotation) < 0.0005,
           abs(opacity - lastOpacity) < 0.001 {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if lastImage !== image {
            iconLayer.contents = image
            lastImage = image
        }
        if abs(rotation - lastRotation) >= 0.0005 {
            iconLayer.transform = CATransform3DMakeRotation(CGFloat(rotation), 0, 0, 1)
            lastRotation = rotation
        }
        if abs(opacity - lastOpacity) >= 0.001 {
            iconLayer.opacity = Float(opacity)
            lastOpacity = opacity
        }
        CATransaction.commit()
    }
}

/// Layer-backed cell: values only update when changed; tracking uses enter/exit events, never polling.
final class SidebarCell: NSView {
    let id: String
    let halo = CAGradientLayer()
    let artwork = CALayer(), icon = CALayer(), number = CATextLayer()
    private let tile = CAGradientLayer()
    var enter: (() -> Void)?, leave: (() -> Void)?, click: (() -> Void)?
    var drag: ((NSEvent) -> Void)?, context: ((NSEvent, NSView) -> Void)?
    var motion: TimeInterval = 0.2
    private var tracking: NSTrackingArea?
    private var down: NSEvent?
    private var value: Double?, image: NSImage?, dimmed = false
    private(set) var highlighted = false
    init(id: String) {
        self.id = id
        super.init(frame: NSRect(x: 0, y: 0, width: SidebarLayout.width, height: SidebarLayout.rowHeight))
        wantsLayer = true
        halo.frame = NSRect(x: 4, y: 0, width: 44, height: 54)
        halo.colors = [NSColor(red: 0.69, green: 0.59, blue: 1, alpha: 0.30).cgColor,
                       NSColor(red: 0.44, green: 0.87, blue: 0.84, alpha: 0.12).cgColor]
        halo.startPoint = CGPoint(x: 0, y: 1); halo.endPoint = CGPoint(x: 1, y: 0)
        halo.cornerRadius = 17; halo.cornerCurve = .continuous; halo.opacity = 0; layer?.addSublayer(halo)
        artwork.bounds = NSRect(x: 0, y: 0, width: 32, height: 32); artwork.position = NSPoint(x: 26, y: 34)
        tile.frame = artwork.bounds; tile.cornerRadius = 11; tile.cornerCurve = .continuous
        tile.colors = [NSColor(white: 1, alpha: 0.17).cgColor, NSColor(white: 1, alpha: 0.035).cgColor]
        tile.startPoint = CGPoint(x: 0, y: 1); tile.endPoint = CGPoint(x: 1, y: 0)
        tile.borderWidth = 0.5; tile.borderColor = NSColor(white: 1, alpha: 0.18).cgColor
        artwork.addSublayer(tile)
        icon.frame = NSRect(x: 4, y: 4, width: 24, height: 24); icon.contentsGravity = .resizeAspect
        icon.cornerRadius = 7; icon.masksToBounds = true; artwork.addSublayer(icon)
        number.frame = NSRect(x: 0, y: 1, width: 52, height: 15); number.fontSize = 10
        number.font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        number.alignmentMode = .center; number.foregroundColor = NSColor.white.cgColor
        layer?.addSublayer(artwork); layer?.addSublayer(number)
        setAccessibilityElement(true); setAccessibilityRole(.button)
    }
    required init?(coder: NSCoder) { fatalError() }
    func applyAppearance(_ appearance: SidebarAppearance) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        halo.colors = [appearance.accent.withAlphaComponent(0.32).cgColor,
                       appearance.accent.withAlphaComponent(0.08).cgColor]
        CATransaction.commit()
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        number.contentsScale = window?.backingScaleFactor ?? 2; icon.contentsScale = number.contentsScale
    }
    func update(_ account: OverviewAccount, duration: TimeInterval) {
        motion = duration
        let remaining = account.state.snapshot?.remaining
        let stale = account.state.stale || account.state.error != nil
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if image !== account.image {
            image = account.image
            icon.contents = account.image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        if value != remaining || dimmed != stale || number.string == nil {
            value = remaining; dimmed = stale
            number.string = remaining.map { "\(Int($0.rounded()))%" } ?? "—"
            number.foregroundColor = QuotaTint.color(stale ? nil : remaining).cgColor
        }
        CATransaction.commit()
        let label = account.title + (account.subtitle.isEmpty ? "" : " · " + account.subtitle)
        toolTip = nil; setAccessibilityLabel(label + " · " + (remaining.map { "\(Int($0))%" } ?? L10n.text("未知额度")))
    }
    func highlight(_ enabled: Bool) {
        guard highlighted != enabled else { return }; highlighted = enabled
        let old = artwork.presentation()?.transform ?? artwork.transform
        let oldOpacity = halo.presentation()?.opacity ?? halo.opacity
        CATransaction.begin(); CATransaction.setDisableActions(true)
        halo.opacity = enabled ? 1 : 0
        artwork.transform = CATransform3DMakeScale(enabled ? 1.08 : 1, enabled ? 1.08 : 1, 1)
        CATransaction.commit()
        artwork.removeAllAnimations()
        if motion > 0 {
            let glow = CABasicAnimation(keyPath: "opacity")
            glow.fromValue = oldOpacity; glow.toValue = halo.opacity; glow.duration = 0.22
            halo.add(glow, forKey: "hover")
            let spring = CASpringAnimation(keyPath: "transform"); spring.fromValue = NSValue(caTransform3D: old); spring.toValue = NSValue(caTransform3D: artwork.transform)
            spring.mass = 1; spring.stiffness = 340; spring.damping = 28; spring.duration = 0.28
            artwork.add(spring, forKey: "hover")
        }
    }
    func stopAnimations() { artwork.removeAllAnimations(); halo.removeAllAnimations(); layer?.removeAllAnimations() }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        tracking = NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self)
        addTrackingArea(tracking!)
    }
    override func mouseEntered(with event: NSEvent) { enter?() }
    override func mouseExited(with event: NSEvent) { leave?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { down = event }
    override func mouseDragged(with event: NSEvent) {
        guard let original = down, hypot(event.locationInWindow.x - original.locationInWindow.x, event.locationInWindow.y - original.locationInWindow.y) > 3 else { return }
        down = nil; drag?(original)
    }
    override func mouseUp(with event: NSEvent) { if down != nil { down = nil; click?() } }
    override func rightMouseDown(with event: NSEvent) { context?(event, self) }
    override func accessibilityPerformPress() -> Bool { click?(); return true }
}

final class SidebarSurface: NSView {
    var entered: (() -> Void)?, exited: (() -> Void)?, drag: ((NSEvent) -> Void)?, context: ((NSEvent, NSView) -> Void)?
    var backingScaleChanged: ((CGFloat) -> Void)?
    private var tracking: NSTrackingArea?
    private let finish = CAGradientLayer()
    var laidOut: (() -> Void)?
    func applyFinish(_ appearance: SidebarAppearance = .kitsune) {
        let ink = NSColor(red: 0.10, green: 0.12, blue: 0.19, alpha: 1)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        finish.colors = [appearance.accent.blended(withFraction: 0.73, of: ink)!.cgColor,
                         NSColor(red: 0.10, green: 0.12, blue: 0.19, alpha: 1).cgColor,
                         appearance.accent.blended(withFraction: 0.84, of: ink)!.cgColor]
        finish.locations = [0, 0.52, 1]
        finish.startPoint = CGPoint(x: 0, y: 1); finish.endPoint = CGPoint(x: 1, y: 0)
        if finish.superlayer == nil { layer?.insertSublayer(finish, at: 0) }
        layer?.cornerCurve = .continuous
        layer?.borderWidth = chromeVisible ? 0.5 : 0
        layer?.borderColor = appearance.accent.blended(withFraction: 0.5, of: .white)!.withAlphaComponent(0.35).cgColor
        CATransaction.commit()
    }
    private(set) var chromeVisible = true
    func setChromeVisible(_ visible: Bool) {
        chromeVisible = visible
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if !visible { finish.removeAllAnimations() }
        finish.opacity = visible ? 1 : 0; layer?.backgroundColor = nil
        layer?.borderWidth = visible ? 0.5 : 0
        CATransaction.commit()
    }
    func animateChrome(from opacity: Float, duration: TimeInterval) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = opacity; fade.toValue = finish.opacity; fade.duration = duration
        finish.add(fade, forKey: "chrome")
    }
    func stopChromeAnimation() { finish.removeAllAnimations() }
    var hasChromeAnimation: Bool { finish.animationKeys()?.isEmpty == false }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        finish.frame = bounds
        laidOut?()
        CATransaction.commit()
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if let scale = window?.backingScaleFactor { backingScaleChanged?(scale) }
    }
    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true }
    required init?(coder: NSCoder) { fatalError() }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        tracking = NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self)
        addTrackingArea(tracking!)
    }
    override func mouseEntered(with event: NSEvent) { entered?() }
    override func mouseExited(with event: NSEvent) { exited?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { drag?(event) }
    override func rightMouseDown(with event: NSEvent) { context?(event, self) }
}

@MainActor final class SidebarController {
    let panel: NSPanel
    let detail: NSPanel
    let surface = SidebarSurface(frame: .zero), detailSurface = SidebarSurface(frame: .zero)
    let scroll = NSScrollView(), document = NSView()
    let model: OverviewModel
    private(set) var detailHost: NSView?
    private let pointer = CAShapeLayer()
    private(set) var cells: [SidebarCell] = []
    private(set) var selectedID: String?
    private(set) var pinned = false
    private(set) var hoverWork: DispatchWorkItem?, closeWork: DispatchWorkItem?
    private(set) var clock: Timer?
    private(set) var right = true
    private var fraction = 0.5
    private var xFraction = 0.5
    private var floatingCenter: NSPoint?
    private(set) var docked = true
    private(set) var collapsed = false
    private(set) var autoCollapse = true
    private(set) var companionActivitiesEnabled = true
    private(set) var idleWork: DispatchWorkItem?
    private(set) var expandWork: DispatchWorkItem?
    private var pointerInBar = false, pointerInDetail = false, dragging = false
    private(set) var interactiveCompanionEnabled = true
    private(set) var roamMode: CompanionRoamMode = .edgeRoam
    private var dragStart = NSPoint.zero, dragOrigin = NSPoint.zero
    private var dragMonitor: Any?

    // MARK: - Living Spirit Runtime Host (Dual-Tier 30 Hz Burst / 0 Hz Rest)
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
    private var bubblePanel: LivingFloatingPanel?
    private var bubbleDismissWork: DispatchWorkItem?
    private var lastTickUptime: TimeInterval = 0
    private var pendingRecoveryCelebration = false
    private var livingPositionInitialized = false
    private var cachedDesktopBoundsValue: DesktopBounds?
    private var atlasLoadGeneration: UInt64 = 0

    // Legacy emblem kept strictly for non-character fallback styles (.capsule/.orb/.gauge)
    private let emblem = SidebarEmblem()

    // MARK: - QA & Lifecycle Observability
    var hasActiveFrameTimer: Bool { frameTimer != nil }
    var hasScheduledWakeTimer: Bool { wakeTimer != nil }
    var hasToyPanel: Bool { toyPanel?.isVisible == true }
    var livingState: CompanionBehaviorState { livingBrain.state }
    var livingAtlasDecodedBytes: Int { LivingCompanionAtlas.decodedBytes }
    var hasCompanionWork: Bool { hasActiveFrameTimer || hasScheduledWakeTimer }
    var companionActivity: CompanionActivity? {
        guard appearance.isCharacter else { return nil }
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
    var hasCompanionCaption: Bool { bubblePanel?.isVisible == true }
    var hasEmblemAnimations: Bool { hasActiveFrameTimer || emblem.hasMotion }
    var hasGhostReturnMotion: Bool { emblem.hasReturnMotion }

    private(set) var appearance: SidebarAppearance = .kitsune
    private var screenID: UInt32?
    private var motion: TimeInterval = 0.2
    private var generation = 0
    private var selecting = false
    private var accounts: [OverviewAccount] = []
    private var visibleScreen: NSScreen {
        let screens = NSScreen.screens
        let ids = screens.compactMap { $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 }
        // Pointer determines placement only on the first launch without a saved screen.
        let initial = screenID == nil ? screens.first { $0.frame.contains(NSEvent.mouseLocation) }
            .flatMap { $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 } : nil
        let resolved = SidebarLayout.displayID(saved: screenID, available: ids, initial: initial)
        if resolved != screenID {
            screenID = resolved
            cachedDesktopBoundsValue = nil
            if persist { UserDefaults.standard.set(resolved, forKey: "sidebarScreen") }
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

    var onSelect: ((String) -> Void)?, onMenu: ((NSEvent?, NSView) -> Void)?
    var acceptsInput = true { didSet { reminder.view.acceptsInput = acceptsInput } }
    let reminder = ThoughtReminder()
    let persist: Bool

    init(model: OverviewModel, persist: Bool) {
        self.model = model; self.persist = persist
        let mainPanel = LivingFloatingPanel(frame: .zero, title: L10n.text("AetherNotchQuota 侧边栏"))
        panel = mainPanel
        let detailPanel = LivingFloatingPanel(frame: .zero, title: L10n.text("AetherNotchQuota 账号详情"))
        detailPanel.allowKey = true
        detail = detailPanel

        let initialBounds = DesktopBounds(
            visibleFrame: (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? CGRect(x: 0, y: 40, width: 1440, height: 860),
            petPanelSize: DesktopBounds.defaultPetPanelSize
        )
        livingBrain = LivingCompanionBrain(spirit: .kitsune, bounds: initialBounds)

        if persist {
            let d = UserDefaults.standard
            right = d.object(forKey: "sidebarRight") as? Bool ?? true
            fraction = d.object(forKey: "sidebarPosition") as? Double ?? 0.5
            screenID = d.object(forKey: "sidebarScreen") as? UInt32
            docked = d.object(forKey: "sidebarDocked") as? Bool ?? true
            xFraction = d.object(forKey: "sidebarX") as? Double ?? 0.5
            if let x = d.object(forKey: "sidebarAnchorX") as? Double,
               let y = d.object(forKey: "sidebarAnchorY") as? Double {
                floatingCenter = NSPoint(x: x, y: y)
            }
            autoCollapse = d.object(forKey: "sidebarAutoCollapse") as? Bool ?? true
            companionActivitiesEnabled = d.object(forKey: "sidebarCompanionActivities") as? Bool ?? true
            interactiveCompanionEnabled = d.object(forKey: "sidebarInteractiveCompanion") as? Bool ?? true
            roamMode = CompanionRoamMode.restored(d.string(forKey: CompanionRoamMode.preferenceKey))
            appearance = .restored(d.string(forKey: SidebarAppearance.preferenceKey))
        }
        livingBrain.spirit = appearance.resolvedLivingSpirit
        livingBrain.roamMode = roamMode

        panel.contentView = surface; surface.layer?.backgroundColor = NSColor(white: 0.035, alpha: 0.97).cgColor
        surface.applyFinish(appearance)
        surface.layer?.cornerRadius = 26; surface.layer?.masksToBounds = true
        scroll.drawsBackground = false; scroll.hasVerticalScroller = false; scroll.hasHorizontalScroller = false
        scroll.documentView = document; surface.addSubview(scroll)
        surface.laidOut = { [weak self] in
            guard let self else { return }
            self.layoutVisualStage()
        }
        surface.backingScaleChanged = { [weak self] scale in
            self?.livingStage.updateBackingScale(scale)
        }
        scroll.autoresizingMask = [.width, .height]
        emblem.opacity = 0; surface.layer?.addSublayer(emblem)
        livingStage.isHidden = true; surface.layer?.addSublayer(livingStage)
        configureEmblem()

        surface.entered = { [weak self] in if self?.acceptsInput == true { self?.enterBar() } }
        surface.exited = { [weak self] in if self?.acceptsInput == true { self?.exitBar() } }
        surface.drag = { [weak self] event in if self?.acceptsInput == true { self?.handleSurfaceMouseDown(event) } }
        surface.context = { [weak self] event, view in if self?.acceptsInput == true { self?.showMenu(event, view) } }

        detail.contentView = detailSurface
        detailSurface.layer?.masksToBounds = false
        let host = NSHostingView(rootView: QuotaOverview(model: model).preferredColorScheme(.dark))
        detailHost = host; host.wantsLayer = true
        host.sizingOptions = []
        host.layer?.cornerRadius = 16; host.layer?.masksToBounds = true
        host.frame = detailSurface.bounds; host.autoresizingMask = []; detailSurface.addSubview(host)
        detailSurface.laidOut = { [weak self] in self?.layoutDetailContent() }
        pointer.fillColor = NSColor(white: 0.045, alpha: 1).cgColor; detailSurface.layer?.addSublayer(pointer)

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
            self.select(id, pin: true)
        }
        detailSurface.entered = { [weak self] in if self?.acceptsInput == true { self?.pointerInDetail = true; self?.cancelIdle(); self?.cancelClose() } }
        detailSurface.exited = { [weak self] in if self?.acceptsInput == true { self?.pointerInDetail = false; self?.scheduleClose(); self?.scheduleIdleCollapse() } }
    }

    deinit {
        frameTimer?.invalidate()
        wakeTimer?.invalidate()
        if let dragMonitor { NSEvent.removeMonitor(dragMonitor) }
        if let toyDragMonitor { NSEvent.removeMonitor(toyDragMonitor) }
    }

    private var reminderTask: Task<Void, Never>?
    private var reminderCycle = ReminderCycle()
    var onReminderRefresh: ((String) async -> OverviewAccount?)?
    private var canRemind: Bool {
        appearance.isCharacter && collapsed && panel.isVisible && !dragging && !pinned &&
            !pointerInBar && !pointerInDetail && !detail.isVisible
    }

    private var livingMotionAllowed: Bool {
        appearance.isCharacter && collapsed && panel.isVisible && !detail.isVisible &&
            !pinned && !reminder.panel.isVisible && motion > 0 &&
            !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    var canPlayCompanion: Bool {
        appearance.isCharacter && panel.isVisible && !dragging && !pinned &&
            motion > 0 && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    // MARK: - Quota Reminders & Recovery

    func showQuotaRecovery(accountID: String, windows: [String], style: RecoveryStyle? = nil) {
        guard canRemind, let account = accounts.first(where: { $0.id == accountID }),
              !windows.isEmpty else { return }
        pauseLivingForOverlay()
        reminderTask?.cancel()
        reminderTask = nil
        pendingRecoveryCelebration = true
        let chosen = style ?? RecoveryStyle.allCases.randomElement()!
        reminder.showRecovery(account: account, windows: windows, style: chosen,
                              anchor: panel.frame, screen: visibleScreen.visibleFrame,
                              animated: motion > 0)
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

    private func syncReminder() {
        if appearance.isCharacter, panel.isVisible, persist {
            reminder.tick = { [weak self] in self?.showThoughtReminder() }
            reminder.start()
        } else { reminder.stop() }
    }

    // MARK: - Appearance & Single-Atlas Management

    private func ensureLivingAtlasLoaded() {
        guard appearance.isCharacter else { return }
        let spirit = appearance.resolvedLivingSpirit
        if livingStage.atlas?.spirit == spirit && livingStage.spriteLayer.contents != nil {
            return
        }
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
                      self.appearance.isCharacter,
                      self.appearance.resolvedLivingSpirit == spirit,
                      self.panel.isVisible else { return }
                self.livingStage.configure(spirit: spirit, atlas: loaded)
                self.livingStage.updateBackingScale(self.panel.backingScaleFactor)
                if !self.livingBrain.state.isActive && self.collapsed {
                    self.livingStage.apply(self.livingBrain.currentRestingRenderState(bounds: self.currentDesktopBounds))
                }
            }
        }
    }

    private func configureEmblem() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if appearance.isCharacter {
            atlasLoadGeneration &+= 1
            livingBrain.spirit = appearance.resolvedLivingSpirit
            if panel.isVisible {
                ensureLivingAtlasLoaded()
            } else {
                livingStage.configure(spirit: appearance, atlas: nil)
            }
        } else {
            atlasLoadGeneration &+= 1
            livingStage.detachTextures()
            LivingCompanionAtlas.clearCache()
            emblem.configure(appearance)
        }
        reminder.view.companion = appearance
        model.sidebarAppearance = appearance
        surface.applyFinish(appearance)
        cells.forEach { $0.applyAppearance(appearance) }
        CATransaction.commit()
    }

    func setAppearance(_ value: SidebarAppearance) {
        guard appearance != value else { return }
        pauseLivingForOverlay()
        cancelExpand()
        reminderTask?.cancel(); reminderTask = nil; reminder.hide()
        appearance = value
        configureEmblem(); updateEmblemStatus(); position(); syncReminder()
        if appearance.isCharacter && collapsed && panel.isVisible {
            ensureLivingAtlasLoaded()
            livingStage.apply(livingBrain.currentRestingRenderState(bounds: currentDesktopBounds))
        }
        syncLivingTimers()
        if persist { UserDefaults.standard.set(value.rawValue, forKey: SidebarAppearance.preferenceKey) }
    }

    private func updateEmblemStatus() {
        let account = accounts.first { $0.id == model.accounts.first?.id } ?? accounts.first
        let state = account?.state
        let remaining = state?.stale == true || state?.error != nil ? nil : state?.snapshot?.remaining
        emblem.update(remaining: remaining, scale: panel.backingScaleFactor)
        let suffix = interactiveCompanionEnabled && appearance.isCharacter ? " · 单击互动，双击查看额度" : " · 移入展开"
        surface.setAccessibilityLabel((account?.title ?? L10n.text("额度")) + " · " + (remaining.map { L10n.format("剩余{0}%", String(describing: Int($0.rounded()))) } ?? L10n.text("额度暂不可用")) + L10n.text(suffix))
        surface.toolTip = L10n.text(interactiveCompanionEnabled && appearance.isCharacter ? "单击戳戳或长按揉肚皮，双击查看额度，拖动可拎起轻抛，⌥点击扔玩具" : "移入展开")
    }

    private func layoutVisualStage() {
        if appearance.isCharacter {
            // Anti-clipping iron law: livingStage.frame MUST match surface.bounds.
            livingStage.syncToContainerBounds(surface.bounds, spriteSize: DesktopBounds.defaultSpriteDisplaySize)
            livingStage.isHidden = !collapsed
            emblem.opacity = 0
        } else {
            livingStage.isHidden = true
            let tucked = collapsed && docked && appearance.isCharacter
            emblem.face(right: !docked || right, docked: tucked, peeking: false)
            let x = tucked ? (right ? surface.bounds.width - 2 * appearance.scale : 2 * appearance.scale) : surface.bounds.midX
            emblem.position = CGPoint(x: x, y: surface.bounds.midY)
            emblem.opacity = collapsed ? 1 : 0
        }
    }

    private func stopEmblemAnimations() { emblem.stopMotion() }
    private func cancelExpand() { expandWork?.cancel(); expandWork = nil }

    // MARK: - Data Updates (Background Refresh NEVER Expands or Resets Timers)

    func update(_ values: [OverviewAccount], duration: TimeInterval) {
        motion = duration; accounts = values
        if accounts.map(\.id) != cells.map(\.id) { reminder.hide() }
        updateEmblemStatus()
        if cells.map(\.id) != values.map(\.id) {
            dismiss(animated: false)
            for cell in cells { cell.removeFromSuperview() }
            cells = values.map { account in
                let cell = SidebarCell(id: account.id)
                cell.applyAppearance(appearance)
                cell.enter = { [weak self] in if self?.acceptsInput == true { self?.hover(account.id) } }
                cell.leave = { [weak self] in if self?.acceptsInput == true { self?.leave(account.id) } }
                cell.click = { [weak self] in if self?.acceptsInput == true { self?.select(account.id, pin: true) } }
                cell.drag = { [weak self] event in if self?.acceptsInput == true { self?.beginStripDrag(event) } }
                cell.context = { [weak self] event, view in if self?.acceptsInput == true { self?.showMenu(event, view) } }
                document.addSubview(cell); return cell
            }
            position()
        }
        for (cell, value) in zip(cells, values) { cell.update(value, duration: panel.isVisible ? duration : 0) }
        if duration == 0 {
            for cell in cells { cell.stopAnimations() }
            detailSurface.layer?.removeAllAnimations(); surface.layer?.removeAllAnimations()
            surface.stopChromeAnimation(); stopEmblemAnimations()
            pauseLivingForOverlay()
        }
        let becameVisible = !panel.isVisible && !values.isEmpty
        if becameVisible {
            position()
            if appearance.isCharacter && collapsed { ensureLivingAtlasLoaded() }
            panel.orderFrontRegardless()
            scheduleIdleCollapse()
        }
        if !selecting, detail.isVisible, let selectedID, values.contains(where: { $0.id == selectedID }) { positionDetail(animated: false) }

        // Observe cached quota transitions for spontaneous low/0% mood reactions (never expands details or fetches!).
        if !becameVisible {
            observeCachedQuotaMood(values)
        } else {
            // Seed baseline silently on initial reveal without outburst.
            let now = ProcessInfo.processInfo.systemUptime
            for acc in values {
                _ = quotaMoodObserver.observe(accountID: acc.id, remaining: acc.state.snapshot?.remaining, stale: acc.state.stale, hasError: acc.state.error != nil, now: now)
            }
        }

        syncReminder()
        syncLivingTimers()
    }

    private func observeCachedQuotaMood(_ values: [OverviewAccount]) {
        let now = ProcessInfo.processInfo.systemUptime
        var triggered: LivingQuotaMood?
        for acc in values {
            if let mood = quotaMoodObserver.observe(
                accountID: acc.id,
                remaining: acc.state.snapshot?.remaining,
                stale: acc.state.stale,
                hasError: acc.state.error != nil,
                now: now
            ) {
                if triggered == nil || mood == .zero { triggered = mood }
            }
        }
        // Keep quotaMood speed factor updated quietly from primary account
        if let first = values.first {
            if first.state.stale || first.state.error != nil || first.state.snapshot?.remaining == nil {
                livingBrain.quotaMood = .unknown
            } else if let rem = first.state.snapshot?.remaining {
                if rem == 0 { livingBrain.quotaMood = .zero }
                else if rem <= 20 { livingBrain.quotaMood = .low }
                else if rem >= 80 { livingBrain.quotaMood = .full }
                else { livingBrain.quotaMood = .normal }
            }
        }
        if let mood = triggered,
           livingMotionAllowed,
           companionActivitiesEnabled,
           livingInteraction.pointerPhase == .idle {
            livingBrain.handle(.reactToQuota(mood), bounds: currentDesktopBounds)
            drainLivingEffects()
        }
    }

    // MARK: - Window Positioning & Collapse/Expand

    private func initializeLivingPositionIfNeeded() {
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

    func position() {
        reminder.hide()
        guard !dragging else { return }
        cachedDesktopBoundsValue = nil
        let screen = visibleScreen
        let frame: NSRect

        if appearance.isCharacter {
            initializeLivingPositionIfNeeded()
            let bounds = DesktopBounds(visibleFrame: screen.visibleFrame, petPanelSize: DesktopBounds.defaultPetPanelSize)
            livingBrain.body.clamp(to: bounds)
            if collapsed {
                frame = NSRect(origin: livingBrain.body.origin, size: DesktopBounds.defaultPetPanelSize)
            } else {
                let petRect = NSRect(origin: livingBrain.body.origin, size: DesktopBounds.defaultPetPanelSize)
                let smart = SidebarLayout.smartExpandedFrame(near: petRect, count: cells.count, screen: screen.visibleFrame)
                right = smart.right
                frame = smart.frame
            }
        } else {
            var expanded = expandedFrame(on: screen)
            if collapsed, !docked, let anchor = floatingCenter {
                expanded.origin.x = screen.visibleFrame.minX + anchor.x * screen.visibleFrame.width - expanded.width / 2
                expanded.origin.y = screen.visibleFrame.minY + anchor.y * screen.visibleFrame.height - expanded.height / 2
            }
            frame = collapsed ? SidebarLayout.collapsedFrame(expanded: expanded, screen: screen.visibleFrame, docked: docked, right: right, peeking: pointerInBar, scale: appearance.scale, halfHidden: false, gesturePadding: 0) : expanded
        }

        if let livingPanel = panel as? LivingFloatingPanel {
            livingPanel.allowKey = !collapsed
        }
        panel.setFrame(frame, display: true)
        updateEmblemStatus()
        scroll.isHidden = collapsed
        surface.setChromeVisible(!collapsed)
        surface.layer?.cornerRadius = collapsed ? 0 : 26
        surface.layer?.masksToBounds = !collapsed
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layoutVisualStage()
        if appearance.isCharacter && collapsed {
            if panel.isVisible { ensureLivingAtlasLoaded() }
            livingStage.apply(livingBrain.currentRestingRenderState(bounds: currentDesktopBounds))
        }
        CATransaction.commit()
        scroll.frame = NSRect(x: 0, y: 10, width: frame.width, height: max(0, frame.height - 20))
        document.frame = NSRect(x: 0, y: 0, width: 52, height: CGFloat(cells.count) * 54)
        for (index, cell) in cells.enumerated() { cell.frame.origin = NSPoint(x: 0, y: CGFloat(cells.count - index - 1) * 54) }
        if !cells.isEmpty { document.scroll(NSPoint(x: 0, y: max(0, document.bounds.height - scroll.bounds.height))) }
    }

    func expandedFrame(on screen: NSScreen) -> NSRect {
        if appearance.isCharacter {
            initializeLivingPositionIfNeeded()
            let petRect = NSRect(origin: livingBrain.body.origin, size: DesktopBounds.defaultPetPanelSize)
            return SidebarLayout.smartExpandedFrame(near: petRect, count: cells.count, screen: screen.visibleFrame).frame
        }
        if !docked, let anchor = floatingCenter {
            let frame = screen.visibleFrame
            return SidebarLayout.floatingFrame(count: cells.count, screen: frame,
                center: NSPoint(x: frame.minX + anchor.x * frame.width, y: frame.minY + anchor.y * frame.height))
        }
        return docked ? SidebarLayout.frame(count: cells.count, screen: screen.visibleFrame, right: right, fraction: fraction)
            : SidebarLayout.floatingFrame(count: cells.count, screen: screen.visibleFrame, xFraction: xFraction, yFraction: fraction)
    }

    func cancelIdle() { idleWork?.cancel(); idleWork = nil }
    func scheduleIdleCollapse(after delay: TimeInterval = 3) {
        cancelIdle()
        guard autoCollapse, !collapsed, !pinned, !pointerInBar, !pointerInDetail, !dragging, panel.isVisible else { return }
        let work = DispatchWorkItem { [weak self] in self?.idleWork = nil; self?.setCollapsed(true) }
        idleWork = work; DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func enterBar() {
        reminderTask?.cancel()
        reminder.hide()
        pointerInBar = true; cancelIdle(); cancelExpand()
        guard !dragging else { return }
        if interactiveCompanionEnabled && appearance.isCharacter && collapsed {
            if livingMotionAllowed {
                let cursorX = Double(NSEvent.mouseLocation.x)
                livingBrain.handle(.glanceAt(x: cursorX), bounds: currentDesktopBounds)
                livingStage.apply(livingBrain.currentRestingRenderState(bounds: currentDesktopBounds))
            }
            return
        }
        setCollapsed(false)
    }

    func exitBar() {
        pointerInBar = false
        scheduleIdleCollapse()
        syncLivingTimers()
    }

    func setCollapsed(_ value: Bool) {
        guard collapsed != value, !dragging, !value || (!pinned && !pointerInBar && !pointerInDetail) else { return }
        if !value {
            pauseLivingForOverlay()
        }
        cancelIdle(); cancelExpand()
        if value { dismiss(animated: false) }
        let old = panel.frame
        stopEmblemAnimations(); surface.layer?.removeAnimation(forKey: "fold")
        cells.forEach { $0.stopAnimations() }
        collapsed = value; position()
        let new = panel.frame

        if value && appearance.isCharacter {
            if panel.isVisible { ensureLivingAtlasLoaded() }
            if motion > 0 && panel.isVisible {
                livingBrain.body.impulseSquash(2.4)
            }
            livingStage.apply(livingBrain.currentRestingRenderState(bounds: currentDesktopBounds))
            syncLivingTimers()
            return
        }

        guard motion > 0, panel.isVisible else {
            syncLivingTimers()
            return
        }
        panel.setFrame(old, display: false)
        NSAnimationContext.runAnimationGroup { c in
            c.duration = value ? 0.24 : 0.28
            c.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.75, 0.25, 1)
            panel.animator().setFrame(new, display: true)
        }
        if !value {
            surface.animateChrome(from: 0, duration: 0.26)
            for (index, cell) in cells.filter({ $0.frame.intersects(scroll.documentVisibleRect) }).enumerated() {
                let reveal = CAAnimationGroup()
                let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = 0; fade.toValue = 1
                let rise = CABasicAnimation(keyPath: "transform.translation.x"); rise.fromValue = right ? 9 : -9; rise.toValue = 0
                let pop = CAKeyframeAnimation(keyPath: "transform.scale")
                pop.values = [0.82, 1.04, 1]; pop.keyTimes = [0, 0.65, 1]
                reveal.animations = [fade, rise, pop]; reveal.duration = 0.28
                reveal.beginTime = CACurrentMediaTime() + min(Double(index) * 0.025, 0.10)
                reveal.fillMode = .backwards
                reveal.timingFunction = CAMediaTimingFunction(name: .easeOut)
                cell.layer?.add(reveal, forKey: "unfold")
            }
        }
        syncLivingTimers()
    }

    // MARK: - Preference Toggles & Living Controls

    func toggleAutoCollapse() {
        autoCollapse.toggle(); cancelIdle()
        if autoCollapse { scheduleIdleCollapse() } else { setCollapsed(false) }
        if persist { UserDefaults.standard.set(autoCollapse, forKey: "sidebarAutoCollapse") }
    }

    func toggleInteractiveCompanion() {
        interactiveCompanionEnabled.toggle()
        if !interactiveCompanionEnabled {
            pauseLivingForOverlay()
            if pointerInBar { setCollapsed(false) }
        }
        updateEmblemStatus()
        syncLivingTimers()
        if persist { UserDefaults.standard.set(interactiveCompanionEnabled, forKey: "sidebarInteractiveCompanion") }
    }

    func toggleCompanionActivities() {
        companionActivitiesEnabled.toggle()
        if !companionActivitiesEnabled {
            invalidateWakeTimer()
            if !livingBrain.state.isActive {
                invalidateFrameTimer()
            }
        }
        syncLivingTimers()
        if persist { UserDefaults.standard.set(companionActivitiesEnabled, forKey: "sidebarCompanionActivities") }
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

    func throwToy(_ kind: LivingCompanionToyKind) {
        guard canPlayCompanion else { return }
        if !collapsed { setCollapsed(true) }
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
        if !collapsed { setCollapsed(true) }
        ensureLivingAtlasLoaded()
        livingBrain.triggerClimbAndPeek(bounds: currentDesktopBounds)
        drainLivingEffects()
        syncLivingTimers()
    }

    func triggerEdgePeek() {
        guard canPlayCompanion else { return }
        if !collapsed { setCollapsed(true) }
        ensureLivingAtlasLoaded()
        livingBrain.triggerEdgePeekABoo(bounds: currentDesktopBounds)
        drainLivingEffects()
        syncLivingTimers()
    }

    func triggerNapNow() {
        guard appearance.isCharacter, panel.isVisible else { return }
        if !collapsed { setCollapsed(true) }
        ensureLivingAtlasLoaded()
        livingBrain.triggerNapNow(bounds: currentDesktopBounds)
        drainLivingEffects()
        syncLivingTimers()
    }

    func triggerRecall() {
        guard canPlayCompanion else { return }
        if !collapsed { setCollapsed(true) }
        ensureLivingAtlasLoaded()
        livingBrain.triggerRecall(near: Double(NSEvent.mouseLocation.x), bounds: currentDesktopBounds)
        drainLivingEffects()
        syncLivingTimers()
    }

    func triggerQuotaMood(_ mood: LivingQuotaMood) {
        guard appearance.isCharacter, panel.isVisible else { return }
        if !collapsed { setCollapsed(true) }
        ensureLivingAtlasLoaded()
        livingBrain.handle(.reactToQuota(mood), bounds: currentDesktopBounds)
        drainLivingEffects()
        syncLivingTimers()
    }

    func handleSystemWake() {
        guard livingMotionAllowed, companionActivitiesEnabled, roamMode != .stayPut else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.livingMotionAllowed, self.companionActivitiesEnabled, !self.livingBrain.state.isActive else { return }
            self.livingBrain.triggerWakeStretch(bounds: self.currentDesktopBounds)
            self.drainLivingEffects()
            self.syncLivingTimers()
        }
    }

    func playCompanion(_ activity: CompanionActivity) {
        guard canPlayCompanion else { return }
        reminderTask?.cancel(); reminder.hide()
        cancelExpand(); cancelIdle(); dismiss(animated: false)
        if !collapsed { collapsed = true; position() }
        ensureLivingAtlasLoaded()
        switch activity {
        case .sleep:
            triggerNapNow()
        case .play:
            throwToy(.orb)
        case .snack, .drink, .hungry:
            throwToy(.treat)
        case .look:
            triggerEdgePeek()
        case .walk:
            livingBrain.triggerAutonomousBurst(bounds: currentDesktopBounds)
            drainLivingEffects(); syncLivingTimers()
        case .pet:
            livingBrain.handle(.beginPetting(stage: 3), bounds: currentDesktopBounds)
            livingBrain.handle(.endPetting, bounds: currentDesktopBounds)
            drainLivingEffects(); syncLivingTimers()
        case .greet:
            triggerRecall()
        case .stretch, .yawn:
            livingBrain.triggerWakeStretch(bounds: currentDesktopBounds)
            drainLivingEffects(); syncLivingTimers()
        default:
            livingBrain.triggerAutonomousBurst(bounds: currentDesktopBounds)
            drainLivingEffects(); syncLivingTimers()
        }
    }

    func interactWithCompanion(clickCount: Int = 1, at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard interactiveCompanionEnabled, appearance.isCharacter, panel.isVisible else { return }
        if clickCount >= 2 {
            pauseLivingForOverlay()
            setCollapsed(false)
            scheduleIdleCollapse()
        } else if canPlayCompanion {
            if !collapsed { collapsed = true; position() }
            ensureLivingAtlasLoaded()
            let cmd = livingInteraction.confirmSingleTap(at: Double(panel.frame.midX), now: time)
            if cmd != .none {
                livingBrain.handle(cmd, bounds: currentDesktopBounds)
                drainLivingEffects()
                syncLivingTimers()
            }
        }
    }

    func screenChanged() {
        cachedDesktopBoundsValue = nil
        cancelExpand(); cancelIdle(); dismiss(animated: false)
        if appearance.isCharacter {
            let bounds = currentDesktopBounds
            livingBrain.body.clamp(to: bounds)
            if collapsed {
                let snapped = snapOrigin(livingBrain.body.origin, for: panel)
                if panel.frame.origin != snapped { panel.setFrameOrigin(snapped) }
                if livingBrain.body.y > bounds.floorY + 2 && livingBrain.body.surface == .floor {
                    livingBrain.body.surface = .air
                    livingBrain.handle(.released(velocity: .zero, nearWall: 0), bounds: bounds)
                }
            } else {
                position()
            }
        } else {
            position()
        }
        scheduleIdleCollapse()
        syncLivingTimers()
    }

    // MARK: - Strict Dual-Tier 30 Hz Burst / 0 Hz Rest Timer Discipline

    func syncLivingTimers() {
        guard livingMotionAllowed else {
            invalidateFrameTimer()
            invalidateWakeTimer()
            return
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
            // IMMEDIATELY destroy the 30 Hz frame timer -> 0 idle wakeups/s!
            invalidateFrameTimer()
            ensureLivingAtlasLoaded()
            livingStage.apply(livingBrain.currentRestingRenderState(bounds: currentDesktopBounds))
            scheduleNextLivingWakeupIfNeeded()
        }
    }

    private func invalidateFrameTimer() {
        frameTimer?.invalidate()
        frameTimer = nil
    }

    private func invalidateWakeTimer() {
        wakeTimer?.invalidate()
        wakeTimer = nil
    }

    private func scheduleNextLivingWakeupIfNeeded() {
        guard livingMotionAllowed, companionActivitiesEnabled, roamMode != .stayPut else {
            invalidateWakeTimer()
            return
        }
        if case .quotaFlopped = livingBrain.state {
            invalidateWakeTimer()
            return
        }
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
                    self.drainLivingEffects()
                    self.syncLivingTimers()
                }
            }
        }
        timer.tolerance = min(2.0, delay * 0.10)
        RunLoop.main.add(timer, forMode: .common)
        wakeTimer = timer
    }

    private func stepLivingFrame() {
        guard livingMotionAllowed else {
            syncLivingTimers()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let dt = min(0.05, max(0.004, now - lastTickUptime))
        lastTickUptime = now
        let bounds = currentDesktopBounds

        // Active-burst-only O(1) cursor check (zero global event hook, zero polling at rest!)
        if interactiveCompanionEnabled {
            if livingInteraction.pointerPhase == .idle {
                let cursorCmd = livingInteraction.sampleCursor(
                    screenPoint: NSEvent.mouseLocation,
                    petFootCenter: livingBrain.body.footCenter(panelSize: bounds.petPanelSize),
                    floorY: Double(bounds.visibleFrame.minY),
                    roamMode: roamMode,
                    now: now
                )
                if cursorCmd != .none {
                    livingBrain.handle(cursorCmd, bounds: bounds)
                } else if roamMode == .followCursor {
                    livingBrain.followCursorIfNeeded(cursorPt: NSEvent.mouseLocation, bounds: bounds)
                }
            } else {
                let holdCmd = livingInteraction.tickHold(now: now)
                if holdCmd != .none {
                    livingBrain.handle(holdCmd, bounds: bounds)
                }
            }
        }

        let renderState = livingBrain.step(dt: dt, bounds: bounds)
        livingStage.apply(renderState)

        // Pure origin move on fixed 128×128 panel -> zero resize allocation or WindowServer hitch!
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
            case .bubble(let text, let duration):
                showBubble(text, duration: duration)
            case .haptic(let pattern):
                NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .default)
            case .toySpawned(let kind):
                ensureToyPanel(kind: kind)
            case .toyDismissed:
                dismissToyPanel()
            }
        }
    }

    private func pauseLivingForOverlay() {
        longPressWork?.cancel(); longPressWork = nil
        singleTapWork?.cancel(); singleTapWork = nil
        livingInteraction.cancelAll()
        invalidateFrameTimer()
        invalidateWakeTimer()
        dismissToyPanel()
        hideBubble()
        livingBrain.forceStopAndRest(bounds: currentDesktopBounds, preserveFlop: true)
        if appearance.isCharacter && collapsed && panel.isVisible {
            livingStage.apply(livingBrain.currentRestingRenderState(bounds: currentDesktopBounds))
        }
    }

    // MARK: - Ephemeral Interactive Toy Panel (User Can Catch & Re-Throw)

    private func ensureToyPanel(kind: LivingCompanionToyKind) {
        guard let img = LivingCompanionAtlas.toyImage(for: kind) else { return }
        if let tv = toyView, let tp = toyPanel, let toy = livingBrain.toy {
            tv.update(image: img, rotation: toy.rotation, opacity: 1.0)
            tp.setFrameOrigin(toy.panelOrigin)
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
        tp.contentView = view
        tp.orderFrontRegardless()
        toyView = view
        toyPanel = tp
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
        toyPanel?.orderOut(nil)
        toyPanel = nil
        toyView = nil
        LivingCompanionAtlas.releaseToys()
    }

    private func handleToyMouseDown() {
        guard var t = livingBrain.toy else { return }
        t.heldByUser = true
        t.carriedByPet = false
        t.fadingOut = false
        t.fadeProgress = 0
        t.roundsPlayed = 0
        livingBrain.toy = t

        var tracker = LivingDragVelocityTracker()
        tracker.reset(at: NSEvent.mouseLocation, time: ProcessInfo.processInfo.systemUptime)

        if let m = toyDragMonitor { NSEvent.removeMonitor(m) }
        toyDragMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] next in
            guard let self else { return next }
            let pt = NSEvent.mouseLocation
            let now = ProcessInfo.processInfo.systemUptime
            tracker.push(pt, time: now)
            if next.type == .leftMouseDragged {
                if var toy = self.livingBrain.toy {
                    toy.x = Double(pt.x); toy.y = Double(pt.y)
                    self.livingBrain.toy = toy
                    self.toyPanel?.setFrameOrigin(toy.panelOrigin)
                }
            } else if next.type == .leftMouseUp {
                if let m = self.toyDragMonitor { NSEvent.removeMonitor(m); self.toyDragMonitor = nil }
                let vel = tracker.velocity(maxSpeed: 900)
                if var toy = self.livingBrain.toy {
                    toy.heldByUser = false
                    toy.vx = Double(vel.dx)
                    toy.vy = max(120, Double(vel.dy))
                    self.livingBrain.toy = toy
                    self.livingBrain.handle(.spawnToy(kind: toy.kind, at: pt, velocity: CGVector(dx: toy.vx, dy: toy.vy)), bounds: self.currentDesktopBounds)
                    self.drainLivingEffects()
                    self.syncLivingTimers()
                }
            }
            return nil
        }
    }

    // MARK: - Lightweight Spirit Speech Bubble (Non-Blocking, Smart Screen Clamping)

    private func showBubble(_ text: String, duration: Double = 2.5) {
        guard collapsed && panel.isVisible && !detail.isVisible && !reminder.panel.isVisible else { return }
        bubbleDismissWork?.cancel(); bubbleDismissWork = nil
        let bp = bubblePanel ?? LivingFloatingPanel(frame: .zero, title: L10n.text("额度思考泡泡"), ignoresMouse: true)
        bubblePanel = bp

        let lbl = NSTextField(labelWithString: text)
        lbl.font = .systemFont(ofSize: 11.5, weight: .medium)
        lbl.textColor = NSColor(srgbRed: 0.22, green: 0.19, blue: 0.27, alpha: 1)
        lbl.sizeToFit()
        let pillW = ceil(lbl.frame.width) + 22
        let pillH: CGFloat = 28
        let totalH = pillH + 7
        let root = NSView(frame: CGRect(x: 0, y: 0, width: pillW, height: totalH))
        root.wantsLayer = true

        let accent = appearance.accent
        let fill = accent.blended(withFraction: 0.90, of: .white) ?? .white
        let border = accent.withAlphaComponent(0.38).cgColor

        let card = CALayer()
        card.frame = CGRect(x: 0, y: 7, width: pillW, height: pillH)
        card.backgroundColor = fill.withAlphaComponent(0.96).cgColor
        card.cornerRadius = pillH * 0.5
        card.borderColor = border
        card.borderWidth = 1.0
        root.layer?.addSublayer(card)

        let dot = CALayer()
        dot.frame = CGRect(x: pillW * 0.5 - 2.5, y: 1, width: 5, height: 5)
        dot.cornerRadius = 2.5
        dot.backgroundColor = fill.withAlphaComponent(0.96).cgColor
        dot.borderColor = border
        dot.borderWidth = 0.8
        root.layer?.addSublayer(dot)

        lbl.frame.origin = CGPoint(x: 11, y: 7 + (pillH - lbl.frame.height) * 0.5)
        root.addSubview(lbl)
        bp.contentView = root
        bp.setContentSize(root.frame.size)
        repositionBubbleIfVisible()
        bp.alphaValue = 1
        bp.orderFrontRegardless()

        if motion > 0 {
            let fadeIn = CABasicAnimation(keyPath: "opacity")
            fadeIn.fromValue = 0; fadeIn.toValue = 1; fadeIn.duration = 0.16
            root.layer?.add(fadeIn, forKey: "in")
        }

        let work = DispatchWorkItem { [weak self] in
            guard let self, let p = self.bubblePanel else { return }
            self.bubbleDismissWork = nil
            guard self.motion > 0 else { p.orderOut(nil); return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.18
                p.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                Task { @MainActor [weak self] in self?.bubblePanel?.orderOut(nil) }
            })
        }
        bubbleDismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    private func repositionBubbleIfVisible() {
        guard let bp = bubblePanel else { return }
        let vis = currentDesktopBounds.visibleFrame
        let anchor = panel.frame
        let sz = bp.frame.size
        let aboveY = anchor.maxY - 6
        let y = (aboveY + sz.height <= vis.maxY - 6) ? aboveY : max(vis.minY + 6, anchor.minY - sz.height - 2)
        let x = min(vis.maxX - sz.width - 8, max(vis.minX + 8, anchor.midX - sz.width * 0.5))
        let snapped = snapOrigin(CGPoint(x: x, y: y), for: bp)
        if bp.frame.origin != snapped { bp.setFrameOrigin(snapped) }
    }

    private func hideBubble() {
        bubbleDismissWork?.cancel(); bubbleDismissWork = nil
        bubblePanel?.orderOut(nil)
        bubblePanel?.alphaValue = 1
    }

    // MARK: - Pointer Handling (Living Pet Gestures vs Expanded Strip Drag)

    private func handleSurfaceMouseDown(_ event: NSEvent) {
        if collapsed && appearance.isCharacter && interactiveCompanionEnabled {
            beginLivingPetInteraction(event)
        } else {
            beginStripDrag(event)
        }
    }

    private func beginLivingPetInteraction(_ event: NSEvent) {
        reminderTask?.cancel(); reminder.hide()
        longPressWork?.cancel(); longPressWork = nil
        singleTapWork?.cancel(); singleTapWork = nil
        guard !dragging else { return }

        let now = ProcessInfo.processInfo.systemUptime
        let startScreenPt = NSEvent.mouseLocation
        let startOrigin = panel.frame.origin
        dragStart = startScreenPt
        dragOrigin = startOrigin
        livingInteraction.pointerDown(screenPoint: startScreenPt, now: now)

        if motion > 0 {
            livingBrain.body.impulseSquash(-1.8)
            syncLivingTimers()
        }

        let clickCount = event.clickCount
        let optionHeld = event.modifierFlags.contains(.option)

        // One-shot 0.35s long-press timer locks into 3-stage belly-rub petting
        if clickCount == 1 && !optionHeld && motion > 0 {
            let lpWork = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.longPressWork = nil
                let cmd = self.livingInteraction.triggerLongPressLock(now: ProcessInfo.processInfo.systemUptime)
                if cmd != .none {
                    self.livingBrain.handle(cmd, bounds: self.currentDesktopBounds)
                    self.drainLivingEffects()
                    self.syncLivingTimers()
                }
            }
            longPressWork = lpWork
            DispatchQueue.main.asyncAfter(deadline: .now() + LivingInteractionConfig.longPressThreshold, execute: lpWork)
        }

        if let dragMonitor { NSEvent.removeMonitor(dragMonitor) }
        dragMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] next in
            guard let self else { return next }
            let pt = NSEvent.mouseLocation
            let t = ProcessInfo.processInfo.systemUptime
            if next.type == .leftMouseDragged {
                let cmd = self.livingInteraction.pointerDragged(screenPoint: pt, now: t)
                if case .grabbed = cmd {
                    self.longPressWork?.cancel(); self.longPressWork = nil
                    self.dragging = true
                }
                if self.livingInteraction.pointerPhase == .dragging {
                    let dx = pt.x - startScreenPt.x
                    let dy = pt.y - startScreenPt.y
                    let newOrigin = CGPoint(x: startOrigin.x + dx, y: startOrigin.y + dy)
                    self.livingBrain.body.x = Double(newOrigin.x)
                    self.livingBrain.body.y = Double(newOrigin.y)
                    self.panel.setFrameOrigin(newOrigin)
                    self.repositionBubbleIfVisible()
                    if let hoveredScreen = NSScreen.screens.first(where: { $0.frame.contains(pt) }),
                       let sid = hoveredScreen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 {
                        if self.screenID != sid {
                            self.screenID = sid
                            self.cachedDesktopBoundsValue = nil
                            if self.persist { UserDefaults.standard.set(sid, forKey: "sidebarScreen") }
                        }
                    }
                }
                if cmd != .none {
                    self.livingBrain.handle(cmd, bounds: self.currentDesktopBounds)
                    self.drainLivingEffects()
                    self.syncLivingTimers()
                }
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
                    self.setCollapsed(false)
                    self.scheduleIdleCollapse()
                } else if immediate != .none {
                    if self.motion > 0 {
                        self.livingBrain.handle(immediate, bounds: self.currentDesktopBounds)
                        self.drainLivingEffects()
                        self.syncLivingTimers()
                    } else {
                        self.livingBrain.body.clamp(to: self.currentDesktopBounds)
                        self.panel.setFrameOrigin(self.livingBrain.body.origin)
                    }
                    self.persistLivingAnchor()
                } else if shouldScheduleTap {
                    let tapX = Double(pt.x)
                    let work = DispatchWorkItem { [weak self] in
                        guard let self else { return }
                        self.singleTapWork = nil
                        guard self.motion > 0 else { return }
                        let tapCmd = self.livingInteraction.confirmSingleTap(at: tapX, now: ProcessInfo.processInfo.systemUptime)
                        if tapCmd != .none {
                            self.livingBrain.handle(tapCmd, bounds: self.currentDesktopBounds)
                            self.drainLivingEffects()
                            self.syncLivingTimers()
                        }
                    }
                    self.singleTapWork = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + LivingInteractionConfig.doubleClickDisambig, execute: work)
                }
            }
            return nil
        }
    }

    private func persistLivingAnchor() {
        let vis = visibleScreen.visibleFrame
        let center = livingBrain.body.center(panelSize: DesktopBounds.defaultPetPanelSize)
        right = center.x >= vis.midX
        docked = SidebarLayout.shouldDock(center: center, screen: vis)
        floatingCenter = NSPoint(
            x: min(1, max(0, (center.x - vis.minX) / max(1, vis.width))),
            y: min(1, max(0, (center.y - vis.minY) / max(1, vis.height)))
        )
        if persist {
            let d = UserDefaults.standard
            d.set(right, forKey: "sidebarRight")
            d.set(docked, forKey: "sidebarDocked")
            d.set(screenID, forKey: "sidebarScreen")
            d.set(floatingCenter?.x, forKey: "sidebarAnchorX")
            d.set(floatingCenter?.y, forKey: "sidebarAnchorY")
        }
    }

    func continueDrag(at pointer: NSPoint) {
        guard dragging || livingInteraction.pointerPhase != .idle else { return }
        let t = ProcessInfo.processInfo.systemUptime
        if appearance.isCharacter && collapsed && interactiveCompanionEnabled {
            let cmd = livingInteraction.pointerDragged(screenPoint: pointer, now: t)
            if case .grabbed = cmd {
                longPressWork?.cancel(); longPressWork = nil
                dragging = true
            }
            if livingInteraction.pointerPhase == .dragging {
                let dx = pointer.x - dragStart.x, dy = pointer.y - dragStart.y
                let newOrigin = CGPoint(x: dragOrigin.x + dx, y: dragOrigin.y + dy)
                livingBrain.body.x = Double(newOrigin.x)
                livingBrain.body.y = Double(newOrigin.y)
                panel.setFrameOrigin(newOrigin)
            }
            if cmd != .none {
                livingBrain.handle(cmd, bounds: currentDesktopBounds)
                drainLivingEffects()
                syncLivingTimers()
            }
            return
        }
        let dx = pointer.x - dragStart.x, dy = pointer.y - dragStart.y
        if hypot(dx, dy) > 2 {
            panel.setFrameOrigin(NSPoint(x: dragOrigin.x + dx, y: dragOrigin.y + dy))
        }
    }

    func finishDrag(moved: Bool) {
        if let dragMonitor { NSEvent.removeMonitor(dragMonitor) }
        dragMonitor = nil
        longPressWork?.cancel(); longPressWork = nil
        if appearance.isCharacter && collapsed && interactiveCompanionEnabled && livingInteraction.pointerPhase != .idle {
            let pt = NSEvent.mouseLocation
            let t = ProcessInfo.processInfo.systemUptime
            dragging = false
            let (immediate, _) = livingInteraction.pointerUp(
                screenPoint: pt, clickCount: 1, optionHeld: false,
                bounds: currentDesktopBounds, petOrigin: panel.frame.origin, now: t
            )
            if immediate != .none {
                livingBrain.handle(immediate, bounds: currentDesktopBounds)
                drainLivingEffects()
                syncLivingTimers()
            }
            persistLivingAnchor()
            return
        }
        finishStripDrag(moved: moved)
    }

    private func beginStripDrag(_ event: NSEvent) {
        pauseLivingForOverlay()
        reminderTask?.cancel(); reminder.hide()
        guard !dragging else { return }
        dragStart = panel.convertPoint(toScreen: event.locationInWindow)
        cancelExpand(); cancelIdle(); dismiss(animated: false)
        dragging = true
        dragOrigin = panel.frame.origin
        var movedBeyondThreshold = false
        dragMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] next in
            guard let self else { return next }
            let pointer = NSEvent.mouseLocation
            let dx = pointer.x - self.dragStart.x, dy = pointer.y - self.dragStart.y
            if hypot(dx, dy) > 3 || movedBeyondThreshold {
                movedBeyondThreshold = true
                self.panel.setFrameOrigin(NSPoint(x: self.dragOrigin.x + dx, y: self.dragOrigin.y + dy))
            }
            if next.type == .leftMouseUp {
                self.finishStripDrag(moved: movedBeyondThreshold)
            }
            return nil
        }
    }

    private func finishStripDrag(moved: Bool) {
        if let dragMonitor { NSEvent.removeMonitor(dragMonitor) }
        dragMonitor = nil; dragging = false
        guard moved else {
            setCollapsed(false); scheduleIdleCollapse()
            return
        }
        let point = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
            ?? NSScreen.screens.first { $0.frame.contains(point) } ?? visibleScreen
        place(at: point, screen: screen, keepCollapsed: collapsed)
        pointerInBar = panel.frame.contains(NSEvent.mouseLocation)
        scheduleIdleCollapse()
        syncLivingTimers()
    }

    // MARK: - Detail Panel & Account Selection

    func hover(_ id: String) {
        guard !dragging else { return }
        cancelIdle(); setCollapsed(false)
        cancelClose(); hoverWork?.cancel(); hoverWork = nil
        cells.first { $0.id == id }?.highlight(true)
        guard !pinned else { return }
        if detail.isVisible { select(id, pin: false); return }
        let work = DispatchWorkItem { [weak self] in self?.hoverWork = nil; self?.select(id, pin: false) }
        hoverWork = work; DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    func leave(_ id: String) {
        hoverWork?.cancel(); hoverWork = nil
        if !(pinned && selectedID == id) { cells.first { $0.id == id }?.highlight(false) }
        scheduleClose(); scheduleIdleCollapse()
    }

    func select(_ id: String, pin: Bool) {
        guard panel.isVisible, accounts.contains(where: { $0.id == id }) else { return }
        cancelIdle(); setCollapsed(false)
        hoverWork?.cancel(); hoverWork = nil; cancelClose()
        if pin && pinned && selectedID == id { dismiss(animated: true); return }
        pinned = pin; model.pinned = pinned
        let changed = selectedID != id; selectedID = id
        for cell in cells { cell.highlight(cell.id == id) }
        selecting = true; onSelect?(id); selecting = false
        let wasVisible = detail.isVisible
        positionDetail(animated: wasVisible && changed)
        detail.alphaValue = 1
        if !wasVisible { detail.orderFrontRegardless() }
        if motion > 0 && (!wasVisible || changed) {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = wasVisible ? 0.72 : 0; fade.toValue = 1
            fade.duration = motion; fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            detailSurface.layer?.add(fade, forKey: "visibility")
        }
        if clock == nil {
            let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in guard let self, self.detail.isVisible else { return }; self.model.now = Date() }
            }
            timer.tolerance = 5; clock = timer; RunLoop.main.add(timer, forMode: .common)
        }
    }

    private func positionDetail(animated: Bool) {
        guard let cell = cells.first(where: { $0.id == selectedID }), let account = model.accounts.first else { return }
        let row = panel.convertToScreen(cell.convert(cell.bounds, to: nil))
        let height = OverviewLayout.height(windowCount: account.state.snapshot?.windows.count ?? 0,
                                          hasNotice: account.state.error != nil || account.state.stale, availableHeight: visibleScreen.visibleFrame.height)
        let frame = SidebarLayout.detailFrame(bar: panel.frame, rowY: row.midY, size: NSSize(width: OverviewLayout.width + 8, height: height), screen: visibleScreen.visibleFrame, right: right)
        detail.setFrame(frame, display: true)
        layoutDetailContent()
        detailSurface.layoutSubtreeIfNeeded()
    }

    private func layoutDetailContent() {
        let bounds = detailSurface.bounds
        guard bounds.width > 8, bounds.height > 0 else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        detailHost?.frame = NSRect(x: right ? 0 : 8, y: 0, width: bounds.width - 8, height: bounds.height)
        pointer.frame = bounds
        let row = cells.first { $0.id == selectedID }.map { panel.convertToScreen($0.convert($0.bounds, to: nil)) }
        let tipY = min(bounds.height - 20, max(20, (row?.midY ?? detail.frame.midY) - detail.frame.minY))
        let path = CGMutablePath()
        path.move(to: CGPoint(x: right ? bounds.width - 8 : 8, y: tipY - 6))
        path.addLine(to: CGPoint(x: right ? bounds.width : 0, y: tipY))
        path.addLine(to: CGPoint(x: right ? bounds.width - 8 : 8, y: tipY + 6)); path.closeSubpath()
        pointer.path = path
        CATransaction.commit()
    }

    func togglePin() {
        guard let selectedID else { return }
        if pinned { pinned = false; model.pinned = false; if !pointerInBar && !pointerInDetail { scheduleClose(); scheduleIdleCollapse() } }
        else { select(selectedID, pin: true) }
    }

    func cancelClose() {
        generation += 1; closeWork?.cancel(); closeWork = nil
        detailSurface.layer?.removeAnimation(forKey: "visibility"); detail.alphaValue = 1
    }

    func scheduleClose() {
        guard !pinned else { return }
        closeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.dismiss(animated: true) }
        closeWork = work; DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    func dismiss(animated: Bool) {
        hoverWork?.cancel(); hoverWork = nil; closeWork?.cancel(); closeWork = nil
        clock?.invalidate(); clock = nil; pinned = false; model.pinned = false; selectedID = nil
        for cell in cells { cell.highlight(false) }
        generation += 1; let token = generation
        detailSurface.layer?.removeAllAnimations()
        guard animated && motion > 0 && detail.isVisible else { detail.orderOut(nil); detail.alphaValue = 1; return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = detailSurface.layer?.presentation()?.opacity ?? 1; fade.toValue = 0
        fade.duration = motion; fade.fillMode = .forwards; fade.isRemovedOnCompletion = false
        detailSurface.layer?.add(fade, forKey: "visibility")
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.generation == token else { return }
            self.detail.orderOut(nil); self.detailSurface.layer?.removeAnimation(forKey: "visibility"); self.detail.alphaValue = 1; self.closeWork = nil
        }
        closeWork = work; DispatchQueue.main.asyncAfter(deadline: .now() + motion, execute: work)
    }

    func hide() {
        pendingRecoveryCelebration = false
        pauseLivingForOverlay()
        reminderTask?.cancel()
        reminder.stop()
        if let dragMonitor { NSEvent.removeMonitor(dragMonitor) }
        dragMonitor = nil; dragging = false
        cancelExpand(); cancelIdle(); dismiss(animated: false); cells.forEach { $0.stopAnimations() }
        surface.layer?.removeAllAnimations(); surface.stopChromeAnimation(); stopEmblemAnimations()
        pointerInBar = false; pointerInDetail = false; panel.orderOut(nil)
        // Release 100% of active GPU texture memory on hide/sleep/notch-mode switch.
        atlasLoadGeneration &+= 1
        livingStage.detachTextures()
        LivingCompanionAtlas.clearCache()
    }

    func place(at point: NSPoint, screen: NSScreen, keepCollapsed: Bool = false) {
        pauseLivingForOverlay()
        cancelExpand(); cancelIdle(); collapsed = keepCollapsed
        screenID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32
        cachedDesktopBoundsValue = nil
        right = point.x >= screen.visibleFrame.midX
        docked = SidebarLayout.shouldDock(center: point, screen: screen.visibleFrame)
        floatingCenter = NSPoint(x: min(1, max(0, (point.x - screen.visibleFrame.minX) / screen.visibleFrame.width)),
                                 y: min(1, max(0, (point.y - screen.visibleFrame.minY) / screen.visibleFrame.height)))
        let height = SidebarLayout.frame(count: cells.count, screen: screen.visibleFrame, right: right, fraction: 0.5).height
        let range = max(1, screen.visibleFrame.height - height - 24)
        fraction = Double(min(1, max(0, (point.y - height / 2 - screen.visibleFrame.minY - 12) / range)))
        xFraction = Double(min(1, max(0, (point.x - screen.visibleFrame.minX - 36) / max(1, screen.visibleFrame.width - 72))))

        if appearance.isCharacter {
            let bounds = DesktopBounds(visibleFrame: screen.visibleFrame, petPanelSize: DesktopBounds.defaultPetPanelSize)
            livingPositionInitialized = true
            let origin = bounds.origin(forFootCenter: point)
            livingBrain.body.x = Double(origin.x)
            livingBrain.body.y = Double(origin.y)
            if docked {
                livingBrain.body.x = right ? bounds.maxX : bounds.minX
                livingBrain.body.surface = right ? .rightWall : .leftWall
                livingBrain.forceStopAndRest(bounds: bounds)
            } else {
                livingBrain.body.surface = livingBrain.body.y <= bounds.floorY + 1 ? .floor : .air
                livingBrain.forceStopAndRest(bounds: bounds)
            }
        }

        position()
        if persist {
            let d = UserDefaults.standard
            d.set(right, forKey: "sidebarRight"); d.set(fraction, forKey: "sidebarPosition"); d.set(screenID, forKey: "sidebarScreen")
            d.set(docked, forKey: "sidebarDocked"); d.set(xFraction, forKey: "sidebarX")
            d.set(floatingCenter?.x, forKey: "sidebarAnchorX"); d.set(floatingCenter?.y, forKey: "sidebarAnchorY")
        }
        syncLivingTimers()
    }

    func showMenu(_ event: NSEvent?, _ view: NSView) {
        pauseLivingForOverlay()
        reminderTask?.cancel(); reminder.hide()
        cancelExpand(); cancelIdle(); dismiss(animated: false)
        onMenu?(event, view)
        scheduleIdleCollapse()
        syncLivingTimers()
    }
}

@MainActor extension AppDelegate {
    func sidebarAccounts() -> [OverviewAccount] {
        visibleTargets.map { candidate in
            OverviewAccount(id: candidate.id, title: accountAliases[candidate.id].flatMap { $0.isEmpty ? nil : $0 } ?? candidate.title,
                            subtitle: accountNames[candidate.id] ?? "", image: accountAvatars[candidate.id] ?? candidate.provider.icon,
                            state: states[candidate] ?? DisplayState())
        }
    }
    func updateSidebar() {
        guard displayMode == .sidebar else { sidebar?.hide(); return }
        panel?.orderOut(nil)
        guard !temporarilyHidden, !refreshSuspended, !visibleTargets.isEmpty else { sidebar?.hide(); return }
        if sidebar == nil {
            let controller = SidebarController(model: overviewModel, persist: !demo && !testMode)
            controller.acceptsInput = !testMode
            controller.onReminderRefresh = { [weak self] id in
                guard let self, !self.refreshSuspended, !self.temporarilyHidden,
                      let candidate = self.visibleTargets.first(where: { $0.id == id }) else { return nil }
                let started = self.states[candidate]?.loading == true ? (self.lastAttempt[candidate] ?? Date()) : Date()
                self.refresh(candidate, force: true)
                await self.refreshJobs[candidate.id]?.value
                guard !Task.isCancelled, !self.refreshSuspended, !self.temporarilyHidden,
                      let state = self.states[candidate], ReminderFreshness.accepts(state, since: started) else { return nil }
                return self.sidebarAccounts().first { $0.id == id }
            }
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
        overviewModel.settings = { [weak self] in guard let bar = self?.sidebar else { return }; bar.showMenu(nil, bar.detailSurface) }
        if sidebar?.detail.isVisible == true { updateOverview() }
        sidebar?.update(sidebarAccounts(), duration: motionDuration)
    }
}
