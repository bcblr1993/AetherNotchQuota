import AppKit
import CoreGraphics
import Foundation
import QuartzCore

// MARK: - Pre-Allocated Pencil-Contour Micro-FX Particle Model

enum LivingMicroFXKind: Equatable {
    case heart
    case sparkle
    case musicNote
    case zzz
    case sweat
    case exclamation
    case question
    case dustPuff
    case speedLine
    case dizzyStar
}

struct LivingMicroFXParticle {
    var kind: LivingMicroFXKind
    var x: Double        // relative to stage center (+right)
    var y: Double        // relative to stage center (+up)
    var vx: Double = 0
    var vy: Double = 0
    var scale: Double = 1.0
    var rotation: Double = 0
    var age: Double = 0
    var lifetime: Double = 0.9
    var tint: NSColor? = nil

    var progress: Double { min(1, max(0, age / max(0.05, lifetime))) }
    var isAlive: Bool { age < lifetime }
    var opacity: Double {
        let u = progress
        if u < 0.16 { return u / 0.16 }
        if u > 0.72 { return max(0, (1.0 - u) / 0.28) }
        return 1.0
    }
}

private func livingRGB(_ hex: UInt32, alpha: CGFloat = 1.0) -> NSColor {
    NSColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
        green: CGFloat((hex >> 8) & 0xFF) / 255.0,
        blue: CGFloat(hex & 0xFF) / 255.0,
        alpha: alpha
    )
}

// MARK: - Zero-Allocation Micro-FX Layer (No Sublayer Churn, Never Draws at Rest)

final class LivingMicroFXLayer: CALayer {
    var particles: [LivingMicroFXParticle] = []
    var accentColor: NSColor = SidebarAppearance.kitsune.accent

    override func draw(in ctx: CGContext) {
        guard !particles.isEmpty else { return }
        ctx.setShouldAntialias(true)
        ctx.setAllowsAntialiasing(true)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        let cx = bounds.midX
        let cy = bounds.midY
        let ink = livingRGB(0x3B2F44).cgColor

        for p in particles where p.isAlive && p.opacity > 0.01 {
            ctx.saveGState()
            ctx.setAlpha(CGFloat(p.opacity))
            ctx.translateBy(x: cx + CGFloat(p.x), y: cy + CGFloat(p.y))
            ctx.rotate(by: CGFloat(p.rotation))
            let pop = p.progress < 0.18 ? (0.65 + 0.45 * (p.progress / 0.18)) : 1.0
            let sc = CGFloat(p.scale * pop)
            ctx.scaleBy(x: sc, y: sc)

            switch p.kind {
            case .heart:
                let path = CGMutablePath()
                path.move(to: CGPoint(x: 0, y: -5.5))
                path.addCurve(to: CGPoint(x: 0, y: 3.6), control1: CGPoint(x: -10, y: 1.2), control2: CGPoint(x: -6.2, y: 9.0))
                path.addCurve(to: CGPoint(x: 0, y: -5.5), control1: CGPoint(x: 6.2, y: 9.0), control2: CGPoint(x: 10, y: 1.2))
                path.closeSubpath()
                ctx.addPath(path)
                ctx.setFillColor((p.tint ?? livingRGB(0xF17D8E)).cgColor)
                ctx.fillPath()
                ctx.addPath(path)
                ctx.setStrokeColor(ink); ctx.setLineWidth(1.15); ctx.strokePath()

            case .sparkle, .dizzyStar:
                let path = CGMutablePath()
                let rOut: CGFloat = p.kind == .dizzyStar ? 6.5 : 7.5
                let rIn: CGFloat = rOut * 0.36
                let pts = p.kind == .dizzyStar ? 10 : 8
                for i in 0..<pts {
                    let a = CGFloat(i) * .pi / CGFloat(pts / 2)
                    let r = i.isMultiple(of: 2) ? rOut : rIn
                    let pt = CGPoint(x: cos(a) * r, y: sin(a) * r)
                    if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                }
                path.closeSubpath()
                ctx.addPath(path)
                ctx.setFillColor((p.tint ?? livingRGB(0xF7CD5B)).cgColor)
                ctx.fillPath()
                ctx.addPath(path)
                ctx.setStrokeColor(ink); ctx.setLineWidth(1.0); ctx.strokePath()

            case .musicNote:
                ctx.setFillColor((p.tint ?? accentColor).cgColor)
                ctx.setStrokeColor(ink); ctx.setLineWidth(1.15)
                ctx.fillEllipse(in: CGRect(x: -4.8, y: -5.5, width: 6.2, height: 4.5))
                ctx.strokeEllipse(in: CGRect(x: -4.8, y: -5.5, width: 6.2, height: 4.5))
                ctx.setLineWidth(1.8)
                ctx.move(to: CGPoint(x: 0.9, y: -3.0)); ctx.addLine(to: CGPoint(x: 0.9, y: 7.5))
                ctx.addQuadCurve(to: CGPoint(x: 6.5, y: 3.2), control: CGPoint(x: 6.5, y: 7.0))
                ctx.strokePath()

            case .zzz:
                ctx.setStrokeColor((p.tint ?? livingRGB(0x7E78B8)).cgColor)
                ctx.setLineWidth(2.1)
                ctx.move(to: CGPoint(x: -4.8, y: 4.4)); ctx.addLine(to: CGPoint(x: 4.8, y: 4.4))
                ctx.addLine(to: CGPoint(x: -4.8, y: -4.4)); ctx.addLine(to: CGPoint(x: 4.8, y: -4.4))
                ctx.strokePath()

            case .sweat:
                let path = CGMutablePath()
                path.move(to: CGPoint(x: 0, y: 7.0))
                path.addCurve(to: CGPoint(x: 0, y: -5.5), control1: CGPoint(x: -5.5, y: -0.8), control2: CGPoint(x: -4.5, y: -5.5))
                path.addCurve(to: CGPoint(x: 0, y: 7.0), control1: CGPoint(x: 4.5, y: -5.5), control2: CGPoint(x: 5.5, y: -0.8))
                path.closeSubpath()
                ctx.addPath(path)
                ctx.setFillColor(livingRGB(0x7CC3EA).cgColor); ctx.fillPath()
                ctx.addPath(path)
                ctx.setStrokeColor(ink); ctx.setLineWidth(1.1); ctx.strokePath()

            case .exclamation:
                let col = (p.tint ?? livingRGB(0xE86E3E)).cgColor
                ctx.setStrokeColor(col); ctx.setLineWidth(3.0)
                ctx.move(to: CGPoint(x: 0, y: 7.5)); ctx.addLine(to: CGPoint(x: 0, y: -1.2)); ctx.strokePath()
                ctx.setFillColor(col); ctx.fillEllipse(in: CGRect(x: -1.9, y: -6.8, width: 3.8, height: 3.8))

            case .question:
                let col = (p.tint ?? accentColor).cgColor
                ctx.setStrokeColor(col); ctx.setLineWidth(2.4)
                let path = CGMutablePath()
                path.move(to: CGPoint(x: -3.6, y: 4.0))
                path.addCurve(to: CGPoint(x: 3.6, y: 4.2), control1: CGPoint(x: -3.6, y: 8.2), control2: CGPoint(x: 3.6, y: 8.2))
                path.addCurve(to: CGPoint(x: 0, y: -1.0), control1: CGPoint(x: 3.6, y: 1.2), control2: CGPoint(x: 0, y: 1.2))
                ctx.addPath(path); ctx.strokePath()
                ctx.setFillColor(col); ctx.fillEllipse(in: CGRect(x: -1.6, y: -6.2, width: 3.2, height: 3.2))

            case .dustPuff:
                let r = CGFloat(5.2 + 4.4 * p.progress)
                let col = accentColor.blended(withFraction: 0.72, of: .white) ?? livingRGB(0xE7DCD0)
                ctx.setFillColor(col.withAlphaComponent(0.76).cgColor)
                ctx.fillEllipse(in: CGRect(x: -r, y: -r * 0.7, width: r * 2, height: r * 1.4))
                ctx.fillEllipse(in: CGRect(x: -r * 0.5, y: -r * 0.2, width: r * 1.4, height: r * 1.1))

            case .speedLine:
                ctx.setStrokeColor((p.tint ?? accentColor).withAlphaComponent(0.75).cgColor)
                ctx.setLineWidth(2.0)
                ctx.move(to: CGPoint(x: -10, y: 0)); ctx.addLine(to: CGPoint(x: 10, y: 0))
                ctx.move(to: CGPoint(x: -6, y: 4.5)); ctx.addLine(to: CGPoint(x: 6, y: 4.5))
                ctx.strokePath()
            }
            ctx.restoreGState()
        }
    }
}

// MARK: - GPU Sprite + 2D Physics CALayer Stage (128×128pt Default)

struct LivingSpriteRenderState {
    var clip: LivingCompanionClipID = .sitIdle
    var clipElapsed: Double = 0
    var facing: LivingHorizontalFacing = .left
    var squashY: Double = 1.0
    var skewX: Double = 0.0
    var rotZ: Double = 0.0        // grounded tilt
    var airRotZ: Double = 0.0     // scruff pendulum swing
    var scruffPinned: Bool = false
    var wallSide: Int = 0         // -1 left wall, +1 right wall, 0 floor/air
    var heightAboveFloor: Double = 0
    var localOffsetX: Double = 0
    var localOffsetY: Double = 0
    var particles: [LivingMicroFXParticle] = []
}

/// GPU-backed living spirit renderer: single `contentsRect` UV texture + height-coupled contact shadow + pre-allocated FX layer.
/// Enforces `stage.frame = bounds` to prevent any CALayer sub-rect clipping.
final class LivingCompanionStage: CALayer {
    private(set) var spirit: SidebarAppearance
    private(set) var atlas: LivingCompanionAtlas?
    private(set) var spriteDisplaySize: CGFloat

    let shadowLayer = CAShapeLayer()
    let spriteLayer = CALayer()
    let fxLayer = LivingMicroFXLayer()

    private var lastFrameIndex: Int = -1
    private var lastState = LivingSpriteRenderState()

    init(
        spirit: SidebarAppearance = .kitsune,
        atlas: LivingCompanionAtlas? = nil,
        stageSize: CGSize = DesktopBounds.defaultPetPanelSize,
        spriteSize: CGFloat = DesktopBounds.defaultSpriteDisplaySize
    ) {
        let resolved = spirit.resolvedLivingSpirit
        self.spirit = resolved
        self.atlas = atlas
        self.spriteDisplaySize = spriteSize
        super.init()

        // Anti-clipping iron law: stage frame always matches container bounds origin (0, 0).
        frame = CGRect(origin: .zero, size: stageSize)
        masksToBounds = false
        actions = ["bounds": NSNull(), "position": NSNull(), "transform": NSNull(), "opacity": NSNull(), "frame": NSNull()]

        // Lightweight true-ellipse ground contact shadow (replaces expensive macOS window shadow passes)
        let shW = spriteSize * 0.54
        let shH: CGFloat = 11.0
        shadowLayer.bounds = CGRect(x: 0, y: 0, width: shW, height: shH)
        shadowLayer.path = CGPath(ellipseIn: shadowLayer.bounds, transform: nil)
        shadowLayer.fillColor = livingRGB(0x2F2638, alpha: 0.16).cgColor
        shadowLayer.position = CGPoint(x: stageSize.width * 0.5, y: DesktopBounds.footInsetInPanel - 1.0)
        shadowLayer.actions = ["transform": NSNull(), "opacity": NSNull(), "position": NSNull(), "bounds": NSNull(), "path": NSNull()]
        addSublayer(shadowLayer)

        // Single GPU-backed sprite layer stepped purely via contentsRect UV slicing
        spriteLayer.bounds = CGRect(x: 0, y: 0, width: spriteSize, height: spriteSize)
        spriteLayer.contentsGravity = .resizeAspect
        spriteLayer.minificationFilter = .trilinear
        spriteLayer.magnificationFilter = .linear
        spriteLayer.actions = [
            "contents": NSNull(), "contentsRect": NSNull(), "transform": NSNull(),
            "position": NSNull(), "anchorPoint": NSNull(), "opacity": NSNull(), "bounds": NSNull()
        ]
        addSublayer(spriteLayer)

        fxLayer.frame = bounds
        fxLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
        fxLayer.accentColor = resolved.accent
        fxLayer.actions = ["contents": NSNull(), "opacity": NSNull(), "frame": NSNull()]
        addSublayer(fxLayer)

        bindSpriteContents()
        apply(LivingSpriteRenderState())
    }

    override init(layer: Any) {
        let src = layer as! LivingCompanionStage
        self.spirit = src.spirit
        self.atlas = src.atlas
        self.spriteDisplaySize = src.spriteDisplaySize
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Switches active spirit & single GPU atlas cleanly without implicit Core Animation transitions.
    func configure(spirit style: SidebarAppearance, atlas newAtlas: LivingCompanionAtlas?) {
        let resolved = style.resolvedLivingSpirit
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.spirit = resolved
        self.atlas = newAtlas
        self.lastFrameIndex = -1
        fxLayer.accentColor = resolved.accent
        bindSpriteContents()
        CATransaction.commit()
        apply(lastState)
    }

    /// Immediately detaches GPU texture references from `spriteLayer` so `LivingCompanionAtlas.clearCache()`
    /// frees 100% of VRAM/RAM when the companion is hidden, switched to notch-only, or the Mac sleeps.
    func detachTextures() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        atlas = nil
        lastFrameIndex = -1
        spriteLayer.contents = nil
        spriteLayer.contentsRect = CGRect(x: 0, y: 0, width: 1, height: 1)
        if !fxLayer.particles.isEmpty {
            fxLayer.particles = []
            fxLayer.setNeedsDisplay()
        }
        CATransaction.commit()
    }

    /// Enforces `stage.frame = bounds` inside host `NSView.layout()`.
    func syncToContainerBounds(_ containerBounds: CGRect, spriteSize: CGFloat? = nil) {
        let targetSprite = spriteSize ?? spriteDisplaySize
        guard frame != containerBounds || targetSprite != spriteDisplaySize else { return }
        updateStageMetrics(stageSize: containerBounds.size, spriteSize: targetSprite)
    }

    func updateStageMetrics(stageSize: CGSize, spriteSize: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.spriteDisplaySize = spriteSize
        frame = CGRect(origin: .zero, size: stageSize)
        let shW = spriteSize * 0.54
        let shH: CGFloat = 11.0
        shadowLayer.bounds = CGRect(x: 0, y: 0, width: shW, height: shH)
        shadowLayer.path = CGPath(ellipseIn: shadowLayer.bounds, transform: nil)
        spriteLayer.bounds = CGRect(x: 0, y: 0, width: spriteSize, height: spriteSize)
        fxLayer.frame = bounds
        CATransaction.commit()
        apply(lastState)
    }

    func updateBackingScale(_ scale: CGFloat) {
        let safeScale = max(1.0, scale)
        if fxLayer.contentsScale != safeScale {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            fxLayer.contentsScale = safeScale
            CATransaction.commit()
        }
    }

    private func bindSpriteContents() {
        if let atlas {
            spriteLayer.contents = atlas.texture
            spriteLayer.contentsRect = atlas.contentsRect(forFrame: 0)
        } else {
            // Graceful fallback to static 256px portrait when atlas is absent
            spriteLayer.contents = SidebarMascotArtwork.image(for: spirit)
            spriteLayer.contentsRect = CGRect(x: 0, y: 0, width: 1, height: 1)
        }
    }

    func apply(_ state: LivingSpriteRenderState) {
        lastState = state

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let anchorMode: LivingSpriteAnchorMode
        let footNormY: CGFloat

        if let atlas {
            if spriteLayer.contents == nil {
                spriteLayer.contents = atlas.texture
                lastFrameIndex = -1
            }
            let frameIdx = atlas.frameIndex(clip: state.clip, elapsed: state.clipElapsed)
            anchorMode = atlas.anchorMode(forFrame: frameIdx)
            footNormY = CGFloat(atlas.footNormY(forFrame: frameIdx))
            if frameIdx != lastFrameIndex {
                spriteLayer.contentsRect = atlas.contentsRect(forFrame: frameIdx)
                lastFrameIndex = frameIdx
            }
        } else {
            anchorMode = state.scruffPinned ? .scruff : (state.wallSide != 0 ? .wallRight : .ground)
            footNormY = 10.0 / 192.0
        }

        // Canonical grounded poses face LEFT; canonical wall poses cling to RIGHT wall.
        let mirrorX: CGFloat
        if state.wallSide != 0 {
            mirrorX = state.wallSide < 0 ? -1.0 : 1.0
        } else {
            mirrorX = state.facing == .right ? -1.0 : 1.0
        }

        let sy = max(0.65, min(1.32, state.squashY))
        let sx = 1.0 + ((1.0 / sqrt(sy)) - 1.0) * 0.85

        let groundY = DesktopBounds.footInsetInPanel
        let anchor: CGPoint
        let pos: CGPoint
        if state.scruffPinned || anchorMode == .scruff {
            anchor = CGPoint(x: 0.5, y: 0.88)
            pos = CGPoint(
                x: bounds.midX + CGFloat(state.localOffsetX),
                y: groundY + (0.88 - footNormY) * spriteDisplaySize + CGFloat(state.localOffsetY)
            )
        } else if state.wallSide > 0 {
            anchor = CGPoint(x: 1.0, y: 0.5)
            pos = CGPoint(x: bounds.width + CGFloat(state.localOffsetX), y: bounds.midY + CGFloat(state.localOffsetY))
        } else if state.wallSide < 0 {
            anchor = CGPoint(x: 1.0, y: 0.5)
            pos = CGPoint(x: CGFloat(state.localOffsetX), y: bounds.midY + CGFloat(state.localOffsetY))
        } else {
            anchor = CGPoint(x: 0.5, y: footNormY)
            pos = CGPoint(x: bounds.midX + CGFloat(state.localOffsetX), y: groundY + CGFloat(state.localOffsetY))
        }
        spriteLayer.anchorPoint = anchor
        spriteLayer.position = pos

        let s = CATransform3DMakeScale(mirrorX * CGFloat(sx), CGFloat(sy), 1)
        let angle = state.scruffPinned ? state.airRotZ : state.rotZ
        let r = CATransform3DMakeRotation(CGFloat(angle), 0, 0, 1)
        var sh = CATransform3DIdentity
        sh.m21 = CGFloat(state.skewX)
        spriteLayer.transform = CATransform3DConcat(CATransform3DConcat(s, r), sh)

        // Height-coupled ground shadow (hidden on walls, smoothly fades with altitude)
        if state.wallSide != 0 {
            if shadowLayer.opacity != 0 { shadowLayer.opacity = 0 }
        } else {
            let h = max(0.0, state.heightAboveFloor)
            let factor = max(0.0, 1.0 - h / 170.0)
            shadowLayer.opacity = Float(factor * 0.92)
            let shScale = CGFloat(max(0.42, factor) * max(0.85, sx))
            shadowLayer.transform = CATransform3DMakeScale(shScale, CGFloat(max(0.5, factor)), 1)
            shadowLayer.position = CGPoint(x: bounds.midX + CGFloat(state.localOffsetX), y: groundY - 1.0)
        }

        // Redraw micro-FX ONLY when active particles exist or just transitioned to empty
        let needsFXDraw = !state.particles.isEmpty || !fxLayer.particles.isEmpty
        fxLayer.particles = state.particles
        if needsFXDraw { fxLayer.setNeedsDisplay() }

        CATransaction.commit()
    }
}
