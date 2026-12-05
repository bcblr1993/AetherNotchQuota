import Foundation

enum ResourceLocator {
    static var bundle: Bundle {
        if let embedded = Bundle.main.resourceURL?.appendingPathComponent("NotchQuota_NotchQuota.bundle"), let bundle = Bundle(url: embedded) { return bundle }
        return Bundle.module
    }

    static func icon(_ name: String) -> URL? {
        bundle.url(forResource: name, withExtension: "png")
    }

    static func resource(_ name: String, extension ext: String) -> URL? {
        bundle.url(forResource: name, withExtension: ext)
    }

    private static func spiritIDCandidates(_ spiritID: String) -> [String] {
        var out = [spiritID]
        var kebab = ""
        for ch in spiritID {
            if ch.isUppercase {
                if !kebab.isEmpty { kebab.append("-") }
                kebab.append(ch.lowercased())
            } else {
                kebab.append(ch)
            }
        }
        if kebab != spiritID { out.append(kebab) }
        return out
    }

    /// Resolves `spirit-<id>-atlas.heic` (preferred compressed alpha texture) with `.png` fallback.
    static func spiritAtlasImage(_ spiritID: String) -> URL? {
        for id in spiritIDCandidates(spiritID) {
            if let url = resource("spirit-\(id)-atlas", extension: "heic") { return url }
            if let url = resource("spirit-\(id)-atlas", extension: "png") { return url }
        }
        return nil
    }

    /// Resolves `spirit-<id>-atlas.json` frame & clip metadata.
    static func spiritAtlasMetadata(_ spiritID: String) -> URL? {
        for id in spiritIDCandidates(spiritID) {
            if let url = resource("spirit-\(id)-atlas", extension: "json") { return url }
        }
        return nil
    }

    /// Resolves `spirit-<id>.png` 256×256 transparent portrait (for menu icons & reminder cameos).
    static func spiritPortrait(_ spiritID: String) -> URL? {
        for id in spiritIDCandidates(spiritID) {
            if let url = resource("spirit-\(id)", extension: "png") { return url }
        }
        return nil
    }

    /// Resolves shared interactive toy sprite (`toy-orb.png`, `toy-treat.png`).
    static func toyImage(_ name: String) -> URL? {
        resource(name, extension: "png")
    }
}
