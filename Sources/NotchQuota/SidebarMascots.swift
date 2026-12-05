import AppKit
import ImageIO
import QuartzCore

/// Lightweight cached spirit portraits (≤ 256×256) shared by menu thumbnails,
/// ThoughtReminder cameos, and portrait fallback when an atlas is not loaded.
enum SidebarMascotArtwork {
    static let maximumPixelSize = 256

    private static let images: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.countLimit = SidebarAppearance.selectable.count
        cache.totalCostLimit = SidebarAppearance.selectable.count * maximumPixelSize * maximumPixelSize * 4
        return cache
    }()

    private static let menuIconCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = SidebarAppearance.selectable.count
        return cache
    }()

    private static func legacyFallbackIconName(for spirit: SidebarAppearance) -> String {
        switch spirit.resolvedLivingSpirit {
        case .kitsune: return "storybook-fox"
        case .cloudDragon: return "storybook-cloud"
        case .astralKitty: return "storybook-cat"
        case .luminaSprite: return "storybook-ghost"
        default: return "storybook-fox"
        }
    }

    static func image(for style: SidebarAppearance) -> CGImage? {
        let spirit = style.resolvedLivingSpirit
        let key = spirit.spiritResourceID as NSString
        if let cached = images.object(forKey: key) { return cached }

        let url = ResourceLocator.spiritPortrait(spirit.spiritResourceID)
            ?? ResourceLocator.icon(legacyFallbackIconName(for: spirit))
        guard let url,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { return nil }
        images.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
        return image
    }

    static func clearCache() {
        images.removeAllObjects()
        menuIconCache.removeAllObjects()
    }

    static func make(style: SidebarAppearance) -> CALayer {
        let scene = CALayer()
        scene.bounds = CGRect(x: 0, y: 0, width: 36, height: 36)
        scene.contents = image(for: style)
        scene.contentsGravity = .resizeAspect
        scene.minificationFilter = .trilinear
        scene.magnificationFilter = .linear
        return scene
    }

    static func star(at center: CGPoint, radius: CGFloat, color: NSColor, in scene: CALayer) {
        let path = CGMutablePath()
        for index in 0..<8 {
            let angle = CGFloat(index) * .pi / 4
            let r = index.isMultiple(of: 2) ? radius : radius * 0.35
            let point = CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        let layer = CAShapeLayer()
        layer.path = path
        layer.fillColor = color.cgColor
        scene.addSublayer(layer)
    }

    fileprivate static func cachedMenuIcon(for style: SidebarAppearance) -> NSImage? {
        let spirit = style.resolvedLivingSpirit
        let key = spirit.spiritResourceID as NSString
        if let existing = menuIconCache.object(forKey: key) { return existing }
        guard let cg = image(for: spirit) else { return nil }
        let icon = NSImage(cgImage: cg, size: NSSize(width: 24, height: 24))
        menuIconCache.setObject(icon, forKey: key)
        return icon
    }
}

extension SidebarAppearance {
    /// Cached 24×24 menu thumbnail backed by the 256px portrait cache.
    var menuIcon: NSImage? { SidebarMascotArtwork.cachedMenuIcon(for: self) }
}
