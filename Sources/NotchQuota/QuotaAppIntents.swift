import Foundation

#if canImport(AppIntents)
import AppIntents

@available(macOS 13.0, *)
enum QuotaProviderQueryOption: String, AppEnum {
    case all
    case codex
    case claude
    case antigravity

    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "AI 服务")
    }

    static var caseDisplayRepresentations: [Self: DisplayRepresentation] {
        [
            .all: DisplayRepresentation(title: "全部服务"),
            .codex: DisplayRepresentation(title: "Codex"),
            .claude: DisplayRepresentation(title: "Claude"),
            .antigravity: DisplayRepresentation(title: "Antigravity")
        ]
    }
}

/// Read-only App Intent exposing locally cached AI subscription quota summaries to Shortcuts & Spotlight.
/// Performs zero network queries and never reads authentication files or user identities.
@available(macOS 13.0, *)
struct QueryAIQuotaIntent: AppIntent {
    static var title: LocalizedStringResource = "查询 AI 剩余额度"
    static var description = IntentDescription("读取 AetherNotchQuota 最近一次缓存在本机的 AI 额度百分比与重置时间，不触发网络请求或切换账号。")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "服务范围", default: .all)
    var provider: QuotaProviderQueryOption

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let dialog = Self.renderSummary(for: provider, cache: SanitizedQuotaCache.load())
        return .result(dialog: IntentDialog(stringLiteral: dialog))
    }

    static func renderSummary(for option: QuotaProviderQueryOption, cache: SanitizedQuotaCache?) -> String {
        guard let cache, !cache.entries.isEmpty else {
            return L10n.text("暂无缓存的 AI 额度信息，请先打开 AetherNotchQuota。")
        }
        let filtered = cache.entries.filter { entry in
            option == .all || entry.provider.lowercased() == option.rawValue
        }
        guard !filtered.isEmpty else {
            return L10n.text("未找到所选服务的缓存额度。")
        }
        let parts = filtered.map { entry in
            let pct = entry.headlineRemaining.map { "\(Int($0.rounded()))%" } ?? "—"
            let staleTag = entry.stale ? L10n.text("（上次数据）") : ""
            return "\(entry.title): \(pct)\(staleTag)"
        }
        return parts.joined(separator: " · ")
    }
}

@available(macOS 13.0, *)
struct NotchQuotaShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: QueryAIQuotaIntent(),
            phrases: [
                "用 \(.applicationName) 查询 AI 额度",
                "用 \(.applicationName) 检查剩余额度"
            ],
            shortTitle: "查询 AI 额度",
            systemImageName: "chart.bar.fill"
        )
    }
}
#endif
