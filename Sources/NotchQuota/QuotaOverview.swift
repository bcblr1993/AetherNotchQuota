import AppKit
import SwiftUI

/// A collapsed row shows one real quota group, never a synthesized minimum across models.
struct QuotaSummary {
    let group: String?
    let fiveHour: QuotaWindow?
    let weekly: QuotaWindow?
    init(_ windows: [QuotaWindow]) {
        let base = windows.filter { $0.label == "5 小时" || $0.label == "每周" }
        if !base.isEmpty {
            group = nil
            fiveHour = base.first { $0.label == "5 小时" }
            weekly = base.first { $0.label == "每周" }
        } else {
            let first = windows.first { $0.label.hasSuffix(" · 5 小时") || $0.label.hasSuffix(" · 每周") }
            let prefix = first.map { $0.label.components(separatedBy: " · ").dropLast().joined(separator: " · ") }
            group = prefix
            fiveHour = windows.first { $0.label == (prefix ?? "") + " · 5 小时" }
            weekly = windows.first { $0.label == (prefix ?? "") + " · 每周" }
        }
    }
    static func resetText(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return L10n.text("未提供重置时间") }
        let seconds = date.timeIntervalSince(now)
        guard seconds > 0 else { return L10n.text("等待刷新") }
        if seconds < 86400 {
            let minutes = max(1, Int(ceil(seconds / 60)))
            return minutes >= 60 ? L10n.format("{0}时{1}分后", String(describing: minutes / 60), String(describing: minutes % 60)) : L10n.format("{0}分钟后", String(describing: minutes))
        }
        let formatter = DateFormatter(); formatter.locale = L10n.locale
        formatter.setLocalizedDateFormatFromTemplate("MdEEEjm")
        return formatter.string(from: date)
    }
}

struct OverviewAccount: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let image: NSImage
    let state: DisplayState
    let provider: Provider
    let headlineRemaining: Double?
    let dualSummary: DualWindowSummary
    let pinnedWindowID: String?
    let hiddenWindowIDs: Set<String>

    init(
        id: String,
        title: String,
        subtitle: String,
        image: NSImage,
        state: DisplayState,
        provider: Provider = .codex,
        headlineRemaining: Double? = nil,
        pinnedWindowID: String? = nil,
        hiddenWindowIDs: Set<String> = [],
        dualSummary: DualWindowSummary? = nil
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.image = image
        self.state = state
        self.provider = provider
        self.pinnedWindowID = pinnedWindowID
        self.hiddenWindowIDs = hiddenWindowIDs
        self.headlineRemaining = headlineRemaining ?? state.snapshot?.remaining
        self.dualSummary = dualSummary ?? DualWindowSummary(
            windows: state.snapshot?.windows ?? [],
            pinnedWindowID: pinnedWindowID,
            hiddenWindowIDs: hiddenWindowIDs
        )
    }

    var effectiveHeadlineRemaining: Double? {
        state.stale || state.error != nil ? state.snapshot?.remaining.map { _ in headlineRemaining ?? 0 } ?? headlineRemaining : headlineRemaining
    }
}

@MainActor final class OverviewModel: ObservableObject {
    @Published var accounts: [OverviewAccount] = []
    @Published var allAccounts: [OverviewAccount] = []
    @Published var now = Date()
    @Published var position = 1
    @Published var total = 1
    @Published var sidebarMode = false
    @Published var isDashboardPanel = false
    @Published var showAllOverview = false
    @Published var sidebarAppearance: SidebarAppearance = .kitsune
    @Published var pinned = false
    @Published var showSecondaryPools = false
    var recommendation: QuotaRecommendation {
        QuotaRecommendation.evaluate(accounts: allAccounts.isEmpty ? accounts : allAccounts, now: now)
    }
    var pin: () -> Void = {}
    var next: () -> Void = {}
    var refresh: () -> Void = {}
    var settings: () -> Void = {}
    var openDashboard: () -> Void = {}
    var selectAccount: (String) -> Void = { _ in }
    var togglePinWindow: (String, String) -> Void = { _, _ in }
    var toggleHideWindow: (String, String) -> Void = { _, _ in }
}

struct QuotaOverview: View {
    @ObservedObject var model: OverviewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var showingAllInOne: Bool {
        if model.sidebarMode { return false }
        if model.isDashboardPanel { return model.showAllOverview || model.allAccounts.count > 1 }
        return model.showAllOverview && model.allAccounts.count > 1
    }

    var body: some View {
        let cardList = model.allAccounts.isEmpty ? model.accounts : model.allAccounts
        VStack(spacing: 0) {
            if !model.sidebarMode && cardList.count > 1 {
                HStack(spacing: 6) {
                    modeTabButton(title: L10n.text("全家桶总览"), active: model.showAllOverview) {
                        model.showAllOverview = true
                    }
                    modeTabButton(title: L10n.text("单账号详情"), active: !model.showAllOverview) {
                        model.showAllOverview = false
                    }
                    Spacer()
                    Button(action: model.refresh) { Image(systemName: "arrow.clockwise") }.help(L10n.text("刷新额度"))
                    Button(action: model.settings) { Image(systemName: "gearshape") }.help(L10n.text("设置"))
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                Divider()
            }

            if showingAllInOne {
                allInOneDashboard(cards: cardList)
            } else {
                singleAccountDetail
            }
        }
        .animation(reduceMotion || model.sidebarMode ? nil : .easeInOut(duration: 0.18), value: model.accounts.first?.id)
        .frame(width: showingAllInOne ? OverviewLayout.dashboardWidth : OverviewLayout.width)
        .background {
            if model.sidebarMode || model.isDashboardPanel {
                LinearGradient(
                    colors: [
                        Color(nsColor: model.sidebarAppearance.accent.blended(withFraction: 0.84, of: NSColor(red: 0.075, green: 0.095, blue: 0.14, alpha: 1))!),
                        Color(red: 0.075, green: 0.095, blue: 0.14)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            } else {
                Color(nsColor: .windowBackgroundColor)
            }
        }
        .overlay {
            if model.sidebarMode || model.isDashboardPanel {
                RoundedRectangle(cornerRadius: 16)
                    .stroke(Color(nsColor: model.sidebarAppearance.accent.blended(withFraction: 0.5, of: .white)!).opacity(0.32), lineWidth: 0.5)
            }
        }
    }

    private func modeTabButton(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: active ? .semibold : .regular))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 7)
                        .fill(active ? Color.accentColor.opacity(model.isDashboardPanel ? 0.30 : 0.16) : Color.clear)
                )
        }
    }

    private func allInOneDashboard(cards: [OverviewAccount]) -> some View {
        let rec = model.recommendation
        return VStack(spacing: 0) {
            if rec.mostAmple != nil || rec.soonestReset != nil {
                VStack(alignment: .leading, spacing: 5) {
                    if let ample = rec.mostAmple {
                        recommendationBadge(
                            icon: "checkmark.seal.fill",
                            tint: QuotaTint.color(ample.remaining),
                            text: L10n.format("当前最充裕 · {0} {1}%", ample.title, String(Int(ample.remaining.rounded())))
                        )
                    }
                    if let soonest = rec.soonestReset {
                        recommendationBadge(
                            icon: "clock.arrow.circlepath",
                            tint: NSColor(srgbRed: 0.45, green: 0.80, blue: 0.98, alpha: 1),
                            text: L10n.format("最快恢复 · {0} · {1}", soonest.title, QuotaSummary.resetText(soonest.reset, now: model.now))
                        )
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                Divider()
            }

            ScrollView {
                VStack(spacing: 8) {
                    ForEach(cards) { account in
                        dashboardCard(account)
                    }
                }
                .padding(12)
            }
        }
    }

    private func recommendationBadge(icon: String, tint: NSColor, text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color(nsColor: tint))
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: tint).opacity(0.14)))
    }

    private func dashboardCard(_ account: OverviewAccount) -> some View {
        let windows = account.state.snapshot?.windows ?? []
        let primaryWindow = windows.first(where: { $0.id == account.pinnedWindowID })
            ?? windows.first(where: { $0.remaining == account.headlineRemaining })
            ?? account.dualSummary.shortWindow
            ?? account.dualSummary.longWindow
        let pace = primaryWindow.flatMap { QuotaPace.evaluate(window: $0, now: model.now) }
        let rem = account.headlineRemaining
        let dimmed = account.state.stale || account.state.error != nil
        let color = QuotaTint.color(dimmed ? nil : rem)

        return Button {
            model.selectAccount(account.id)
            model.showAllOverview = false
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Image(nsImage: account.image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 20, height: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(account.title)
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                            if let pace, !dimmed {
                                Text(pace.title)
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(Color(nsColor: pace.color))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(Capsule().fill(Color(nsColor: pace.color).opacity(0.16)))
                            }
                        }
                        if !account.subtitle.isEmpty {
                            Text(account.subtitle)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    Spacer(minLength: 4)
                    Text(rem.map { "\(Int($0.rounded()))%" } ?? "—")
                        .font(.system(size: 16, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color(nsColor: color))
                }

                if account.dualSummary.shortWindow != nil || account.dualSummary.longWindow != nil {
                    HStack(spacing: 10) {
                        if let short = account.dualSummary.shortWindow {
                            compactDualBar(label: "5h", window: short, stale: dimmed)
                        }
                        if let long = account.dualSummary.longWindow {
                            compactDualBar(label: "7d", window: long, stale: dimmed)
                        }
                    }
                } else if let error = account.state.error {
                    Text(L10n.message(error))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 11)
                    .fill(Color.primary.opacity(model.isDashboardPanel ? 0.08 : 0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11)
                    .stroke(Color.primary.opacity(0.10), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
    }

    private func compactDualBar(label: String, window: QuotaWindow, stale: Bool) -> some View {
        let val = window.remaining
        let tint = QuotaTint.color(stale ? nil : val)
        return VStack(alignment: .leading, spacing: 2.5) {
            HStack {
                Text(label).font(.system(size: 9.5, weight: .medium)).foregroundStyle(.secondary)
                Spacer()
                Text(val.map { "\(Int($0.rounded()))%" } ?? "—")
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color(nsColor: tint))
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.12))
                    if let val, val > 0 {
                        Capsule()
                            .fill(Color(nsColor: tint))
                            .frame(width: geo.size.width * CGFloat(min(100, max(0, val))) / 100)
                    }
                }
            }.frame(height: 3)
        }
    }

    private var singleAccountDetail: some View {
        Group {
            if let account = model.accounts.first {
                let allWindows = account.state.snapshot?.windows ?? []
                let hidden = Set(allWindows.filter { account.hiddenWindowIDs.contains($0.id) && $0.id != account.pinnedWindowID }.map(\.id))
                let visibleRows = allWindows.filter { !hidden.contains($0.id) }
                let hiddenRows = allWindows.filter { hidden.contains($0.id) }

                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Button(action: model.sidebarMode ? model.pin : model.next) {
                            Image(nsImage: account.image).resizable().scaledToFit().frame(width: 20, height: 20)
                                .frame(width: 28, height: 28).contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(model.total < 2 && !model.sidebarMode)
                            .help(model.sidebarMode ? L10n.text("固定或取消固定详情") : (model.total > 1 ? L10n.text("点击切换下一个账号") : L10n.text("当前只有一个账号")))
                            .accessibilityLabel(model.sidebarMode ? L10n.text("固定或取消固定详情") : L10n.text("切换账号"))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(account.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                            if !account.subtitle.isEmpty {
                                Text(account.subtitle).font(.system(size: 10)).foregroundStyle(.secondary)
                                    .lineLimit(1).truncationMode(.middle).help(account.subtitle)
                            }
                        }
                        Spacer(minLength: 4)
                        if model.sidebarMode {
                            if model.allAccounts.count > 1 {
                                Button(action: model.openDashboard) { Image(systemName: "square.grid.2x2") }
                                    .help(L10n.text("全家桶总览"))
                            }
                            Button(action: model.pin) { Image(systemName: model.pinned ? "pin.fill" : "pin") }
                                .help(model.pinned ? L10n.text("取消固定") : L10n.text("固定详情"))
                        }
                        Button(action: model.refresh) { Image(systemName: "arrow.clockwise") }.help(L10n.text("刷新额度"))
                        Button(action: model.settings) { Image(systemName: "gearshape") }.help(L10n.text("设置"))
                    }.buttonStyle(.borderless).font(.system(size: 12)).frame(minHeight: 32).padding(.horizontal, 12).padding(.vertical, 10)
                    Divider()
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(visibleRows) { window in
                                windowRow(window, account: account, isPinned: account.pinnedWindowID == window.id, isHidden: false)
                            }
                            if !hiddenRows.isEmpty {
                                DisclosureGroup(isExpanded: $model.showSecondaryPools) {
                                    ForEach(hiddenRows) { window in
                                        windowRow(window, account: account, isPinned: false, isHidden: true)
                                    }
                                } label: {
                                    Text(L10n.format("次要额度 ({0})", String(hiddenRows.count)))
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 6)
                            }
                            if let error = account.state.error {
                                Text((account.state.snapshot == nil ? "" : L10n.text("上次数据 · ")) + L10n.message(error))
                                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.vertical, 12)
                            } else if account.state.stale {
                                Text(L10n.text("上次数据 · 等待更新")).font(.caption).foregroundStyle(.secondary).padding(.vertical, 12)
                            } else if account.state.snapshot == nil {
                                Text(account.state.loading ? L10n.text("正在读取…") : L10n.text("等待读取额度")).font(.caption).foregroundStyle(.secondary).padding(.vertical, 20)
                            }
                        }.padding(.horizontal, 12).id(account.id).transition(.opacity)
                    }
                    Divider()
                    HStack {
                        Text(model.sidebarMode ? (model.pinned ? L10n.text("已固定 · 点击图钉取消") : L10n.text("点击侧栏图标固定详情")) : (model.total > 1 ? L10n.format("点击头像切换 · {0}/{1}", String(describing: model.position), String(describing: model.total)) : L10n.text("当前账号")))
                        Spacer()
                        if let date = account.state.snapshot?.fetchedAt {
                            Text(L10n.format("更新于 {0}", String(describing: L10n.time(date))))
                        }
                    }.font(.system(size: 10)).foregroundStyle(.secondary).padding(.horizontal, 12).padding(.vertical, 8)
                }
            } else {
                Text(L10n.text("暂无显示的账号")).foregroundStyle(.secondary).padding(24)
            }
        }
    }

    private func windowRow(_ window: QuotaWindow, account: OverviewAccount, isPinned: Bool, isHidden: Bool) -> some View {
        let pace = (account.state.stale || account.state.error != nil) ? nil : QuotaPace.evaluate(window: window, now: model.now)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Text(L10n.quotaLabel(window.label))
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .help(L10n.quotaLabel(window.label))
                if let pace {
                    Text(pace.title)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(Color(nsColor: pace.color))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color(nsColor: pace.color).opacity(0.14)))
                }
                Spacer(minLength: 4)
                Button {
                    model.togglePinWindow(account.id, window.id)
                } label: {
                    Image(systemName: isPinned ? "star.fill" : "star")
                        .font(.system(size: 10))
                        .foregroundStyle(isPinned ? .yellow : .secondary.opacity(0.65))
                }
                .buttonStyle(.borderless)
                .help(isPinned ? L10n.text("取消置顶此额度池") : L10n.text("置顶为主关注额度"))

                Button {
                    model.toggleHideWindow(account.id, window.id)
                } label: {
                    Image(systemName: isHidden ? "eye" : "eye.slash")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary.opacity(0.65))
                }
                .buttonStyle(.borderless)
                .help(isHidden ? L10n.text("恢复显示此额度池") : L10n.text("收纳为次要额度"))

                Text(window.remaining.map { "\(Int($0.rounded()))%" } ?? "—")
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color(nsColor: QuotaTint.color(window.remaining)))
                    .frame(minWidth: 36, alignment: .trailing)
            }
            HStack {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.10))
                        Capsule().fill(Color(nsColor: QuotaTint.color(window.remaining)))
                            .frame(width: geometry.size.width * CGFloat(min(100, max(0, window.remaining ?? 0))) / 100)
                    }
                }.frame(height: 3)
                Text(QuotaSummary.resetText(window.reset, now: model.now))
                    .font(.system(size: 10)).foregroundStyle(.secondary).fixedSize()
            }
        }.frame(height: 50)
    }
}
