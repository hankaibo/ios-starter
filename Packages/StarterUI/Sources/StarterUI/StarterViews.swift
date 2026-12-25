import Foundation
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
                Text("推送 \(summary.pushed) · 应用 \(summary.applied) · 冲突 \(summary.conflicts) · 拉取 \(summary.pulled)")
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

    public init(id: String, title: String, subtitle: String, price: String, plan: String) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.price = price
        self.plan = plan
    }
}

/// Generic paywall: the app supplies StoreKit-backed product rows and purchase/restore actions.
public struct PaywallView: View {
    public var title: String
    public var subtitle: String
    public var currentPlan: String
    public var products: [PaywallProduct]
    public var isPurchasing: Bool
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
        onPurchase: @escaping @MainActor (String) async throws -> Void,
        onRestore: @escaping @MainActor () async throws -> String?,
        onRefresh: (() -> Void)? = nil
    ) {
        self.title = title
        self.subtitle = subtitle
        self.currentPlan = currentPlan
        self.products = products
        self.isPurchasing = isPurchasing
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
                                }
                                Spacer()
                                Text(product.price).font(.subheadline.monospacedDigit())
                            }
                        }
                        .disabled(isPurchasing || isRestoring)
                    }
                }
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