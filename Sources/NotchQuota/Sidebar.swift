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
    static let edgeHandleWidth: CGFloat = 10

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

    /// Smartly expands the vertical quota strip right next to an anchor rect, clamped strictly inside `screen`.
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

    /// Sleek 10pt edge-docked handle frame when idle auto-collapse is active.
    static func edgeHandleFrame(expanded: NSRect, screen: NSRect, right: Bool, count: Int) -> NSRect {
        let height = min(max(40, screen.height - 24), CGFloat(max(1, count)) * 18 + 18)
        let y = min(screen.maxY - height - 12, max(screen.minY + 12, expanded.midY - height / 2))
        let x = right ? screen.maxX - edgeHandleWidth : screen.minX
        return NSRect(x: x, y: y, width: edgeHandleWidth, height: height)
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

/// Non-activating panel that never steals focus.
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

/// Layer-backed sidebar cell featuring headline % plus dual 5h/7d micro-progress bars.
/// Tracking uses enter/exit events only, never polling.
final class SidebarCell: NSView {
    let id: String
    let halo = CAGradientLayer()
    let artwork = CALayer(), icon = CALayer(), number = CATextLayer()
    private let tile = CAGradientLayer()
    private let shortTrack = CALayer(), shortFill = CALayer()
    private let longTrack = CALayer(), longFill = CALayer()
    var enter: (() -> Void)?, leave: (() -> Void)?, click: (() -> Void)?
    var drag: ((NSEvent) -> Void)?, context: ((NSEvent, NSView) -> Void)?
    var motion: TimeInterval = 0.2
    private var tracking: NSTrackingArea?
    private var down: NSEvent?
    private var value: Double?, image: NSImage?, dimmed = false
    private var lastDualSummary: DualWindowSummary?
    private(set) var highlighted = false

    init(id: String) {
        self.id = id
        super.init(frame: NSRect(x: 0, y: 0, width: SidebarLayout.width, height: SidebarLayout.rowHeight))
        wantsLayer = true
        halo.frame = NSRect(x: 4, y: 0, width: 44, height: 54)
        halo.colors = [NSColor(red: 0.69, green: 0.59, blue: 1, alpha: 0.30).cgColor,
                       NSColor(red: 0.44, green: 0.87, blue: 0.84, alpha: 0.12).cgColor]
        halo.startPoint = CGPoint(x: 0, y: 1); halo.endPoint = CGPoint(x: 1, y: 0)
        halo.cornerRadius = 15; halo.cornerCurve = .continuous; halo.opacity = 0; layer?.addSublayer(halo)

        artwork.bounds = NSRect(x: 0, y: 0, width: 28, height: 28); artwork.position = NSPoint(x: 26, y: 37)
        tile.frame = artwork.bounds; tile.cornerRadius = 9; tile.cornerCurve = .continuous
        tile.colors = [NSColor(white: 1, alpha: 0.17).cgColor, NSColor(white: 1, alpha: 0.035).cgColor]
        tile.startPoint = CGPoint(x: 0, y: 1); tile.endPoint = CGPoint(x: 1, y: 0)
        tile.borderWidth = 0.5; tile.borderColor = NSColor(white: 1, alpha: 0.18).cgColor
        artwork.addSublayer(tile)

        icon.frame = NSRect(x: 4, y: 4, width: 20, height: 20); icon.contentsGravity = .resizeAspect
        icon.cornerRadius = 5; icon.masksToBounds = true; artwork.addSublayer(icon)

        number.frame = NSRect(x: 0, y: 8, width: 52, height: 14); number.fontSize = 10
        number.font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        number.alignmentMode = .center; number.foregroundColor = NSColor.white.cgColor

        let barW: CGFloat = 17
        let barH: CGFloat = 2
        let barActions: [String: CAAction] = ["bounds": NSNull(), "position": NSNull(), "frame": NSNull(), "backgroundColor": NSNull(), "opacity": NSNull()]
        shortTrack.frame = NSRect(x: 8, y: 3, width: barW, height: barH)
        shortTrack.cornerRadius = 1; shortTrack.backgroundColor = NSColor(white: 1, alpha: 0.12).cgColor
        shortTrack.actions = barActions
        shortFill.frame = NSRect(x: 0, y: 0, width: 0, height: barH)
        shortFill.cornerRadius = 1; shortFill.actions = barActions
        shortTrack.addSublayer(shortFill)

        longTrack.frame = NSRect(x: 27, y: 3, width: barW, height: barH)
        longTrack.cornerRadius = 1; longTrack.backgroundColor = NSColor(white: 1, alpha: 0.12).cgColor
        longTrack.actions = barActions
        longFill.frame = NSRect(x: 0, y: 0, width: 0, height: barH)
        longFill.cornerRadius = 1; longFill.actions = barActions
        longTrack.addSublayer(longFill)

        layer?.addSublayer(artwork)
        layer?.addSublayer(number)
        layer?.addSublayer(shortTrack)
        layer?.addSublayer(longTrack)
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
        let remaining = account.headlineRemaining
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
        if lastDualSummary != account.dualSummary || dimmed != stale {
            lastDualSummary = account.dualSummary
            applyMicroBar(fill: shortFill, track: shortTrack, window: account.dualSummary.shortWindow, stale: stale)
            applyMicroBar(fill: longFill, track: longTrack, window: account.dualSummary.longWindow, stale: stale)
        }
        CATransaction.commit()
        let label = account.title + (account.subtitle.isEmpty ? "" : " · " + account.subtitle)
        toolTip = nil; setAccessibilityLabel(label + " · " + (remaining.map { "\(Int($0))%" } ?? L10n.text("未知额度")))
    }

    private func applyMicroBar(fill: CALayer, track: CALayer, window: QuotaWindow?, stale: Bool) {
        guard let window else {
            track.opacity = 0.25
            fill.frame = NSRect(x: 0, y: 0, width: 0, height: 2)
            return
        }
        track.opacity = 1
        guard let rem = window.remaining else {
            fill.frame = NSRect(x: 0, y: 0, width: 0, height: 2)
            return
        }
        let maxW: CGFloat = 17
        let w = rem == 0 ? 2.5 : max(2.5, maxW * CGFloat(min(100, max(0, rem))) / 100.0)
        fill.frame = NSRect(x: 0, y: 0, width: w, height: 2)
        fill.backgroundColor = QuotaTint.color(stale ? nil : rem).cgColor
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
    private let handlePillsContainer = CALayer()
    private var handlePillLayers: [CALayer] = []
    var laidOut: (() -> Void)?
    private(set) var chromeVisible = true
    private(set) var handleVisible = false

    func applyFinish(_ appearance: SidebarAppearance = .kitsune) {
        let ink = NSColor(red: 0.10, green: 0.12, blue: 0.19, alpha: 1)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        finish.colors = [appearance.accent.blended(withFraction: 0.73, of: ink)!.cgColor,
                         NSColor(red: 0.10, green: 0.12, blue: 0.19, alpha: 1).cgColor,
                         appearance.accent.blended(withFraction: 0.84, of: ink)!.cgColor]
        finish.locations = [0, 0.52, 1]
        finish.startPoint = CGPoint(x: 0, y: 1); finish.endPoint = CGPoint(x: 1, y: 0)
        if finish.superlayer == nil { layer?.insertSublayer(finish, at: 0) }
        if handlePillsContainer.superlayer == nil { layer?.addSublayer(handlePillsContainer) }
        layer?.cornerCurve = .continuous
        layer?.borderWidth = chromeVisible ? 0.5 : 0
        layer?.borderColor = appearance.accent.blended(withFraction: 0.5, of: .white)!.withAlphaComponent(0.35).cgColor
        CATransaction.commit()
    }

    func setChromeVisible(_ visible: Bool) {
        chromeVisible = visible
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if !visible { finish.removeAllAnimations() }
        finish.opacity = visible ? 1 : 0
        layer?.backgroundColor = nil
        layer?.borderWidth = visible ? 0.5 : 0
        CATransaction.commit()
    }

    func configureEdgeHandle(visible: Bool, docked: Bool, right: Bool, accounts: [OverviewAccount], appearance: SidebarAppearance) {
        handleVisible = visible
        CATransaction.begin(); CATransaction.setDisableActions(true)
        handlePillsContainer.isHidden = !visible
        guard visible else {
            layer?.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMinYCorner, .layerMaxXMaxYCorner]
            CATransaction.commit()
            return
        }
        finish.opacity = 0.90
        layer?.borderWidth = 0.5
        layer?.borderColor = appearance.accent.withAlphaComponent(0.45).cgColor
        layer?.cornerRadius = docked ? 6 : 12
        if docked {
            layer?.maskedCorners = right
                ? [.layerMinXMinYCorner, .layerMinXMaxYCorner]
                : [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        } else {
            layer?.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        }

        let pills = accounts.prefix(8)
        while handlePillLayers.count < pills.count {
            let pill = CALayer()
            pill.cornerRadius = 1.5
            pill.actions = ["bounds": NSNull(), "position": NSNull(), "frame": NSNull(), "backgroundColor": NSNull()]
            handlePillsContainer.addSublayer(pill)
            handlePillLayers.append(pill)
        }
        while handlePillLayers.count > pills.count {
            handlePillLayers.popLast()?.removeFromSuperlayer()
        }
        layoutHandlePills(accounts: Array(pills))
        CATransaction.commit()
    }

    private func layoutHandlePills(accounts: [OverviewAccount]? = nil) {
        guard !handlePillsContainer.isHidden else { return }
        handlePillsContainer.frame = bounds
        let count = handlePillLayers.count
        guard count > 0 else { return }
        let pillW: CGFloat = min(4, max(3, bounds.width - 5))
        let pillH: CGFloat = 10
        let gap: CGFloat = 6
        let totalH = CGFloat(count) * pillH + CGFloat(count - 1) * gap
        let startY = (bounds.height - totalH) * 0.5
        let x = (bounds.width - pillW) * 0.5
        for (idx, pill) in handlePillLayers.enumerated() {
            let y = startY + CGFloat(count - idx - 1) * (pillH + gap)
            pill.frame = CGRect(x: x, y: y, width: pillW, height: pillH)
            if let accounts, idx < accounts.count {
                let acc = accounts[idx]
                let stale = acc.state.stale || acc.state.error != nil
                pill.backgroundColor = QuotaTint.color(stale ? nil : acc.headlineRemaining).cgColor
            }
        }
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
        layoutHandlePills()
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

/// Focused, sleek vertical quota sidebar controller with 10pt edge-docked handle auto-collapse.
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
    private(set) var idleWork: DispatchWorkItem?
    private(set) var expandWork: DispatchWorkItem?
    private var pointerInBar = false, pointerInDetail = false, dragging = false
    private var dragStart = NSPoint.zero, dragOrigin = NSPoint.zero
    private var dragMonitor: Any?

    private(set) var appearance: SidebarAppearance = .kitsune
    private var screenID: UInt32?
    private var motion: TimeInterval = 0.2
    private var generation = 0
    private var selecting = false
    private var accounts: [OverviewAccount] = []
    private var visibleScreen: NSScreen {
        let screens = NSScreen.screens
        let ids = screens.compactMap { $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 }
        let initial = screenID == nil ? screens.first { $0.frame.contains(NSEvent.mouseLocation) }
            .flatMap { $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 } : nil
        let resolved = SidebarLayout.displayID(saved: screenID, available: ids, initial: initial)
        if resolved != screenID {
            screenID = resolved
            if persist { UserDefaults.standard.set(resolved, forKey: "sidebarScreen") }
        }
        return screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32) == resolved } ?? screens[0]
    }

    var onSelect: ((String) -> Void)?, onMenu: ((NSEvent?, NSView) -> Void)?
    var acceptsInput = true
    let persist: Bool

    init(model: OverviewModel, persist: Bool) {
        self.model = model; self.persist = persist
        let mainPanel = LivingFloatingPanel(frame: .zero, title: L10n.text("AetherNotchQuota 侧边栏"))
        panel = mainPanel
        let detailPanel = LivingFloatingPanel(frame: .zero, title: L10n.text("AetherNotchQuota 账号详情"))
        detailPanel.allowKey = true
        detail = detailPanel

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
            appearance = .restored(d.string(forKey: SidebarAppearance.preferenceKey))
        }

        panel.contentView = surface; surface.layer?.backgroundColor = nil
        surface.applyFinish(appearance)
        surface.layer?.cornerRadius = 26; surface.layer?.masksToBounds = true
        scroll.drawsBackground = false; scroll.hasVerticalScroller = false; scroll.hasHorizontalScroller = false
        scroll.documentView = document; surface.addSubview(scroll)
        scroll.autoresizingMask = [.width, .height]

        surface.entered = { [weak self] in if self?.acceptsInput == true { self?.enterBar() } }
        surface.exited = { [weak self] in if self?.acceptsInput == true { self?.exitBar() } }
        surface.drag = { [weak self] event in if self?.acceptsInput == true { self?.beginStripDrag(event) } }
        surface.context = { [weak self] event, view in if self?.acceptsInput == true { self?.showMenu(event, view) } }

        detail.contentView = detailSurface
        detailSurface.applyFinish(appearance)
        detailSurface.layer?.masksToBounds = false
        let host = NSHostingView(rootView: QuotaOverview(model: model).preferredColorScheme(.dark))
        detailHost = host; host.wantsLayer = true
        host.sizingOptions = []
        host.layer?.cornerRadius = 16; host.layer?.masksToBounds = true
        host.frame = detailSurface.bounds; host.autoresizingMask = []; detailSurface.addSubview(host)
        detailSurface.laidOut = { [weak self] in self?.layoutDetailContent() }
        pointer.fillColor = NSColor(white: 0.045, alpha: 1).cgColor; detailSurface.layer?.addSublayer(pointer)

        detailSurface.entered = { [weak self] in if self?.acceptsInput == true { self?.pointerInDetail = true; self?.cancelIdle(); self?.cancelClose() } }
        detailSurface.exited = { [weak self] in if self?.acceptsInput == true { self?.pointerInDetail = false; self?.scheduleClose(); self?.scheduleIdleCollapse() } }
    }

    func setAppearance(_ value: SidebarAppearance) {
        let resolved = value.resolvedLivingSpirit
        guard appearance != resolved else { return }
        appearance = resolved
        model.sidebarAppearance = resolved
        surface.applyFinish(resolved)
        detailSurface.applyFinish(resolved)
        cells.forEach { $0.applyAppearance(resolved) }
        position()
        if persist { UserDefaults.standard.set(resolved.rawValue, forKey: SidebarAppearance.preferenceKey) }
    }

    private func cancelExpand() { expandWork?.cancel(); expandWork = nil }

    // MARK: - Data Updates (Background Refresh NEVER Expands or Resets Timers)

    func update(_ values: [OverviewAccount], duration: TimeInterval) {
        motion = duration; accounts = values
        surface.setAccessibilityLabel(L10n.text("AetherNotchQuota 侧边栏"))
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
        if collapsed {
            surface.configureEdgeHandle(visible: true, docked: docked, right: right, accounts: values, appearance: appearance)
        }
        if duration == 0 {
            for cell in cells { cell.stopAnimations() }
            detailSurface.layer?.removeAllAnimations(); surface.layer?.removeAllAnimations()
            surface.stopChromeAnimation()
        }
        let becameVisible = !panel.isVisible && !values.isEmpty
        if becameVisible {
            position()
            panel.orderFrontRegardless()
            scheduleIdleCollapse()
        }
        if !selecting, detail.isVisible, let selectedID, values.contains(where: { $0.id == selectedID }) {
            positionDetail(animated: false)
        }
    }

    // MARK: - Positioning & Edge-Handle Collapse

    func position() {
        guard !dragging else { return }
        let screen = visibleScreen
        var expanded = expandedFrame(on: screen)
        if collapsed, !docked, let anchor = floatingCenter {
            expanded.origin.x = screen.visibleFrame.minX + anchor.x * screen.visibleFrame.width - expanded.width / 2
            expanded.origin.y = screen.visibleFrame.minY + anchor.y * screen.visibleFrame.height - expanded.height / 2
        }
        let frame: NSRect
        if collapsed {
            if docked {
                frame = SidebarLayout.edgeHandleFrame(expanded: expanded, screen: screen.visibleFrame, right: right, count: cells.count)
            } else {
                frame = SidebarLayout.collapsedFrame(expanded: expanded, screen: screen.visibleFrame, docked: false, right: right, peeking: false, scale: 1, halfHidden: false, gesturePadding: 0)
            }
        } else {
            frame = expanded
        }

        if let livingPanel = panel as? LivingFloatingPanel {
            livingPanel.allowKey = !collapsed
        }
        panel.setFrame(frame, display: true)
        scroll.isHidden = collapsed
        surface.setChromeVisible(!collapsed)
        surface.configureEdgeHandle(visible: collapsed, docked: docked, right: right, accounts: accounts, appearance: appearance)
        if !collapsed {
            surface.layer?.cornerRadius = 26
            surface.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMinYCorner, .layerMaxXMaxYCorner]
            surface.layer?.masksToBounds = true
            scroll.frame = NSRect(x: 0, y: 10, width: frame.width, height: max(0, frame.height - 20))
            document.frame = NSRect(x: 0, y: 0, width: 52, height: CGFloat(cells.count) * SidebarLayout.rowHeight)
            for (index, cell) in cells.enumerated() {
                cell.frame.origin = NSPoint(x: 0, y: CGFloat(cells.count - index - 1) * SidebarLayout.rowHeight)
            }
            if !cells.isEmpty {
                document.scroll(NSPoint(x: 0, y: max(0, document.bounds.height - scroll.bounds.height)))
            }
        }
    }

    func expandedFrame(on screen: NSScreen) -> NSRect {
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
        pointerInBar = true; cancelIdle(); cancelExpand()
        guard !dragging else { return }
        setCollapsed(false)
    }

    func exitBar() {
        pointerInBar = false
        scheduleIdleCollapse()
    }

    func setCollapsed(_ value: Bool) {
        guard collapsed != value, !dragging, !value || (!pinned && !pointerInBar && !pointerInDetail) else { return }
        cancelIdle(); cancelExpand()
        if value { dismiss(animated: false) }
        let old = panel.frame
        surface.layer?.removeAnimation(forKey: "fold")
        cells.forEach { $0.stopAnimations() }
        collapsed = value
        position()
        let new = panel.frame

        guard motion > 0, panel.isVisible else { return }
        panel.setFrame(old, display: false)
        NSAnimationContext.runAnimationGroup { c in
            c.duration = value ? 0.22 : 0.24
            c.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.75, 0.25, 1)
            panel.animator().setFrame(new, display: true)
        }
        if !value {
            surface.animateChrome(from: 0, duration: 0.24)
            for (index, cell) in cells.filter({ $0.frame.intersects(scroll.documentVisibleRect) }).enumerated() {
                let reveal = CAAnimationGroup()
                let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = 0; fade.toValue = 1
                let rise = CABasicAnimation(keyPath: "transform.translation.x"); rise.fromValue = right ? 9 : -9; rise.toValue = 0
                let pop = CAKeyframeAnimation(keyPath: "transform.scale")
                pop.values = [0.85, 1.03, 1]; pop.keyTimes = [0, 0.65, 1]
                reveal.animations = [fade, rise, pop]; reveal.duration = 0.24
                reveal.beginTime = CACurrentMediaTime() + min(Double(index) * 0.02, 0.08)
                reveal.fillMode = .backwards
                reveal.timingFunction = CAMediaTimingFunction(name: .easeOut)
                cell.layer?.add(reveal, forKey: "unfold")
            }
        }
    }

    func toggleAutoCollapse() {
        autoCollapse.toggle(); cancelIdle()
        if autoCollapse { scheduleIdleCollapse() } else { setCollapsed(false) }
        if persist { UserDefaults.standard.set(autoCollapse, forKey: "sidebarAutoCollapse") }
    }

    func screenChanged() {
        cancelExpand(); cancelIdle(); dismiss(animated: false)
        position()
        scheduleIdleCollapse()
    }

    // MARK: - Strip Dragging & Multi-Screen Placement

    private func beginStripDrag(_ event: NSEvent) {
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
                self.finishDrag(moved: movedBeyondThreshold)
            }
            return nil
        }
    }

    func continueDrag(at pointer: NSPoint) {
        guard dragging else { return }
        let dx = pointer.x - dragStart.x, dy = pointer.y - dragStart.y
        if hypot(dx, dy) > 2 {
            panel.setFrameOrigin(NSPoint(x: dragOrigin.x + dx, y: dragOrigin.y + dy))
        }
    }

    func finishDrag(moved: Bool) {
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
    }

    func place(at point: NSPoint, screen: NSScreen, keepCollapsed: Bool = false) {
        cancelExpand(); cancelIdle(); collapsed = keepCollapsed
        screenID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32
        right = point.x >= screen.visibleFrame.midX
        docked = SidebarLayout.shouldDock(center: point, screen: screen.visibleFrame)
        floatingCenter = NSPoint(x: min(1, max(0, (point.x - screen.visibleFrame.minX) / screen.visibleFrame.width)),
                                 y: min(1, max(0, (point.y - screen.visibleFrame.minY) / screen.visibleFrame.height)))
        let height = SidebarLayout.frame(count: cells.count, screen: screen.visibleFrame, right: right, fraction: 0.5).height
        let range = max(1, screen.visibleFrame.height - height - 24)
        fraction = Double(min(1, max(0, (point.y - height / 2 - screen.visibleFrame.minY - 12) / range)))
        xFraction = Double(min(1, max(0, (point.x - screen.visibleFrame.minX - 36) / max(1, screen.visibleFrame.width - 72))))
        position()
        if persist {
            let d = UserDefaults.standard
            d.set(right, forKey: "sidebarRight"); d.set(fraction, forKey: "sidebarPosition"); d.set(screenID, forKey: "sidebarScreen")
            d.set(docked, forKey: "sidebarDocked"); d.set(xFraction, forKey: "sidebarX")
            d.set(floatingCenter?.x, forKey: "sidebarAnchorX"); d.set(floatingCenter?.y, forKey: "sidebarAnchorY")
        }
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
        let height = OverviewLayout.height(
            windowCount: account.state.snapshot?.windows.count ?? 0,
            hasNotice: account.state.error != nil || account.state.stale,
            availableHeight: visibleScreen.visibleFrame.height,
            hasSecondarySection: !account.hiddenWindowIDs.isEmpty
        )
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
        guard selectedID != nil else { return }
        pinned.toggle(); model.pinned = pinned
        if !pinned { scheduleClose(); scheduleIdleCollapse() } else { cancelIdle() }
    }

    func cancelClose() { closeWork?.cancel(); closeWork = nil }
    func scheduleClose() {
        cancelClose()
        guard detail.isVisible, !pinned, !pointerInBar, !pointerInDetail else { return }
        let work = DispatchWorkItem { [weak self] in self?.closeWork = nil; self?.dismiss(animated: true) }
        closeWork = work; DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    func dismiss(animated: Bool) {
        hoverWork?.cancel(); hoverWork = nil; cancelClose()
        pinned = false; model.pinned = false; selectedID = nil
        clock?.invalidate(); clock = nil
        for cell in cells { cell.highlight(false) }
        guard detail.isVisible else { return }
        generation += 1; let token = generation
        guard animated && motion > 0 else { detail.orderOut(nil); return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1; fade.toValue = 0; fade.duration = motion
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        detailSurface.layer?.add(fade, forKey: "visibility")
        NSAnimationContext.runAnimationGroup { c in c.duration = motion; detail.animator().alphaValue = 0 } completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else { return }
                if self.selectedID == nil { self.detail.orderOut(nil); self.detail.alphaValue = 1 }
            }
        }
    }

    func hide() {
        if let dragMonitor { NSEvent.removeMonitor(dragMonitor) }
        dragMonitor = nil; dragging = false
        cancelExpand(); cancelIdle(); dismiss(animated: false); cells.forEach { $0.stopAnimations() }
        surface.layer?.removeAllAnimations(); surface.stopChromeAnimation()
        pointerInBar = false; pointerInDetail = false; panel.orderOut(nil)
    }

    func showMenu(_ event: NSEvent?, _ view: NSView) {
        cancelExpand(); cancelIdle(); dismiss(animated: false)
        onMenu?(event, view)
        scheduleIdleCollapse()
    }
}
