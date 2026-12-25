# ios-starter

面向 iOS 26 的 Local First 通用 App Starter Kit：Swift 6 + SwiftUI + SwiftData + StoreKit 2，全部以 SPM 模块交付，并附带一个可运行的 `DemoApp`。

- 最低系统：**iOS 26**（macOS 26 用于本机跑单测）
- 工具链：Swift 6 / Xcode 27.3 验证通过
- 仓库：`https://github.com/hankaibo/ios-starter.git`
- 配套后端：`nest-svelte-starter`（通用平台能力），业务接口留在各 App 自己的后端；设计规格见后端仓库 `docs/superpowers/specs/2026-12-25-ios-client-design.md`

## 边界

脚手架只提供公共平台能力，不承载业务：

| 属于脚手架 | 属于业务 App（myhospital / 天使排班 / danna） |
| --- | --- |
| 租户 / 成员 / 角色模型、个人租户、租户切换 | 成员邀请、员工账号、门店/医生/患者等领域模型 |
| Sign in with Apple 会话、Keychain、401 自动刷新重试 | 业务页面、专属主题、业务提示词与提取 Schema |
| SwiftData 本地库、待同步队列、通用同步引擎、冲突策略 | 业务 `SyncableModel` 与 `SyncResourceHandler` 注册 |
| 权益查询、`FeatureCatalog`、配额展示 | 各 App 的 plan 与功能映射、后端配额强校验 |
| StoreKit 2 购买/恢复与 JWS 上报 | App Store Connect 产品、付费墙文案与营销策略 |
| 文件直传（单次 PUT，不支持断点续传）与本地缓存 | 文件用途、相册/相机业务交互 |
| Vision OCR、AI 提取协议与 Schema 校验管线 | 业务提取端点（路径、请求体、响应） |
| 账号数据导出、账号注销、通用 UI 组件 | 业务数据导出贡献者（后端已扩展） |

## 模块

| 模块 | 职责 |
| --- | --- |
| `StarterCore` | `APIClient`（Bearer + 401 单飞刷新重试）、`APIError`（对齐 NestJS 错误信封）、`JSONValue`、`APIRequest`、`KeychainStore`、`API_BASE_URL` 配置 |
| `StarterData` | `SyncableModel`、`Repository`、`LocalStore`、SwiftData Schema V1、待同步队列、冲突记录、Guest → 租户一次性迁移、`deleteAllLocalData` |
| `StarterSync` | `/sync/push`、`/sync/changes` Wire DTO、`SyncEngine`（单飞、push→pull、批量 100、游标分页） |
| `StarterAuth` | Apple 登录、会话持久化、`AuthManager`、`AppleSignInCoordinator`、账号导出/注销 |
| `StarterEntitlements` | `PlanLimits`、`TenantUsage`、`FeatureCatalog`、`EntitlementEvaluator`、`EntitlementManager` |
| `StarterBilling` | StoreKit 2 产品加载、购买（`appAccountToken = tenantId`）、恢复、交易监听、后端订阅同步 |
| `StarterFiles` | `FilesAPI`、`FileUploadService`、`LocalFileRecord`（intent → 单次 PUT → complete；失败整文件重试） |
| `StarterOCR` | Vision OCR（中英文、方向、行排序、归一化坐标）、图片预处理 |
| `StarterAI` | `JSONSchema` 校验、`HTTPAIExtractionClient`（可注入 path/body/parser）、`AIExtractionSession` 状态机 |
| `StarterWorkspace` | 租户列表、个人租户幂等开通、创建团队、成员列表、切换租户 |
| `StarterUI` | `StarterSyncStatusView`、`StarterQuotaView`、`StarterAccountSummaryView`、`PaywallView` 等通用视图 |

## 目录

```
Package.swift                  # 11 个 library + 5 个 test target，iOS 26 / macOS 26
Packages/<Module>/...          # SPM 模块源码
Tests/...                      # 24 个 XCTest 单测
Apps/DemoApp/                  # 可运行示例 App（Xcode 工程 + 源码 + 工程生成脚本）
```

## 构建与测试

本机工具链（Xcode 27.3 的嵌套沙箱环境）会拦截 `swift-plugin-server`，导致 SwiftData / Observation 宏报 `malformed response`。因此本机命令统一带 `-disable-sandbox`：

```bash
cd ~/project/ios-starter

# 编译 SPM 包（macOS 目标）
swift build -Xswiftc -Xfrontend -Xswiftc -disable-sandbox

# 运行全部单元测试（24 个）
swift test -Xswiftc -Xfrontend -Xswiftc -disable-sandbox

# 编译 DemoApp（iOS Simulator；generic 目标不启动模拟器）
xcodebuild -project Apps/DemoApp/DemoApp.xcodeproj \
  -scheme DemoApp -configuration Debug \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath /tmp/ios-starter-derived-data \
  CODE_SIGNING_ALLOWED=NO \
  OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -disable-sandbox' \
  build
```

> `OTHER_SWIFT_FLAGS` 只影响本地命令行构建；`DemoApp` 工程自身的 target 已写入 `-Xfrontend -disable-sandbox`，但 SPM 包 target 不继承 App target 的 `OTHER_SWIFT_FLAGS`，所以 `xcodebuild` 需要从命令行再传一次。普通 Mac 的 Xcode 通常不需要该参数。

重新生成 Xcode 工程（本机已装 `xcodeproj` gem）：

```bash
ruby Apps/DemoApp/generate_project.rb
```

## 运行 DemoApp

1. 打开 `Apps/DemoApp/DemoApp.xcodeproj`，选择 `DemoApp` scheme。
2. 真机运行需要在 Signing & Capabilities 选择自己的 Team，并把 Bundle ID `com.ios-starter.demo` 换成自己的；同时为 App ID 打开 Sign in with Apple 能力（工程已包含 `DemoApp.entitlements`）。
3. 修改后端地址：编辑 `Apps/DemoApp/DemoApp/Info.plist` 的 `API_BASE_URL`：
   - 模拟器访问本机后端：`http://localhost:3000/api/v1`
   - 真机访问局域网 Mac：`http://<Mac-IP>:3000/api/v1`
   - 生产：`https://<your-api-domain>/api/v1`
   - Demo 的 `Info.plist` 为本地联调打开了 `NSAllowsArbitraryLoads`，正式 App 请删除并改用 HTTPS。
4. 先启动配套后端 `nest-svelte-starter`（默认端口 3000），并按后端 README 准备数据库与迁移。

### Demo 可验证的闭环

- **游客本地 CRUD**：`条目` Tab 新增/编辑/删除，数据写入 SwiftData，同时生成待同步队列；不登录也可用。
- **Apple 登录 + Guest 迁移**：`账户` Tab → 通过 Apple 登录 → 幂等获取/创建个人租户 → 把游客记录和队列迁移到个人租户 → 自动 push 再 pull；之后本地写入会经 650ms 防抖自动同步，也可手动“立即同步”。
- **同步与冲突**：示例资源 `sample_item` 对应后端同步处理器；Demo 把 `sample_item` 的冲突策略注册为 `.manual`，冲突会落到 `SyncConflictRecord`（供 UI 展示，当前 Demo 仅记录，未做冲突解决页）。
- **订阅**：`账户` Tab → 查看套餐 / 恢复购买。需要 App Store Connect 已配置产品且后端 `/billing/products` 返回映射；模拟器无 StoreKit 配置时产品列表为空属于正常现象。购买会把 StoreKit 2 的 `jwsRepresentation` 提交到 `/tenants/:id/billing/apple/sync`，恢复调用 `/restore`（仅 owner）。
- **文件上传**：`工具` Tab → 选择照片保存到本地 → “上传到云端”走 upload intent → 单次 PUT → complete；失败保留本地文件并显示错误，重试重新创建 intent。**不支持断点续传/分片**；单文件上限 50 MiB，类型限 JPEG/PNG/WebP/HEIC。
- **OCR + AI 提取**：`工具` Tab → 选择照片 → 本地 Vision OCR → `AIExtractionClient` → `JSONSchema` 校验 → 预览编辑 → 保存为本地条目。Demo 当前注入的是本地演示 extractor（`DemoLocalExtractionClient`），不调用真实 AI；接入真实业务时替换为 `HTTPAIExtractionClient`，指向自己后端的业务提取端点，由服务端负责提示词、Schema 和配额。
- **租户切换与成员**：`账户` Tab 列出个人/团队租户，可切换、创建团队、刷新成员；成员邀请与员工账号留在业务 App（如 danna）。
- **账号导出 / 注销**：`账户` Tab → 导出账号数据（生成 `account-export.json` 并 ShareLink）；注销调用 `DELETE /users/me`，成功后清空 Keychain、本地库与文件缓存。普通退出默认保留本地数据；另有显式的“退出登录并清除本地数据”。

## 对接的后端接口

Demo 直接对齐 `nest-svelte-starter` 现有通用接口：

| 能力 | 接口 |
| --- | --- |
| Apple 登录与会话 | `POST /tenant/auth/apple`、`POST /tenant/auth/token/refresh`、`POST /tenant/auth/token/revoke`、`GET /tenant/auth/me` |
| 租户与成员 | `GET /tenants`、`POST /tenants/personal`、`POST /tenants`、`PATCH /tenants/:id`、`GET/PATCH/DELETE /tenants/:id/members...` |
| 同步 | `POST /tenants/:id/sync/push`、`GET /tenants/:id/sync/changes` |
| 用量与权益 | `GET /tenants/:id/usage`（客户端主要依赖 usage + 本地 `FeatureCatalog` 判断布尔能力） |
| 订阅 | `GET /billing/products`、`GET /tenants/:id/billing/subscription`、`POST /tenants/:id/billing/apple/sync`、`POST /tenants/:id/billing/apple/restore` |
| 文件 | `POST /tenants/:id/files/upload-intents`、`POST /tenants/:id/files/upload-intents/:intentId/complete`、`GET /tenants/:id/files`、`GET /tenants/:id/files/:id/url`、`DELETE /tenants/:id/files/:id` |
| 账号 | `GET /users/me/export`、`DELETE /users/me` |

## 关键约定

- **布尔权益**：`FeatureCatalog` 在客户端注册（如 `premiumThemes -> ["pro","max"]`），`EntitlementEvaluator` 根据后端返回的 plan / usage 判断；纯展示能力仅用于 UI 门控，存储、AI 等资源边界仍由后端强校验。
- **AI 提取**：`StarterAI` 提供协议、Schema 校验和会话状态机，不内置通用“客户端传任意 Schema”的端点；每个 App 后端提供自己的业务提取接口，客户端用 `HTTPAIExtractionClient` 注入 path/body/parser。
- **同步模型**：业务模型实现 `SyncableModel`（`init()`、`syncResource`、`encodeSyncPayload`、`applySyncPayload`），并在 `onModuleInit` 等价时机通过 `Repository` / `LocalStore` 注册 resource；本地写入与 `PendingOperation` 在同一 `ModelContext` 保存。
- **登录态与本地数据**：退出登录默认保留本地数据（仍可查看）；显式清除或注销账号才清空本地库与文件缓存。切换不同 Apple 账号时，旧租户的本地数据不会自动迁移到新账号。
- **持久化配置**：`StarterConfiguration` 保存 API 地址、Keychain service 与 clientId；Demo 的 clientId 首次启动生成并写入 `UserDefaults`。

## 当前限制

- Demo 的 AI 提取使用本地演示 extractor；真实端点需在业务 App 按 `HTTPAIExtractionClient` 模板接入。
- StoreKit 购买与 Apple 登录无法在自动化单测中真实验证，需在配置好 Team / App Store Connect / StoreKit Configuration 后手工验证。
- 文件上传只支持单次 PUT，无断点续传、无分片、无后台上传队列；后台 URLSession 语义由服务层封装，但当前 Demo 只在前台触发。
- 冲突策略为 `.manual` 时只记录 `SyncConflictRecord`，Demo 未提供冲突解决 UI。
- 租户侧 `/usage` 不返回完整 `PlanLimits`（如 storesMax/membersMax），客户端以 usage + FeatureCatalog 为主。
- `Apps/DemoApp/Info.plist` 为本地 HTTP 联调打开了 ATS 例外；生产 App 必须改为 HTTPS 并移除。