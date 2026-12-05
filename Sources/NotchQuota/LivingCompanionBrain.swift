import AppKit
import CoreGraphics
import Foundation

// MARK: - Roaming Mode & Quota Mood Types

enum CompanionRoamMode: String, CaseIterable, Equatable {
    case edgeRoam
    case followCursor
    case stayPut

    static let preferenceKey = "sidebarRoamMode"

    static func restored(_ raw: String?) -> Self {
        raw.flatMap(Self.init(rawValue:)) ?? .edgeRoam
    }

    var title: String {
        switch self {
        case .edgeRoam: return L10n.text("沿边自由漫游")
        case .followCursor: return L10n.text("底边跟屁虫")
        case .stayPut: return L10n.text("乖乖原地待命")
        }
    }
}

enum LivingQuotaMood: Equatable {
    case full       // >= 80% or 100% restored
    case normal     // 21...79%
    case low        // 1...20%
    case zero       // verified real 0% (never nil/stale/error!)
    case unknown    // nil / stale / error
}

/// Pure baseline-gated quota transition detector for spontaneous companion reactions.
/// Never treats unknown/stale/error readings as real 0%, never triggers network queries.
struct LivingQuotaMoodObserver {
    private var baselines: [String: Double] = [:]
    private var lastReactionTime: TimeInterval = -Double.infinity
    static let cooldown: TimeInterval = 300.0

    mutating func observe(
        accountID: String,
        remaining: Double?,
        stale: Bool,
        hasError: Bool,
        now: TimeInterval
    ) -> LivingQuotaMood? {
        // Unknown, stale, or errored data must NEVER be misread as 0% exhaustion.
        guard !stale, !hasError, let value = remaining, value.isFinite, (0...100).contains(value) else {
            return nil
        }
        guard let previous = baselines[accountID] else {
            // Establish baseline on first successful reading without triggering an outburst.
            baselines[accountID] = value
            return nil
        }
        baselines[accountID] = value

        guard now - lastReactionTime >= Self.cooldown else { return nil }
        if value == 0 && previous > 0 {
            lastReactionTime = now
            return .zero
        }
        if value > 0 && value <= 20 && previous > 20 {
            lastReactionTime = now
            return .low
        }
        return nil
    }

    mutating func reset() {
        baselines.removeAll()
        lastReactionTime = -Double.infinity
    }
}

// MARK: - Interaction Thresholds & Commands (Pure Value Types for Unit Tests)

enum LivingInteractionConfig {
    // Approach & sniff
    static let noticeRadius: Double = 165.0
    static let approachDwell: Double = 0.35
    static let approachMaxCursorSpeed: Double = 420.0
    static let approachMaxHeightAboveFloor: Double = 150.0
    static let approachStopDist: Double = 48.0
    static let approachCooldown: Double = 16.0
    static let fastPassSpeed: Double = 580.0

    // Tease / bait-and-pounce
    static let teaseMinDist: Double = 45.0
    static let teaseMaxDist: Double = 210.0
    static let teaseMaxHeightAboveFloor: Double = 200.0
    static let teaseWindow: Double = 0.90
    static let teaseMinReversals: Int = 3
    static let teaseMinStroke: Double = 18.0
    static let teaseCooldown: Double = 7.0

    // Click, poke combo & 4-poke scamper-flee
    static let clickMaxDuration: Double = 0.35
    static let clickMaxMove: Double = 6.0
    static let clickDebounce: Double = 0.18
    static let doubleClickDisambig: Double = 0.16
    static let pokeComboWindow: Double = 3.5
    static let fleeCooldown: Double = 6.0

    // Long-press sit -> belly rub 3 stages
    static let longPressThreshold: Double = 0.35
    static let pettingUnlockDragDist: Double = 26.0
    static let petStage2Time: Double = 0.85
    static let petStage2Arc: Double = 32.0
    static let petStage3Time: Double = 1.40
    static let petStage3Arc: Double = 68.0

    // Grab, throw & heavy landing dizzy thresholds
    static let grabbedLongThreshold: Double = 2.2
    static let edgeClingDist: Double = 44.0
    static let edgeClingMaxSpeed: Double = 260.0
    static let throwMinSpeed: Double = 220.0
    static let heavyImpactVy: Double = 520.0
    static let heavyThrowV0: Double = 550.0
    static let maxThrowSpeed: Double = 950.0
}

enum LivingInteractionCommand: Equatable {
    case none
    case glanceAt(x: Double)
    case trotToAndSniff(targetX: Double)
    case stalkAndPounce(targetX: Double, targetY: Double, highZone: Bool)
    case poke(stage: Int)            // 1, 2, 3
    case fleeAndTaunt(awayFromX: Double, caughtExhausted: Bool)
    case beginPetting(stage: Int)    // 1 = sit, 2 = warm purr, 3 = belly flip
    case endPetting
    case grabbed(at: CGPoint)
    case dragMoved(to: CGPoint, velocity: CGVector, heldStillTooLong: Bool)
    case released(velocity: CGVector, nearWall: Int) // -1 left, +1 right, 0 none
    case expandQuotaStrip
    case spawnToy(kind: LivingCompanionToyKind, at: CGPoint, velocity: CGVector)
    case reactToQuota(LivingQuotaMood)
}

enum LivingPointerPhase: Equatable {
    case idle
    case pressed
    case petting(stage: Int)
    case dragging
}

/// Zero-polling gesture & cursor recognizer: `sampleCursor` is invoked ONLY during active 30Hz bursts.
struct CompanionInteractionController {
    private(set) var pointerPhase: LivingPointerPhase = .idle

    private var downPoint: CGPoint = .zero
    private var downTime: Double = 0
    private var lastPointerPoint: CGPoint = .zero
    private var lastTapTime: Double = -100
    private var pokeCount: Int = 0
    private var fleeCountInWindow: Int = 0
    private var lastFleeTime: Double = -100

    private var petArcLength: Double = 0
    private var petStage: Int = 0

    private var dragTracker = LivingDragVelocityTracker()
    private var dragStillStart: Double?
    private var sentLongGrabWarning = false

    private var lastCursorPt: CGPoint?
    private var lastCursorTime: Double = -100
    private var nearDwellStart: Double?
    private var lastApproachTime: Double = -100
    private var lastTeaseTime: Double = -100
    private var lastGlanceTime: Double = -100

    private var lastMoveDir: Int = 0
    private var strokeStartX: Double = 0
    private var reversalTimes: [Double] = []

    // MARK: - Active-Burst Cursor Sampling (No Global Event Hook)

    mutating func sampleCursor(
        screenPoint pt: CGPoint,
        petFootCenter petPt: CGPoint,
        floorY: Double,
        roamMode: CompanionRoamMode,
        now: Double
    ) -> LivingInteractionCommand {
        defer {
            lastCursorPt = pt
            lastCursorTime = now
        }
        guard pointerPhase == .idle else { return .none }
        guard let prev = lastCursorPt, now - lastCursorTime > 0.004 && now - lastCursorTime < 0.25 else {
            strokeStartX = Double(pt.x)
            return .none
        }

        let dt = now - lastCursorTime
        let dx = Double(pt.x - prev.x)
        let dy = Double(pt.y - prev.y)
        let speed = hypot(dx, dy) / dt
        let dist = hypot(Double(pt.x - petPt.x), Double(pt.y - petPt.y))
        let heightAboveFloor = Double(pt.y) - floorY

        // Teaser wiggle detection (3 horizontal reversals within 0.9s)
        if dist >= LivingInteractionConfig.teaseMinDist &&
           dist <= LivingInteractionConfig.teaseMaxDist &&
           heightAboveFloor <= LivingInteractionConfig.teaseMaxHeightAboveFloor {
            let dir = dx > 1.2 ? 1 : (dx < -1.2 ? -1 : 0)
            if dir != 0 {
                if lastMoveDir != 0 && dir != lastMoveDir {
                    if abs(Double(prev.x) - strokeStartX) >= LivingInteractionConfig.teaseMinStroke {
                        reversalTimes.append(now)
                        strokeStartX = Double(prev.x)
                    }
                } else if lastMoveDir == 0 {
                    strokeStartX = Double(prev.x)
                }
                lastMoveDir = dir
            }
            reversalTimes.removeAll { now - $0 > LivingInteractionConfig.teaseWindow }
            if reversalTimes.count >= LivingInteractionConfig.teaseMinReversals,
               now - lastTeaseTime >= LivingInteractionConfig.teaseCooldown,
               roamMode != .stayPut {
                reversalTimes.removeAll()
                lastTeaseTime = now
                nearDwellStart = nil
                return .stalkAndPounce(
                    targetX: Double(pt.x),
                    targetY: Double(pt.y),
                    highZone: heightAboveFloor > 155.0
                )
            }
        } else {
            reversalTimes.removeAll { now - $0 > LivingInteractionConfig.teaseWindow }
        }

        // Fast pass -> polite glance only
        if dist <= LivingInteractionConfig.noticeRadius &&
           speed > LivingInteractionConfig.fastPassSpeed &&
           now - lastGlanceTime >= 1.5 {
            lastGlanceTime = now
            nearDwellStart = nil
            return .glanceAt(x: Double(pt.x))
        }

        // Calm linger near floor -> trot over & sniff
        if roamMode != .stayPut &&
           reversalTimes.isEmpty &&
           now - lastTeaseTime >= 1.5 &&
           dist <= LivingInteractionConfig.noticeRadius &&
           dist > LivingInteractionConfig.approachStopDist + 14.0 &&
           speed < LivingInteractionConfig.approachMaxCursorSpeed &&
           heightAboveFloor <= LivingInteractionConfig.approachMaxHeightAboveFloor {
            if nearDwellStart == nil { nearDwellStart = now }
            if let start = nearDwellStart,
               now - start >= LivingInteractionConfig.approachDwell,
               now - lastApproachTime >= LivingInteractionConfig.approachCooldown {
                lastApproachTime = now
                nearDwellStart = nil
                return .trotToAndSniff(targetX: Double(pt.x))
            }
        } else {
            nearDwellStart = nil
        }

        return .none
    }

    // MARK: - Pointer Lifecycle

    mutating func pointerDown(screenPoint pt: CGPoint, now: Double) {
        pointerPhase = .pressed
        downPoint = pt
        lastPointerPoint = pt
        downTime = now
        petArcLength = 0
        petStage = 0
        dragStillStart = nil
        sentLongGrabWarning = false
        dragTracker.reset(at: pt, time: now)
    }

    mutating func triggerLongPressLock(now: Double) -> LivingInteractionCommand {
        guard pointerPhase == .pressed else { return .none }
        pointerPhase = .petting(stage: 1)
        petStage = 1
        return .beginPetting(stage: 1)
    }

    mutating func pointerDragged(screenPoint pt: CGPoint, now: Double) -> LivingInteractionCommand {
        let totalMove = hypot(Double(pt.x - downPoint.x), Double(pt.y - downPoint.y))
        let stepDist = hypot(Double(pt.x - lastPointerPoint.x), Double(pt.y - lastPointerPoint.y))
        lastPointerPoint = pt
        dragTracker.push(pt, time: now)

        switch pointerPhase {
        case .idle:
            return .none
        case .pressed:
            if totalMove > LivingInteractionConfig.clickMaxMove {
                pointerPhase = .dragging
                dragStillStart = nil
                return .grabbed(at: pt)
            }
            return .none
        case .petting:
            if totalMove > LivingInteractionConfig.pettingUnlockDragDist {
                pointerPhase = .dragging
                dragStillStart = nil
                return .grabbed(at: pt)
            }
            petArcLength += stepDist
            let held = now - downTime
            let nextStage: Int
            if held >= LivingInteractionConfig.petStage3Time || petArcLength >= LivingInteractionConfig.petStage3Arc {
                nextStage = 3
            } else if held >= LivingInteractionConfig.petStage2Time || petArcLength >= LivingInteractionConfig.petStage2Arc {
                nextStage = 2
            } else {
                nextStage = 1
            }
            if nextStage > petStage {
                petStage = nextStage
                pointerPhase = .petting(stage: nextStage)
                return .beginPetting(stage: nextStage)
            }
            return .none
        case .dragging:
            let vel = dragTracker.velocity(maxSpeed: LivingInteractionConfig.maxThrowSpeed)
            let spd = hypot(Double(vel.dx), Double(vel.dy))
            var warnLong = false
            if spd < 40.0 {
                if dragStillStart == nil { dragStillStart = now }
                if let start = dragStillStart,
                   now - start >= LivingInteractionConfig.grabbedLongThreshold,
                   !sentLongGrabWarning {
                    sentLongGrabWarning = true
                    warnLong = true
                }
            } else {
                dragStillStart = nil
            }
            return .dragMoved(to: pt, velocity: vel, heldStillTooLong: warnLong)
        }
    }

    mutating func tickHold(now: Double) -> LivingInteractionCommand {
        switch pointerPhase {
        case .petting:
            let held = now - downTime
            let nextStage: Int
            if held >= LivingInteractionConfig.petStage3Time || petArcLength >= LivingInteractionConfig.petStage3Arc {
                nextStage = 3
            } else if held >= LivingInteractionConfig.petStage2Time || petArcLength >= LivingInteractionConfig.petStage2Arc {
                nextStage = 2
            } else {
                nextStage = 1
            }
            if nextStage > petStage {
                petStage = nextStage
                pointerPhase = .petting(stage: nextStage)
                return .beginPetting(stage: nextStage)
            }
            return .none
        case .dragging:
            if let start = dragStillStart,
               now - start >= LivingInteractionConfig.grabbedLongThreshold,
               !sentLongGrabWarning {
                sentLongGrabWarning = true
                return .dragMoved(to: lastPointerPoint, velocity: .zero, heldStillTooLong: true)
            }
            return .none
        default:
            return .none
        }
    }

    mutating func pointerUp(
        screenPoint pt: CGPoint,
        clickCount: Int,
        optionHeld: Bool,
        bounds: DesktopBounds,
        petOrigin: CGPoint,
        now: Double
    ) -> (immediate: LivingInteractionCommand, shouldScheduleSingleTap: Bool) {
        let phase = pointerPhase
        pointerPhase = .idle
        dragStillStart = nil

        switch phase {
        case .idle:
            return (.none, false)
        case .petting:
            return (.endPetting, false)
        case .dragging:
            dragTracker.push(pt, time: now)
            let vel = dragTracker.velocity(maxSpeed: LivingInteractionConfig.maxThrowSpeed)
            let spd = hypot(Double(vel.dx), Double(vel.dy))
            let distLeft = abs(Double(petOrigin.x) - bounds.minX)
            let distRight = abs(Double(petOrigin.x) - bounds.maxX)
            var nearWall = 0
            if spd <= LivingInteractionConfig.edgeClingMaxSpeed {
                if distLeft <= LivingInteractionConfig.edgeClingDist { nearWall = -1 }
                else if distRight <= LivingInteractionConfig.edgeClingDist { nearWall = 1 }
            }
            return (.released(velocity: vel, nearWall: nearWall), false)
        case .pressed:
            if optionHeld {
                let throwRight = Double(pt.x) < Double(bounds.visibleFrame.midX)
                return (.spawnToy(kind: .orb, at: pt, velocity: CGVector(dx: throwRight ? 240 : -240, dy: 320)), false)
            }
            if clickCount >= 2 {
                return (.expandQuotaStrip, false)
            }
            return (.none, true)
        }
    }

    mutating func confirmSingleTap(at tapX: Double, now: Double) -> LivingInteractionCommand {
        guard now - lastTapTime >= LivingInteractionConfig.clickDebounce else { return .none }
        if now - lastTapTime > LivingInteractionConfig.pokeComboWindow {
            pokeCount = 0
        }
        lastTapTime = now
        pokeCount += 1

        if pokeCount >= 4 {
            pokeCount = 0
            if now - lastFleeTime <= LivingInteractionConfig.fleeCooldown * 2.5 {
                fleeCountInWindow += 1
            } else {
                fleeCountInWindow = 1
            }
            lastFleeTime = now
            let exhausted = fleeCountInWindow >= 3
            if exhausted { fleeCountInWindow = 0 }
            return .fleeAndTaunt(awayFromX: tapX, caughtExhausted: exhausted)
        }
        return .poke(stage: pokeCount)
    }

    mutating func cancelAll() {
        pointerPhase = .idle
        dragStillStart = nil
        nearDwellStart = nil
        reversalTimes.removeAll()
    }
}

// MARK: - Living Spirit Behavior State Machine (Active Burst vs Zero-Wakeup Rest)

enum CompanionBehaviorState: Equatable {
    // --- RESTING TIER (0 Hz frame timer, 0 idle wakeups/s) ---
    case restingSit
    case curledSleep
    case edgePerched(wallSide: Int)  // -1 left, +1 right
    case quotaFlopped                // verified real 0% floor flop

    // --- ACTIVE BURST TIER (30 Hz tick, always terminates back to resting) ---
    case walkingFloor(targetX: Double, speed: Double)
    case climbingWall(wallSide: Int, targetY: Double, thenPeek: Bool)
    case edgePeeking(wallSide: Int, duration: Double)
    case curiousApproach(targetX: Double)
    case sniffing(duration: Double)
    case stalkCrouch(targetX: Double, targetY: Double, highZone: Bool)
    case pouncing(targetX: Double)
    case pounceFinish(hit: Bool, duration: Double)
    case pokeReact(stage: Int, duration: Double)
    case scamperFlee(targetX: Double, climbWall: Int)
    case tauntBlepp(duration: Double)
    case petting(stage: Int)
    case bellyUnwind(duration: Double)
    case carriedDangle
    case airborneThrow(launchSpeed: Double)
    case landingRecover(duration: Double)
    case dizzyRecover(duration: Double)
    case chasingToy
    case fetchShowOff(duration: Double)
    case eatingTreat(duration: Double)
    case celebrateZoomies(lapsRemaining: Int, targetX: Double)
    case lowQuotaSlump(targetX: Double)
    case wakeStretch(duration: Double)

    /// When `false`, the host MUST immediately invalidate the 30 Hz physics timer.
    var isActive: Bool {
        switch self {
        case .restingSit, .curledSleep, .edgePerched, .quotaFlopped:
            return false
        default:
            return true
        }
    }
}

// MARK: - Four-Spirit Localized Playful Voice Catalog

enum LivingSpiritCaptions {
    static func text(for key: String, spirit style: SidebarAppearance) -> String {
        let spirit = style.resolvedLivingSpirit
        switch key {
        case "sniff":
            switch spirit {
            case .kitsune: return L10n.text("尾巴沾满星尘，过来蹭蹭你~")
            case .cloudDragon: return L10n.text("吹个小云泡泡，过来瞅瞅你~")
            case .astralKitty: return L10n.text("勉强过来闻闻你的鼠标喵~")
            default: return L10n.text("斗篷晃晃，来看看你在忙啥~")
            }
        case "poke1":
            switch spirit {
            case .kitsune: return L10n.text("星耳一抖，是在叫我玩吗~")
            case .cloudDragon: return L10n.text("噗呜！小龙鳞片痒痒的~")
            case .astralKitty: return L10n.text("喵？准你再轻轻摸一下~")
            default: return L10n.text("星光闪一下，我就在这里呀~")
            }
        case "poke2":
            return L10n.text("嘿嘿好痒，再戳我要跑咯！")
        case "poke3":
            return L10n.text("哼，再戳就要收零食费啦！")
        case "poke4Flee":
            return L10n.text("溜啦溜啦，追不上我吧！")
        case "tauntBlepp":
            switch spirit {
            case .kitsune: return L10n.text("略略略，星狐身法最快啦~")
            case .cloudDragon: return L10n.text("呼呼，驾着小云溜远啦~")
            case .astralKitty: return L10n.text("略略略，抓不到本喵吧~")
            default: return L10n.text("咻地躲开啦，嘿嘿~")
            }
        case "pounceHit":
            return L10n.text("嘿咻！抓到光标啦！")
        case "pounceMiss":
            return L10n.text("咦？溜太快扑空啦！")
        case "grabbed":
            return L10n.text("哇哇哇脚离地啦，慢点晃！")
        case "grabbedLong":
            return L10n.text("呜…拎太久手不酸吗…")
        case "thrown":
            return L10n.text("起飞咯——慢点扔呀！")
        case "wallBounce":
            return L10n.text("咚！撞到屏幕墙啦！")
        case "dizzyRecover":
            return L10n.text("转晕啦…星星在绕圈圈~")
        case "petSit":
            return L10n.text("乖乖坐好，多摸摸头嘛~")
        case "bellyPurr":
            switch spirit {
            case .kitsune: return L10n.text("呼噜~ 星光大尾巴给你抱！")
            case .cloudDragon: return L10n.text("小翅膀都软啦，肚皮给你揉！")
            case .astralKitty: return L10n.text("咕噜咕噜…肚皮只给你揉喵！")
            default: return L10n.text("星耳亮起来啦，好舒服呀~")
            }
        case "chaseOrb":
            switch spirit {
            case .kitsune: return L10n.text("星光球别跑！我来接住啦！")
            case .cloudDragon: return L10n.text("小龙出动！追上那个光球！")
            case .astralKitty: return L10n.text("本喵出爪，星光球别跑！")
            default: return L10n.text("会发光的小球！等等我！")
            }
        case "fetchOrb":
            return L10n.text("抓回来啦，快夸夸我！")
        case "eatTreat":
            switch spirit {
            case .kitsune: return L10n.text("星星糖咔嚓咔嚓，好甜呀~")
            case .cloudDragon: return L10n.text("啊呜一口！云朵小零食真香~")
            case .astralKitty: return L10n.text("咔嚓咔嚓，今天加餐很满意喵~")
            default: return L10n.text("捧着小星糖慢慢尝一口~")
            }
        case "wallPeek":
            switch spirit {
            case .kitsune: return L10n.text("悄悄探个耳尖，在写什么呀？")
            case .cloudDragon: return L10n.text("扒着屏边偷看，泡泡别破呀~")
            case .astralKitty: return L10n.text("贴边暗中观察你在忙什么喵~")
            default: return L10n.text("从屏幕边悄悄探头瞅一眼~")
            }
        case "sleepCurl":
            switch spirit {
            case .kitsune: return L10n.text("抱紧星尘大尾巴，眯一会儿…")
            case .cloudDragon: return L10n.text("蜷成一朵软云，呼呼打盹…")
            case .astralKitty: return L10n.text("尾巴卷好，猫猫午睡时间喵…")
            default: return L10n.text("裹紧星芒斗篷，打个小盹…")
            }
        case "wakeStretch":
            return L10n.text("哈欠~ 睡得好香，出发！")
        case "quotaFull":
            switch spirit {
            case .kitsune: return L10n.text("满血 100%！星狐绕场冲刺！")
            case .cloudDragon: return L10n.text("满血 100%！青云幼龙撒欢起飞！")
            case .astralKitty: return L10n.text("满血 100%！月影黑猫冲刺撒欢！")
            default: return L10n.text("满血 100%！星芒满格发光中！")
            }
        case "quotaLow":
            switch spirit {
            case .kitsune: return L10n.text("尾巴软趴趴…额度快见底啦")
            case .cloudDragon: return L10n.text("云朵快飘不动了，省点力气…")
            case .astralKitty: return L10n.text("电量告急喵，慢点用嘛…")
            default: return L10n.text("星灯有点暗，先省点能量…")
            }
        case "quotaZero":
            switch spirit {
            case .kitsune: return L10n.text("0% 没电啦，蜷成星尘团子躺平~")
            case .cloudDragon: return L10n.text("0% 啦…幼龙摊成软云朵充电~")
            case .astralKitty: return L10n.text("0% 啦…黑猫摊平罢工充电喵~")
            default: return L10n.text("0% 啦…星灯熄了先躺平充会儿电~")
            }
        case "quotaUnknown":
            return L10n.text("咦，额度信号飘哪去啦？")
        case "recall":
            return L10n.text("来啦来啦，马上奔过来！")
        default:
            return L10n.text("嘿，我在这里呀")
        }
    }
}

// MARK: - Side Effects Outbound to AppKit Host

enum LivingBrainSideEffect {
    case bubble(text: String, duration: Double)
    case haptic(NSHapticFeedbackManager.FeedbackPattern)
    case toySpawned(LivingCompanionToyKind)
    case toyDismissed
}

// MARK: - Deterministic Living Spirit Brain

final class LivingCompanionBrain {
    private(set) var state: CompanionBehaviorState = .restingSit
    var spirit: SidebarAppearance
    var body: CompanionBody
    var toy: CompanionToyBody?
    var roamMode: CompanionRoamMode = .edgeRoam
    var quotaMood: LivingQuotaMood = .normal

    private(set) var stateElapsed: Double = 0
    private(set) var clipElapsed: Double = 0
    private(set) var particles: [LivingMicroFXParticle] = []
    private var dustAccumulator: Double = 0
    private var fxAccumulator: Double = 0
    private var nextToyID: Int = 1
    private var seedCounter: Int = 1
    private var roamStepIndex: Int = 0
    private var pendingSideEffects: [LivingBrainSideEffect] = []

    /// Lightweight spirits glide slightly gentler in air; nimble spirits sprint faster.
    var gravity: Double {
        switch spirit.resolvedLivingSpirit {
        case .luminaSprite: return -1080.0
        case .cloudDragon: return -1180.0
        default: return -1450.0
        }
    }

    var speedMultiplier: Double {
        let moodFactor: Double
        switch quotaMood {
        case .full: moodFactor = 1.15
        case .low: moodFactor = 0.74
        default: moodFactor = 1.0
        }
        let speciesFactor: Double
        switch spirit.resolvedLivingSpirit {
        case .astralKitty: speciesFactor = 1.08
        case .kitsune: speciesFactor = 1.05
        case .cloudDragon: speciesFactor = 0.96
        default: speciesFactor = 0.98
        }
        return moodFactor * speciesFactor
    }

    init(spirit: SidebarAppearance = .kitsune, bounds: DesktopBounds) {
        self.spirit = spirit.resolvedLivingSpirit
        let startX = bounds.minX + (bounds.maxX - bounds.minX) * 0.72
        self.body = CompanionBody(x: startX, y: bounds.floorY, facing: .left, surface: .floor)
    }

    func drainSideEffects() -> [LivingBrainSideEffect] {
        let out = pendingSideEffects
        pendingSideEffects.removeAll(keepingCapacity: true)
        return out
    }

    private func emitBubble(_ key: String, duration: Double = 2.5) {
        seedCounter += 1
        pendingSideEffects.append(.bubble(text: LivingSpiritCaptions.text(for: key, spirit: spirit), duration: duration))
    }

    private func emitHaptic(_ pattern: NSHapticFeedbackManager.FeedbackPattern) {
        pendingSideEffects.append(.haptic(pattern))
    }

    private func transition(to next: CompanionBehaviorState) {
        state = next
        stateElapsed = 0
        clipElapsed = 0
        dustAccumulator = 0
        fxAccumulator = 0
    }

    private func spawnFX(
        _ kind: LivingMicroFXKind,
        x: Double,
        y: Double,
        vx: Double = 0,
        vy: Double = 18,
        scale: Double = 1.0,
        lifetime: Double = 0.95
    ) {
        guard particles.count < 16 else { return }
        particles.append(LivingMicroFXParticle(kind: kind, x: x, y: y, vx: vx, vy: vy, scale: scale, rotation: 0, age: 0, lifetime: lifetime))
    }

    // MARK: - Command Handling

    func handle(_ cmd: LivingInteractionCommand, bounds: DesktopBounds) {
        switch cmd {
        case .none, .expandQuotaStrip:
            return

        case .glanceAt(let targetX):
            let fx = Double(body.footCenter(panelSize: bounds.petPanelSize).x)
            body.facing = targetX >= fx ? .right : .left
            body.impulseSquash(1.2)

        case .trotToAndSniff(let targetX):
            guard case .restingSit = state else {
                if case .walkingFloor = state {
                    transition(to: .curiousApproach(targetX: targetX))
                }
                return
            }
            transition(to: .curiousApproach(targetX: targetX))

        case .stalkAndPounce(let tx, let ty, let highZone):
            guard body.surface == .floor else { return }
            let fx = Double(body.footCenter(panelSize: bounds.petPanelSize).x)
            body.facing = tx >= fx ? .right : .left
            transition(to: .stalkCrouch(targetX: tx, targetY: ty, highZone: highZone))

        case .poke(let stage):
            body.surface = body.y <= bounds.floorY + 1 ? .floor : .air
            emitHaptic(.generic)
            switch stage {
            case 1:
                body.impulseSquash(2.8)
                spawnFX(.heart, x: body.facing == .left ? -20 : 20, y: 24, vy: 26, lifetime: 1.0)
                emitBubble("poke1", duration: 2.2)
                transition(to: .pokeReact(stage: 1, duration: 0.90))
            case 2:
                body.impulseSquash(3.5)
                spawnFX(.sparkle, x: -24, y: 28, vy: 20, lifetime: 0.95)
                spawnFX(.sparkle, x: 24, y: 24, vy: 18, scale: 0.8, lifetime: 0.95)
                emitBubble("poke2", duration: 2.2)
                transition(to: .pokeReact(stage: 2, duration: 1.05))
            default:
                body.impulseSquash(-2.5)
                spawnFX(.exclamation, x: 0, y: 34, vy: 16, lifetime: 0.9)
                emitBubble("poke3", duration: 2.2)
                let backDir: Double = body.facing == .left ? 1.0 : -1.0
                body.x = min(bounds.maxX, max(bounds.minX, body.x + backDir * 42.0))
                transition(to: .pokeReact(stage: 3, duration: 0.90))
            }

        case .fleeAndTaunt(let awayFromX, let exhausted):
            emitHaptic(.generic)
            if exhausted {
                spawnFX(.dizzyStar, x: -18, y: 32, vy: 10, lifetime: 1.4)
                spawnFX(.dizzyStar, x: 18, y: 32, vy: 10, lifetime: 1.4)
                emitBubble("dizzyRecover", duration: 2.4)
                transition(to: .dizzyRecover(duration: 1.60))
                return
            }
            if roamMode == .stayPut {
                // Respect stay-put mode: pout & stick out tongue in place instead of running across screen.
                body.impulseSquash(2.4)
                spawnFX(.sparkle, x: body.facing == .left ? -24 : 24, y: 28, vy: 16, lifetime: 1.0)
                emitBubble("tauntBlepp", duration: 2.0)
                transition(to: .tauntBlepp(duration: 1.60))
                return
            }
            let cx = Double(body.footCenter(panelSize: bounds.petPanelSize).x)
            let dir: Double = cx >= awayFromX ? 1.0 : -1.0
            let runDist = 240.0 + Double((seedCounter * 37) % 80)
            var destX = body.x + dir * runDist
            var climbWall = 0
            if destX <= bounds.minX + 20 {
                destX = bounds.minX
                if abs(body.x - bounds.minX) <= 180 { climbWall = -1 }
            } else if destX >= bounds.maxX - 20 {
                destX = bounds.maxX
                if abs(bounds.maxX - body.x) <= 180 { climbWall = 1 }
            }
            body.facing = destX >= body.x ? .right : .left
            body.impulseSquash(3.0)
            spawnFX(.exclamation, x: 0, y: 36, vy: 22, lifetime: 0.8)
            spawnFX(.dustPuff, x: -dir * 18, y: -32, vx: -dir * 30, vy: 10, lifetime: 0.65)
            emitBubble("poke4Flee", duration: 2.0)
            transition(to: .scamperFlee(targetX: destX, climbWall: climbWall))

        case .beginPetting(let stage):
            body.vx = 0; body.vy = 0
            if body.y <= bounds.floorY + 6 {
                body.y = bounds.floorY; body.surface = .floor
            }
            if stage == 1 {
                emitHaptic(.generic)
                body.impulseSquash(-2.0)
                spawnFX(.heart, x: 18, y: 24, vy: 22, lifetime: 1.0)
                emitBubble("petSit", duration: 2.2)
            } else if stage == 2 {
                spawnFX(.musicNote, x: -22, y: 26, vy: 24, lifetime: 1.0)
                spawnFX(.heart, x: 22, y: 26, vy: 26, lifetime: 1.0)
            } else {
                emitHaptic(.alignment)
                body.impulseSquash(-2.8)
                spawnFX(.heart, x: -24, y: 26, vy: 28, lifetime: 1.2)
                spawnFX(.heart, x: 24, y: 24, vy: 30, scale: 1.15, lifetime: 1.2)
                spawnFX(.sparkle, x: 0, y: 34, vy: 20, lifetime: 1.1)
                emitBubble("bellyPurr", duration: 2.6)
            }
            transition(to: .petting(stage: stage))

        case .endPetting:
            if case .petting(let stage) = state {
                transition(to: .bellyUnwind(duration: stage >= 3 ? 1.15 : 0.45))
            } else {
                transition(to: .restingSit)
            }

        case .grabbed:
            body.surface = .air
            body.vx = 0; body.vy = 0
            emitHaptic(.levelChange)
            body.impulseSquash(2.2)
            spawnFX(.sweat, x: 24, y: 24, vy: -12, lifetime: 0.9)
            emitBubble("grabbed", duration: 2.3)
            transition(to: .carriedDangle)

        case .dragMoved(_, let vel, let heldLong):
            body.vx = Double(vel.dx)
            body.vy = Double(vel.dy)
            if heldLong {
                spawnFX(.sweat, x: -22, y: 24, vy: -10, lifetime: 1.0)
                emitBubble("grabbedLong", duration: 2.4)
            }

        case .released(let vel, let nearWall):
            let spd = hypot(Double(vel.dx), Double(vel.dy))
            if nearWall != 0 {
                body.x = nearWall < 0 ? bounds.minX : bounds.maxX
                body.vx = 0; body.vy = 0
                body.surface = nearWall < 0 ? .leftWall : .rightWall
                emitHaptic(.alignment)
                if roamMode == .stayPut {
                    transition(to: .edgePerched(wallSide: nearWall))
                } else {
                    let climbY = min(bounds.ceilingY - 80, max(bounds.floorY + 120, body.y + 45))
                    transition(to: .climbingWall(wallSide: nearWall, targetY: climbY, thenPeek: true))
                }
                return
            }
            if roamMode == .stayPut && spd <= LivingInteractionConfig.throwMinSpeed {
                body.vx = 0; body.vy = 0
                body.clamp(to: bounds)
                body.surface = body.y <= bounds.floorY + 1 ? .floor : .air
                transition(to: .landingRecover(duration: 0.4))
                return
            }
            body.vx = Double(vel.dx)
            body.vy = Double(vel.dy)
            body.surface = .air
            if spd > LivingInteractionConfig.throwMinSpeed {
                spawnFX(.speedLine, x: 0, y: 0, vx: -body.vx * 0.08, vy: 0, lifetime: 0.45)
                emitBubble("thrown", duration: 2.0)
            }
            transition(to: .airborneThrow(launchSpeed: spd))

        case .spawnToy(let kind, let pt, let vel):
            let id = nextToyID; nextToyID += 1
            let clampedX = min(Double(bounds.visibleFrame.maxX) - 24, max(Double(bounds.visibleFrame.minX) + 24, Double(pt.x)))
            let clampedY = min(Double(bounds.visibleFrame.maxY) - 24, max(Double(bounds.visibleFrame.minY) + 32, Double(pt.y)))
            toy = CompanionToyBody(
                id: id, kind: kind, x: clampedX, y: clampedY,
                vx: Double(vel.dx), vy: Double(vel.dy),
                maxRounds: kind == .orb ? 3 : 1
            )
            pendingSideEffects.append(.toySpawned(kind))
            if body.surface == .leftWall || body.surface == .rightWall {
                body.vx = body.surface == .leftWall ? 160 : -160
                body.vy = 180
                body.surface = .air
            }
            spawnFX(.exclamation, x: 0, y: 36, vy: 18, lifetime: 0.75)
            emitBubble(kind == .orb ? "chaseOrb" : "eatTreat", duration: 2.2)
            transition(to: .chasingToy)

        case .reactToQuota(let mood):
            quotaMood = mood
            dismissToyImmediately()
            particles.removeAll()
            switch mood {
            case .full:
                body.y = bounds.floorY; body.surface = .floor; body.vx = 0; body.vy = 0
                emitBubble("quotaFull", duration: 2.8)
                emitHaptic(.alignment)
                body.impulseSquash(3.8)
                spawnFX(.sparkle, x: -24, y: 32, vy: 22, lifetime: 1.0)
                spawnFX(.sparkle, x: 24, y: 32, vy: 24, lifetime: 1.0)
                if roamMode == .stayPut {
                    transition(to: .wakeStretch(duration: 1.1))
                } else {
                    let dest = body.x > (bounds.minX + bounds.maxX) * 0.5 ? bounds.minX + 80 : bounds.maxX - 80
                    transition(to: .celebrateZoomies(lapsRemaining: 2, targetX: dest))
                }
            case .normal:
                if case .quotaFlopped = state {
                    transition(to: .restingSit)
                }
            case .low:
                body.y = bounds.floorY; body.surface = .floor; body.vx = 0; body.vy = 0
                emitBubble("quotaLow", duration: 2.6)
                spawnFX(.sweat, x: 22, y: 26, vy: -10, lifetime: 1.0)
                if roamMode == .stayPut {
                    transition(to: .landingRecover(duration: 0.7))
                } else {
                    let dest = min(bounds.maxX - 50, max(bounds.minX + 50, body.x + (body.facing == .left ? -100 : 100)))
                    transition(to: .lowQuotaSlump(targetX: dest))
                }
            case .zero:
                body.y = bounds.floorY; body.surface = .floor; body.vx = 0; body.vy = 0
                emitBubble("quotaZero", duration: 3.0)
                body.impulseSquash(-4.2)
                spawnFX(.sweat, x: 24, y: 22, vy: -8, lifetime: 1.1)
                spawnFX(.zzz, x: 16, y: 24, vx: 12, vy: 20, lifetime: 1.4)
                transition(to: .quotaFlopped)
            case .unknown:
                // Unknown quota NEVER triggers 0% flop.
                emitBubble("quotaUnknown", duration: 2.4)
                body.impulseSquash(1.5)
                spawnFX(.question, x: 0, y: 34, vy: 18, lifetime: 1.2)
                transition(to: .restingSit)
            }
        }
    }

    // MARK: - Explicit Triggers & Autonomous Roam

    func triggerClimbAndPeek(bounds: DesktopBounds) {
        dismissToyImmediately()
        let wallSide = (body.x > (bounds.minX + bounds.maxX) * 0.5) ? 1 : -1
        let targetEdgeX = wallSide > 0 ? bounds.maxX : bounds.minX
        if abs(body.x - targetEdgeX) > 12 {
            body.y = bounds.floorY; body.surface = .floor
            transition(to: .scamperFlee(targetX: targetEdgeX, climbWall: wallSide))
        } else {
            body.x = targetEdgeX
            body.surface = wallSide > 0 ? .rightWall : .leftWall
            let climbY = min(bounds.ceilingY - 90, bounds.floorY + 170)
            transition(to: .climbingWall(wallSide: wallSide, targetY: climbY, thenPeek: true))
        }
    }

    func triggerEdgePeekABoo(bounds: DesktopBounds) {
        dismissToyImmediately()
        let wallSide = (body.x >= (bounds.minX + bounds.maxX) * 0.5) ? 1 : -1
        body.x = wallSide > 0 ? bounds.maxX : bounds.minX
        body.y = min(bounds.ceilingY - 110, max(bounds.floorY + 120, body.y))
        body.vx = 0; body.vy = 0
        body.surface = wallSide > 0 ? .rightWall : .leftWall
        emitBubble("wallPeek", duration: 2.4)
        spawnFX(.question, x: wallSide > 0 ? -22 : 22, y: 32, vy: 14, lifetime: 1.2)
        transition(to: .edgePeeking(wallSide: wallSide, duration: 2.4))
    }

    func triggerNapNow(bounds: DesktopBounds) {
        dismissToyImmediately()
        body.vx = 0; body.vy = 0
        body.y = bounds.floorY; body.surface = .floor
        particles.removeAll()
        emitBubble("sleepCurl", duration: 2.2)
        transition(to: .curledSleep)
    }

    func triggerRecall(near targetX: Double, bounds: DesktopBounds) {
        dismissToyImmediately()
        body.surface = .floor
        body.y = bounds.floorY
        let clampedX = min(bounds.maxX - 36, max(bounds.minX + 36, targetX - Double(bounds.petPanelSize.width) * 0.5))
        emitBubble("recall", duration: 2.2)
        spawnFX(.heart, x: 0, y: 32, vy: 22, lifetime: 1.0)
        transition(to: .walkingFloor(targetX: clampedX, speed: 185.0 * speedMultiplier))
    }

    func triggerWakeStretch(bounds: DesktopBounds) {
        guard !state.isActive else { return }
        if case .quotaFlopped = state { return }
        body.y = bounds.floorY; body.surface = .floor; body.vx = 0; body.vy = 0
        emitBubble("wakeStretch", duration: 2.2)
        spawnFX(.sparkle, x: 0, y: 32, vy: 18, lifetime: 0.9)
        transition(to: .wakeStretch(duration: 1.15))
    }

    func triggerAutonomousBurst(bounds: DesktopBounds) {
        guard !state.isActive, roamMode != .stayPut else { return }
        if case .quotaFlopped = state { return }
        if case .curledSleep = state {
            triggerWakeStretch(bounds: bounds)
            return
        }
        if case .edgePerched(let side) = state {
            emitBubble("wallPeek", duration: 2.2)
            transition(to: .edgePeeking(wallSide: side, duration: 2.2))
            return
        }

        roamStepIndex += 1
        let span = max(120, bounds.maxX - bounds.minX)
        switch roamStepIndex % 4 {
        case 1, 3:
            let dir: Double = (body.x > bounds.minX + span * 0.72) ? -1.0 : ((body.x < bounds.minX + span * 0.28) ? 1.0 : (roamStepIndex % 2 == 0 ? 1.0 : -1.0))
            let dist = 160.0 + Double((roamStepIndex * 53) % 150)
            let dest = min(bounds.maxX - 24, max(bounds.minX + 24, body.x + dir * dist))
            transition(to: .walkingFloor(targetX: dest, speed: 84.0 * speedMultiplier))
        case 2:
            triggerClimbAndPeek(bounds: bounds)
        default:
            triggerNapNow(bounds: bounds)
        }
    }

    func followCursorIfNeeded(cursorPt: CGPoint, bounds: DesktopBounds) {
        guard roamMode == .followCursor else { return }
        guard case .restingSit = state else { return }
        let footX = Double(body.footCenter(panelSize: bounds.petPanelSize).x)
        let diff = Double(cursorPt.x) - footX
        if abs(diff) > 88.0 {
            let stopX = Double(cursorPt.x) - (diff > 0 ? 56.0 : -56.0) - Double(bounds.petPanelSize.width) * 0.5
            let dest = min(bounds.maxX - 10, max(bounds.minX + 10, stopX))
            transition(to: .walkingFloor(targetX: dest, speed: 125.0 * speedMultiplier))
        }
    }

    func forceStopAndRest(bounds: DesktopBounds, preserveFlop: Bool = false) {
        dismissToyImmediately()
        body.vx = 0; body.vy = 0
        body.clamp(to: bounds)
        particles.removeAll()
        if preserveFlop, case .quotaFlopped = state {
            return
        }
        if body.surface == .leftWall || body.surface == .rightWall {
            transition(to: .edgePerched(wallSide: body.surface == .leftWall ? -1 : 1))
        } else {
            body.y = bounds.floorY; body.surface = .floor
            transition(to: .restingSit)
        }
    }

    private func dismissToyImmediately() {
        if toy != nil {
            toy = nil
            pendingSideEffects.append(.toyDismissed)
        }
    }

    // MARK: - 30 Hz Simulation Step (Active Bursts Only)

    func step(dt rawDt: Double, bounds: DesktopBounds) -> LivingSpriteRenderState {
        let dt = min(0.05, max(0.001, rawDt))
        stateElapsed += dt
        clipElapsed += dt

        // Update micro-FX particles
        for i in particles.indices {
            particles[i].age += dt
            particles[i].x += particles[i].vx * dt
            particles[i].y += particles[i].vy * dt
            if particles[i].kind == .dizzyStar {
                let ang = stateElapsed * 4.5 + Double(i) * .pi
                particles[i].x = cos(ang) * 24.0
                particles[i].y = 32.0 + sin(ang) * 8.0
                particles[i].rotation = ang
            } else if particles[i].kind == .sparkle {
                particles[i].rotation += dt * 2.2
            }
        }
        particles.removeAll { !$0.isAlive }

        // Update physical toy if present
        if var activeToy = toy {
            activeToy.step(dt: dt, bounds: bounds)
            if activeToy.fadingOut && activeToy.fadeProgress >= 1.0 {
                toy = nil
                pendingSideEffects.append(.toyDismissed)
            } else if activeToy.age > 16.0 && !activeToy.fadingOut {
                activeToy.fadingOut = true
                toy = activeToy
            } else {
                toy = activeToy
            }
        }

        var targetSkew = 0.0
        var targetAirRot = 0.0
        var scruffPinned = false
        var wallSide = 0
        var clip: LivingCompanionClipID = .sitIdle
        var rotZ = 0.0
        var localOffsetX = 0.0
        let localOffsetY = 0.0

        switch state {
        case .restingSit:
            clip = .sitIdle

        case .curledSleep:
            clip = .curledSleep

        case .edgePerched(let side):
            clip = .edgePeek
            wallSide = side
            localOffsetX = side > 0 ? 18.0 : -18.0

        case .quotaFlopped:
            clip = .splatFlop

        case .walkingFloor(let targetX, let speed):
            clip = speed > 140 ? .sprint : .walk
            let dx = targetX - body.x
            if abs(dx) <= max(4.0, speed * dt) {
                body.x = targetX; body.vx = 0
                body.impulseSquash(-1.2)
                transition(to: .restingSit)
            } else {
                let dir = dx > 0 ? 1.0 : -1.0
                body.facing = dir > 0 ? .right : .left
                body.vx = dir * speed
                body.x += body.vx * dt
                targetSkew = dir * (speed > 140 ? 0.11 : 0.05)
                if speed > 140 {
                    dustAccumulator += dt
                    if dustAccumulator >= 0.18 {
                        dustAccumulator = 0
                        spawnFX(.dustPuff, x: -dir * 20, y: -32, vx: -dir * 28, vy: 8, scale: 0.75, lifetime: 0.5)
                    }
                }
            }

        case .climbingWall(let side, let targetY, let thenPeek):
            clip = .climb
            wallSide = side
            body.x = side > 0 ? bounds.maxX : bounds.minX
            body.surface = side > 0 ? .rightWall : .leftWall
            let climbSpeed = 62.0 * speedMultiplier
            let dy = targetY - body.y
            if abs(dy) <= max(3.0, climbSpeed * dt) {
                body.y = targetY; body.vy = 0
                if thenPeek {
                    emitBubble("wallPeek", duration: 2.3)
                    spawnFX(.question, x: side > 0 ? -22 : 22, y: 32, vy: 12, lifetime: 1.1)
                    transition(to: .edgePeeking(wallSide: side, duration: 2.3))
                } else {
                    transition(to: .edgePerched(wallSide: side))
                }
            } else {
                body.vy = (dy > 0 ? 1.0 : -1.0) * climbSpeed
                body.y += body.vy * dt
            }

        case .edgePeeking(let side, let duration):
            clip = .edgePeek
            wallSide = side
            body.x = side > 0 ? bounds.maxX : bounds.minX
            let peekAmt = sin(min(1.0, stateElapsed / duration) * .pi)
            localOffsetX = (side > 0 ? 14.0 : -14.0) * (1.0 - peekAmt)
            if stateElapsed >= duration {
                if roamMode == .edgeRoam && (seedCounter % 2 == 0) {
                    body.vx = side > 0 ? -110 : 110
                    body.vy = 140
                    body.surface = .air
                    transition(to: .airborneThrow(launchSpeed: 160))
                } else {
                    transition(to: .edgePerched(wallSide: side))
                }
            }

        case .curiousApproach(let targetX):
            clip = .walk
            let footX = Double(body.footCenter(panelSize: bounds.petPanelSize).x)
            let dir = targetX >= footX ? 1.0 : -1.0
            let stopOriginX = min(bounds.maxX - 10, max(bounds.minX + 10, targetX - dir * LivingInteractionConfig.approachStopDist - Double(bounds.petPanelSize.width) * 0.5))
            let dx = stopOriginX - body.x
            let spd = 135.0 * speedMultiplier
            if abs(dx) <= max(5.0, spd * dt) || stateElapsed > 2.5 {
                body.x = stopOriginX; body.vx = 0
                body.facing = dir > 0 ? .right : .left
                spawnFX(.heart, x: dir * 18, y: 24, vy: 22, lifetime: 1.0)
                emitBubble("sniff", duration: 2.2)
                transition(to: .sniffing(duration: 1.15))
            } else {
                body.facing = dx > 0 ? .right : .left
                body.x += (dx > 0 ? 1.0 : -1.0) * spd * dt
                targetSkew = (dx > 0 ? 1.0 : -1.0) * 0.08
            }

        case .sniffing(let duration):
            clip = .sitIdle
            targetSkew = (body.facing == .right ? 0.08 : -0.08) * sin(stateElapsed * 7.0)
            if stateElapsed >= duration {
                transition(to: .restingSit)
            }

        case .stalkCrouch(let tx, _, let highZone):
            clip = .crouch
            let footX = Double(body.footCenter(panelSize: bounds.petPanelSize).x)
            body.facing = tx >= footX ? .right : .left
            targetSkew = sin(stateElapsed * 28.0) * 0.11
            body.squashY = 0.88 + sin(stateElapsed * 28.0) * 0.03
            if stateElapsed >= 0.65 {
                if highZone {
                    body.vx = 0; body.vy = 320
                    body.surface = .air
                    body.impulseSquash(3.5)
                    emitBubble("pounceMiss", duration: 2.0)
                    transition(to: .pouncing(targetX: footX))
                } else {
                    let dir = tx >= footX ? 1.0 : -1.0
                    let dist = min(220.0, max(50.0, abs(tx - footX) - 24.0))
                    body.vx = dir * min(460.0, max(320.0, dist * 2.4))
                    body.vy = 430.0
                    body.surface = .air
                    body.impulseSquash(4.0)
                    spawnFX(.dustPuff, x: -dir * 18, y: -32, vx: -dir * 35, vy: 12, lifetime: 0.6)
                    transition(to: .pouncing(targetX: tx))
                }
            }

        case .pouncing(let tx):
            clip = .pounce
            let events = body.stepBallistic(dt: dt, bounds: bounds, gravity: gravity)
            targetSkew = body.facing == .right ? 0.10 : -0.10
            for e in events {
                if case .landed(_, let bounced) = e, !bounced {
                    let hit = abs(Double(body.footCenter(panelSize: bounds.petPanelSize).x) - tx) < 76.0
                    emitHaptic(.generic)
                    if hit {
                        spawnFX(.sparkle, x: -22, y: 28, vy: 22, lifetime: 0.9)
                        spawnFX(.sparkle, x: 22, y: 28, vy: 22, lifetime: 0.9)
                        emitBubble("pounceHit", duration: 2.2)
                    } else {
                        spawnFX(.question, x: 0, y: 34, vy: 18, lifetime: 0.9)
                        emitBubble("pounceMiss", duration: 2.0)
                    }
                    transition(to: .pounceFinish(hit: hit, duration: 0.90))
                    break
                }
            }

        case .pounceFinish(let hit, let duration):
            clip = hit ? .happyJump : .sitIdle
            if hit { targetSkew = sin(stateElapsed * 16.0) * 0.08 }
            if stateElapsed >= duration { transition(to: .restingSit) }

        case .pokeReact(let stage, let duration):
            clip = stage == 3 ? .startled : (stage == 2 ? .happyJump : .sitIdle)
            if stage == 3 {
                localOffsetX = sin(stateElapsed * 32.0) * 2.5
            } else {
                targetSkew = sin(stateElapsed * 14.0) * 0.09
            }
            if stateElapsed >= duration { transition(to: .restingSit) }

        case .scamperFlee(let targetX, let climbWall):
            clip = .sprint
            let speed = 310.0 * speedMultiplier
            let dx = targetX - body.x
            dustAccumulator += dt
            if dustAccumulator >= 0.11 {
                dustAccumulator = 0
                let dir = dx >= 0 ? 1.0 : -1.0
                spawnFX(.dustPuff, x: -dir * 22, y: -32, vx: -dir * 45, vy: 10, scale: 0.85, lifetime: 0.55)
            }
            if abs(dx) <= max(6.0, speed * dt) {
                body.x = targetX; body.vx = 0
                if climbWall != 0 {
                    body.surface = climbWall > 0 ? .rightWall : .leftWall
                    let climbY = min(bounds.ceilingY - 100, bounds.floorY + 140)
                    transition(to: .climbingWall(wallSide: climbWall, targetY: climbY, thenPeek: true))
                } else {
                    body.facing = body.facing == .left ? .right : .left
                    body.impulseSquash(-2.4)
                    spawnFX(.sparkle, x: body.facing == .left ? -24 : 24, y: 26, vy: 16, lifetime: 1.1)
                    emitBubble("tauntBlepp", duration: 2.0)
                    transition(to: .tauntBlepp(duration: 1.80))
                }
            } else {
                let dir = dx > 0 ? 1.0 : -1.0
                body.facing = dir > 0 ? .right : .left
                body.x += dir * speed * dt
                targetSkew = dir * 0.14
            }

        case .tauntBlepp(let duration):
            clip = .tauntBlepp
            targetSkew = sin(stateElapsed * 9.0) * 0.07
            if stateElapsed >= duration { transition(to: .restingSit) }

        case .petting(let stage):
            clip = stage >= 3 ? .bellyPurr : .sitIdle
            if stage >= 2 {
                targetSkew = sin(stateElapsed * 7.5) * (stage >= 3 ? 0.10 : 0.06)
                fxAccumulator += dt
                if fxAccumulator >= (stage >= 3 ? 0.42 : 0.72) {
                    fxAccumulator = 0
                    spawnFX(.heart, x: Double((seedCounter % 3) - 1) * 22, y: 24, vy: 28, scale: stage >= 3 ? 1.05 : 0.85, lifetime: 1.0)
                    seedCounter += 1
                }
            }

        case .bellyUnwind(let duration):
            clip = stateElapsed < duration * 0.5 ? .bellyPurr : .happyJump
            if stateElapsed >= duration { transition(to: .restingSit) }

        case .carriedDangle:
            clip = .dangleKick
            scruffPinned = true
            targetAirRot = max(-0.46, min(0.46, -body.vx / 480.0))

        case .airborneThrow(let launchSpeed):
            clip = abs(body.vy) > 120 ? .dangleKick : .pounce
            let events = body.stepBallistic(dt: dt, bounds: bounds, gravity: gravity)
            rotZ = max(-0.26, min(0.26, -body.vx / 1400.0))
            for e in events {
                switch e {
                case .hitLeftWall, .hitRightWall:
                    emitHaptic(.generic)
                    let isLeft: Bool
                    if case .hitLeftWall = e { isLeft = true } else { isLeft = false }
                    spawnFX(.sparkle, x: isLeft ? -26 : 26, y: 10, vy: 14, lifetime: 0.7)
                    emitBubble("wallBounce", duration: 1.8)
                case .landed(let impact, let bounced):
                    spawnFX(.dustPuff, x: -16, y: -32, vx: -30, vy: 8, lifetime: 0.55)
                    spawnFX(.dustPuff, x: 16, y: -32, vx: 30, vy: 8, lifetime: 0.55)
                    if !bounced {
                        emitHaptic(.alignment)
                        if impact > LivingInteractionConfig.heavyImpactVy || launchSpeed > LivingInteractionConfig.heavyThrowV0 {
                            spawnFX(.dizzyStar, x: -18, y: 32, lifetime: 1.4)
                            spawnFX(.dizzyStar, x: 18, y: 32, lifetime: 1.4)
                            spawnFX(.sweat, x: 24, y: 20, vy: -8, lifetime: 1.2)
                            emitBubble("dizzyRecover", duration: 2.2)
                            transition(to: .dizzyRecover(duration: 1.50))
                        } else {
                            transition(to: .landingRecover(duration: 0.55))
                        }
                    }
                default: break
                }
            }

        case .landingRecover(let duration):
            clip = .sitIdle
            if stateElapsed >= duration { transition(to: .restingSit) }

        case .dizzyRecover(let duration):
            clip = .dizzy
            targetSkew = sin(stateElapsed * 8.0) * 0.09
            if stateElapsed >= duration {
                body.impulseSquash(2.4)
                transition(to: .restingSit)
            }

        case .chasingToy:
            guard var activeToy = toy, !activeToy.fadingOut else {
                transition(to: .restingSit)
                break
            }
            if body.surface == .air {
                clip = .pounce
                _ = body.stepBallistic(dt: dt, bounds: bounds, gravity: gravity)
            } else {
                clip = .sprint
                let footX = Double(body.footCenter(panelSize: bounds.petPanelSize).x)
                let dx = activeToy.x - footX
                let speed: Double = (activeToy.kind == .orb ? 330.0 : 280.0) * speedMultiplier
                let dir = dx >= 0 ? 1.0 : -1.0
                body.facing = dir > 0 ? .right : .left
                body.x = min(bounds.maxX, max(bounds.minX, body.x + dir * min(abs(dx), speed * dt)))
                targetSkew = dir * 0.13
                dustAccumulator += dt
                if dustAccumulator >= 0.13 {
                    dustAccumulator = 0
                    spawnFX(.dustPuff, x: -dir * 20, y: -32, vx: -dir * 40, vy: 8, scale: 0.8, lifetime: 0.5)
                }

                let dist = hypot(
                    activeToy.x - Double(body.footCenter(panelSize: bounds.petPanelSize).x),
                    activeToy.y - (bounds.floorY + 32.0)
                )
                if dist < 62.0 && !activeToy.heldByUser {
                    if activeToy.kind == .treat {
                        activeToy.vx = 0; activeToy.vy = 0
                        toy = activeToy
                        emitHaptic(.generic)
                        emitBubble("eatTreat", duration: 2.6)
                        transition(to: .eatingTreat(duration: 2.80))
                    } else {
                        activeToy.roundsPlayed += 1
                        emitHaptic(.generic)
                        body.impulseSquash(3.6)
                        spawnFX(.sparkle, x: dir * 22, y: 20, vy: 22, lifetime: 0.8)
                        if activeToy.roundsPlayed < activeToy.maxRounds {
                            let kickDir = (activeToy.x > Double(bounds.visibleFrame.midX)) ? -1.0 : 1.0
                            activeToy.vx = kickDir * (260.0 + Double((seedCounter * 41) % 120))
                            activeToy.vy = 290.0 + Double((seedCounter * 29) % 70)
                            seedCounter += 1
                            toy = activeToy
                        } else {
                            activeToy.carriedByPet = true
                            toy = activeToy
                            emitBubble("fetchOrb", duration: 2.2)
                            spawnFX(.heart, x: -18, y: 30, vy: 24, lifetime: 1.0)
                            spawnFX(.sparkle, x: 22, y: 30, vy: 22, lifetime: 1.0)
                            transition(to: .fetchShowOff(duration: 1.65))
                        }
                    }
                }
            }

        case .fetchShowOff(let duration):
            clip = .happyJump
            targetSkew = sin(stateElapsed * 12.0) * 0.08
            if var t = toy {
                let fc = body.footCenter(panelSize: bounds.petPanelSize)
                t.x = Double(fc.x) + (body.facing == .left ? -22 : 22)
                t.y = Double(fc.y) + 26
                if stateElapsed > duration - 0.35 { t.fadingOut = true }
                toy = t
            }
            if stateElapsed >= duration {
                dismissToyImmediately()
                transition(to: .restingSit)
            }

        case .eatingTreat(let duration):
            clip = .eatTreat
            body.squashY = 1.0 - abs(sin(stateElapsed * 10.5)) * 0.08
            fxAccumulator += dt
            if fxAccumulator >= 0.55 {
                fxAccumulator = 0
                spawnFX(seedCounter % 2 == 0 ? .musicNote : .heart, x: body.facing == .left ? -20 : 20, y: 24, vy: 24, lifetime: 0.9)
                seedCounter += 1
            }
            if var t = toy {
                let fc = body.footCenter(panelSize: bounds.petPanelSize)
                t.x = Double(fc.x) + (body.facing == .left ? -24 : 24)
                t.y = Double(bounds.visibleFrame.minY) + 18
                if stateElapsed > duration - 0.35 { t.fadingOut = true }
                toy = t
            }
            if stateElapsed >= duration {
                dismissToyImmediately()
                transition(to: .restingSit)
            }

        case .celebrateZoomies(let laps, let targetX):
            clip = .sprint
            let spd = 330.0 * speedMultiplier
            let dx = targetX - body.x
            dustAccumulator += dt
            if dustAccumulator >= 0.12 {
                dustAccumulator = 0
                let dir = dx >= 0 ? 1.0 : -1.0
                spawnFX(.dustPuff, x: -dir * 20, y: -32, vx: -dir * 40, vy: 10, scale: 0.85, lifetime: 0.5)
                spawnFX(.sparkle, x: 0, y: 32, vy: 20, scale: 0.75, lifetime: 0.6)
            }
            if abs(dx) <= max(6.0, spd * dt) {
                body.x = targetX
                if laps > 1 {
                    let nextX = targetX < (bounds.minX + bounds.maxX) * 0.5 ? bounds.maxX - 80 : bounds.minX + 80
                    body.impulseSquash(3.0)
                    transition(to: .celebrateZoomies(lapsRemaining: laps - 1, targetX: nextX))
                } else {
                    body.vx = 0
                    transition(to: .restingSit)
                }
            } else {
                let dir = dx > 0 ? 1.0 : -1.0
                body.facing = dir > 0 ? .right : .left
                body.x += dir * spd * dt
                targetSkew = dir * 0.13
            }

        case .lowQuotaSlump(let targetX):
            clip = .lowSigh
            let spd = 48.0
            let dx = targetX - body.x
            if abs(dx) <= max(3.0, spd * dt) || stateElapsed > 2.6 {
                body.vx = 0
                body.impulseSquash(-1.8)
                transition(to: .restingSit)
            } else {
                let dir = dx > 0 ? 1.0 : -1.0
                body.facing = dir > 0 ? .right : .left
                body.x += dir * spd * dt
                targetSkew = dir * 0.04
            }

        case .wakeStretch(let duration):
            clip = .happyJump
            body.squashY = 1.0 + sin(min(1.0, stateElapsed / duration) * .pi) * 0.14
            if stateElapsed >= duration {
                if roamMode == .stayPut {
                    transition(to: .restingSit)
                } else {
                    let dest = min(bounds.maxX - 40, max(bounds.minX + 40, body.x + (body.facing == .left ? -180 : 180)))
                    transition(to: .walkingFloor(targetX: dest, speed: 86.0 * speedMultiplier))
                }
            }
        }

        body.stepSprings(dt: dt, targetSkew: targetSkew, targetAirRot: targetAirRot, scruffPinned: scruffPinned)

        return LivingSpriteRenderState(
            clip: clip,
            clipElapsed: clipElapsed,
            facing: body.facing,
            squashY: body.squashY,
            skewX: body.skewX,
            rotZ: rotZ,
            airRotZ: body.airRotZ,
            scruffPinned: scruffPinned,
            wallSide: wallSide,
            heightAboveFloor: max(0, body.y - bounds.floorY),
            localOffsetX: localOffsetX,
            localOffsetY: localOffsetY,
            particles: particles
        )
    }

    func currentRestingRenderState(bounds: DesktopBounds) -> LivingSpriteRenderState {
        let clip: LivingCompanionClipID
        var wallSide = 0
        var offsetX = 0.0
        switch state {
        case .curledSleep:
            clip = .curledSleep
        case .edgePerched(let side):
            clip = .edgePeek
            wallSide = side
            offsetX = side > 0 ? 18.0 : -18.0
        case .quotaFlopped:
            clip = .splatFlop
        default:
            clip = .sitIdle
        }
        return LivingSpriteRenderState(
            clip: clip, clipElapsed: 0, facing: body.facing,
            squashY: 1.0, skewX: 0, rotZ: 0, airRotZ: 0,
            scruffPinned: false, wallSide: wallSide,
            heightAboveFloor: max(0, body.y - bounds.floorY),
            localOffsetX: offsetX, localOffsetY: 0, particles: []
        )
    }
}
