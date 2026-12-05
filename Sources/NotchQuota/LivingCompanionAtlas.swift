import AppKit
import CoreGraphics
import Foundation
import ImageIO

// MARK: - Living Spirit Clip & Anchor Metadata

enum LivingCompanionClipID: String, CaseIterable {
    case walk
    case sprint
    case climb
    case edgePeek
    case sitIdle
    case crouch
    case pounce
    case dangleKick
    case bellyPurr
    case startled
    case tauntBlepp
    case splatFlop
    case dizzy
    case curledSleep
    case eatTreat
    case happyJump
    case lowSigh
}

enum LivingSpriteAnchorMode: String, Codable {
    case ground
    case wallRight
    case wallLeft
    case scruff
    case center
}

struct LivingAtlasFrameMeta: Codable, Equatable {
    let index: Int
    let id: String
    let col: Int
    let row: Int
    let anchor: String
    let footNormY: Double
}

struct LivingAtlasClipMeta: Codable, Equatable {
    let frames: [Int]
    let fps: Double
    let loop: Bool
    let anchor: String
}

struct LivingAtlasManifest: Codable, Equatable {
    let imageFile: String
    let width: Int
    let height: Int
    let cols: Int
    let rows: Int
    let cellSize: Int
    let frames: [LivingAtlasFrameMeta]
    let clips: [String: LivingAtlasClipMeta]
}

// MARK: - Single-Texture Lazy Atlas & Capacity-1 Cache

/// Single GPU-backed sprite sheet for one living spirit.
/// Use `LivingCompanionAtlas.shared(for:)` so at most ONE spirit atlas is resident in memory at a time.
final class LivingCompanionAtlas: @unchecked Sendable {
    let spirit: SidebarAppearance
    let meta: LivingAtlasManifest
    let texture: CGImage

    /// Empirical CALayer.contentsRect Y-origin check (computed once per process).
    static let contentsRectTopLeftOrigin: Bool = probeContentsRectOrigin()

    var decodedBytes: Int {
        texture.bytesPerRow * texture.height
    }

    init(spirit: SidebarAppearance, meta: LivingAtlasManifest, texture: CGImage) {
        self.spirit = spirit.resolvedLivingSpirit
        self.meta = meta
        self.texture = texture
    }

    static func load(spirit style: SidebarAppearance) throws -> LivingCompanionAtlas {
        let spirit = style.resolvedLivingSpirit
        let spiritID = spirit.spiritResourceID
        guard let metaURL = ResourceLocator.spiritAtlasMetadata(spiritID) else {
            throw NSError(
                domain: "LivingCompanionAtlas",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Missing metadata for spirit-\(spiritID)-atlas.json"]
            )
        }
        let data = try Data(contentsOf: metaURL)
        let manifest = try JSONDecoder().decode(LivingAtlasManifest.self, from: data)

        let imageURL: URL? = ResourceLocator.spiritAtlasImage(spiritID) ?? {
            let fileURL = URL(fileURLWithPath: manifest.imageFile)
            let ext = fileURL.pathExtension
            let base = fileURL.deletingPathExtension().lastPathComponent
            return ext.isEmpty ? nil : ResourceLocator.resource(base, extension: ext)
        }()
        guard let resolvedImageURL = imageURL else {
            throw NSError(
                domain: "LivingCompanionAtlas",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Missing texture image for spirit-\(spiritID)-atlas"]
            )
        }
        let texture = try loadCGImage(url: resolvedImageURL)
        return LivingCompanionAtlas(spirit: spirit, meta: manifest, texture: texture)
    }

    static func loadToyImage(for kind: LivingCompanionToyKind) -> CGImage? {
        guard let url = ResourceLocator.toyImage(kind.resourceName)
            ?? ResourceLocator.toyImage(kind.fallbackResourceName) else {
            return nil
        }
        return try? loadCGImage(url: url)
    }

    private static func loadCGImage(url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else {
            throw NSError(
                domain: "LivingCompanionAtlas",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: "Cannot decode image at \(url.path)"]
            )
        }
        return image
    }

    /// Empirically probes whether `CALayer.contentsRect` `y=0` samples the TOP or BOTTOM of a `CGImage`.
    private static func probeContentsRectOrigin() -> Bool {
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let srcCtx = CGContext(
            data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return false }
        // CGContext is Y-up: y=1 is TOP row (RED), y=0 is BOTTOM row (BLUE)
        srcCtx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        srcCtx.fill(CGRect(x: 0, y: 1, width: 2, height: 1))
        srcCtx.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        srcCtx.fill(CGRect(x: 0, y: 0, width: 2, height: 1))
        guard let probeImg = srcCtx.makeImage() else { return false }

        let layer = CALayer()
        layer.frame = CGRect(x: 0, y: 0, width: 2, height: 2)
        layer.contents = probeImg
        layer.contentsRect = CGRect(x: 0, y: 0, width: 1, height: 0.5)

        var out = [UInt8](repeating: 0, count: 16)
        guard let outCtx = CGContext(
            data: &out, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return false }
        layer.render(in: outCtx)
        return out[0] > out[2]
    }

    // MARK: - Clip & UV Resolution

    func clip(for id: LivingCompanionClipID) -> LivingAtlasClipMeta {
        if let exact = meta.clips[id.rawValue], !exact.frames.isEmpty {
            return exact
        }
        // Seamless compatibility if an atlas uses legacy clip key "eatBone" for treat munching
        if id == .eatTreat, let legacyEat = meta.clips["eatBone"], !legacyEat.frames.isEmpty {
            return legacyEat
        }
        let fallbackKey: String
        switch id {
        case .eatTreat:   fallbackKey = "sitIdle"
        case .happyJump:  fallbackKey = "pounce"
        case .lowSigh:    fallbackKey = "sitIdle"
        case .crouch:     fallbackKey = "pounce"
        case .dizzy:      fallbackKey = "splatFlop"
        default:          fallbackKey = "sitIdle"
        }
        return meta.clips[fallbackKey] ?? LivingAtlasClipMeta(frames: [0], fps: 8, loop: true, anchor: "ground")
    }

    func frameIndex(clip id: LivingCompanionClipID, elapsed: Double) -> Int {
        let clipMeta = clip(for: id)
        guard !clipMeta.frames.isEmpty else { return 0 }
        let raw = Int(floor(max(0, elapsed) * clipMeta.fps))
        let pos = clipMeta.loop ? (raw % clipMeta.frames.count) : min(clipMeta.frames.count - 1, raw)
        return clipMeta.frames[pos]
    }

    /// Pure UV calculation exposed for unit tests verifying both top-left and bottom-left origin conventions.
    static func contentsRect(frameIndex index: Int, cols: Int, rows: Int, topLeftOrigin: Bool) -> CGRect {
        let safeCols = max(1, cols)
        let safeRows = max(1, rows)
        let maxIdx = safeCols * safeRows - 1
        let clamped = max(0, min(maxIdx, index))
        let col = clamped % safeCols
        let row = clamped / safeCols
        let cw = 1.0 / CGFloat(safeCols)
        let ch = 1.0 / CGFloat(safeRows)
        let y = topLeftOrigin
            ? CGFloat(row) * ch
            : CGFloat(safeRows - 1 - row) * ch
        return CGRect(x: CGFloat(col) * cw, y: y, width: cw, height: ch)
    }

    func contentsRect(frameIndex index: Int, topLeftOrigin: Bool) -> CGRect {
        let clamped = max(0, min(max(0, meta.frames.count - 1), index))
        return Self.contentsRect(frameIndex: clamped, cols: meta.cols, rows: meta.rows, topLeftOrigin: topLeftOrigin)
    }

    func contentsRect(forFrame index: Int) -> CGRect {
        contentsRect(frameIndex: index, topLeftOrigin: Self.contentsRectTopLeftOrigin)
    }

    func anchorMode(forFrame index: Int) -> LivingSpriteAnchorMode {
        guard index >= 0 && index < meta.frames.count else { return .ground }
        return LivingSpriteAnchorMode(rawValue: meta.frames[index].anchor) ?? .ground
    }

    func footNormY(forFrame index: Int) -> Double {
        guard index >= 0 && index < meta.frames.count else { return 10.0 / 192.0 }
        return meta.frames[index].footNormY
    }

    // MARK: - Strict Capacity-1 Shared Cache (Thread-Safe)

    private static let cacheLock = NSLock()
    private static let decodeQueue = DispatchQueue(label: "com.aethernative.notchquota.atlas-decode", qos: .userInitiated)
    private static var cachedAtlas: LivingCompanionAtlas?
    private static var cachedToys: [LivingCompanionToyKind: CGImage] = [:]
    private static var cacheEpoch: UInt64 = 0

    /// Number of decoded spirit atlases currently resident in RAM/VRAM (strictly 0 or 1).
    static var cachedSpiritCount: Int {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return cachedAtlas == nil ? 0 : 1
    }

    /// Total decoded bitmap bytes currently held by the active spirit atlas (0 when cleared/hidden/asleep).
    static var decodedBytes: Int {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return cachedAtlas?.decodedBytes ?? 0
    }

    /// Active resident spirit, if any.
    static var cachedSpirit: SidebarAppearance? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return cachedAtlas?.spirit
    }

    /// O(1) non-blocking cache lookup for the currently resident spirit atlas.
    static func cached(for style: SidebarAppearance) -> LivingCompanionAtlas? {
        let spirit = style.resolvedLivingSpirit
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if let existing = cachedAtlas, existing.spirit == spirit {
            return existing
        }
        return nil
    }

    /// Lazily decodes ONLY the requested spirit's atlas on a serial background queue (zero main-thread commit hitch).
    /// Immediately evicts any prior atlas and cancels superseded requests via `cacheEpoch`.
    static func decodeOffMain(for style: SidebarAppearance, completion: @escaping @Sendable (LivingCompanionAtlas?) -> Void) {
        let spirit = style.resolvedLivingSpirit
        cacheLock.lock()
        if let existing = cachedAtlas, existing.spirit == spirit {
            cacheLock.unlock()
            completion(existing)
            return
        }
        cachedAtlas = nil
        cacheEpoch &+= 1
        let targetEpoch = cacheEpoch
        cacheLock.unlock()

        decodeQueue.async {
            cacheLock.lock()
            let stillCurrent = (cacheEpoch == targetEpoch)
            cacheLock.unlock()
            guard stillCurrent else {
                completion(nil)
                return
            }
            let loaded = try? load(spirit: spirit)
            cacheLock.lock()
            if cacheEpoch == targetEpoch, let loaded {
                cachedAtlas = loaded
                cacheLock.unlock()
                completion(loaded)
            } else {
                cacheLock.unlock()
                completion(nil)
            }
        }
    }

    /// Lazily decodes ONLY the requested spirit's atlas; immediately frees any previous spirit BEFORE decoding the next.
    static func shared(for style: SidebarAppearance) -> LivingCompanionAtlas? {
        let spirit = style.resolvedLivingSpirit
        cacheLock.lock()
        if let existing = cachedAtlas, existing.spirit == spirit {
            cacheLock.unlock()
            return existing
        }
        // Release prior GPU texture BEFORE decoding replacement so peak memory never exceeds 1 atlas!
        cachedAtlas = nil
        cacheEpoch &+= 1
        let targetEpoch = cacheEpoch
        cacheLock.unlock()

        guard let loaded = try? load(spirit: spirit) else {
            return nil
        }

        cacheLock.lock()
        if cacheEpoch == targetEpoch {
            cachedAtlas = loaded
            cacheLock.unlock()
            return loaded
        }
        cacheLock.unlock()
        return nil
    }

    /// Lazily decodes a shared toy sprite (`toy-orb.png` / `toy-treat.png`) only when actively thrown.
    static func toyImage(for kind: LivingCompanionToyKind) -> CGImage? {
        cacheLock.lock()
        if let existing = cachedToys[kind] {
            cacheLock.unlock()
            return existing
        }
        cacheLock.unlock()

        guard let decoded = loadToyImage(for: kind) else { return nil }
        cacheLock.lock()
        cachedToys[kind] = decoded
        cacheLock.unlock()
        return decoded
    }

    /// Drops resident toy bitmaps once toy interaction finishes.
    static func releaseToys() {
        cacheLock.lock()
        cachedToys.removeAll()
        cacheLock.unlock()
    }

    /// Immediately drops ALL resident atlas & toy bitmaps (call on companion hide, notch-only switch, or system sleep).
    static func clearCache() {
        cacheLock.lock()
        cacheEpoch &+= 1
        cachedAtlas = nil
        cachedToys.removeAll()
        cacheLock.unlock()
    }
}
