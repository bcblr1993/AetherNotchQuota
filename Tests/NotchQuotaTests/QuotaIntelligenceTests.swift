import XCTest
@testable import NotchQuota

final class QuotaIntelligenceTests: XCTestCase {
    func testIslandPlacementAndMenuBarStyleRestoreSafelyAcrossOSVersions() {
        XCTAssertEqual(IslandPlacement.restored(nil, majorVersion: 27), .belowMenuBar)
        XCTAssertEqual(IslandPlacement.restored(nil, majorVersion: 26), .notch)
        XCTAssertEqual(IslandPlacement.restored("notch", majorVersion: 27), .notch)
        XCTAssertEqual(IslandPlacement.restored("belowMenuBar", majorVersion: 15), .belowMenuBar)
        XCTAssertEqual(IslandPlacement.restored("bogus", majorVersion: 27), .belowMenuBar)

        XCTAssertEqual(MenuBarStyle.restored(nil), .single)
        XCTAssertEqual(MenuBarStyle.restored("multi"), .multi)
        XCTAssertEqual(MenuBarStyle.restored("invalid"), .single)
    }

    func testPinnedFocusAndHiddenPoolsPreserveUnknownVsRealZero() {
        let now = Date()
        let windows = [
            QuotaWindow(id: "gemini", label: "Gemini · 每周", remaining: 95, reset: now.addingTimeInterval(3600)),
            QuotaWindow(id: "claude", label: "Claude / GPT · 每周", remaining: 42, reset: now.addingTimeInterval(7200)),
            QuotaWindow(id: "argon", label: "Gemini 4 Argon · 每周", remaining: 0, reset: now.addingTimeInterval(36000)),
            QuotaWindow(id: "unknown", label: "Experimental · 每周", remaining: nil, reset: nil)
        ]
        let snapshot = Snapshot(windows: windows)
        var prefs = QuotaFocusPreferences()

        // Default headline is min known remaining (0 from Argon)
        XCTAssertEqual(prefs.headlineRemaining(for: "ag", snapshot: snapshot), 0)

        // Folding secondary pool "argon" keeps main UI at 42
        prefs.toggleHidden(windowID: "argon", accountID: "ag")
        XCTAssertEqual(prefs.headlineRemaining(for: "ag", snapshot: snapshot), 42)
        XCTAssertEqual(prefs.hiddenWindows(for: "ag", in: snapshot).map(\.id), ["argon"])

        // Pinning "gemini" makes headline 95
        prefs.togglePin(windowID: "gemini", accountID: "ag")
        XCTAssertEqual(prefs.headlineRemaining(for: "ag", snapshot: snapshot), 95)

        // Pinning an unknown (`nil`) window must report nil rather than fabricating 0%!
        prefs.togglePin(windowID: "unknown", accountID: "ag")
        XCTAssertNil(prefs.headlineRemaining(for: "ag", snapshot: snapshot))
    }

    func testQuotaPaceEvaluatesStrictlyFromCachedRemainingAndReset() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        // Soon resetting with healthy reserve
        let soon = QuotaWindow(id: "5h", label: "5 小时", remaining: 25, reset: now.addingTimeInterval(900))
        XCTAssertEqual(QuotaPace.evaluate(window: soon, now: now), .resettingSoon)

        // Low reserve far from weekly reset -> tight
        let tight = QuotaWindow(id: "wk", label: "每周", remaining: 25, reset: now.addingTimeInterval(5 * 86_400))
        XCTAssertEqual(QuotaPace.evaluate(window: tight, now: now), .tight)

        // Ample reserve near end of week
        let ample = QuotaWindow(id: "wk2", label: "每周", remaining: 85, reset: now.addingTimeInterval(2 * 86_400))
        XCTAssertEqual(QuotaPace.evaluate(window: ample, now: now), .ample)

        // Unknown / missing reset returns nil without guessing
        let missing = QuotaWindow(id: "unk", label: "5 小时", remaining: nil, reset: now.addingTimeInterval(3600))
        XCTAssertNil(QuotaPace.evaluate(window: missing, now: now))
    }

    func testRecommendationAndDualWindowSummary() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let img = NSImage(size: NSSize(width: 16, height: 16))
        let codex = OverviewAccount(
            id: "codex", title: "Codex", subtitle: "", image: img,
            state: DisplayState(snapshot: Snapshot(windows: [
                .init(id: "c5", label: "5 小时", remaining: 82, reset: now.addingTimeInterval(7200)),
                .init(id: "c7", label: "每周", remaining: 91, reset: now.addingTimeInterval(4 * 86_400))
            ])),
            provider: .codex, headlineRemaining: 82
        )
        let claude = OverviewAccount(
            id: "claude", title: "Claude", subtitle: "", image: img,
            state: DisplayState(snapshot: Snapshot(windows: [
                .init(id: "l5", label: "5 小时", remaining: 18, reset: now.addingTimeInterval(1200)),
                .init(id: "l7", label: "每周", remaining: 64, reset: now.addingTimeInterval(5 * 86_400))
            ])),
            provider: .claude, headlineRemaining: 18
        )
        XCTAssertEqual(codex.dualSummary.shortWindow?.remaining, 82)
        XCTAssertEqual(codex.dualSummary.longWindow?.remaining, 91)

        let rec = QuotaRecommendation.evaluate(accounts: [codex, claude], now: now)
        XCTAssertEqual(rec.mostAmple?.accountID, "codex")
        XCTAssertEqual(rec.soonestReset?.accountID, "claude")
    }

    func testSanitizedQuotaCacheAndPreferenceBackupRoundTripContainZeroSecrets() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("nq-intel-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let cacheURL = tmpDir.appendingPathComponent("quota-cache.json")
        let cache = SanitizedQuotaCache(
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            entries: [.init(id: "codex", provider: "codex", title: "Codex", headlineRemaining: 88, stale: false,
                            windows: [.init(label: "5 小时", remaining: 88, reset: nil)])]
        )
        SanitizedQuotaCache.write(cache, to: cacheURL)
        let loadedCache = SanitizedQuotaCache.load(from: cacheURL)
        XCTAssertEqual(loadedCache?.entries.first?.headlineRemaining, 88)

        #if canImport(AppIntents)
        let intentSummary = QueryAIQuotaIntent.renderSummary(for: .codex, cache: loadedCache)
        XCTAssertTrue(intentSummary.contains("Codex: 88%"))
        #endif

        let payload = PreferenceBackupPayload(
            displayMode: "sidebar",
            islandPlacement: "belowMenuBar",
            menuBarStyle: "multi",
            sidebarAutoCollapse: true,
            companionEnabled: true,
            companionAppearance: "kitsune",
            companionRoamMode: "edgeRoam",
            companionActivitiesEnabled: true,
            companionInteractiveEnabled: true,
            automaticRotation: false,
            globalHotkeyEnabled: true,
            globalHotkeyPreset: "optShiftQ",
            accountOrder: ["codex", "claude"],
            accountAliases: ["antigravity": "Work"],
            pinnedWindowIDs: ["antigravity": "gemini"],
            hiddenWindowIDs: ["antigravity": ["argon"]],
            language: "zh-Hans"
        )
        let json = try payload.encodedJSON()
        let decoded = try PreferenceBackupPayload.decode(from: json)
        XCTAssertEqual(decoded, payload)
    }

    func testSidebarEdgeHandleLayoutStaysStrictlyInsideOffsetScreens() {
        let screens = [
            CGRect(x: 0, y: 64, width: 1728, height: 1016),
            CGRect(x: -1920, y: 200, width: 1920, height: 1080),
            CGRect(x: 100, y: -900, width: 1440, height: 860)
        ]
        for screen in screens {
            for right in [false, true] {
                let expanded = SidebarLayout.frame(count: 4, screen: screen, right: right, fraction: 0.5)
                let handle = SidebarLayout.edgeHandleFrame(expanded: expanded, screen: screen, right: right, count: 4)
                XCTAssertEqual(handle.width, SidebarLayout.edgeHandleWidth)
                XCTAssertTrue(screen.contains(handle))
                XCTAssertEqual(right ? screen.maxX - handle.maxX : handle.minX - screen.minX, 0)
            }
        }
    }
}
