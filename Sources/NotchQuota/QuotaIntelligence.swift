import Foundation
import AppKit

// MARK: - Top Island Placement & Menu Bar Style

/// Controls whether `.island` mode anchors into the hardware notch or floats safely below the menu bar (default on macOS 27+).
enum IslandPlacement: String, CaseIterable {
    case belowMenuBar
    case notch

    static let preferenceKey = "islandPlacement"

    var title: String {
        switch self {
        case .belowMenuBar: return L10n.text("菜单栏下方安全悬浮")
        case .notch: return L10n.text("贴合顶部刘海")
        }
    }

    static func restored(_ saved: String?, majorVersion: Int) -> Self {
        if let saved, let value = Self(rawValue: saved) { return value }
        return majorVersion >= 27 ? .belowMenuBar : .notch
    }
}

/// Controls whether `.menuBar` mode shows a compact single rotating slot or side-by-side multi-tool readings.
enum MenuBarStyle: String, CaseIterable {
    case single
    case multi

    static let preferenceKey = "menuBarStyle"

    var title: String {
        switch self {
        case .single: return L10n.text("单槽轮换")
        case .multi: return L10n.text("多工具并排")
        }
    }

    static func restored(_ saved: String?) -> Self {
        saved.flatMap(Self.init(rawValue:)) ?? .single
    }
}

// MARK: - Local Quota Pace & Dual-Window Intelligence (Zero Extra Requests)

/// Lightweight local pace evaluation computed strictly from cached `remaining` and `reset`.
/// Never guesses or extrapolates when `remaining` or `reset` is absent.
enum QuotaPace: String, Equatable {
    case resettingSoon
    case ample
    case normal
    case tight

    var title: String {
        switch self {
        case .resettingSoon: return L10n.text("即将重置")
        case .ample: return L10n.text("充裕")
        case .normal: return L10n.text("正常")
        case .tight: return L10n.text("偏紧")
        }
    }

    var color: NSColor {
        switch self {
        case .resettingSoon: return NSColor(srgbRed: 0.38, green: 0.86, blue: 0.60, alpha: 1)
        case .ample: return NSColor(srgbRed: 0.38, green: 0.86, blue: 0.60, alpha: 1)
        case .normal: return NSColor(white: 0.72, alpha: 1)
        case .tight: return NSColor(srgbRed: 1, green: 0.44, blue: 0.48, alpha: 1)
        }
    }

    static func evaluate(window: QuotaWindow, now: Date = Date()) -> Self? {
        guard let rem = window.remaining, let reset = window.reset else { return nil }
        let untilReset = reset.timeIntervalSince(now)
        guard untilReset > 0 else { return nil }

        if untilReset <= 1800 && rem >= 15 {
            return .resettingSoon
        }
        guard let span = inferredSpanSeconds(label: window.label), span > 0 else {
            return rem <= 15 && untilReset > 1800 ? .tight : nil
        }
        let expected = min(1.0, max(0.0, untilReset / span)) * 100.0
        let delta = rem - expected
        if rem <= 10 && untilReset > 1800 { return .tight }
        if delta >= 18 || (untilReset <= 3600 && rem >= 25) { return .ample }
        if delta <= -22 { return .tight }
        return .normal
    }

    private static let hourRegex = try! NSRegularExpression(pattern: #"(\d+)\s*(?:小时|hours?|h\b)"#, options: .caseInsensitive)
    private static let minuteRegex = try! NSRegularExpression(pattern: #"(\d+)\s*(?:分钟|minutes?|m\b)"#, options: .caseInsensitive)

    private static func inferredSpanSeconds(label: String) -> TimeInterval? {
        let lower = label.lowercased()
        if lower.contains("每周") || lower.contains("weekly") || lower.contains("7d") || lower.contains("seven_day") {
            return 604_800
        }
        if lower.contains("5 小时") || lower.contains("5h") || lower.contains("5 hour") {
            return 18_000
        }
        let range = NSRange(lower.startIndex..<lower.endIndex, in: lower)
        if let m = hourRegex.firstMatch(in: lower, range: range),
           let numRange = Range(m.range(at: 1), in: lower),
           let hours = Double(lower[numRange]), hours > 0 {
            return hours * 3600
        }
        if let m = minuteRegex.firstMatch(in: lower, range: range),
           let numRange = Range(m.range(at: 1), in: lower),
           let mins = Double(lower[numRange]), mins > 0 {
            return mins * 60
        }
        return nil
    }
}

/// Extracts short (5h / session) and long (weekly) bars from an account's windows for compact dual-bar rendering.
struct DualWindowSummary: Equatable {
    var shortWindow: QuotaWindow?
    var longWindow: QuotaWindow?

    init(windows: [QuotaWindow], pinnedWindowID: String? = nil, hiddenWindowIDs: Set<String> = [], now: Date = Date()) {
        let visible = windows.filter { !hiddenWindowIDs.contains($0.id) || $0.id == pinnedWindowID }
        let pool = visible.isEmpty ? windows : visible
        let pinnedPrefix: String? = pinnedWindowID.flatMap { id in
            pool.first(where: { $0.id == id })?.label.components(separatedBy: " · ").dropLast().joined(separator: " · ")
        }.flatMap { $0.isEmpty ? nil : $0 }

        func isShort(_ w: QuotaWindow) -> Bool {
            let l = w.label.lowercased()
            if l.contains("5 小时") || l.contains("5h") || l.contains("分钟") || l.contains("当前窗口") { return true }
            if l.contains("每周") || l.contains("长期") || l.contains("weekly") { return false }
            if let r = w.reset { return r.timeIntervalSince(now) < 86_400 }
            return false
        }
        func isLong(_ w: QuotaWindow) -> Bool {
            let l = w.label.lowercased()
            if l.contains("每周") || l.contains("长期") || l.contains("weekly") { return true }
            if let r = w.reset { return r.timeIntervalSince(now) >= 86_400 }
            return false
        }
        let scoped = pinnedPrefix.map { p in pool.filter { $0.label.hasPrefix(p + " · ") } } ?? []
        let primaryPool = scoped.isEmpty ? pool : scoped
        shortWindow = primaryPool.first(where: isShort) ?? pool.first(where: isShort)
        longWindow = primaryPool.first(where: isLong) ?? pool.first(where: isLong)
    }

    static func == (lhs: DualWindowSummary, rhs: DualWindowSummary) -> Bool {
        lhs.shortWindow?.id == rhs.shortWindow?.id &&
            lhs.shortWindow?.remaining == rhs.shortWindow?.remaining &&
            lhs.longWindow?.id == rhs.longWindow?.id &&
            lhs.longWindow?.remaining == rhs.longWindow?.remaining
    }
}

// MARK: - Per-Account Pinned Primary Window & Hidden Secondary Pools

/// Stores which quota window ID is pinned as the primary indicator per account, plus collapsed secondary pools.
struct QuotaFocusPreferences: Codable, Equatable {
    static let pinnedDefaultsKey = "quotaPinnedWindows"
    static let hiddenDefaultsKey = "quotaHiddenWindows"

    var pinnedWindowIDs: [String: String] = [:]
    var hiddenWindowIDs: [String: Set<String>] = [:]

    static func load(from defaults: UserDefaults = .standard) -> Self {
        let pinned = defaults.dictionary(forKey: pinnedDefaultsKey) as? [String: String] ?? [:]
        let rawHidden = defaults.dictionary(forKey: hiddenDefaultsKey) as? [String: [String]] ?? [:]
        let hidden = rawHidden.mapValues(Set.init)
        return Self(pinnedWindowIDs: pinned, hiddenWindowIDs: hidden)
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(pinnedWindowIDs, forKey: Self.pinnedDefaultsKey)
        let rawHidden = hiddenWindowIDs.mapValues { Array($0).sorted() }
        defaults.set(rawHidden, forKey: Self.hiddenDefaultsKey)
    }

    func pinnedID(for accountID: String) -> String? { pinnedWindowIDs[accountID] }
    func hiddenIDs(for accountID: String) -> Set<String> { hiddenWindowIDs[accountID] ?? [] }

    mutating func togglePin(windowID: String, accountID: String) {
        if pinnedWindowIDs[accountID] == windowID {
            pinnedWindowIDs.removeValue(forKey: accountID)
        } else {
            pinnedWindowIDs[accountID] = windowID
            hiddenWindowIDs[accountID]?.remove(windowID)
        }
    }

    mutating func toggleHidden(windowID: String, accountID: String) {
        var set = hiddenWindowIDs[accountID] ?? []
        if set.contains(windowID) {
            set.remove(windowID)
        } else {
            set.insert(windowID)
            if pinnedWindowIDs[accountID] == windowID {
                pinnedWindowIDs.removeValue(forKey: accountID)
            }
        }
        if set.isEmpty { hiddenWindowIDs.removeValue(forKey: accountID) }
        else { hiddenWindowIDs[accountID] = set }
    }

    func visibleWindows(for accountID: String, in snapshot: Snapshot?) -> [QuotaWindow] {
        guard let windows = snapshot?.windows else { return [] }
        let hidden = hiddenIDs(for: accountID)
        let pinned = pinnedID(for: accountID)
        return windows.filter { !hidden.contains($0.id) || $0.id == pinned }
    }

    func hiddenWindows(for accountID: String, in snapshot: Snapshot?) -> [QuotaWindow] {
        guard let windows = snapshot?.windows else { return [] }
        let hidden = hiddenIDs(for: accountID)
        let pinned = pinnedID(for: accountID)
        return windows.filter { hidden.contains($0.id) && $0.id != pinned }
    }

    /// Resolves the headline window shown in compact/sidebar views.
    /// Preserves strict distinction between `nil` (unknown) and real `0%`.
    func headlineWindow(for accountID: String, snapshot: Snapshot?) -> QuotaWindow? {
        guard let windows = snapshot?.windows, !windows.isEmpty else { return nil }
        if let pinned = pinnedWindowIDs[accountID], let match = windows.first(where: { $0.id == pinned }) {
            return match
        }
        let visible = visibleWindows(for: accountID, in: snapshot)
        let pool = visible.isEmpty ? windows : visible
        return pool.filter { $0.remaining != nil }.min { ($0.remaining ?? 0) < ($1.remaining ?? 0) }
    }

    func headlineRemaining(for accountID: String, snapshot: Snapshot?) -> Double? {
        guard let windows = snapshot?.windows, !windows.isEmpty else { return nil }
        if let pinned = pinnedWindowIDs[accountID], let match = windows.first(where: { $0.id == pinned }) {
            return match.remaining
        }
        let visible = visibleWindows(for: accountID, in: snapshot)
        let pool = visible.isEmpty ? windows : visible
        return pool.compactMap(\.remaining).min()
    }
}

// MARK: - Smart Multi-Account Recommendation

struct QuotaRecommendation {
    struct AmpleChoice {
        let accountID: String
        let title: String
        let remaining: Double
    }
    struct SoonestResetChoice {
        let accountID: String
        let title: String
        let windowLabel: String
        let reset: Date
    }

    var mostAmple: AmpleChoice?
    var soonestReset: SoonestResetChoice?

    static func evaluate(accounts: [OverviewAccount], now: Date = Date()) -> Self {
        let fresh = accounts.filter { !$0.state.stale && $0.state.error == nil }
        let ample = fresh
            .compactMap { acc -> AmpleChoice? in
                guard let rem = acc.headlineRemaining, rem > 0 else { return nil }
                return AmpleChoice(accountID: acc.id, title: acc.title, remaining: rem)
            }
            .max { $0.remaining < $1.remaining }

        var soonest: SoonestResetChoice?
        for acc in fresh {
            let visible = (acc.state.snapshot?.windows ?? []).filter {
                !acc.hiddenWindowIDs.contains($0.id) || $0.id == acc.pinnedWindowID
            }
            for w in visible {
                guard let rem = w.remaining, rem <= 50,
                      let reset = w.reset else { continue }
                let delta = reset.timeIntervalSince(now)
                guard delta > 0, delta <= 86_400 else { continue }
                if soonest == nil || reset < soonest!.reset {
                    soonest = SoonestResetChoice(accountID: acc.id, title: acc.title, windowLabel: w.label, reset: reset)
                }
            }
        }
        return Self(mostAmple: ample, soonestReset: soonest)
    }
}

// MARK: - Sanitized Read-Only Quota Snapshot Cache (for App Intents / Shortcuts)

/// Stores ONLY sanitized UI quota summaries (provider, display label, percentage, reset dates).
/// NEVER persists credentials, tokens, email addresses, paths, or error strings.
struct SanitizedQuotaCache: Codable {
    struct Entry: Codable {
        struct WindowEntry: Codable {
            let label: String
            let remaining: Double?
            let reset: Date?
        }
        let id: String
        let provider: String
        let title: String
        let headlineRemaining: Double?
        let stale: Bool
        let windows: [WindowEntry]
    }

    var updatedAt: Date
    var entries: [Entry]

    static var cacheFileURL: URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        return caches.appendingPathComponent("io.github.bcblr1993.NotchQuota", isDirectory: true)
            .appendingPathComponent("quota-cache.json")
    }

    static func write(_ cache: SanitizedQuotaCache, to url: URL? = cacheFileURL) {
        guard let url else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(cache)
            try data.write(to: url, options: .atomic)
        } catch {
            // Read-only convenience cache; failure must never interrupt app behavior.
        }
    }

    static func load(from url: URL? = cacheFileURL) -> SanitizedQuotaCache? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(SanitizedQuotaCache.self, from: data)
    }
}

// MARK: - Non-Sensitive Preference Export / Import (iCloud Drive-Friendly)

/// Allowlist-only preference bundle safe for syncing via iCloud Drive across Macs.
/// Strictly omits tokens, keychain bindings, credential paths, and email identities.
struct PreferenceBackupPayload: Codable, Equatable {
    var schemaVersion: Int = 1
    var displayMode: String
    var islandPlacement: String
    var menuBarStyle: String
    var sidebarAutoCollapse: Bool
    var companionEnabled: Bool
    var companionAppearance: String
    var companionRoamMode: String
    var companionActivitiesEnabled: Bool
    var companionInteractiveEnabled: Bool
    var automaticRotation: Bool
    var globalHotkeyEnabled: Bool
    var globalHotkeyPreset: String
    var accountOrder: [String]
    var accountAliases: [String: String]
    var pinnedWindowIDs: [String: String]
    var hiddenWindowIDs: [String: [String]]
    var language: String

    func encodedJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    static func decode(from data: Data) throws -> Self {
        let payload = try JSONDecoder().decode(Self.self, from: data)
        guard payload.schemaVersion == 1 else {
            throw NSError(domain: "PreferenceBackupPayload", code: 1, userInfo: [NSLocalizedDescriptionKey: L10n.text("不支持的偏好设置备份版本")])
        }
        return payload
    }
}
