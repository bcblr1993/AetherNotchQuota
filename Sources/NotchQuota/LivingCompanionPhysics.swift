import CoreGraphics
import Foundation

// MARK: - Pure Deterministic 2D Desktop Physics (Zero AppKit Dependency — 100% Testable)

enum LivingHorizontalFacing: Int, Equatable {
    case left = -1
    case right = 1
}

enum LivingContactSurface: Equatable {
    case floor
    case leftWall
    case rightWall
    case air
}

enum LivingPhysicsCollisionEvent: Equatable {
    case none
    case hitLeftWall(speed: Double)
    case hitRightWall(speed: Double)
    case hitCeiling
    case landed(impactSpeed: Double, bounced: Bool)
}

struct DesktopBounds: Equatable {
    let visibleFrame: CGRect
    let petPanelSize: CGSize

    /// Standard non-activating living pet panel size (128×128pt) & sprite draw size (96pt).
    static let defaultPetPanelSize = CGSize(width: 128, height: 128)
    static let defaultSpriteDisplaySize: CGFloat = 96.0

    /// Inside the 128×128 panel, the sprite foot contact line sits at y = 12pt.
    static let footInsetInPanel: CGFloat = 12.0
    /// +2pt floor breathing offset prevents paw & soft contact shadow clipping at Dock / screen bottom.
    static let floorBottomPadding: CGFloat = 2.0

    init(visibleFrame: CGRect, petPanelSize: CGSize = DesktopBounds.defaultPetPanelSize) {
        self.visibleFrame = visibleFrame
        self.petPanelSize = petPanelSize
    }

    var minX: Double { Double(visibleFrame.minX) }
    var maxX: Double { Double(max(visibleFrame.minX, visibleFrame.maxX - petPanelSize.width)) }
    var floorY: Double { Double(visibleFrame.minY - Self.footInsetInPanel + Self.floorBottomPadding) }
    var ceilingY: Double { Double(max(visibleFrame.minY, visibleFrame.maxY - petPanelSize.height + 10.0)) }

    /// Panel bottom-left origin -> companion foot center in screen coordinates.
    func footCenter(forOrigin origin: CGPoint) -> CGPoint {
        CGPoint(x: origin.x + petPanelSize.width * 0.5, y: origin.y + Self.footInsetInPanel)
    }

    /// Screen foot center -> clamped panel bottom-left origin.
    func origin(forFootCenter pt: CGPoint) -> CGPoint {
        let ox = min(maxX, max(minX, Double(pt.x - petPanelSize.width * 0.5)))
        let oy = min(ceilingY, max(floorY, Double(pt.y - Self.footInsetInPanel)))
        return CGPoint(x: ox, y: oy)
    }
}

struct CompanionBody: Equatable {
    var x: Double        // PetPanel origin.x in screen coordinates
    var y: Double        // PetPanel origin.y in screen coordinates
    var vx: Double = 0
    var vy: Double = 0
    var facing: LivingHorizontalFacing = .left
    var surface: LivingContactSurface = .floor

    // Secondary soft-body physics springs
    var squashY: Double = 1.0
    var squashVel: Double = 0.0
    var skewX: Double = 0.0
    var airRotZ: Double = 0.0
    var airAngVel: Double = 0.0

    var origin: CGPoint { CGPoint(x: x, y: y) }

    func center(panelSize: CGSize = DesktopBounds.defaultPetPanelSize) -> CGPoint {
        CGPoint(x: x + Double(panelSize.width) * 0.5, y: y + Double(panelSize.height) * 0.5)
    }

    func footCenter(panelSize: CGSize = DesktopBounds.defaultPetPanelSize) -> CGPoint {
        CGPoint(x: x + Double(panelSize.width) * 0.5, y: y + Double(DesktopBounds.footInsetInPanel))
    }

    mutating func impulseSquash(_ delta: Double) {
        squashVel += delta
    }

    mutating func stepSprings(
        dt: Double,
        targetSkew: Double = 0,
        targetAirRot: Double = 0,
        scruffPinned: Bool = false
    ) {
        // 2nd-order spring for volume-preserving squash-and-stretch
        let kSq = 260.0, cSq = 15.5
        let accSq = -kSq * (squashY - 1.0) - cSq * squashVel
        squashVel += accSq * dt
        squashY = max(0.68, min(1.28, squashY + squashVel * dt))
        if abs(squashY - 1.0) < 0.001 && abs(squashVel) < 0.01 {
            squashY = 1.0
            squashVel = 0.0
        }

        // Smooth horizontal lean
        skewX += (targetSkew - skewX) * min(1.0, dt * 14.0)
        if abs(skewX) < 0.0008 && abs(targetSkew) < 0.0008 { skewX = 0 }

        // Scruff pendulum spring when carried in midair
        if scruffPinned {
            let kAir = 175.0, cAir = 11.5
            let accAir = -kAir * (airRotZ - targetAirRot) - cAir * airAngVel
            airAngVel += accAir * dt
            airRotZ = max(-0.52, min(0.52, airRotZ + airAngVel * dt))
        } else {
            airRotZ *= max(0, 1.0 - dt * 16.0)
            airAngVel = 0
            if abs(airRotZ) < 0.001 { airRotZ = 0 }
        }
    }

    /// Ballistic integration with gravity, wall bounce, ceiling soft bounce, and floor landing.
    @discardableResult
    mutating func stepBallistic(
        dt: Double,
        bounds: DesktopBounds,
        gravity: Double = -1450.0
    ) -> [LivingPhysicsCollisionEvent] {
        var events: [LivingPhysicsCollisionEvent] = []
        vy += gravity * dt
        vx *= pow(0.985, dt * 30.0)
        x += vx * dt
        y += vy * dt

        if x < bounds.minX {
            x = bounds.minX
            let spd = abs(vx)
            vx = abs(vx) * 0.52
            if spd > 80 {
                impulseSquash(-2.2)
                events.append(.hitLeftWall(speed: spd))
            }
        }
        if x > bounds.maxX {
            x = bounds.maxX
            let spd = abs(vx)
            vx = -abs(vx) * 0.52
            if spd > 80 {
                impulseSquash(-2.2)
                events.append(.hitRightWall(speed: spd))
            }
        }
        if y > bounds.ceilingY {
            y = bounds.ceilingY
            if vy > 0 {
                vy = -vy * 0.35
                events.append(.hitCeiling)
            }
        }
        if y <= bounds.floorY {
            y = bounds.floorY
            let impact = abs(vy)
            if impact > 310.0 {
                vy = impact * 0.36
                vx *= 0.65
                surface = .air
                impulseSquash(-min(5.2, impact / 130.0))
                events.append(.landed(impactSpeed: impact, bounced: true))
            } else {
                vy = 0
                vx *= 0.45
                surface = .floor
                if impact > 90.0 {
                    impulseSquash(-min(4.2, impact / 115.0))
                }
                events.append(.landed(impactSpeed: impact, bounced: false))
            }
        } else {
            surface = .air
        }

        if abs(vx) > 15 {
            facing = vx > 0 ? .right : .left
        }
        return events
    }

    mutating func clamp(to bounds: DesktopBounds) {
        x = min(bounds.maxX, max(bounds.minX, x))
        y = min(bounds.ceilingY, max(bounds.floorY, y))
        if y <= bounds.floorY + 0.5 && surface == .air {
            y = bounds.floorY
            surface = .floor
        }
    }
}

// MARK: - Interactive Physical Shared Toys (Starlight Orb / Starry Treat)

enum LivingCompanionToyKind: String, CaseIterable, Equatable {
    case orb
    case treat

    var resourceName: String {
        switch self {
        case .orb: return "toy-orb"
        case .treat: return "toy-treat"
        }
    }

    var fallbackResourceName: String {
        switch self {
        case .orb: return "toy-ball"
        case .treat: return "toy-bone"
        }
    }
}

struct CompanionToyBody: Equatable {
    static let panelSize: CGFloat = 48.0
    static let radius: Double = 16.0

    let id: Int
    let kind: LivingCompanionToyKind
    var x: Double     // Toy center X in screen coordinates
    var y: Double     // Toy center Y in screen coordinates
    var vx: Double
    var vy: Double
    var rotation: Double = 0
    var age: Double = 0
    var roundsPlayed: Int = 0
    var maxRounds: Int = 3
    var heldByUser: Bool = false
    var carriedByPet: Bool = false
    var fadingOut: Bool = false
    var fadeProgress: Double = 0

    var panelOrigin: CGPoint {
        CGPoint(x: x - Double(Self.panelSize) * 0.5, y: y - Double(Self.panelSize) * 0.5)
    }

    var isOnFloor: Bool { abs(vy) < 12 }

    mutating func step(dt: Double, bounds: DesktopBounds) {
        age += dt
        if fadingOut {
            fadeProgress = min(1.0, fadeProgress + dt / 0.35)
            return
        }
        guard !heldByUser && !carriedByPet else { return }

        let gravity: Double = (kind == .orb) ? -1350.0 : -1450.0
        let eFloor: Double  = (kind == .orb) ? 0.66 : 0.34
        let eWall: Double   = (kind == .orb) ? 0.75 : 0.45
        let friction: Double = (kind == .orb) ? 0.972 : 0.88

        vy += gravity * dt
        x += vx * dt
        y += vy * dt

        let minCX = Double(bounds.visibleFrame.minX) + Self.radius
        let maxCX = Double(bounds.visibleFrame.maxX) - Self.radius
        let floorCY = Double(bounds.visibleFrame.minY) + Self.radius + Double(DesktopBounds.floorBottomPadding)
        let ceilCY = Double(bounds.visibleFrame.maxY) - Self.radius

        if x < minCX {
            x = minCX
            vx = abs(vx) * eWall
        } else if x > maxCX {
            x = maxCX
            vx = -abs(vx) * eWall
        }
        if y > ceilCY {
            y = ceilCY
            if vy > 0 { vy = -vy * 0.5 }
        }
        if y <= floorCY {
            y = floorCY
            if abs(vy) > 95.0 {
                vy = abs(vy) * eFloor
            } else {
                vy = 0
                vx *= pow(friction, dt * 30.0)
                if abs(vx) < 6.0 { vx = 0 }
            }
        }
        rotation -= (vx * dt) / Self.radius
    }
}

// MARK: - 80ms Weighted Drag Velocity Tracker

struct LivingDragVelocityTracker {
    private struct Sample { let pt: CGPoint; let time: Double }
    private var samples: [Sample] = []

    mutating func reset(at pt: CGPoint, time: Double) {
        samples = [Sample(pt: pt, time: time)]
    }

    mutating func push(_ pt: CGPoint, time: Double) {
        samples.append(Sample(pt: pt, time: time))
        samples.removeAll { time - $0.time > 0.12 }
    }

    /// Weighted velocity over the last 80ms, clamped to `maxSpeed` (default 950 pt/s).
    func velocity(maxSpeed: Double = 950.0) -> CGVector {
        guard samples.count >= 2, let newest = samples.last else { return .zero }
        let cutoff = newest.time - 0.08
        let oldest = samples.first { $0.time >= cutoff } ?? samples[0]
        let dt = newest.time - oldest.time
        guard dt > 0.004 else { return .zero }
        var vx = Double(newest.pt.x - oldest.pt.x) / dt
        var vy = Double(newest.pt.y - oldest.pt.y) / dt
        let spd = hypot(vx, vy)
        if spd > maxSpeed {
            let s = maxSpeed / spd
            vx *= s
            vy *= s
        }
        return CGVector(dx: vx, dy: vy)
    }
}
