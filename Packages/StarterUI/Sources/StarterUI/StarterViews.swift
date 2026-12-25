import Foundation
import StarterCore
import StarterEntitlements
import StarterSync
import SwiftUI

public enum StarterFormatters {
    public static func bytes(_ value: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .binary
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        return formatter.string(fromByteCount: value)
    }

    public static func number(_ value: Int) -> String {
        value.formatted(.number.grouping(.automatic))
    }
}

public struct StarterSyncStatusView: View {
    public var summary: SyncRunSummary?
    public var isSyncing: Bool
    public var pendingCount: Int
    public var lastError: String?

    public init(
        summary: SyncRunSummary?,
        isSyncing: Bool,
        pendingCount: Int,
        lastError: String? = nil
    ) {
        self.summary = summary
        self.isSyncing = isSyncing
        self.pendingCount = pendingCount
        self.lastError = lastError
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: iconName)
                    .foregroundStyle(statusColor)
                Text(statusTitle)
                    .font(.headline)
                Spacer()
                if pendingCount > 0 {
                    Text("待同步 \(pendingCount)")
                        .font(.caption)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.orange.opacity(0.16), in: Capsule())
                }
            }
            if let summary, !summary.skipped {
                Text(Self.details(for: summary))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let lastError, !lastError.isEmpty {
                Text(lastError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding(.vertical, 4)
    }

    private static func details(for summary: SyncRunSummary) -> String {
        var details = "推送 \(summary.pushed) · 应用 \(summary.applied) · 冲突 \(summary.conflicts) · 拉取 \(summary.pulled)"
        if summary.deferred > 0 { details += " · 延后 \(summary.deferred)" }
        if summary.failed > 0 { details += " · 失败 \(summary.failed)" }
        return details
    }

    private var statusTitle: String {
        if isSyncing { return "正在同步…" }
        if lastError != nil { return "同步失败" }
        if pendingCount > 0 { return "有本地修改待同步" }
        if summary != nil { return "已同步" }
        return "尚未同步"
    }

    private var iconName: String {
        if isSyncing { return "arrow.triangle.2.circlepath" }
        if lastError != nil { return "exclamationmark.triangle.fill" }
        if pendingCount > 0 { return "icloud.and.arrow.up" }
        if summary != nil { return "checkmark.icloud.fill" }
        return "icloud"
    }

    private var statusColor: Color {
        if lastError != nil { return .red }
        if pendingCount > 0 { return .orange }
        if summary != nil { return .green }
        return .secondary
    }
}

public struct StarterQuotaView: View {
    public var usage: TenantUsage?

    public init(usage: TenantUsage?) {
        self.usage = usage
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let usage {
                quotaRow(
                    title: "云端存储",
                    usedText: StarterFormatters.bytes(usage.storage.usedBytes),
                    limitText: StarterFormatters.bytes(usage.storage.limitBytes),
                    fraction: fraction(used: Double(usage.storage.usedBytes), limit: Double(usage.storage.limitBytes))
                )
                Divider()
                quotaRow(
                    title: "AI 调用（\(usage.ai.month)）",
                    usedText: StarterFormatters.number(usage.ai.calls),
                    limitText: StarterFormatters.number(usage.ai.limitCalls),
                    fraction: fraction(used: Double(usage.ai.calls), limit: Double(usage.ai.limitCalls))
                )
                quotaRow(
                    title: "AI Token",
                    usedText: StarterFormatters.number(usage.ai.tokens),
                    limitText: StarterFormatters.number(usage.ai.limitTokens),
                    fraction: fraction(used: Double(usage.ai.tokens), limit: Double(usage.ai.limitTokens))
                )
            } else {
                Text("尚未加载用量")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func quotaRow(title: String, usedText: String, limitText: String, fraction: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.subheadline)
                Spacer()
                Text("\(usedText) / \(limitText)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: fraction)
                .tint(fraction >= 0.9 ? .orange : .accentColor)
        }
    }

    private func fraction(used: Double, limit: Double) -> Double {
        guard limit > 0 else { return 0 }
        return min(1, max(0, used / limit))
    }
}

public struct PaywallProduct: Identifiable, Sendable, Equatable {
    public var id: String
    public var title: String
    public var subtitle: String
    public var price: String
    public var plan: String
    /// Localized subscription period, e.g. `1 个月` / `1 年`. Apps should populate it from StoreKit.
    public var duration: String?

    public init(
        id: String,
        title: String,
        subtitle: String,
        price: String,
        plan: String,
        duration: String? = nil
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.price = price
        self.plan = plan
        self.duration = duration
    }
}

/// Generic paywall: the app supplies StoreKit-backed product rows, purchase/restore actions and
/// its own privacy policy / Terms of Use (EULA) URLs. Purchase stays disabled until both legal
/// links are configured, because auto-renewable subscriptions must expose them in the app.
public struct PaywallView: View {
    public static let defaultRenewalNotice = "订阅将通过你的 Apple ID 自动续订，除非在当前订阅期结束前至少 24 小时取消。购买后可在 App Store 账户设置中管理或取消订阅。订阅名称、时长与价格以本页商品展示为准。"

    public var title: String
    public var subtitle: String
    public var currentPlan: String
    public var products: [PaywallProduct]
    public var isPurchasing: Bool
    public var legalLinks: StarterLegalLinks
    public var renewalNotice: String
    public var onPurchase: @MainActor (String) async throws -> Void
    public var onRestore: @MainActor () async throws -> String?
    public var onRefresh: (() -> Void)?

    @State private var message: String?
    @State private var isRestoring = false

    public init(
        title: String = "升级套餐",
        subtitle: String = "订阅后解锁对应权益，降级不会删除既有数据。",
        currentPlan: String,
        products: [PaywallProduct],
        isPurchasing: Bool,
        legalLinks: StarterLegalLinks = StarterLegalLinks(),
        renewalNotice: String = PaywallView.defaultRenewalNotice,
        onPurchase: @escaping @MainActor (String) async throws -> Void,
        onRestore: @escaping @MainActor () async throws -> String?,
        onRefresh: (() -> Void)? = nil
    ) {
        self.title = title
        self.subtitle = subtitle
        self.currentPlan = currentPlan
        self.products = products
        self.isPurchasing = isPurchasing
        self.legalLinks = legalLinks
        self.renewalNotice = renewalNotice
        self.onPurchase = onPurchase
        self.onRestore = onRestore
        self.onRefresh = onRefresh
    }

    public var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(.title2.bold())
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                    Text("当前套餐：\(currentPlan)")
                        .font(.caption)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.secondary.opacity(0.12), in: Capsule())
                }
                .padding(.vertical, 4)
            }

            Section("可选方案") {
                if products.isEmpty {
                    Text("未加载到可用商品，请检查 App Store Connect 配置与后端映射。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(products) { product in
                        Button {
                            Task { await purchase(product) }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(product.title).font(.headline)
                                    Text(product.subtitle).font(.caption).foregroundStyle(.secondary)
                                    if let duration = product.duration, !duration.isEmpty {
                                        Text("订阅周期：\(duration)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Text(product.price).font(.subheadline.monospacedDigit())
                            }
                        }
                        .disabled(isPurchasing || isRestoring || !legalLinks.hasSubscriptionDisclosureLinks)
                    }
                }
            }

            Section {
                Text(renewalNotice)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if let termsURL = legalLinks.termsOfUseURL,
                   StarterLegalLinks.isUsableLink(termsURL) {
                    Link("用户协议（Terms of Use / EULA）", destination: termsURL)
                }
                if let privacyURL = legalLinks.privacyPolicyURL,
                   StarterLegalLinks.isUsableLink(privacyURL) {
                    Link("隐私政策", destination: privacyURL)
                }
                if let supportURL = legalLinks.supportURL,
                   StarterLegalLinks.isUsableLink(supportURL) {
                    Link("帮助与支持", destination: supportURL)
                }
                if !legalLinks.hasSubscriptionDisclosureLinks {
                    Text("当前 App 尚未配置隐私政策与用户协议链接，购买已暂时禁用。请在 StarterConfiguration.legalLinks 中填入正式 URL。")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            } header: {
                Text("订阅说明与条款")
            }

            Section {
                Button {
                    Task { await restore() }
                } label: {
                    HStack {
                        Text("恢复购买")
                        Spacer()
                        if isRestoring { ProgressView() }
                    }
                }
                .disabled(isPurchasing || isRestoring)

                if let onRefresh {
                    Button("刷新商品与订阅状态", action: onRefresh)
                }
            }

            if let message {
                Section {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    @MainActor
    private func purchase(_ product: PaywallProduct) async {
        message = nil
        guard legalLinks.hasSubscriptionDisclosureLinks else {
            message = "缺少隐私政策或用户协议链接，无法发起购买。"
            return
        }
        do {
            try await onPurchase(product.id)
            message = "购买成功，已同步到当前租户。"
            onRefresh?()
        } catch {
            message = error.localizedDescription
        }
    }

    @MainActor
    private func restore() async {
        message = nil
        isRestoring = true
        defer { isRestoring = false }
        do {
            let result = try await onRestore()
            message = result ?? "未找到可恢复的有效订阅。"
            onRefresh?()
        } catch {
            message = error.localizedDescription
        }
    }
}

/// Account/settings section exposing app-owned legal and support links.
public struct StarterLegalLinksView: View {
    public var links: StarterLegalLinks
    public var title: String

    public init(links: StarterLegalLinks, title: String = "法律与支持") {
        self.links = links
        self.title = title
    }

    public var body: some View {
        Section(title) {
            if let termsURL = links.termsOfUseURL {
                Link("用户协议（Terms of Use / EULA）", destination: termsURL)
            }
            if let privacyURL = links.privacyPolicyURL {
                Link("隐私政策", destination: privacyURL)
            }
            if let supportURL = links.supportURL {
                Link("帮助与支持", destination: supportURL)
            }
            if links.privacyPolicyURL == nil {
                Text("隐私政策链接尚未配置，请在 StarterConfiguration.legalLinks 中填入当前 App 的正式 URL。")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if links.termsOfUseURL == nil && links.supportURL == nil {
                Text("用户协议与支持链接如业务需要，可由当前 App 在 StarterConfiguration.legalLinks 中补充。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Reusable account header/actions for settings screens.
public struct StarterAccountSummaryView: View {
    public var displayName: String?
    public var plan: String
    public var isAuthenticated: Bool
    public var onSignOut: () -> Void
    public var onDeleteAccount: (() -> Void)?

    public init(
        displayName: String?,
        plan: String,
        isAuthenticated: Bool,
        onSignOut: @escaping () -> Void,
        onDeleteAccount: (() -> Void)? = nil
    ) {
        self.displayName = displayName
        self.plan = plan
        self.isAuthenticated = isAuthenticated
        self.onSignOut = onSignOut
        self.onDeleteAccount = onDeleteAccount
    }

    public var body: some View {
        Section("账户") {
            HStack {
                Image(systemName: isAuthenticated ? "person.crop.circle.fill" : "person.crop.circle")
                    .font(.title2)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(displayName ?? (isAuthenticated ? "已登录" : "游客模式"))
                        .font(.headline)
                    Text(isAuthenticated ? "当前套餐：\(plan)" : "本地数据仅保存在此设备")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if isAuthenticated {
                Button("退出登录（保留本地数据）", role: .destructive, action: onSignOut)
                if let onDeleteAccount {
                    Button("注销并删除账号与本地数据", role: .destructive, action: onDeleteAccount)
                }
            }
        }
    }
}