import XCTest
import AppKit
import CoreGraphics
@testable import NotchQuota

final class CompanionActivityTests: XCTestCase {
    override func tearDown() {
        super.tearDown()
        LivingCompanionAtlas.clearCache()
    }

    func testSingleAtlasCapacityOneCacheAndImmediateRelease() throws {
        LivingCompanionAtlas.clearCache()
        XCTAssertEqual(LivingCompanionAtlas.cachedSpiritCount, 0)
        XCTAssertEqual(LivingCompanionAtlas.decodedBytes, 0)
        XCTAssertNil(LivingCompanionAtlas.cachedSpirit)
        XCTAssertEqual(SidebarAppearance.selectable, [.kitsune, .astralKitty])

        for style in SidebarAppearance.selectable {
            let atlas = try XCTUnwrap(LivingCompanionAtlas.shared(for: style), "Missing atlas for \(style.rawValue)")
            XCTAssertEqual(atlas.spirit, style)
            XCTAssertEqual(atlas.meta.frames.count, 24, style.rawValue)
            XCTAssertEqual(atlas.meta.cols, 6, style.rawValue)
            XCTAssertEqual(atlas.meta.rows, 4, style.rawValue)
            XCTAssertEqual(atlas.meta.cellSize, 192, style.rawValue)
            XCTAssertEqual(atlas.texture.width, 1152, style.rawValue)
            XCTAssertEqual(atlas.texture.height, 768, style.rawValue)
            XCTAssertLessThanOrEqual(atlas.decodedBytes, 4 * 1024 * 1024, "Single GPU atlas must stay <= 4 MiB")

            // Strict capacity-1 invariant: switching spirits never retains > 1 decoded atlas
            XCTAssertEqual(LivingCompanionAtlas.cachedSpiritCount, 1)
            XCTAssertEqual(LivingCompanionAtlas.cachedSpirit, style)
            XCTAssertEqual(LivingCompanionAtlas.decodedBytes, atlas.decodedBytes)

            for clip in LivingCompanionClipID.allCases {
                let meta = atlas.clip(for: clip)
                XCTAssertFalse(meta.frames.isEmpty, "\(style.rawValue) clip \(clip.rawValue) must not be empty")
                XCTAssertGreaterThan(meta.fps, 0)
                for idx in meta.frames {
                    XCTAssertTrue((0..<24).contains(idx), "Out-of-range frame \(idx) in \(clip.rawValue)")
                }
                let sampled = atlas.frameIndex(clip: clip, elapsed: 0.35)
                XCTAssertTrue((0..<24).contains(sampled))
            }
        }

        // Toys decode on demand (96x96) and release cleanly
        for toyKind in LivingCompanionToyKind.allCases {
            let img = try XCTUnwrap(LivingCompanionAtlas.toyImage(for: toyKind), "Missing toy \(toyKind.rawValue)")
            XCTAssertEqual(img.width, 96)
            XCTAssertEqual(img.height, 96)
        }
        LivingCompanionAtlas.releaseToys()
        LivingCompanionAtlas.clearCache()
        XCTAssertEqual(LivingCompanionAtlas.cachedSpiritCount, 0)
        XCTAssertEqual(LivingCompanionAtlas.decodedBytes, 0)
        XCTAssertNil(LivingCompanionAtlas.cachedSpirit)
    }

    func testAtlasContentsRectUVMappingForBothOriginConventions() {
        let top0 = LivingCompanionAtlas.contentsRect(frameIndex: 0, cols: 6, rows: 4, topLeftOrigin: true)
        let top6 = LivingCompanionAtlas.contentsRect(frameIndex: 6, cols: 6, rows: 4, topLeftOrigin: true)
        let top23 = LivingCompanionAtlas.contentsRect(frameIndex: 23, cols: 6, rows: 4, topLeftOrigin: true)
        XCTAssertEqual(top0.origin.x, 0, accuracy: 0.0001)
        XCTAssertEqual(top0.origin.y, 0, accuracy: 0.0001)
        XCTAssertEqual(top6.origin.x, 0, accuracy: 0.0001)
        XCTAssertEqual(top6.origin.y, 0.25, accuracy: 0.0001)
        XCTAssertEqual(top23.origin.x, 5.0 / 6.0, accuracy: 0.0001)
        XCTAssertEqual(top23.origin.y, 0.75, accuracy: 0.0001)

        let bot0 = LivingCompanionAtlas.contentsRect(frameIndex: 0, cols: 6, rows: 4, topLeftOrigin: false)
        let bot6 = LivingCompanionAtlas.contentsRect(frameIndex: 6, cols: 6, rows: 4, topLeftOrigin: false)
        let bot23 = LivingCompanionAtlas.contentsRect(frameIndex: 23, cols: 6, rows: 4, topLeftOrigin: false)
        XCTAssertEqual(bot0.origin.y, 0.75, accuracy: 0.0001)
        XCTAssertEqual(bot6.origin.y, 0.50, accuracy: 0.0001)
        XCTAssertEqual(bot23.origin.y, 0.0, accuracy: 0.0001)
        XCTAssertNotEqual(bot0.origin.y, bot6.origin.y)
    }

    func testDesktopBoundsBallisticPhysicsAndToyBoundaries() {
        let screen = CGRect(x: -1920, y: 64, width: 1920, height: 1016)
        let bounds = DesktopBounds(visibleFrame: screen)
        // +2pt floor padding above foot inset prevents bottom paw/shadow clipping
        XCTAssertEqual(bounds.floorY, Double(screen.minY - DesktopBounds.footInsetInPanel + DesktopBounds.floorBottomPadding), accuracy: 0.001)

        var body = CompanionBody(x: bounds.maxX - 40, y: bounds.floorY + 180, vx: 820, vy: 340, facing: .right, surface: .air)
        var hitRightWall = false
        var landedOnFloor = false
        for _ in 0..<240 {
            let events = body.stepBallistic(dt: 1.0 / 30.0, bounds: bounds)
            body.stepSprings(dt: 1.0 / 30.0)
            for event in events {
                if case .hitRightWall = event { hitRightWall = true }
                if case .landed(_, let bounced) = event, !bounced { landedOnFloor = true }
            }
            XCTAssertGreaterThanOrEqual(body.x, bounds.minX - 0.01)
            XCTAssertLessThanOrEqual(body.x, bounds.maxX + 0.01)
            XCTAssertGreaterThanOrEqual(body.y, bounds.floorY - 0.01)
            XCTAssertLessThanOrEqual(body.y, bounds.ceilingY + 0.01)
            if landedOnFloor { break }
        }
        XCTAssertTrue(hitRightWall, "Fast rightward throw must bounce off right wall")
        XCTAssertTrue(landedOnFloor, "Ballistic body must settle onto floor")
        XCTAssertEqual(body.surface, .floor)

        for kind in LivingCompanionToyKind.allCases {
            var toy = CompanionToyBody(id: 1, kind: kind, x: Double(screen.midX), y: Double(screen.minY + 240), vx: 900, vy: 450)
            for _ in 0..<180 {
                toy.step(dt: 1.0 / 30.0, bounds: bounds)
                XCTAssertGreaterThanOrEqual(toy.x, Double(screen.minX) + CompanionToyBody.radius - 0.01)
                XCTAssertLessThanOrEqual(toy.x, Double(screen.maxX) - CompanionToyBody.radius + 0.01)
                XCTAssertGreaterThanOrEqual(toy.y, Double(screen.minY) + CompanionToyBody.radius - 0.01)
                XCTAssertLessThanOrEqual(toy.y, Double(screen.maxY) - CompanionToyBody.radius + 0.01)
            }
        }

        var tracker = LivingDragVelocityTracker()
        tracker.reset(at: CGPoint(x: 0, y: 0), time: 10.0)
        tracker.push(CGPoint(x: 500, y: 0), time: 10.05)
        let vel = tracker.velocity(maxSpeed: 950)
        XCTAssertLessThanOrEqual(hypot(Double(vel.dx), Double(vel.dy)), 950.01)
    }

    func testLivingStageEnforcesBoundsSyncAndTextureDetachment() throws {
        let atlas = try XCTUnwrap(LivingCompanionAtlas.shared(for: .kitsune))
        let stage = LivingCompanionStage(spirit: .kitsune, atlas: atlas)
        let targetBounds = CGRect(x: 0, y: 0, width: 128, height: 128)
        stage.syncToContainerBounds(targetBounds)
        XCTAssertEqual(stage.frame, targetBounds)
        XCTAssertNotNil(stage.spriteLayer.contents)

        var state = LivingSpriteRenderState(clip: .walk, clipElapsed: 0.25, facing: .right)
        state.particles = [LivingMicroFXParticle(kind: .sparkle, x: 10, y: 20)]
        stage.apply(state)
        XCTAssertFalse(stage.fxLayer.particles.isEmpty)

        state.wallSide = 1; state.clip = .climb
        stage.apply(state)
        XCTAssertEqual(stage.shadowLayer.opacity, 0)

        stage.detachTextures()
        XCTAssertNil(stage.atlas)
        XCTAssertNil(stage.spriteLayer.contents)
        XCTAssertTrue(stage.fxLayer.particles.isEmpty)
    }

    func testInteractionControllerPokeEscalationAndFourPokeFlee() {
        var ctrl = CompanionInteractionController()
        XCTAssertEqual(ctrl.confirmSingleTap(at: 400, now: 10.0), .poke(stage: 1))
        XCTAssertEqual(ctrl.confirmSingleTap(at: 400, now: 10.05), .none, "Rapid clicks < 0.18s must debounce")
        XCTAssertEqual(ctrl.confirmSingleTap(at: 400, now: 10.4), .poke(stage: 2))
        XCTAssertEqual(ctrl.confirmSingleTap(at: 400, now: 10.8), .poke(stage: 3))
        XCTAssertEqual(ctrl.confirmSingleTap(at: 400, now: 11.2), .fleeAndTaunt(awayFromX: 400, caughtExhausted: false))

        // Reset combo after quiet gap > 3.5s
        XCTAssertEqual(ctrl.confirmSingleTap(at: 400, now: 20.0), .poke(stage: 1))
    }

    func testInteractionControllerLongPressThreeStagesAndDragUnlock() {
        let bounds = DesktopBounds(visibleFrame: CGRect(x: 0, y: 40, width: 1440, height: 860))
        var ctrl = CompanionInteractionController()
        ctrl.pointerDown(screenPoint: CGPoint(x: 500, y: 100), now: 1.0)
        XCTAssertEqual(ctrl.triggerLongPressLock(now: 1.36), .beginPetting(stage: 1))

        // Small circular rub <= 26pt advances to Stage 2 & Stage 3 without switching to drag
        XCTAssertEqual(ctrl.pointerDragged(screenPoint: CGPoint(x: 518, y: 104), now: 1.90), .beginPetting(stage: 2))
        XCTAssertEqual(ctrl.pointerDragged(screenPoint: CGPoint(x: 502, y: 118), now: 2.50), .beginPetting(stage: 3))
        XCTAssertEqual(ctrl.pointerPhase, .petting(stage: 3))

        // Dragging beyond 26pt unlocks to scruff grab
        let grabCmd = ctrl.pointerDragged(screenPoint: CGPoint(x: 540, y: 120), now: 2.60)
        if case .grabbed = grabCmd {} else { XCTFail("Expected .grabbed after dragging > 26pt, got \(grabCmd)") }
        XCTAssertEqual(ctrl.pointerPhase, .dragging)

        // Release near right screen edge clings to wall
        let (relCmd, scheduleTap) = ctrl.pointerUp(
            screenPoint: CGPoint(x: 1420, y: 300),
            clickCount: 1,
            optionHeld: false,
            bounds: bounds,
            petOrigin: CGPoint(x: bounds.maxX - 10, y: 260),
            now: 2.75
        )
        XCTAssertFalse(scheduleTap)
        if case .released(_, let nearWall) = relCmd {
            XCTAssertEqual(nearWall, 1)
        } else {
            XCTFail("Expected .released(nearWall: 1), got \(relCmd)")
        }
    }

    func testInteractionControllerTeaseReversalsTriggerPounce() {
        var ctrl = CompanionInteractionController()
        let petFoot = CGPoint(x: 500, y: 40)
        // Seed initial sample
        _ = ctrl.sampleCursor(screenPoint: CGPoint(x: 570, y: 90), petFootCenter: petFoot, floorY: 40, roamMode: .edgeRoam, now: 10.0)
        let xs: [CGFloat] = [605, 575, 610, 575, 610, 575]
        var triggered = false
        for (i, x) in xs.enumerated() {
            let cmd = ctrl.sampleCursor(screenPoint: CGPoint(x: x, y: 90), petFootCenter: petFoot, floorY: 40, roamMode: .edgeRoam, now: 10.1 + Double(i) * 0.1)
            if case .stalkAndPounce(_, _, let highZone) = cmd {
                XCTAssertFalse(highZone)
                triggered = true
                break
            }
        }
        XCTAssertTrue(triggered, "3 horizontal cursor reversals within 0.9s must trigger stalkAndPounce")
    }

    func testLivingBrainRestingZeroHzStatesToyLoopAndStayPutMode() {
        let bounds = DesktopBounds(visibleFrame: CGRect(x: 0, y: 40, width: 1440, height: 860))
        let brain = LivingCompanionBrain(spirit: .astralKitty, bounds: bounds)

        XCTAssertFalse(CompanionBehaviorState.restingSit.isActive)
        XCTAssertFalse(CompanionBehaviorState.curledSleep.isActive)
        XCTAssertFalse(CompanionBehaviorState.edgePerched(wallSide: 1).isActive)
        XCTAssertFalse(CompanionBehaviorState.quotaFlopped.isActive)
        XCTAssertFalse(brain.state.isActive)

        // Throw treat -> chases & eats -> settles back to inactive restingSit with toy dismissed
        brain.handle(.spawnToy(kind: .treat, at: CGPoint(x: brain.body.x + 180, y: 180), velocity: CGVector(dx: 80, dy: 120)), bounds: bounds)
        XCTAssertTrue(brain.state.isActive)
        XCTAssertNotNil(brain.toy)
        for _ in 0..<450 {
            _ = brain.step(dt: 1.0 / 30.0, bounds: bounds)
            if !brain.state.isActive && brain.toy == nil { break }
        }
        XCTAssertFalse(brain.state.isActive, "Treat play must settle cleanly back to 0Hz rest")
        XCTAssertNil(brain.toy, "Toy must be dismissed upon finishing")

        // Stay-put mode refuses autonomous roam and keeps 4-poke taunt in place
        brain.roamMode = .stayPut
        let startX = brain.body.x
        brain.triggerAutonomousBurst(bounds: bounds)
        XCTAssertFalse(brain.state.isActive)
        brain.handle(.fleeAndTaunt(awayFromX: startX + 20, caughtExhausted: false), bounds: bounds)
        if case .tauntBlepp = brain.state {} else { XCTFail("Stay-put 4th poke should taunt in place, got \(brain.state)") }
        XCTAssertEqual(brain.body.x, startX, accuracy: 0.01)
    }

    func testQuotaMoodObserverStrictlyIsolatesRealZeroFromUnknownStaleAndError() {
        var observer = LivingQuotaMoodObserver()
        // Initial read establishes baseline silently without reaction
        XCTAssertNil(observer.observe(accountID: "codex", remaining: 60, stale: false, hasError: false, now: 100))
        // Unknown / stale / errored readings NEVER masquerade as real 0%
        XCTAssertNil(observer.observe(accountID: "codex", remaining: nil, stale: false, hasError: false, now: 500))
        XCTAssertNil(observer.observe(accountID: "codex", remaining: 0, stale: true, hasError: false, now: 501))
        XCTAssertNil(observer.observe(accountID: "codex", remaining: 0, stale: false, hasError: true, now: 502))
        // Verified drop 60 -> 15 triggers .low
        XCTAssertEqual(observer.observe(accountID: "codex", remaining: 15, stale: false, hasError: false, now: 510), .low)
        // Cooldown blocks immediate re-trigger within 300s
        XCTAssertNil(observer.observe(accountID: "codex", remaining: 0, stale: false, hasError: false, now: 600))
        // After cooldown, verified drop 5 -> 0 triggers .zero
        XCTAssertNil(observer.observe(accountID: "codex", remaining: 5, stale: false, hasError: false, now: 900))
        XCTAssertEqual(observer.observe(accountID: "codex", remaining: 0, stale: false, hasError: false, now: 910), .zero)

        // Brain reaction check: .unknown stays .restingSit (never flops), .zero enters inactive .quotaFlopped
        let bounds = DesktopBounds(visibleFrame: CGRect(x: 0, y: 40, width: 1440, height: 860))
        let brain = LivingCompanionBrain(spirit: .kitsune, bounds: bounds)
        brain.handle(.reactToQuota(.unknown), bounds: bounds)
        XCTAssertEqual(brain.state, .restingSit)
        brain.handle(.reactToQuota(.zero), bounds: bounds)
        XCTAssertEqual(brain.state, .quotaFlopped)
        XCTAssertFalse(brain.state.isActive, "0% flopped state must hold 0 Hz frame timers")
    }

    func testRoamModeRestorationAndFourSpiritLocalizedCaptions() {
        XCTAssertEqual(CompanionRoamMode.restored(nil), .edgeRoam)
        XCTAssertEqual(CompanionRoamMode.restored("invalid-future-mode"), .edgeRoam)
        for mode in CompanionRoamMode.allCases {
            XCTAssertEqual(CompanionRoamMode.restored(mode.rawValue), mode)
            XCTAssertFalse(mode.title.isEmpty)
        }

        let defaults = AppLanguage.defaults
        let originalArguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        var arguments = originalArguments
        arguments[AppLanguage.preferenceKey] = AppLanguage.simplifiedChinese.rawValue
        defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(originalArguments, forName: UserDefaults.argumentDomain) }

        let keys = [
            "sniff", "poke1", "poke2", "poke3", "poke4Flee", "tauntBlepp",
            "pounceHit", "pounceMiss", "grabbed", "grabbedLong", "thrown",
            "wallBounce", "dizzyRecover", "petSit", "bellyPurr", "chaseOrb",
            "fetchOrb", "eatTreat", "wallPeek", "sleepCurl", "wakeStretch",
            "quotaFull", "quotaLow", "quotaZero", "quotaUnknown", "recall"
        ]
        for spirit in SidebarAppearance.selectable {
            for key in keys {
                let zh = LivingSpiritCaptions.text(for: key, spirit: spirit)
                XCTAssertFalse(zh.isEmpty)
                for language in AppLanguage.supported {
                    XCTAssertNotNil(L10n.catalogs[language]?[zh], "Missing \(language.rawValue) translation for '\(zh)'")
                }
            }
        }
        for titleKey in ["星尘灵狐", "月影黑猫", "沿边自由漫游", "底边跟屁虫", "乖乖原地待命", "漫游方式"] {
            for language in AppLanguage.supported {
                XCTAssertNotNil(L10n.catalogs[language]?[titleKey], "Missing \(language.rawValue) translation for '\(titleKey)'")
            }
        }
    }

    func testDecodeOffMainLoadsAtlasAndRespectsClearCacheCancellation() async {
        LivingCompanionAtlas.clearCache()
        XCTAssertEqual(LivingCompanionAtlas.cachedSpiritCount, 0)

        let loadedAtlas: LivingCompanionAtlas? = await withCheckedContinuation { continuation in
            LivingCompanionAtlas.decodeOffMain(for: .kitsune) { atlas in
                continuation.resume(returning: atlas)
            }
        }
        XCTAssertNotNil(loadedAtlas)
        XCTAssertEqual(LivingCompanionAtlas.cachedSpiritCount, 1)
        XCTAssertEqual(LivingCompanionAtlas.cached(for: .kitsune)?.spirit, .kitsune)

        // Immediately clear cache after scheduling a new off-main decode; stale completion must stay invalidated.
        let cancelledAtlas: LivingCompanionAtlas? = await withCheckedContinuation { continuation in
            LivingCompanionAtlas.decodeOffMain(for: .astralKitty) { atlas in
                continuation.resume(returning: atlas)
            }
            LivingCompanionAtlas.clearCache()
        }
        XCTAssertNil(cancelledAtlas)
        XCTAssertEqual(LivingCompanionAtlas.cachedSpiritCount, 0)
    }
}
