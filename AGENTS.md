# AGENTS.md — ios-starter 开发约定

面向 AI 编码代理的精简约定。产品与端到端验收见 `docs/PRD.md`，安装/联调说明见 `README.md`；两者与本文件冲突时，以当前代码与 `Package.swift` 为准。

## 仓库形态

- Swift 6（`swift-tools-version: 6.2`，`swiftLanguageModes: [.v6]`），最低 iOS 26 / macOS 26。macOS target 主要用于在 Mac 上直接跑 `swift test`。
- 根 `Package.swift` 管理 11 个 library（`Packages/<Module>/Sources/<Module>/`）与 5 个 test target（`Tests/<Module>Tests/`）。源码不通过文件系统目录隐式发现，新增模块/测试目录必须同步改 `Package.swift`。
- 模块依赖保持单向无环：`StarterCore` 无内部依赖；`Data` / `Entitlements` / `OCR` 依赖 Core；`Sync` / `Auth` / `Files` / `Workspace` 依赖 `Core + Data`；`Billing` 依赖 `Core + Entitlements`；`AI` 依赖 `Core + OCR`；`UI` 依赖上层业务模块。`SyncEngine` 通过 `SyncLocalStoring` 协议访问本地存储，不直接调用 SwiftData 上下文。
- 本仓库**只提供通用平台能力**，具体业务模型、AI 业务端点、成员邀请流程、正式法律文本留在各业务 App。后端为独立仓库 `nest-svelte-starter`（默认端口 3000，`API_BASE_URL` 指向 `http://localhost:3000/api/v1`）。

## 常用命令（本机嵌套沙箱环境需绕过 macro sandbox）

- 构建 SPM 包：`swift build --disable-sandbox -Xswiftc -Xfrontend -Xswiftc -disable-sandbox`
- 运行全部单测（当前 48 个 XCTest）：`swift test --disable-sandbox -Xswiftc -Xfrontend -Xswiftc -disable-sandbox`（`--disable-sandbox` 关闭 SwiftPM 对 manifest/插件的沙箱，`-Xfrontend -disable-sandbox` 关闭编译目标内宏插件沙箱；只写 `-Xswiftc` 参数会在本机嵌套沙箱报 manifest 编译 `sandbox-exec: Operation not permitted`）
- DemoApp 模拟器构建（不启动模拟器）：

  ```bash
  xcodebuild -project Apps/DemoApp/DemoApp.xcodeproj \
    -scheme DemoApp -configuration Debug \
    -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath /tmp/ios-starter-derived-data \
    CODE_SIGNING_ALLOWED=NO \
    OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -disable-sandbox' \
    build
  ```

- `xcodebuild` 的 `OTHER_SWIFT_FLAGS` 不会继承给本地 SPM package target，命令行编译 SPM 依赖时需显式传 `-disable-sandbox`。
- 若宿主进程本身运行在 macOS App Sandbox 内（如部分 Agent 客户端），子进程无法嵌套调用 `sandbox-exec`/`sandbox_apply`，`xcodebuild` 会在 Resolve Package Graph 报 `Operation not permitted`；普通终端与 GitHub Actions runner 无此限制。在本机受限宿主内验证可临时执行 `defaults write com.apple.dt.Xcode IDEPackageSupportDisableManifestSandbox -bool YES`，跑完后立即 `defaults delete com.apple.dt.Xcode IDEPackageSupportDisableManifestSandbox`。

## DemoApp Xcode 工程维护规则（易踩坑）

- `Apps/DemoApp/DemoApp.xcodeproj` **已提交到 git**，`Apps/DemoApp/generate_project.rb` 每次运行会 `rm_rf` 并完全重建工程文件。
- 在 `Apps/DemoApp/DemoApp/` **顶层**新增 `.swift` 文件后，需执行 `ruby Apps/DemoApp/generate_project.rb`（需 `xcodeproj` gem）同步 `project.pbxproj`，或手动在 Xcode 加入工程；若运行脚本重建，Xcode 内手工改过的 build settings 会丢失（持久修改请直接改 `generate_project.rb`）。
- 脚本只用 `Dir.children` 扫描 `Apps/DemoApp/DemoApp/` 顶层 `.swift` 文件，**不会递归子目录**：若要把 Demo 文件放进子目录，先改脚本支持递归或收集子目录，再重生成工程。
- 资源引用固定包含 `Info.plist`、`DemoApp.entitlements`、`PrivacyInfo.xcprivacy`；修改 bundle ID、entitlements、构建 flag 时同步更新脚本与工程。

## 本地数据、同步与冲突的不变量（改动前必读）

1. **写入入口**：业务写入统一走 `Repository<Model>`（或 `LocalStore.insert/update/delete`），与 `PendingOperation` 同一 `ModelContext` 保存。`Repository.init` 会调 `store.register(Model.self)` 注册同步资源；懒创建新模型 `Repository` 会改变 `registeredResources()`。
2. **幂等键冻结与合并**：仅当队尾 pending 满足 `attempts == 0 && lastAttemptAt == nil` 时，`enqueue` 才合并新编辑；发送前 `markMutationAttempted` 写入 `lastAttemptAt` 冻结 `idempotencyKey`。已发送过的操作永远不复用旧幂等键改 payload，后续新编辑生成新 key。`applyApplied` 会把同记录后续 pending 的 `baseVersion` 重定基到服务端确认的版本。
3. **死信 vs 传输退避**：
   - 网络错误/超时/5xx（`api.push` 抛错）与服务端漏返回结果：`markMutationFailed(..., deadLettered: false)`，只递增 `attempts` 更新 `lastAttemptAt`，退避为 `min(300, 2^min(max(attempts,1),9))` 秒，**永不自动死信**。
   - 服务端单条返回 `status: .failed`（如幂等冲突、参数校验失败、DB 约束拒绝）：`markMutationFailed(..., deadLettered: true)`，置 `deadLettered = true`，自动同步永久跳过（计入 `summary.deferred`），直到用户调用 `retryFailedOperations(tenantId:)` 显式重置。`retryFailedOperations` 只重置死信项，不清普通传输退避项。
4. **队列调度**：`SyncEngine` 用 `queueSequence` 水位线区分“本轮开始前已排队的同参请求（并入本轮结果）”与“本轮运行中到达的请求（另跑尾随 pass）”，修改调度时不要退回到“直接把运行中到达的同参请求并入已开始 pass 结果”。DemoApp 层 `syncNow()` 用 `pendingResyncRequested` 保证运行中到达的触发不丢失；新 pull 页游标只在 `applyRemoteChanges` 成功后写回。
5. **Pull 资源过滤与游标**：未显式传 `resources` 时默认拉 `registeredResources()`；游标 scope 为 `tenant-<uuid>#resources=<排序拼接>`。后端 `resources` 查询参数上限 1000 字符；新增未知资源在 `applyRemoteChanges` 里跳过而不抛错，防止老客户端游标卡死。不要把带 `resources` 过滤的游标与全量游标混用。
6. **冲突策略与解决**：
   - 默认策略 `.manual`（Demo 的 `sample_item` 也显式配 `.manual`）。push 冲突或 pull 遇到本地 pending/已冲突的行时，行置为 `.conflict` 并写/刷新 `SyncConflictRecord`；后续远端变更只更新冲突快照，不覆盖本地行。
   - 解决必须走 `localStore.resolveConflict(..., .keepLocal | .acceptRemote)`：`keepLocal` 以 `conflict.remoteVersion` 为 `baseVersion` 重入队，`acceptRemote` 应用远端快照或删除本地行并移除 pending。`resolve` 返回 `false`（本地目标 model 不存在）时抛 `conflictTargetMissing`，**不会**误标 `resolvedAt`。
   - `dismissConflict` 仅允许用于孤儿冲突（`isOrphan == true`，本地业务行不存在），否则抛 `conflictTargetExists`，防止把正常冲突置为已解决却留下 `model.syncState == .conflict` 的静默挂起行。

## Schema 与本地迁移

- 当前只有一个 `StarterDataSchemaV1`（`versionIdentifier 1.0.0`），内含当前的模型类；`StarterMigrationPlan` 只列 `[StarterDataSchemaV1.self]` 且 `stages: []`。DemoApp `makeContainer` 默认 `migrationPlan: nil`，走 Core Data 自动轻量迁移（传 `StarterMigrationPlan` 也已验证可对旧磁盘库走轻量迁移）。
- **严禁**为了升 V2 而复用同一批 `@Model` 类再包一个 `VersionedSchema`：Core Data 校验和相同会抛 ObjC 异常 `NSInvalidArgumentException: Duplicate version checksums detected.`（Swift `do/catch` 捕获不到，直接闪退）。
- 新增可选/带默认值字段可直接改模型走自动轻量迁移；若未来确需破坏性多版本迁移，每个 `VersionedSchema` 必须定义各自嵌套的快照 `@Model` 类（不同命名空间、独立 checksum），并用“旧模型写真实磁盘 SQLite → 新 migrationPlan 打开读回”的测试验证，不能只测 `inMemory: true` 空库。

## 合规、鉴权与配置约定

- 法律链接可用性统一走 `StarterConfiguration.isUsableLink`：必须 HTTPS、带 host，且不能是 `example.com` / `example.org` / `example.net`（含子域）。`PaywallView` 在隐私政策或用户协议链接不可用时禁用购买；Demo 默认 `PRIVACY_POLICY_URL` 为 `example.com` 占位，所以开箱购买禁用属预期行为。
- ATS：`Apps/DemoApp/DemoApp/Info.plist` 只允许 `NSAllowsLocalNetworking` 用于本机 HTTP 联调，不开 `NSAllowsArbitraryLoads`；正式 App 必须改 HTTPS。
- 账号注销前 Demo 重新走 SIWA 获取新 `authorizationCode`；`AuthManager.deleteAccount` 本地清理与退登用 `defer` 保证；普通退出（保留本地数据）会调 `workspace.clearSelection()` 避免新游客数据继承旧租户 id。
- 不要把密钥、Apple 私钥、正式用户 token 提交进仓库。修改行为时同步更新 `README.md`、`docs/PRD.md` 与本文件，并补充/更新对应单测。
