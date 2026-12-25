import PhotosUI
import StarterFiles
import StarterOCR
import StarterUI
import SwiftUI

struct ToolsTabView: View {
    @Environment(DemoAppModel.self) private var model
    @State private var filePickerItem: PhotosPickerItem?
    @State private var ocrPickerItem: PhotosPickerItem?
    @State private var ocrImageData: Data?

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
                    PhotosPicker(selection: $filePickerItem, matching: .images) {
                        Label("选择照片并保存到本地", systemImage: "photo.badge.plus")
                    }
                    if model.localFiles.isEmpty {
                        Text("暂无本地文件")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(model.localFiles, id: \.id) { record in
                            localFileRow(record)
                        }
                    }
                } header: {
                    Text("文件直传（单次 PUT，不支持断点续传）")
                } footer: {
                    Text("流程：保存原图到本地 → 创建 upload intent → 携带返回的 headers 单次 PUT → complete 入账。任何失败都重新创建 intent 并整文件重传；单文件 ≤ 50 MiB，支持 JPEG/PNG/WebP/HEIC。")
                }

                Section {
                    PhotosPicker(selection: $ocrPickerItem, matching: .images) {
                        Label("选择照片做 OCR + 提取", systemImage: "text.viewfinder")
                    }
                    HStack {
                        Text("处理状态")
                        Spacer()
                        Text(model.aiSession.state.rawValue)
                            .foregroundStyle(.secondary)
                    }
                    if let document = model.aiSession.document {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("本地 OCR 文本")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(document.text)
                                .font(.footnote)
                                .lineLimit(8)
                        }
                    }
                    if model.aiSession.state == .review {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("预览与编辑")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextField(
                                "标题",
                                text: Binding(
                                    get: { model.aiTitle },
                                    set: { model.aiTitle = $0 }
                                )
                            )
                            .textFieldStyle(.roundedBorder)
                            TextEditor(
                                text: Binding(
                                    get: { model.aiSummary },
                                    set: { model.aiSummary = $0 }
                                )
                            )
                            .frame(minHeight: 100)
                            Button {
                                model.saveAIResultAsItem()
                            } label: {
                                Label("确认并保存为本地条目", systemImage: "checkmark.circle")
                            }
                        }
                    }
                    if model.aiSession.state == .failed {
                        if let error = model.aiSession.errorMessage {
                            Text(error)
                                .font(.footnote)
                                .foregroundStyle(.red)
                        }
                        Button {
                            if let data = ocrImageData {
                                Task { await model.runAIExtraction(data: data) }
                            }
                        } label: {
                            Label("重试", systemImage: "arrow.clockwise")
                        }
                        .disabled(ocrImageData == nil)
                    }
                    Button("重置识别") {
                        ocrImageData = nil
                        model.resetAI()
                    }
                } header: {
                    Text("OCR + AI 提取演示")
                } footer: {
                    Text("管线：图片 → 本地 Vision OCR → AIExtractionClient → JSONSchema 校验 → 预览编辑 → 确认保存。DemoApp 使用演示用本地 extractor；真实 App 应替换为 HTTPAIExtractionClient，指向自己后端的业务提取端点，服务端负责提示词、Schema 与配额。")
                }
            }
            .navigationTitle("文件与识别")
            .onChange(of: filePickerItem) { _, newValue in
                guard let newValue else { return }
                Task {
                    defer { filePickerItem = nil }
                    if let data = try? await newValue.loadTransferable(type: Data.self) {
                        model.saveLocalPhoto(data)
                    } else {
                        model.statusMessage = "无法读取所选照片。"
                    }
                }
            }
            .onChange(of: ocrPickerItem) { _, newValue in
                guard let newValue else { return }
                Task {
                    defer { ocrPickerItem = nil }
                    guard let data = try? await newValue.loadTransferable(type: Data.self) else {
                        model.statusMessage = "无法读取所选照片。"
                        return
                    }
                    ocrImageData = data
                    await model.runAIExtraction(data: data)
                }
            }
        }
    }

    @ViewBuilder
    private func localFileRow(_ record: LocalFileRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(record.displayName ?? String(record.localFileName.prefix(10)))
                    .font(.headline)
                Spacer()
                Text(record.status.rawValue)
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.secondary.opacity(0.12), in: Capsule())
            }
            Text("\(record.contentType) · \(StarterFormatters.bytes(Int64(record.byteCount))) · \(record.visibility.rawValue)")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let error = record.lastError, !error.isEmpty {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            HStack(spacing: 16) {
                Button(record.status == .uploaded ? "重新上传" : "上传到云端") {
                    Task { await model.uploadFile(record) }
                }
                .disabled(model.isUploading || model.workspace.currentTenantId == nil)
                if let remote = record.remoteFileId {
                    Text("远端 \(remote.uuidString.prefix(8))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("删除本地", role: .destructive) {
                    model.deleteLocalFile(record)
                }
            }
            .buttonStyle(.borderless)
            .font(.footnote)
        }
        .padding(.vertical, 2)
    }
}