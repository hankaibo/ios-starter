import Foundation
import Observation
import StarterAI
import StarterAuth
import StarterBilling
import StarterCore
import StarterData
import StarterEntitlements
import StarterFiles
import StarterOCR
import StarterSync
import StarterWorkspace
import SwiftData

@MainActor
@Observable
final class DemoAppModel {
    let configuration: StarterConfiguration
    let apiClient: APIClient
    let auth: AuthManager
    let localStore: LocalStore
    let workspace: WorkspaceStore
    let featureCatalog: FeatureCatalog
    let entitlements: EntitlementManager
    let billing: BillingManager
    let fileUpload: FileUploadService
    let syncEngine: SyncEngine
    let appleSignIn = AppleSignInCoordinator()
    let ocr = VisionOCRRecognizer()
    let aiSession: AIExtractionSession

    private var syncDebounceTask: Task<Void, Never>?
    private var pendingResyncRequested = false

    var items: [DemoItem] = []
    var localFiles: [LocalFileRecord] = []
    var pendingCount = 0
    var deadLetterCount = 0
    var conflicts: [SyncConflictSnapshot] = []
    var syncSummary: SyncRunSummary?
    var isSyncing = false
    var isUploading = false
    var lastSyncError: String?
    var statusMessage: String?
    var exportURL: URL?
    var isExporting = false

    var aiTitle = ""
    var aiSummary = ""

    static let premiumThemes = FeatureID("premiumThemes")
    static let aiAnalysis = FeatureID("aiAnalysis")
    static let cloudStorage = FeatureID("cloudStorage")

    init() {
        let baseURL = Self.resolveBaseURL()
        let clientID = Self.resolveClientID()
        let configuration = StarterConfiguration(
            apiBaseURL: baseURL,
            keychainService: "com.ios-starter.demo",
            clientID: clientID,
            legalLinks: Self.resolveLegalLinks()
        )
        self.configuration = configuration

        let apiClient = APIClient(baseURL: baseURL)
        self.apiClient = apiClient
        self.auth = AuthManager(
            api: AuthAPI(client: apiClient),
            sessionStore: KeychainSessionStore(
                secureStore: KeychainStore(service: configuration.keychainService)
            )
        )

        let models: [any PersistentModel.Type] = [DemoItem.self] + StarterFilesSchemaV1.models
        let container: ModelContainer
        do {
            container = try LocalStore.makeContainer(additionalModels: models)
        } catch {
            // A simulator/demo fallback keeps the sample running if an old on-disk schema is incompatible.
            container = try! LocalStore.makeContainer(additionalModels: models, inMemory: true)
        }
        let localStore = LocalStore(container: container)
        self.localStore = localStore

        self.workspace = WorkspaceStore(
            api: WorkspaceAPI(client: apiClient),
            localStore: localStore
        )

        let catalog = FeatureCatalog([
            Self.premiumThemes: ["pro", "max"],
            Self.aiAnalysis: ["pro", "max"],
            Self.cloudStorage: ["pro", "max"],
        ])
        self.featureCatalog = catalog
        self.entitlements = EntitlementManager(
            api: EntitlementsAPI(client: apiClient),
            catalog: catalog
        )
        self.billing = BillingManager(api: BillingAPI(client: apiClient))

        do {
            self.fileUpload = try FileUploadService(
                api: FilesAPI(client: apiClient),
                store: localStore
            )
        } catch {
            fatalError("Failed to create local files directory: \(error)")
        }

        self.syncEngine = SyncEngine(
            api: SyncAPI(client: apiClient),
            storage: localStore,
            clientId: clientID,
            policies: [
                DemoItem.syncResource: .manual,
            ]
        )

        self.aiSession = AIExtractionSession(
            ocr: VisionOCRRecognizer(),
            client: DemoLocalExtractionClient(),
            schema: .object(
                properties: [
                    "title": .string,
                    "summary": .string,
                ],
                required: ["title", "summary"]
            ),
            feature: "demo_extract"
        )
    }

    private var repository: Repository<DemoItem> {
        Repository(store: localStore, tenantId: workspace.currentTenantId)
    }

    // MARK: - Bootstrap

    func bootstrap() async {
        await apiClient.setTokenProvider(auth)
        auth.restore()
        if auth.isAuthenticated {
            do {
                try await workspace.restore()
                if workspace.currentTenant == nil {
                    _ = try await workspace.ensurePersonalTenant()
                }
                await activateCurrentTenant()
            } catch {
                statusMessage = "恢复登录状态失败：\(error.localizedDescription)"
            }
        }
        reloadLocal()
    }

    private func activateCurrentTenant() async {
        guard let tenantId = workspace.currentTenantId else { return }
        entitlements.setTenant(tenantId)
        // Drop the previous tenant's subscription state before loading the new one so a
        // failed refresh can never leave another tenant's plan on screen.
        billing.resetSubscription()
        do {
            try await entitlements.refresh(tenantId: tenantId)
        } catch {
            // Cached usage remains usable offline.
        }
        do {
            try await billing.loadCatalog()
        } catch {
            // StoreKit products may be unavailable in simulator without a StoreKit configuration.
        }
        do {
            try await billing.refreshSubscription(tenantId: tenantId)
        } catch {
            // Subscription status can be refreshed later from the account tab.
        }
        billing.startTransactionUpdates(tenantId: tenantId)
    }

    func reloadLocal() {
        do {
            items = try repository.fetchAll()
            localFiles = try fileUpload.records(tenantId: workspace.currentTenantId)
            let pending = try localStore.pendingOperations(tenantId: workspace.currentTenantId)
            pendingCount = pending.count
            deadLetterCount = pending.filter(\.deadLettered).count
            conflicts = try localStore.conflicts(tenantId: workspace.currentTenantId)
        } catch {
            statusMessage = "读取本地数据失败：\(error.localizedDescription)"
        }
    }

    // MARK: - Auth + guest migration

    func signInWithApple() async {
        do {
            let credential = try await appleSignIn.signIn()
            _ = try await auth.signInWithApple(
                identityToken: credential.identityToken,
                displayName: credential.displayName
            )
            // Auth succeeded; tenant provisioning/migration failures must not be reported
            // as a failed login (the session is already valid and recovers on retry/relaunch).
            do {
                let personal = try await workspace.ensurePersonalTenant()
                try workspace.migrateGuestData(to: personal.id)
                entitlements.setTenant(personal.id)
                reloadLocal()
                await activateCurrentTenant()
                await syncNow()
                statusMessage = "已登录并迁移本地数据到个人租户。"
            } catch {
                statusMessage = "已登录，但初始化空间失败：\(error.localizedDescription)。可重新登录或重启应用重试。"
            }
        } catch AppleSignInError.cancelled {
            statusMessage = nil
        } catch {
            statusMessage = "登录失败：\(error.localizedDescription)"
        }
    }

    func signOutKeepLocalData() async {
        await auth.signOut(clearLocalData: false)
        billing.resetSubscription()
        entitlements.setTenant(nil)
        // New guest writes must not inherit the signed-out tenant's id.
        try? workspace.clearSelection()
        clearExportFile()
        statusMessage = "已退出登录，本地数据保留在当前设备，重新登录后可见。"
        reloadLocal()
    }

    func signOutAndClearLocalData() async {
        await auth.signOut(clearLocalData: false)
        do {
            try wipeLocalData()
            statusMessage = "已退出登录并清除本地数据。"
        } catch {
            statusMessage = "清除本地数据失败：\(error.localizedDescription)"
        }
    }

    func deleteAccount() async {
        do {
            // Re-authorize Sign in with Apple to obtain a fresh authorization code so the backend
            // can exchange and revoke the Apple token (App Store Guideline 5.1.1(v)).
            let credential = try await appleSignIn.signIn()
            try await auth.deleteAccount(authorizationCode: credential.authorizationCode) { [self] in
                try wipeLocalData()
            }
            statusMessage = "账号已注销，本地数据已清空。"
        } catch AppleSignInError.cancelled {
            statusMessage = "已取消注销。"
        } catch {
            statusMessage = "注销失败：\(error.localizedDescription)"
        }
    }

    private func wipeLocalData() throws {
        try fileUpload.wipeLocalFiles()
        try localStore.deleteAllLocalData()
        workspace.resetLocalState()
        entitlements.setTenant(nil)
        billing.reset()
        clearExportFile()
        exportURL = nil
        reloadLocal()
    }

    private func clearExportFile() {
        if let url = exportURL {
            try? FileManager.default.removeItem(at: url)
        } else {
            let fallback = FileManager.default.temporaryDirectory.appendingPathComponent("account-export.json")
            try? FileManager.default.removeItem(at: fallback)
        }
        exportURL = nil
    }

    func exportAccount() async {
        isExporting = true
        defer { isExporting = false }
        do {
            let json = try await auth.exportAccount()
            let data = try json.encodedData(pretty: true)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("account-export.json")
            try? FileManager.default.removeItem(at: url)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            exportURL = url
            statusMessage = "账号导出已生成，可通过分享按钮保存。"
        } catch {
            statusMessage = "导出失败：\(error.localizedDescription)"
        }
    }

    // MARK: - Workspace

    func switchTenant(_ tenant: MyTenant) async {
        do {
            try workspace.selectTenant(tenant)
            reloadLocal()
            await activateCurrentTenant()
            await syncNow()
        } catch {
            statusMessage = "切换空间失败：\(error.localizedDescription)"
        }
    }

    func createTeam(name: String) async {
        do {
            let created = try await workspace.createTeam(name: name)
            try? workspace.migrateGuestData(to: created.id)
            reloadLocal()
            await activateCurrentTenant()
            await syncNow()
        } catch {
            statusMessage = "创建团队租户失败：\(error.localizedDescription)"
        }
    }

    func refreshMembers() async {
        do {
            try await workspace.refreshMembers()
        } catch {
            statusMessage = "加载成员失败：\(error.localizedDescription)"
        }
    }

    // MARK: - Local items + sync

    func addItem(title: String, content: String) {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            statusMessage = "标题不能为空。"
            return
        }
        do {
            let item = DemoItem(
                title: trimmedTitle,
                content: content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : content
            )
            try repository.insert(item)
            reloadLocal()
            scheduleSync()
        } catch {
            statusMessage = "保存失败：\(error.localizedDescription)"
        }
    }

    func updateItem(_ item: DemoItem, title: String, content: String) {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            statusMessage = "标题不能为空。"
            return
        }
        do {
            try repository.update(item) {
                $0.title = trimmedTitle
                $0.content = content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : content
            }
            reloadLocal()
            scheduleSync()
        } catch {
            statusMessage = "更新失败：\(error.localizedDescription)"
        }
    }

    func deleteItem(_ item: DemoItem) {
        do {
            try repository.delete(item)
            reloadLocal()
            scheduleSync()
        } catch {
            statusMessage = "删除失败：\(error.localizedDescription)"
        }
    }

    private func scheduleSync() {
        guard workspace.currentTenantId != nil, auth.isAuthenticated else { return }
        syncDebounceTask?.cancel()
        syncDebounceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled else { return }
            await self?.syncNow()
        }
    }

    func syncNow() async {
        guard workspace.currentTenantId != nil, auth.isAuthenticated else {
            statusMessage = "当前为游客模式，登录后才会同步。"
            return
        }
        if isSyncing {
            // Never drop a trigger that lands mid-sync: remember it and run one more pass.
            pendingResyncRequested = true
            return
        }
        isSyncing = true
        lastSyncError = nil
        defer { isSyncing = false }

        repeat {
            pendingResyncRequested = false
            guard let tenantId = workspace.currentTenantId, auth.isAuthenticated else { break }
            do {
                let summary = try await syncEngine.sync(tenantId: tenantId)
                syncSummary = summary
                reloadLocal()
                try? await entitlements.refresh(tenantId: tenantId)
                try? await billing.refreshSubscription(tenantId: tenantId)
            } catch {
                lastSyncError = error.localizedDescription
                reloadLocal()
            }
        } while pendingResyncRequested && workspace.currentTenantId != nil && auth.isAuthenticated
    }

    func resolveSyncConflict(_ conflict: SyncConflictSnapshot, resolution: ConflictResolution) async {
        guard let tenantId = workspace.currentTenantId else { return }
        do {
            try localStore.resolveConflict(
                conflictId: conflict.id,
                tenantId: tenantId,
                resolution: resolution
            )
            reloadLocal()
            if resolution == .keepLocal {
                await syncNow()
            }
        } catch {
            statusMessage = "解决冲突失败：\(error.localizedDescription)"
        }
    }

    func dismissSyncConflict(_ conflict: SyncConflictSnapshot) async {
        guard let tenantId = workspace.currentTenantId else { return }
        do {
            try localStore.dismissConflict(conflictId: conflict.id, tenantId: tenantId)
            reloadLocal()
        } catch {
            statusMessage = "忽略冲突失败：\(error.localizedDescription)"
        }
    }

    func retryFailedSync() async {
        guard let tenantId = workspace.currentTenantId else { return }
        do {
            try localStore.retryFailedOperations(tenantId: tenantId)
            reloadLocal()
            await syncNow()
        } catch {
            statusMessage = "重试失败项失败：\(error.localizedDescription)"
        }
    }

    // MARK: - Entitlements / billing

    var hasPremiumThemes: Bool {
        entitlements.hasAccess(to: Self.premiumThemes)
    }

    var currentPlan: String {
        entitlements.plan
    }

    func purchase(productId: String) async throws {
        guard let tenantId = workspace.currentTenantId else {
            throw APIError.unauthorized
        }
        let result = try await billing.purchase(productId: productId, tenantId: tenantId)
        entitlements.update(plan: result.plan)
        try? await entitlements.refresh(tenantId: tenantId)
    }

    func restorePurchases() async throws -> String? {
        guard let tenantId = workspace.currentTenantId else {
            throw APIError.unauthorized
        }
        guard let result = try await billing.restore(tenantId: tenantId) else {
            return nil
        }
        entitlements.update(plan: result.plan)
        try? await entitlements.refresh(tenantId: tenantId)
        if result.restored {
            return "已恢复订阅，当前套餐：\(result.plan)。"
        }
        return "后端未找到可恢复的有效订阅。"
    }

    // MARK: - Files

    func saveLocalPhoto(_ data: Data) {
        do {
            _ = try fileUpload.saveLocalImage(
                data: data,
                tenantId: workspace.currentTenantId,
                purpose: "demo_photo",
                visibility: .private,
                displayName: "演示照片"
            )
            reloadLocal()
            statusMessage = "照片已保存到本地。"
        } catch {
            statusMessage = "保存照片失败：\(error.localizedDescription)"
        }
    }

    func uploadFile(_ record: LocalFileRecord) async {
        guard let tenantId = workspace.currentTenantId else {
            statusMessage = "游客模式仅保存本地，登录后才能上传。"
            return
        }
        isUploading = true
        defer { isUploading = false }
        do {
            let remote = try await fileUpload.upload(record, tenantId: tenantId)
            statusMessage = "上传完成，文件 ID：\(remote.id.uuidString.prefix(8))。"
            reloadLocal()
            try? await entitlements.refresh(tenantId: tenantId)
        } catch {
            statusMessage = "上传失败：\(error.localizedDescription)"
        }
        reloadLocal()
    }

    func deleteLocalFile(_ record: LocalFileRecord) {
        do {
            try fileUpload.deleteLocal(record)
            reloadLocal()
        } catch {
            statusMessage = "删除本地文件失败：\(error.localizedDescription)"
        }
    }

    // MARK: - OCR / AI demo pipeline

    func runAIExtraction(data: Data) async {
        statusMessage = nil
        let result = await aiSession.run(
            imageData: [data],
            tenantId: workspace.currentTenantId
        )
        if let result {
            aiTitle = result["title"]?.stringValue ?? ""
            aiSummary = result["summary"]?.stringValue ?? ""
        } else {
            aiTitle = ""
            aiSummary = ""
            statusMessage = aiSession.errorMessage
        }
    }

    func saveAIResultAsItem() {
        let title = aiTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            statusMessage = "标题不能为空。"
            return
        }
        addItem(title: title, content: aiSummary)
        aiSession.markSaved()
        statusMessage = "AI 提取结果已保存为本地条目。"
    }

    func resetAI() {
        aiSession.reset()
        aiTitle = ""
        aiSummary = ""
    }

    // MARK: - Config helpers

    private static func resolveBaseURL() -> URL {
        let raw = Bundle.main.object(forInfoDictionaryKey: "API_BASE_URL") as? String
            ?? "http://localhost:3000/api/v1"
        return URL(string: raw) ?? URL(string: "http://localhost:3000/api/v1")!
    }

    /// Demo uses placeholder legal URLs from Info.plist; each shipping app must replace them
    /// with its own privacy policy / Terms of Use (EULA) / support pages.
    private static func resolveLegalLinks() -> StarterLegalLinks {
        func url(_ key: String) -> URL? {
            guard let raw = Bundle.main.object(forInfoDictionaryKey: key) as? String,
                  let url = URL(string: raw),
                  StarterLegalLinks.isUsableLink(url)
            else { return nil }
            return url
        }
        return StarterLegalLinks(
            privacyPolicyURL: url("PRIVACY_POLICY_URL"),
            termsOfUseURL: url("TERMS_OF_USE_URL"),
            supportURL: url("SUPPORT_URL")
        )
    }

    private static func resolveClientID() -> String {
        let key = "starter.demo.clientID"
        if let existing = UserDefaults.standard.string(forKey: key), !existing.isEmpty {
            return existing
        }
        let created = UUID().uuidString
        UserDefaults.standard.set(created, forKey: key)
        return created
    }
}