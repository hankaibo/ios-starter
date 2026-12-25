import StoreKit
import StarterBilling
import StarterEntitlements
import StarterUI
import StarterWorkspace
import SwiftUI

struct AccountTabView: View {
    @Environment(DemoAppModel.self) private var model
    @State private var showingPaywall = false
    @State private var showDeleteConfirm = false
    @State private var showSignOutClearConfirm = false
    @State private var showCreateTeam = false
    @State private var teamName = ""

    var body: some View {
        NavigationStack {
            List {
                if let message = model.statusMessage {
                    Section {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                if model.auth.isAuthenticated {
                    StarterAccountSummaryView(
                        displayName: model.auth.currentUser?.displayName,
                        plan: model.currentPlan,
                        isAuthenticated: true,
                        onSignOut: {
                            Task { await model.signOutKeepLocalData() }
                        },
                        onDeleteAccount: {
                            showDeleteConfirm = true
                        }
                    )

                    Section("本地数据") {
                        Button("退出登录并清除本地数据", role: .destructive) {
                            showSignOutClearConfirm = true
                        }
                        Text("默认退出只清理会话与 Keychain，本地条目保留；只有显式清除才会删除本地库与文件缓存。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section("登录") {
                        Button {
                            Task { await model.signInWithApple() }
                        } label: {
                            Label("通过 Apple 登录", systemImage: "apple.logo")
                        }
                        Text("登录后自动获取或创建个人租户（幂等），把游客条目迁移上传，再从游标 0 拉取远端数据。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("演示条目会同步到配套后端的 `/tenants/:tenantId/sync/*`；不登录也可以完整使用本地 CRUD。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("套餐与权益") {
                    HStack {
                        Text("当前套餐")
                        Spacer()
                        Text(model.currentPlan).fontWeight(.semibold)
                    }
                    HStack {
                        Text("高级主题（premiumThemes）")
                        Spacer()
                        Label(
                            model.hasPremiumThemes ? "已解锁" : "未解锁",
                            systemImage: model.hasPremiumThemes ? "checkmark.seal.fill" : "lock.fill"
                        )
                        .foregroundStyle(model.hasPremiumThemes ? .green : .secondary)
                    }
                    Text("纯客户端展示能力按 FeatureCatalog + 后端 plan 判断；存储、AI 额度等仍由后端配额接口强校验。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("查看套餐 / 恢复购买") {
                        showingPaywall = true
                    }
                    .disabled(model.workspace.currentTenantId == nil)
                }

                Section("用量") {
                    StarterQuotaView(usage: model.entitlements.usage)
                }

                Section("工作空间") {
                    if model.workspace.tenants.isEmpty {
                        Text(model.auth.isAuthenticated ? "暂无租户" : "登录后可查看个人租户与团队租户")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(model.workspace.tenants, id: \.id) { tenant in
                            Button {
                                Task { await model.switchTenant(tenant) }
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(tenant.name)
                                        Text("\(tenant.kind == .personal ? "个人租户" : "团队租户") · \(tenant.role.rawValue)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if model.workspace.currentTenantId == tenant.id {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.tint)
                                    }
                                }
                            }
                        }
                    }
                    if model.auth.isAuthenticated {
                        Button {
                            showCreateTeam = true
                        } label: {
                            Label("创建团队租户", systemImage: "person.3.fill")
                        }
                    }
                }

                if let tenant = model.workspace.currentTenant {
                    Section {
                        Button {
                            Task { await model.refreshMembers() }
                        } label: {
                            Label("刷新成员", systemImage: "arrow.clockwise")
                        }
                        ForEach(model.workspace.members, id: \.id) { member in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(member.displayName ?? String(member.userId.uuidString.prefix(8)))
                                    Text(member.userId.uuidString)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Text(member.role.rawValue)
                                    .font(.caption)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(.secondary.opacity(0.12), in: Capsule())
                            }
                        }
                        Text("成员邀请与员工账号体系留在业务 App（如 danna），不进入脚手架；此处只展示租户与角色。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } header: {
                        Text("成员 · \(tenant.name)（\(tenant.role.rawValue)）")
                    }
                }

                StarterLegalLinksView(links: model.configuration.legalLinks)

                Section("账号数据与诊断") {
                    Button {
                        Task { await model.exportAccount() }
                    } label: {
                        HStack {
                            Label("导出账号数据", systemImage: "square.and.arrow.up.on.square")
                            Spacer()
                            if model.isExporting { ProgressView() }
                        }
                    }
                    .disabled(!model.auth.isAuthenticated || model.isExporting)

                    if let exportURL = model.exportURL {
                        ShareLink(item: exportURL) {
                            Label("分享 account-export.json", systemImage: "square.and.arrow.up")
                        }
                    }

                    LabeledContent("API 地址", value: model.configuration.apiBaseURL.absoluteString)
                    LabeledContent("客户端 ID", value: String(model.configuration.clientID.prefix(8)))
                    if let summary = model.syncSummary {
                        LabeledContent(
                            "最近同步",
                            value: "推送 \(summary.pushed) / 冲突 \(summary.conflicts) / 拉取 \(summary.pulled)"
                        )
                    }
                    Text("修改 API 地址：编辑 Apps/DemoApp/DemoApp/Info.plist 的 API_BASE_URL 后重新运行。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("账户")
            .sheet(isPresented: $showingPaywall) {
                PaywallSheetView()
            }
            .alert("创建团队租户", isPresented: $showCreateTeam) {
                TextField("租户名称", text: $teamName)
                Button("创建") {
                    let name = teamName
                    teamName = ""
                    Task { await model.createTeam(name: name) }
                }
                Button("取消", role: .cancel) { teamName = "" }
            }
            .alert("确认注销账号？", isPresented: $showDeleteConfirm) {
                Button("注销并删除账号", role: .destructive) {
                    Task { await model.deleteAccount() }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将再次通过 Apple 验证以撤销 Sign in with Apple 授权，并调用 DELETE /users/me 删除后端数据、个人租户以及本机 Keychain、本地库和文件缓存。无法恢复。如仍有有效订阅，请先在 App Store 订阅管理中取消，否则会自动续费。")
            }
            .alert("退出并清除本地数据？", isPresented: $showSignOutClearConfirm) {
                Button("退出并清除", role: .destructive) {
                    Task { await model.signOutAndClearLocalData() }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("本地未同步条目、待同步队列、文件缓存会被删除；云端已同步数据保持不变。")
            }
        }
    }
}

private struct PaywallSheetView: View {
    @Environment(DemoAppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PaywallView(
                title: "升级套餐",
                subtitle: "使用 StoreKit 2 购买，并把 transaction.jwsRepresentation 提交到当前租户的 owner 账号完成校验。",
                currentPlan: model.currentPlan,
                products: productRows,
                isPurchasing: model.billing.isPurchasing,
                legalLinks: model.configuration.legalLinks,
                onPurchase: { productId in
                    try await model.purchase(productId: productId)
                },
                onRestore: {
                    try await model.restorePurchases()
                },
                onRefresh: {
                    Task {
                        try? await model.billing.loadCatalog()
                        if let tenantId = model.workspace.currentTenantId {
                            try? await model.billing.refreshSubscription(tenantId: tenantId)
                        }
                    }
                }
            )
            .navigationTitle("订阅")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private var productRows: [PaywallProduct] {
        model.billing.products.map { product in
            PaywallProduct(
                id: product.id,
                title: product.displayName,
                subtitle: "\(model.billing.plan(for: product.id) ?? "pro") · \(product.description.prefix(48))",
                price: product.displayPrice,
                plan: model.billing.plan(for: product.id) ?? "pro",
                duration: product.subscription.map { periodText($0.subscriptionPeriod) }
            )
        }
    }

    private func periodText(_ period: Product.SubscriptionPeriod) -> String {
        switch period.unit {
        case .day: return "\(period.value) 天"
        case .week: return "\(period.value) 周"
        case .month: return "\(period.value) 个月"
        case .year: return "\(period.value) 年"
        @unknown default: return "\(period.value) 期"
        }
    }
}