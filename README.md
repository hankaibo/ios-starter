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
| 法律链接配置、付费墙/账户页法律入口、订阅披露与隐私清单骨架 | 正式用户协议/隐私政策/支持页面与文本、隐私标签、ICP 备案、权限说明 |

## 模块

| 模块 | 职责 |
| --- | --- |
| `StarterCore` | `APIClient`（Bearer + 401 单飞刷新重试）、`APIError`（对齐 NestJS 错误信封）、`JSONValue`、`APIRequest`、`KeychainStore`、`StarterConfiguration`（含 `StarterLegalLinks`） |
| `StarterData` | `SyncableModel`、`Repository`、`LocalStore`、SwiftData Schema V1、待同步队列、冲突记录、Guest → 租户一次性迁移、`deleteAllLocalData` |
| `StarterSync` | `/sync/push`、`/sync/changes` Wire DTO、`SyncEngine`（单飞、push→pull、批量 100、游标分页） |
| `StarterAuth` | Apple 登录、会话持久化、`AuthManager`、`AppleSignInCoordinator`、账号导出/注销 |
| `StarterEntitlements` | `PlanLimits`、`TenantUsage`、`FeatureCatalog`、`EntitlementEvaluator`、`EntitlementManager` |
| `StarterBilling` | StoreKit 2 产品加载、购买（`appAccountToken = tenantId`）、恢复、交易监听、后端订阅同步 |
| `StarterFiles` | `FilesAPI`、`FileUploadService`、`LocalFileRecord`（intent → 单次 PUT → complete；失败整文件重试） |
| `StarterOCR` | Vision OCR（中英文、方向、行排序、归一化坐标）、图片预处理 |
| `StarterAI` | `JSONSchema` 校验、`HTTPAIExtractionClient`（可注入 path/body/parser）、`AIExtractionSession` 状态机 |
| `StarterWorkspace` | 租户列表、个人租户幂等开通、创建团队、成员列表、切换租户 |
| `StarterUI` | `StarterSyncStatusView`、`StarterQuotaView`、`StarterAccountSummaryView`、`StarterLegalLinksView`、`PaywallView`（含订阅周期、自动续费说明与法律链接，缺隐私政策/用户协议链接时禁用购买） |

## 目录

```
Package.swift                          # 11 个 library + 5 个 test target，iOS 26 / macOS 26
Packages/<Module>/Sources/<Module>/... # SPM 模块源码
Tests/...                              # 48 个 XCTest 单测
Apps/DemoApp/                          # 可运行示例 App（Xcode 工程 + 源码 + 工程生成脚本）
docs/PRD.md                            # 产品需求与端到端验收清单（PRD）
AGENTS.md                              # AI 辅助开发约定与架构要点
```

产品需求、里程碑与手工端到端验收清单见 [docs/PRD.md](docs/PRD.md)；AI 辅助开发约定见 [AGENTS.md](AGENTS.md)。

## 构建与测试

本机工具链（Xcode 27.3 的嵌套沙箱环境）会在两层沙箱拦截 SwiftPM / 宏插件：外层 `sandbox-exec` 拦截 manifest 编译（`swift test` 需带 SwiftPM 参数 `--disable-sandbox`），内层宏沙箱拦截 `swift-plugin-server` 导致 SwiftData / Observation 宏报 `malformed response`（编译目标需 `-Xfrontend -disable-sandbox`）。因此本机命令两层都关闭：

```bash
cd ~/project/ios-starter

# 编译 SPM 包（macOS 目标）
swift build --disable-sandbox -Xswiftc -Xfrontend -Xswiftc -disable-sandbox

# 运行全部单元测试（48 个）
swift test --disable-sandbox -Xswiftc -Xfrontend -Xswiftc -disable-sandbox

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

### CI

`.github/workflows/ci.yml` 在 GitHub Actions `macos-latest` runner（默认 Xcode，需支持 iOS/macOS 26 与 Swift 6.2+）上自动执行上述 `swift test` 与 `xcodebuild`（push 和 pull request 触发），`DemoApp.xcodeproj` 已入库无需重新生成工程。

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
   - Demo 的 `Info.plist` 为本地联调仅打开了 `NSAllowsLocalNetworking`（不放开任意 HTTP 加载），正式 App 仍应使用 HTTPS。
4. 先启动配套后端 `nest-svelte-starter`（默认端口 3000），并按后端 README 准备数据库与迁移。

### Demo 可验证的闭环

- **游客本地 CRUD**：`条目` Tab 新增/编辑/删除，数据写入 SwiftData，同时生成待同步队列；不登录也可用。
- **Apple 登录 + Guest 迁移**：`账户` Tab → 通过 Apple 登录 → 幂等获取/创建个人租户 → 把游客记录和队列迁移到个人租户 → 自动 push 再 pull；之后本地写入会经 650ms 防抖自动同步，也可手动“立即同步”。
- **同步与冲突**：示例资源 `sample_item` 对应后端同步处理器；Demo 把 `sample_item` 的冲突策略注册为 `.manual`。冲突会在“条目”页顶部的“需要处理”分区展示本地与远端内容摘要，支持“保留本地”（以远端版本为基线重新入队推送）与“采用远端”；本地业务行已不存在的孤儿冲突还可单独“忽略”。服务端明确拒绝（`status: failed`）的变更会被标记为死信（`deadLettered`）并在同一分区提供“重试被拒项”按钮；离线/超时等传输失败只按指数退避自动重试（上限 300s），不会进入死信。
- **订阅**：`账户` Tab → 查看套餐 / 恢复购买。需要 App Store Connect 已配置产品且后端 `/billing/products` 返回映射；模拟器无 StoreKit 配置时产品列表为空属于正常现象。购买会把 StoreKit 2 的 `jwsRepresentation` 提交到 `/tenants/:id/billing/apple/sync`，恢复调用 `/restore`（仅 owner）。
- **文件上传**：`工具` Tab → 选择照片保存到本地 → “上传到云端”走 upload intent → 单次 PUT → complete；失败保留本地文件并显示错误，重试重新创建 intent。**不支持断点续传/分片**；单文件上限 50 MiB，类型限 JPEG/PNG/WebP/HEIC。
- **OCR + AI 提取**：`工具` Tab → 选择照片 → 本地 Vision OCR → `AIExtractionClient` → `JSONSchema` 校验 → 预览编辑 → 保存为本地条目。Demo 当前注入的是本地演示 extractor（`DemoLocalExtractionClient`），不调用真实 AI；接入真实业务时替换为 `HTTPAIExtractionClient`，指向自己后端的业务提取端点，由服务端负责提示词、Schema 和配额。
- **租户切换与成员**：`账户` Tab 列出个人/团队租户，可切换、创建团队、刷新成员；成员邀请与员工账号留在业务 App（如 danna）。
- **账号导出 / 注销**：`账户` Tab → 导出账号数据（生成 `account-export.json` 并 ShareLink）；注销会再次弹出 Sign in with Apple 验证以获取新的 `authorizationCode` 用于后端撤销 Apple token，并调用 `DELETE /users/me`，成功后清空 Keychain、本地库与文件缓存。普通退出默认保留本地数据；另有显式的“退出登录并清除本地数据”。如仍有有效订阅，需先在 App Store 订阅管理中取消。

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
- **登录态与本地数据**：退出登录默认保留本地数据，同时清空当前空间选择并回到游客态：重新登录原账号后旧租户数据仍可查看；登出后在游客态新增的数据会在下次登录时迁移到所选租户。显式清除或注销账号才清空本地库与文件缓存。切换不同 Apple 账号时，旧租户的本地数据不会自动迁移到新账号。
- **持久化配置**：`StarterConfiguration` 保存 API 地址、Keychain service、clientId 与 `legalLinks`；Demo 的 clientId 首次启动生成并写入 `UserDefaults`。

## 法律与合规骨架（App 自行填内容）

脚手架只提供接入点和骨架，**不提供正式法律文本，也不替代法务意见**。具体协议内容、URL、隐私标签与备案由各业务 App 负责：

| 项目 | 脚手架已提供 | 业务 App 必须补齐 |
| --- | --- | --- |
| 隐私政策 / 用户协议 / 支持链接 | `StarterConfiguration.legalLinks`（`privacyPolicyURL` / `termsOfUseURL` / `supportURL`）；Demo 从 `Info.plist` 的 `PRIVACY_POLICY_URL` / `TERMS_OF_USE_URL` / `SUPPORT_URL` 读取；`isUsableLink` 要求链接为 HTTPS、带 host，且 host 不能是 `example.com` / `example.org` / `example.net` 或其子域，否则视为未配置并在付费墙禁用购买 | 正式的 HTTPS 页面与文本；App Store Connect 的隐私政策 URL 与 App 内链接一致 |
| 付费墙披露 | `PaywallView` 展示商品名称、订阅周期、价格、自动续费/取消说明、恢复购买与条款/隐私链接；未同时配置隐私政策与用户协议链接时禁用购买并提示 | 按实际产品确认自动续费文案；自定义 EULA 或使用 Apple 标准 EULA |
| 账户页法律入口 | `StarterLegalLinksView` 展示条款、隐私、支持链接 | 正式 App 必须配置正式链接；Demo 中橙色“未配置”提示仅用于开发期占位 |
| 账号注销 | `AuthManager.deleteAccount(authorizationCode:)`；Demo 注销前重新走 SIWA 获取新的 `authorizationCode` | 后端配置 `APPLE_TEAM_ID` / `APPLE_KEY_ID` / `APPLE_PRIVATE_KEY` 才能撤销 Apple token；提示用户有效订阅需在 App Store 取消 |
| 隐私清单 | `Apps/DemoApp/DemoApp/PrivacyInfo.xcprivacy` 已随 App 打包：`NSPrivacyTracking=false`、`UserDefaults` Required Reason `CA92.1` | 按各 App 实际采集数据补 `NSPrivacyCollectedDataTypes`；若新增 Required Reason API（文件时间戳、磁盘空间、系统启动时间、主动键盘等）补充声明；填写 App Store Connect 隐私问卷 |
| 权限说明 | Demo `Info.plist` 的 `NSPhotoLibraryUsageDescription` 示例 | 相机、麦克风、通知、定位等实际使用权限的 purpose string |
| 中国大陆合规 | 无 | ICP 备案、用户协议/隐私政策、敏感个人信息单独同意等按法务意见落地 |
| 第三方 SDK | 无 | 若接入 SDK，确认其提供 `PrivacyInfo.xcprivacy` 并纳入 Xcode 隐私报告 |

> Demo 的 `PRIVACY_POLICY_URL` 与 `SUPPORT_URL` 是 `example.com` 占位地址，`TERMS_OF_USE_URL` 默认指向 Apple 标准 EULA。由于占位域名会被 `isUsableLink` 判为未配置，**Demo 开箱默认状态下付费墙购买按钮是禁用并提示未配置的**，把 `PRIVACY_POLICY_URL` 替换为正式的 HTTPS 页面后恢复可购买。这些仅用于演示骨架，**正式 App 必须替换为当前 App 自己的页面**。隐私清单当前只声明了脚手架代码中已确认的 `UserDefaults`（`CA92.1`）；随业务代码新增 API 或采集数据时需要同步更新。

## 当前限制

- Demo 的 AI 提取使用本地演示 extractor；真实端点需在业务 App 按 `HTTPAIExtractionClient` 模板接入。
- StoreKit 购买与 Apple 登录无法在自动化单测中真实验证，需在配置好 Team / App Store Connect / StoreKit Configuration 后手工验证。
- 文件上传只支持单次 PUT，无断点续传、无分片、无后台上传队列；后台 URLSession 语义由服务层封装，但当前 Demo 只在前台触发。
- `.manual` 冲突的基础解决 UI 目前在 DemoApp 的 `ItemsTabView` 内（非 `StarterUI` 通用组件），业务 App 可按自身交互定制或抽公共组件复用。
- 默认拉取范围取已注册的 `registeredResources()` 拼接为 `resources` 查询参数（后端契约上限 1000 字符），若未来单 App 注册大量同步资源需关注拼接长度；新模型若在首次同步后才懒注册 `Repository`，对应资源游标 scope 变化会触发一次全量重拉。
- 租户侧 `/usage` 不返回完整 `PlanLimits`（如 storesMax/membersMax），客户端以 usage + FeatureCatalog 为主。
- `Apps/DemoApp/DemoApp/Info.plist` 为本地 HTTP 联调仅打开 `NSAllowsLocalNetworking`；生产 App 必须改为 HTTPS 并移除该例外。
- Demo 的法律链接为占位 URL，隐私清单仅为骨架；正式 App 必须替换链接与法律文本、补全隐私清单与 App Store 隐私问卷，并自行完成 ICP 备案等合规事项。