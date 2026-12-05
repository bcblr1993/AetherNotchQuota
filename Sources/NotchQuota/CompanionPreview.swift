import AppKit
import ImageIO
import QuartzCore
import UniformTypeIdentifiers

/// Explicit QA entry point (`--companion-preview`) rendering the actual v0.2.0
/// `LivingCompanionStage` + single-atlas textures for all 4 selectable living spirits.
/// No credentials, preference writes, or network requests are performed.
@MainActor enum CompanionPreview {
    private struct ShowcaseBeat {
        let clip: LivingCompanionClipID
        let label: String
        let facing: LivingHorizontalFacing
        let wallSide: Int
        let scruffPinned: Bool
        let frames: Int
    }

    static func run() async {
        guard let directory = ProcessInfo.processInfo.environment["NOTCHQUOTA_SMOKE_DIR"] else { exit(1) }
        let interactive = CommandLine.arguments.contains("--companion-interactions")
        let showcase = CommandLine.arguments.contains("--companion-showcase")
        let styles = SidebarAppearance.selectable
        let compactPair = styles.count <= 2
        let size = CGSize(width: compactPair ? 720 : 960, height: compactPair ? 410 : 390)

        let panel = NSPanel(
            contentRect: CGRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        let view = NSView(frame: CGRect(origin: .zero, size: size))
        view.wantsLayer = true
        guard let root = view.layer else { exit(1) }
        root.backgroundColor = NSColor(srgbRed: 0.96, green: 0.95, blue: 0.98, alpha: 1).cgColor
        panel.contentView = view
        panel.center()
        panel.orderFrontRegardless()

        func makeLabel(_ text: String, frame: CGRect, size: CGFloat, weight: NSFont.Weight = .medium, color: NSColor) -> CATextLayer {
            let layer = CATextLayer()
            layer.string = text
            layer.font = NSFont.systemFont(ofSize: size, weight: weight)
            layer.fontSize = size
            layer.foregroundColor = color.cgColor
            layer.alignmentMode = .center
            layer.contentsScale = 2
            layer.frame = frame
            return layer
        }

        let ink = NSColor(srgbRed: 0.22, green: 0.20, blue: 0.29, alpha: 1)
        let titleText = interactive
            ? "活物桌宠 v0.2.0 · 交互与物理反馈"
            : (compactPair ? "活物桌宠 v0.2.0 · 双高定原创主角" : "活物桌宠 v0.2.0 · 原创活物主角")
        let namesText = styles.map(\.title).joined(separator: " · ")
        root.addSublayer(makeLabel(
            titleText,
            frame: CGRect(x: 0, y: size.height - 42, width: size.width, height: 28),
            size: 20, weight: .semibold, color: ink
        ))
        root.addSublayer(makeLabel(
            "\(namesText)  |  24 帧单纹理 GPU 切帧 · 静息 0 唤醒",
            frame: CGRect(x: 0, y: size.height - 64, width: size.width, height: 20),
            size: 12, color: .gray
        ))

        var stages: [LivingCompanionStage] = []
        var captions: [CATextLayer] = []
        var loadedCount = 0

        let cardW: CGFloat = compactPair ? 324 : 216
        let cardH: CGFloat = compactPair ? 304 : 286
        let gap: CGFloat = compactPair ? 24 : 18
        let stageDim: CGFloat = compactPair ? 176 : 148
        let spriteDim: CGFloat = compactPair ? 132 : 112
        let startX = (size.width - (CGFloat(styles.count) * cardW + CGFloat(max(0, styles.count - 1)) * gap)) * 0.5

        for (index, style) in styles.enumerated() {
            let x = startX + CGFloat(index) * (cardW + gap)
            let card = CALayer()
            card.frame = CGRect(x: x, y: 20, width: cardW, height: cardH)
            card.backgroundColor = NSColor.white.cgColor
            card.cornerRadius = 22
            card.borderWidth = 1.0
            card.borderColor = style.accent.withAlphaComponent(0.28).cgColor
            root.addSublayer(card)

            card.addSublayer(makeLabel(
                style.title,
                frame: CGRect(x: 8, y: cardH - 38, width: cardW - 16, height: 24),
                size: compactPair ? 16 : 15, weight: .semibold, color: ink
            ))

            // Load directly for multi-card QA grid without retaining in shared capacity-1 runtime cache
            let atlas = try? LivingCompanionAtlas.load(spirit: style)
            if atlas != nil { loadedCount += 1 }

            let stage = LivingCompanionStage(
                spirit: style,
                atlas: atlas,
                stageSize: CGSize(width: stageDim, height: stageDim),
                spriteSize: spriteDim
            )
            stage.position = CGPoint(x: cardW * 0.5, y: compactPair ? 150 : 138)
            card.addSublayer(stage)
            stages.append(stage)

            let caption = makeLabel("", frame: CGRect(x: 8, y: 18, width: cardW - 16, height: 24), size: compactPair ? 13 : 12, color: ink)
            card.addSublayer(caption)
            captions.append(caption)
        }

        let beats: [ShowcaseBeat] = interactive ? [
            ShowcaseBeat(clip: .walk, label: "沿底边迈步", facing: .left, wallSide: 0, scruffPinned: false, frames: 20),
            ShowcaseBeat(clip: .sprint, label: "冲刺追球", facing: .right, wallSide: 0, scruffPinned: false, frames: 20),
            ShowcaseBeat(clip: .tauntBlepp, label: "4戳逃跑吐舌", facing: .left, wallSide: 0, scruffPinned: false, frames: 18),
            ShowcaseBeat(clip: .bellyPurr, label: "长按翻肚皮", facing: .left, wallSide: 0, scruffPinned: false, frames: 20),
            ShowcaseBeat(clip: .dangleKick, label: "拎后颈乱蹬", facing: .left, wallSide: 0, scruffPinned: true, frames: 20),
            ShowcaseBeat(clip: .edgePeek, label: "抓边探头躲猫猫", facing: .left, wallSide: 1, scruffPinned: false, frames: 18),
            ShowcaseBeat(clip: .curledSleep, label: "蜷睡归零 Timer:0", facing: .left, wallSide: 0, scruffPinned: false, frames: 16)
        ] : [
            ShowcaseBeat(clip: .walk, label: "漫步行走", facing: .left, wallSide: 0, scruffPinned: false, frames: 20),
            ShowcaseBeat(clip: .sprint, label: "满血冲刺", facing: .right, wallSide: 0, scruffPinned: false, frames: 20),
            ShowcaseBeat(clip: .pounce, label: "飞扑玩耍", facing: .left, wallSide: 0, scruffPinned: false, frames: 16),
            ShowcaseBeat(clip: .climb, label: "沿边攀爬", facing: .left, wallSide: 1, scruffPinned: false, frames: 18),
            ShowcaseBeat(clip: .edgePeek, label: "探头躲猫猫", facing: .left, wallSide: 1, scruffPinned: false, frames: 18),
            ShowcaseBeat(clip: .bellyPurr, label: "翻肚皮呼噜", facing: .left, wallSide: 0, scruffPinned: false, frames: 18),
            ShowcaseBeat(clip: .splatFlop, label: "0% 桌底躺平", facing: .left, wallSide: 0, scruffPinned: false, frames: 16),
            ShowcaseBeat(clip: .curledSleep, label: "蜷睡静息", facing: .left, wallSide: 0, scruffPinned: false, frames: 16)
        ]

        let fileName = interactive
            ? "companion-interactions.gif"
            : (showcase ? "companion-showcase.gif" : "companion-daily-life.gif")
        let outURL = URL(fileURLWithPath: directory).appendingPathComponent(fileName)
        let totalFrames = beats.reduce(0) { $0 + $1.frames }
        guard let destination = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.gif.identifier as CFString, totalFrames, nil) else {
            exit(1)
        }
        CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)

        let dt = 1.0 / 20.0
        for (beatIdx, beat) in beats.enumerated() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for caption in captions { caption.string = beat.label }
            CATransaction.commit()
            CATransaction.flush()

            for frame in 0..<beat.frames {
                let elapsed = Double(frame) * dt
                let phase = Double(frame) / Double(max(1, beat.frames - 1))
                for stage in stages {
                    var state = LivingSpriteRenderState(
                        clip: beat.clip,
                        clipElapsed: elapsed,
                        facing: beat.facing,
                        squashY: beat.clip == .pounce ? (1.0 + sin(phase * .pi) * 0.14) : 1.0,
                        skewX: beat.clip == .sprint ? (beat.facing == .right ? 0.11 : -0.11) : 0,
                        rotZ: 0,
                        airRotZ: beat.scruffPinned ? sin(phase * .pi * 2) * 0.24 : 0,
                        scruffPinned: beat.scruffPinned,
                        wallSide: beat.wallSide,
                        heightAboveFloor: beat.clip == .pounce ? sin(phase * .pi) * 32.0 : 0,
                        localOffsetX: 0,
                        localOffsetY: 0,
                        particles: beat.clip == .bellyPurr ? [
                            LivingMicroFXParticle(kind: .heart, x: -22, y: 34 + phase * 12, scale: 0.95, age: elapsed, lifetime: 1.0),
                            LivingMicroFXParticle(kind: .sparkle, x: 22, y: 36 + phase * 10, scale: 0.9, age: elapsed, lifetime: 1.0)
                        ] : []
                    )
                    if beat.clip == .edgePeek {
                        state.localOffsetX = (1.0 - sin(phase * .pi)) * 14.0
                    }
                    stage.apply(state)
                }
                CATransaction.flush()

                autoreleasepool {
                    guard let ctx = CGContext(
                        data: nil,
                        width: Int(size.width),
                        height: Int(size.height),
                        bitsPerComponent: 8,
                        bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                    ) else { return }
                    root.render(in: ctx)
                    guard let image = ctx.makeImage() else { return }
                    CGImageDestinationAddImage(destination, image, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: dt]] as CFDictionary)
                    if frame == beat.frames / 2 {
                        let pngURL = URL(fileURLWithPath: directory).appendingPathComponent("living-\(beatIdx)-\(beat.clip.rawValue).png")
                        if let pngDest = CGImageDestinationCreateWithURL(pngURL as CFURL, UTType.png.identifier as CFString, 1, nil) {
                            CGImageDestinationAddImage(pngDest, image, nil)
                            CGImageDestinationFinalize(pngDest)
                        }
                    }
                }
            }
        }

        let success = CGImageDestinationFinalize(destination)
        stages.forEach { $0.detachTextures() }
        LivingCompanionAtlas.clearCache()
        panel.orderOut(nil)
        print("COMPANION PREVIEW: \(success ? "PASS" : "FAIL") (atlases=\(loadedCount)/\(styles.count))")
        fflush(stdout)
        exit(success ? 0 : 1)
    }
}
