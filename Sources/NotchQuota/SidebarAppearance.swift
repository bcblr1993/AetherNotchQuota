import AppKit
import QuartzCore

/// Stable persisted values; unknown values from future versions fall back safely.
enum SidebarAppearance: String, CaseIterable {
    case capsule, orb, gauge, ghost, bunny, bear, cloud, cat, fox, panda, penguin, turtle
    case kitsune, cloudDragon, astralKitty, luminaSprite

    static let preferenceKey = "sidebarAppearance"
    /// v0.2.0 living spirit roster offered in menus and Preferences (100% backed by 24-frame HEIC atlases).
    /// Legacy styles and upcoming spirits remain decodable and migrate smoothly.
    static let selectable: [Self] = [.kitsune, .astralKitty]

    /// Maps any legacy or unreleased appearance to an available v0.2.0 living spirit.
    var resolvedLivingSpirit: Self {
        switch self {
        case .astralKitty, .cat:
            return .astralKitty
        case .kitsune, .cloudDragon, .luminaSprite,
             .fox, .ghost, .cloud, .bunny, .bear, .panda, .penguin, .turtle,
             .capsule, .orb, .gauge:
            return .kitsune
        }
    }

    /// Canonical resource identifier used by `spirit-<id>-atlas.{heic,json}` and `spirit-<id>.png`.
    var spiritResourceID: String { resolvedLivingSpirit.rawValue }

    static func restored(_ value: String?) -> Self {
        guard let raw = value, let style = Self(rawValue: raw) else { return .kitsune }
        return style.resolvedLivingSpirit
    }

    var isCharacter: Bool { !([.capsule, .orb, .gauge].contains(self)) }
    var scale: CGFloat { isCharacter ? 2.25 : 1.5 }
    var accent: NSColor {
        switch self {
        case .kitsune: return NSColor(srgbRed: 0.65, green: 0.54, blue: 0.89, alpha: 1)
        case .cloudDragon: return NSColor(srgbRed: 0.38, green: 0.72, blue: 0.60, alpha: 1)
        case .astralKitty: return NSColor(srgbRed: 0.36, green: 0.42, blue: 0.62, alpha: 1)
        case .luminaSprite: return NSColor(srgbRed: 0.46, green: 0.44, blue: 0.77, alpha: 1)
        case .turtle: return NSColor(srgbRed: 0.48, green: 0.65, blue: 0.36, alpha: 1)
        case .fox: return NSColor(srgbRed: 0.91, green: 0.54, blue: 0.31, alpha: 1)
        case .ghost: return NSColor(srgbRed: 0.64, green: 0.53, blue: 0.86, alpha: 1)
        default: return resolvedLivingSpirit.accent
        }
    }
    var title: String {
        switch self {
        case .kitsune: return L10n.text("星尘灵狐")
        case .cloudDragon: return L10n.text("青云幼龙")
        case .astralKitty: return L10n.text("月影黑猫")
        case .luminaSprite: return L10n.text("星芒精灵")
        case .capsule: return L10n.text("原生胶囊")
        case .orb: return L10n.text("磨砂圆球")
        case .gauge: return L10n.text("迷你仪表")
        case .ghost: return L10n.text("小幽灵")
        case .bunny: return L10n.text("奶油小兔")
        case .bear: return L10n.text("蜂蜜小熊")
        case .cloud: return L10n.text("云朵团子")
        case .cat: return L10n.text("橘子小猫")
        case .fox: return L10n.text("枫糖小狐")
        case .panda: return L10n.text("糯米熊猫")
        case .penguin: return L10n.text("冰蓝企鹅")
        case .turtle: return L10n.text("抹茶小龟")
        }
    }
}

/// Minimal fallback layer reserved strictly for legacy non-character styles (`.capsule`/`.orb`/`.gauge`).
/// All character styles render exclusively via `LivingCompanionStage` (zero duplicate layers here).
final class SidebarEmblem: CALayer {
    private let indicator = CAShapeLayer(), valueLabel = CATextLayer()
    private(set) var currentActivity: CompanionActivity?
    private(set) var appearance: SidebarAppearance = .kitsune
    private(set) var remainingQuota: Double?

    override init() { super.init(); bounds = CGRect(x: 0, y: 0, width: 36, height: 36) }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ style: SidebarAppearance) {
        stopMotion()
        sublayers?.forEach { $0.removeFromSuperlayer() }
        appearance = style
        guard !style.isCharacter else { return }

        indicator.path = nil; indicator.fillColor = nil; indicator.strokeColor = nil
        indicator.lineWidth = 2; indicator.lineCap = .round; indicator.strokeEnd = 1
        indicator.frame = bounds
        valueLabel.frame = CGRect(x: 1, y: 5, width: 34, height: 10)
        valueLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 8, weight: .semibold)
        valueLabel.fontSize = 8; valueLabel.alignmentMode = .center
        valueLabel.foregroundColor = NSColor.white.cgColor
        let dark = [NSColor(white: 0.23, alpha: 1), NSColor(red: 0.06, green: 0.075, blue: 0.10, alpha: 1)]

        switch style {
        case .capsule:
            addBody(CGPath(roundedRect: CGRect(x: 7, y: 1, width: 22, height: 34), cornerWidth: 11, cornerHeight: 11, transform: nil), colors: dark)
            indicator.path = CGPath(roundedRect: CGRect(x: 16.5, y: 19, width: 3, height: 11), cornerWidth: 1.5, cornerHeight: 1.5, transform: nil)
            valueLabel.frame.origin.y = 7
            addSublayer(valueLabel)
        case .orb:
            addBody(CGPath(ellipseIn: CGRect(x: 2, y: 2, width: 32, height: 32), transform: nil), colors: [
                NSColor(red: 0.91, green: 0.94, blue: 1, alpha: 0.98),
                NSColor(red: 0.58, green: 0.65, blue: 0.81, alpha: 0.95),
                NSColor(red: 0.79, green: 0.83, blue: 0.94, alpha: 0.98)
            ])
            let shine = CAGradientLayer(); shine.frame = CGRect(x: 8, y: 21, width: 15, height: 9)
            shine.colors = [NSColor(white: 1, alpha: 0.7).cgColor, NSColor(white: 1, alpha: 0).cgColor]
            shine.cornerRadius = 4.5; addSublayer(shine)
            indicator.path = CGPath(ellipseIn: CGRect(x: 15, y: 14, width: 6, height: 6), transform: nil)
        case .gauge:
            addBody(CGPath(ellipseIn: CGRect(x: 1, y: 1, width: 34, height: 34), transform: nil), colors: dark)
            let arc = CGMutablePath()
            arc.addArc(center: CGPoint(x: 18, y: 19), radius: 12, startAngle: -.pi * 0.22, endAngle: .pi * 1.22, clockwise: false)
            let track = CAShapeLayer(); track.path = arc; track.fillColor = nil
            track.strokeColor = NSColor(white: 1, alpha: 0.13).cgColor; track.lineWidth = 2; track.lineCap = .round
            addSublayer(track); indicator.path = arc
            let spark = CGMutablePath()
            spark.move(to: CGPoint(x: 18, y: 26)); spark.addLine(to: CGPoint(x: 20, y: 22))
            spark.addLine(to: CGPoint(x: 24, y: 20)); spark.addLine(to: CGPoint(x: 20, y: 18))
            spark.addLine(to: CGPoint(x: 18, y: 14)); spark.addLine(to: CGPoint(x: 16, y: 18))
            spark.addLine(to: CGPoint(x: 12, y: 20)); spark.addLine(to: CGPoint(x: 16, y: 22)); spark.closeSubpath()
            let mark = CAShapeLayer(); mark.path = spark; mark.fillColor = NSColor(white: 0.96, alpha: 1).cgColor
            addSublayer(mark); addSublayer(valueLabel)
        default:
            break
        }
        addSublayer(indicator)
    }

    private func addBody(_ path: CGPath, colors: [NSColor]) {
        let gradient = CAGradientLayer(); gradient.frame = bounds
        gradient.colors = colors.map(\.cgColor); gradient.startPoint = CGPoint(x: 0.2, y: 1); gradient.endPoint = CGPoint(x: 0.8, y: 0)
        let mask = CAShapeLayer(); mask.path = path; gradient.mask = mask; addSublayer(gradient)
        let rim = CAShapeLayer(); rim.path = path; rim.fillColor = nil
        rim.strokeColor = NSColor(white: 1, alpha: 0.25).cgColor; rim.lineWidth = 0.6; addSublayer(rim)
    }

    func update(remaining: Double?, scale: CGFloat) {
        remainingQuota = remaining
        guard !appearance.isCharacter else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let color = QuotaTint.color(remaining).cgColor
        indicator.fillColor = appearance == .gauge ? nil : color
        indicator.strokeColor = appearance == .gauge ? color : nil
        indicator.strokeEnd = appearance == .gauge ? CGFloat(min(100, max(0, remaining ?? 0))) / 100 : 1
        valueLabel.contentsScale = scale * appearance.scale
        valueLabel.string = remaining.map { "\(Int($0.rounded()))%" } ?? "—"
        CATransaction.commit()
    }

    func stopMotion() {
        currentActivity = nil
        removeAllAnimations()
    }

    var hasMotion: Bool { currentActivity != nil || animationKeys()?.isEmpty == false }
    var hasReturnMotion: Bool { false }

    func playReturn() {}
    func playActivity(_ activity: CompanionActivity) { currentActivity = activity }

    func face(right: Bool, docked: Bool, peeking: Bool) {
        guard !appearance.isCharacter else { return }
        sublayerTransform = CATransform3DMakeScale(appearance.scale, appearance.scale, 1)
    }
}
