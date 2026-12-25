import StarterCore
import StarterData
import StarterUI
import SwiftUI

private struct EditorRoute: Identifiable {
    let id = UUID()
    let item: DemoItem?
}

struct ItemsTabView: View {
    @Environment(DemoAppModel.self) private var model
    @State private var editorRoute: EditorRoute?
    @State private var showingNew = false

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

                Section {
                    StarterSyncStatusView(
                        summary: model.syncSummary,
                        isSyncing: model.isSyncing,
                        pendingCount: model.pendingCount,
                        lastError: model.lastSyncError
                    )
                    if model.auth.isAuthenticated, model.workspace.currentTenantId != nil {
                        Button {
                            Task { await model.syncNow() }
                        } label: {
                            Label("立即同步", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .disabled(model.isSyncing)
                    } else {
                        Text("游客模式下数据仅保存在本机；登录后先把本地条目迁移到个人租户并上传，再从服务端拉取变更。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("同步")
                }

                if !model.conflicts.isEmpty || model.deadLetterCount > 0 {
                    Section {
                        if model.deadLetterCount > 0 {
                            HStack {
                                Text("\(model.deadLetterCount) 条变更被服务端拒绝，修正后可重试")
                                    .font(.footnote)
                                Spacer()
                                Button("重试被拒项") {
                                    Task { await model.retryFailedSync() }
                                }
                                .disabled(model.isSyncing)
                            }
                        }
                        ForEach(model.conflicts) { conflict in
                            VStack(alignment: .leading, spacing: 8) {
                                Text("\(conflict.resource) · 远端版本 v\(conflict.remoteVersion)")
                                    .font(.headline)
                                Text("本地：\(payloadSummary(conflict.localPayload))")
                                    .font(.footnote)
                                Text("远端：\(payloadSummary(conflict.remotePayload))")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                Text("两边都有修改，请选择保留哪一侧。")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                HStack {
                                    Button("保留本地") {
                                        Task { await model.resolveSyncConflict(conflict, resolution: .keepLocal) }
                                    }
                                    Spacer()
                                    Button("采用远端") {
                                        Task { await model.resolveSyncConflict(conflict, resolution: .acceptRemote) }
                                    }
                                    if conflict.isOrphan {
                                        Spacer()
                                        Button("忽略", role: .destructive) {
                                            Task { await model.dismissSyncConflict(conflict) }
                                        }
                                    }
                                }
                                .buttonStyle(.bordered)
                                .disabled(model.isSyncing)
                            }
                            .padding(.vertical, 4)
                        }
                    } header: {
                        Text("需要处理")
                    } footer: {
                        Text("“保留本地”会以远端版本号为基线重新提交本地内容；“采用远端”会丢弃本地未同步修改；“忽略”仅用于本地记录已不存在的孤儿冲突。离线退避中的变更会自动重试，不在此处提示。")
                    }
                }

                Section {
                    if model.items.isEmpty {
                        ContentUnavailableView(
                            "还没有演示条目",
                            systemImage: "tray",
                            description: Text("点右上角 + 新增一条，离线也可以编辑和删除。")
                        )
                    } else {
                        ForEach(model.items, id: \.id) { item in
                            Button {
                                editorRoute = EditorRoute(item: item)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(item.title.isEmpty ? "未命名" : item.title)
                                            .font(.headline)
                                        Spacer()
                                        Text(item.syncState.rawValue)
                                            .font(.caption2)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(.secondary.opacity(0.12), in: Capsule())
                                    }
                                    if let content = item.content, !content.isEmpty {
                                        Text(content)
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                    HStack(spacing: 12) {
                                        if let version = item.serverVersion {
                                            Text("v\(version)")
                                        } else {
                                            Text("仅本地")
                                        }
                                        if item.isPending {
                                            Text("待同步")
                                                .foregroundStyle(.orange)
                                        }
                                        if let synced = item.lastSyncedAt {
                                            Text("同步于 \(synced.formatted(date: .omitted, time: .shortened))")
                                        }
                                    }
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                        .onDelete { offsets in
                            let items = model.items
                            for index in offsets where index < items.count {
                                model.deleteItem(items[index])
                            }
                        }
                    }
                } header: {
                    Text(model.workspace.currentTenant.map { "条目 · \($0.name)" } ?? "条目 · 游客空间")
                } footer: {
                    Text("资源名 `sample_item` 与配套 NestJS 后端的示例同步处理器对应；冲突策略为手动（manual）。")
                }
            }
            .navigationTitle("iOS Starter")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        editorRoute = EditorRoute(item: nil)
                    } label: {
                        Label("新增", systemImage: "plus")
                    }
                }
            }
            .sheet(item: $editorRoute) { route in
                ItemEditorView(item: route.item)
            }
        }
    }

    private func payloadSummary(_ payload: JSONValue?) -> String {
        guard let payload else { return "（已删除或无内容）" }
        let title = payload["title"]?.stringValue ?? "未命名"
        let content = payload["content"]?.stringValue ?? ""
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return title
        }
        return "\(title) — \(trimmed.prefix(40))"
    }
}

private struct ItemEditorView: View {
    @Environment(DemoAppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let item: DemoItem?
    @State private var title: String
    @State private var content: String

    init(item: DemoItem?) {
        self.item = item
        _title = State(initialValue: item?.title ?? "")
        _content = State(initialValue: item?.content ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("标题") {
                    TextField("例如：复诊记录", text: $title)
                }
                Section("内容") {
                    TextEditor(text: $content)
                        .frame(minHeight: 140)
                }
                if let item {
                    Section("同步信息") {
                        LabeledContent("状态", value: item.syncState.rawValue)
                        LabeledContent("服务端版本", value: item.serverVersion.map(String.init) ?? "未同步")
                        LabeledContent("本地 ID", value: item.id.uuidString)
                    }
                }
            }
            .navigationTitle(item == nil ? "新增条目" : "编辑条目")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if let item {
                            model.updateItem(item, title: title, content: content)
                        } else {
                            model.addItem(title: title, content: content)
                        }
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}