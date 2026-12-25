# iOS Starter Kit 产品需求文档（PRD）

| 项目 | 内容 |
| --- | --- |
| 文档版本 | v1.1 |
| 日期 | 2026-12-25 |
| 状态 | 初稿 · MVP 与合规骨架已交付，待真实环境端到端验收 |
| 产品名称 | ios-starter（iOS 通用 App Starter Kit） |
| 代码仓库 | `https://github.com/hankaibo/ios-starter.git`（`main` 分支） |
| 配套后端 | `nest-svelte-starter`（`main` 分支，含 iOS 客户端补充规格） |
| 技术规格 | `nest-svelte-starter/docs/superpowers/specs/2026-12-25-ios-client-design.md` |
| 使用说明 | `ios-starter/README.md` |

---

## 1. 背景与当前情况说明

### 1.1 为什么做这个项目

团队有 3 个 iOS 产品需要推进：**danna**（门店进销存与采购单解析）、**myhospital**（医疗资料与生病周期管理）、**天使排班**（排班）。三者在登录、租户、订阅、文件上传、OCR、AI 结构化提取、账号注销等“平台公共能力”上高度重复。

此前不同 AI / 不同轮次实现的后端方案不统一，维护成本高。后端已将公共能力收敛到 `nest-svelte-starter`（NestJS 12 + PostgreSQL：多租户、同步、订阅、文件、AI 网关、导出、注销）。本项目的目标是在 **iOS 端**提供一套与后端契约对齐、可组合、Local First 的通用脚手架，让三个 App 只写业务，不再各自重复造基础设施。

### 1.2 当前进展（截至 2026-12-25）

**一句话结论：MVP 代码骨架、11 个 SPM 模块、可运行 DemoApp 工程、48 个单元测试与 App Store 合规接入骨架已经完成并通过本机编译/测试；正式法律文本、真实 Apple 登录、StoreKit 购买、设备端上传、后端联调等端到端验收尚未进行。**

| 阶段 | 内容 | 状态 |
| --- | --- | --- |
| 需求与决策 | 确认最低 iOS 26、独立仓库、不做断点续传、成员邀请留在 danna、各 App 独立后台、AI 提取走各 App 业务端点、客户端 `FeatureCatalog` | 已完成（已写入技术规格） |
| 仓库与骨架 | `ios-starter` 独立仓库、根 `Package.swift`、11 个 library target + 5 个 test target | 已完成 |
| 通用模块 | Core / Data / Sync / Auth / Entitlements / Billing / Files / OCR / AI / Workspace / UI | 已实现，macOS 与 iOS Simulator 编译通过 |
| DemoApp | 依赖全部模块的 SwiftUI 示例 App（条目 / 账户 / 工具三个 Tab） | 已实现并编译通过；**尚未在模拟器或真机上启动点按验证** |
| 自动化测试 | 48 个 XCTest：Core 9、Data 19、Sync 10、Entitlements 4、AI 6 | 全部通过 |
| 合规接入骨架 | 法律链接配置、付费墙/账户页法律入口、订阅披露、隐私清单 `PrivacyInfo.xcprivacy`、注销重授权 | 骨架已实现并编译验证；Demo 使用占位 URL，正式文本/URL/隐私标签/备案由各 App 补齐 |
| 端到端联调 | 与 `nest-svelte-starter` 的登录、同步、订阅、上传等真实交互 | **未开始** |
| 业务 App 接入 | myhospital / 天使排班 / danna 接入脚手架 | **未开始** |

### 1.3 本次已交付内容

> 具体提交与推送状态以 `git log` / GitHub 远端为准，本节只记录能力交付口径，不钉死 commit hash。

- **iOS 仓库**：
  - MVP 基础骨架：`Package.swift` 11 个 SPM 模块（Swift 6，最低 iOS 26 / macOS 26）、5 个测试目标、DemoApp 工程（`DemoApp.xcodeproj`、SwiftUI 源码、`Info.plist`、entitlements、工程生成脚本 `generate_project.rb`）、`README.md`、`AGENTS.md`、CI workflow 与 `.gitignore`。
  - 合规与同步加固：`StarterLegalLinks` 配置与占位域名拦截、`PaywallView` 订阅披露与法律链接校验、`StarterLegalLinksView`、`PrivacyInfo.xcprivacy`、Demo 注销前重新 SIWA 获取 `authorizationCode`；同步侧完成尾随 pass、传输退避与死信解耦、`.manual` 冲突基础解决 UI 与死信重试入口，单测共 48 个。
- **后端仓库**：包含 iOS 客户端补充规格文档 `docs/superpowers/specs/2026-12-25-ios-client-design.md`，以及通用同步逐条事务/`failed` 隔离、AI 预占对账、非阻塞 Apple 撤回与异步重试等配套实现。

### 1.4 已验证与未验证（避免误解）

| 能力 | 已验证 | 尚未验证 |
| --- | --- | --- |
| SPM 模块编译 | `swift build`（带本机沙箱绕过参数）通过 | — |
| 单元测试 | `swift test` 48 个全过（含 `StarterLegalLinks` 校验、冲突解决与评审回归用例） | 无 StarterFiles / StarterAuth / StarterBilling / StarterWorkspace / StarterOCR / StarterUI 的独立单测 |
| DemoApp 编译 | `xcodebuild` 针对 generic iOS Simulator 构建成功；`PrivacyInfo.xcprivacy` 已确认打入 `.app` | 模拟器/真机安装启动与界面交互 |
| 合规骨架 | 法律链接缺失时禁用购买、订阅周期/续费说明/条款入口、账户页法律入口、注销重授权代码与隐私清单均编译通过 | 正式法律文本与 URL、App Store Connect 隐私问卷、真实审核结果、ICP 备案 |
| Apple 登录 | 代码与 Apple 授权协调器编译通过 | 真实 Apple Team、App ID 能力、identityToken 换 token 全链路 |
| 同步 | 引擎单测（push applied / conflict / 失败回写）与 SwiftData 本地队列单测通过 | 与真实后端 `/sync/push`、`/sync/changes` 的双设备联调 |
| 订阅 | 购买/恢复/JWS 上报代码编译通过 | App Store Connect 产品、StoreKit Testing、后端 plan 同步 |
| 文件直传 | 代码与 DemoApp 编译通过 | 真实后端 intent → PUT → complete → 配额扣减 |
| OCR / AI | 本地 OCR 封装、Schema 校验与提取状态机单测通过 | 真实图片 OCR 精度、真实业务 AI 端点 |
| 账号导出 / 注销 | 代码编译通过 | 真实后端导出文件下载与注销后清理 |

---

## 2. 产品目标与成功标准

### 2.1 产品目标

1. **一套 iOS 基础设施，三个 App 复用**：新 App 接入时不再重复实现登录、租户、同步、订阅、文件、OCR/AI 管线。
2. **Local First**：游客可离线使用本地数据；登录后把游客数据迁移到个人租户，再与服务端同步。
3. **契约对齐后端**：模块 DTO 与 `nest-svelte-starter` 现有 `/api/v1` 契约一致，避免客户端自造协议。
4. **业务留在业务 App**：脚手架不掺入门店、患者、医生、员工等业务概念；AI 提示词与 Schema 留在各 App 后端。
5. **可验证**：至少能用 DemoApp 跑通“游客本地 CRUD → Apple 登录 → 个人租户 → 同步 → 订阅 → 上传 → OCR/AI → 注销”的完整演示。

### 2.2 非目标（本阶段明确不做）

- 不兼容 iOS 26 以下系统。
- 不支持断点续传、分片上传、后台断点恢复。
- 不提供成员邀请流程、员工用户名/密码登录、门店授权规则（留在 danna）。
- 不把三个 App 合并进一个“单后台多 App”平台；每个 App 使用自己的后端与 `API_BASE_URL`。
- 不在脚手架后端新增“客户端传任意 JSON Schema”的通用 AI 提取接口。
- 不在后端新增通用布尔权益字段或按租户功能热开关。
- 不提供正式的用户协议/隐私政策/支持页面文本，也不代办 ICP 备案或出具法律意见；脚手架只提供接入骨架，文本、URL、隐私标签与备案由各业务 App 自行负责。
- 不做跨 App 共享的云端数据模型，也不做 Web 端业务页面。

### 2.3 成功标准

| 维度 | 成功标准 |
| --- | --- |
| 复用性 | 新业务 App 接入通用模块时，只需实现自己的 `SyncableModel`、后端业务端点适配器与 FeatureCatalog，不修改 Starter 模块 |
| 可用性 | 无网络时可以完成本地新增/编辑/删除；登录后能完成一次无重复数据的 push + pull |
| 一致性 | 客户端错误映射、配额错误、订阅上报、文件直传流程与后端契约一致 |
| 可交付 | `swift test` 通过；DemoApp 在模拟器/真机可运行；首个业务 App 完成端到端联调 |
| 安全性 | token 仅存 Keychain；服务端仍是配额与资源权限的最终边界；生产环境移除 ATS 例外与调试开关 |

---

## 3. 用户与典型场景

### 3.1 用户角色

- **业务 App 开发者（核心用户）**：从 DemoApp 复制集成方式，组合模块，实现业务模型和页面。
- **业务 App 终端用户（间接受益）**：用 Apple 登录、跨设备同步、购买订阅、上传资料、拍照 OCR/AI 提取。
- **后端 / 平台维护者**：维护 `nest-svelte-starter` 通用接口与各 App 业务端点，确认客户端不绕过配额与权限。

### 3.2 典型场景

1. **游客试用**：未登录直接记录内容；断网仍可编辑；杀进程后数据保留。
2. **首次登录**：Sign in with Apple → 后端换 token → 幂等开通个人租户 → 游客记录迁移 → 先 push 再 pull。
3. **多设备/多租户**：同一账号另一台设备拉到相同数据；danna 用户切换个人租户与团队租户。
4. **订阅与降级**：owner 购买年付/月付 → 后端按 Apple JWS 更新 plan → 客户端解锁展示能力与配额；到期降级不删除数据。
5. **资料上传**：选照片 → 保存本地 → 创建 upload intent → 单次 PUT → complete 入账；失败重试重新创建 intent。
6. **资料识别**：选照片 → 本地 OCR → 调用业务 AI 端点 → Schema 校验 → 预览编辑 → 保存本地。
7. **退出与注销**：普通退出保留本地数据；显式清除才删本地库；注销账号前重新通过 Apple 验证以撤销 SIWA 授权，随后清空 Keychain、本地库、文件缓存与后端数据；如有有效订阅，提示用户先到 App Store 订阅管理中取消。
8. **合规入口**：账户页可查看当前 App 的隐私政策、用户协议与支持链接；付费墙展示商品名称、订阅周期、价格、自动续费/取消说明，并在缺少隐私政策或用户协议链接时禁用购买。

---

## 4. 范围与边界

### 4.1 脚手架 vs 业务 App

| 能力 | 脚手架提供 | 业务 App 负责 |
| --- | --- | --- |
| 认证与租户 | Sign in with Apple、Keychain 会话、401 刷新、租户列表/切换、个人租户幂等开通、成员只读与角色判断 | 成员邀请、员工账号、门店授权、登录页业务引导 |
| 本地与同步 | `SyncableModel`、`Repository`、SwiftData 容器、待同步队列、`SyncEngine`、冲突策略框架、Guest 迁移、Demo 内基础冲突解决 UI 参考 | 业务模型、payload 编解码、业务交互层冲突 UI（可直接参考或定制 Demo 实现）、业务同步资源注册 |
| 权益 | `PlanLimits`、`TenantUsage`、`FeatureCatalog`、`EntitlementEvaluator`、用量展示 | FeatureID 与 plan 映射、付费墙文案、服务端强校验 |
| 订阅 | StoreKit 2 产品加载、购买、恢复、交易监听、JWS 上报 | App Store Connect 产品、`/billing/products` 配置、营销策略 |
| 文件 | 本地缓存、intent 创建、单次 PUT、complete、列表/删除/签名 URL | 文件用途、相册/相机业务交互、业务文件展示 |
| OCR / AI | Vision OCR、可注入的 `HTTPAIExtractionClient`、JSONSchema 校验、提取状态机 | 业务提取端点、提示词、业务 Schema、业务 DTO |
| 账号 | 导出账号 JSON、注销接口调用与本地清理、注销前重新 SIWA 获取 `authorizationCode` 的示例 | 后端导出贡献者、业务数据合规策略、Apple token 撤销所需的后端密钥配置 |
| 法律与合规 | `StarterLegalLinks` 配置、付费墙/账户页法律入口与订阅披露、`PrivacyInfo.xcprivacy` 骨架 | 正式用户协议/隐私政策/支持页面与文本、隐私标签与 App Store 隐私问卷、权限用途说明、ICP 备案、第三方 SDK 隐私清单 |
| UI | 同步状态、配额、账户摘要、Paywall 通用视图 | 全部业务页面与品牌视觉 |
| 后端 | 通用平台接口（已在 `nest-svelte-starter`） | 每个 App 独立后台、业务控制器与业务表 |

### 4.2 已锁定决策

| 决策 | 结论 | 原因 |
| --- | --- | --- |
| 最低系统 | iOS 26 | 无历史包袱，可直接使用 Swift 6、SwiftData、Observation、StoreKit 2、新 SDK |
| 仓库形态 | 独立 `ios-starter` | 与 NestJS 后端解耦，三个 App 作为 SPM 依赖复用 |
| 文件上传 | 单次 PUT，不支持断点续传 | 单文件 ≤50 MiB，intent 10 分钟有效；失败重开 intent 整文件重传，复杂度低 |
| 成员邀请 | 留在 danna 业务层 | 脚手架只保留通用租户/成员只读与角色判断 |
| 部署形态 | 每个 App 独立后台 | 不引入 App/Product 多租户维度，配置 `API_BASE_URL` 即可指向各自后端 |
| AI 提取 | 各 App 后端业务端点 + 客户端薄适配器 | 提示词、Schema、业务校验与配额记账都留在服务端 |
| 布尔权益 | 客户端 `FeatureCatalog` + 后端 plan/limits | 不新增通用后端字段；展示能力仅做 UI 门控，资源类权益由后端强校验 |
| 冲突策略 | 按资源注册，默认 `.manual` | 不统一 Last-Write-Wins；进销存/医疗类数据由业务决定合并或人工处理 |
| 法律文本与合规 | 脚手架提供链接配置、UI 入口、订阅披露与隐私清单骨架；正式文本与 URL 由各 App 提供 | 各 App 主体、业务内容与法域不同，不能共用一套法律文本；脚手架不替代法务意见 |

---

## 5. 功能需求

优先级：P0 为 MVP 必须；P1 为首轮业务接入应补；P2 为后续按需。

| 编号 | 需求 | 优先级 | 当前状态 | 备注 |
| --- | --- | --- | --- | --- |
| FR-01 | 以 SPM 交付 11 个模块，依赖单向无循环，App 可按需引入 | P0 | 已实现 | `Package.swift` + `Packages/Starter*` |
| FR-02 | 统一 `APIClient`：Bearer 注入、401 单飞刷新并重试一次、NestJS 错误信封映射（含 403/413 `QUOTA_EXCEEDED`、409、422） | P0 | 已实现并单测 | `StarterCoreTests` 覆盖 |
| FR-03 | 本地数据层：`Repository` 唯一入口；业务写入与 `PendingOperation` 同事务；游客/租户作用域隔离；未发送修改合并；软删墓碑 | P0 | 已实现并单测 | `StarterDataTests` 覆盖 |
| FR-04 | 通用同步引擎：队列串行与水位线尾随 pass、push 批量 ≤100、pull 每页 200 推进游标、conflict 策略处理、发送前冻结幂等键、传输失败指数退避（封顶 300s）与服务端 `failed` 死信隔离 | P0 | 已实现并单测 | `StarterSyncTests` 覆盖；真实后端联调待做 |
| FR-05 | 游客首次登录迁移：幂等个人租户 → 记录与队列改归属 → 只迁移一次 → push 后 pull | P0 | 已实现并单测迁移核心 | 真实 SIWA 流程待验证 |
| FR-06 | Sign in with Apple 登录、会话 Keychain 持久化、Token 刷新、退出登录（默认保留本地数据）与显式清除 | P0 | 已实现，编译通过 | 无独立单测，端到端待验证 |
| FR-07 | 租户列表/切换、创建团队租户、成员列表只读、角色判断（owner > admin > member） | P0 | 已实现，编译通过 | 无邀请流程；无独立单测 |
| FR-08 | 权益与配额：`PlanLimits`、`TenantUsage`、`FeatureCatalog`、`EntitlementEvaluator`、用量缓存与刷新 | P0 | 已实现并单测 | 客户端以 usage 为主；后端强校验 |
| FR-09 | StoreKit 2 订阅：加载产品映射、购买（`appAccountToken = tenantId`）、恢复、交易监听、JWS 上报、订阅状态刷新 | P0 | 已实现，编译通过 | App Store Connect 与 StoreKit Testing 待配置验证 |
| FR-10 | 文件：本地保存（排除备份）、upload intent、单次 PUT、complete、失败保留并重试、远端列表/URL/删除、本地清理 | P0 | 已实现，编译通过 | 无独立单测；真实 OSS/本地磁盘联调待做 |
| FR-11 | OCR：Vision 本地识别、多图、方向处理、行排序、置信度、归一化坐标；图片预处理 | P0 | 已实现，编译通过 | 真实图片识别效果待验证 |
| FR-12 | AI 提取：`JSONSchema` 校验、`HTTPAIExtractionClient`（可注入 path/body/parser）、`AIExtractionSession` 状态机与预览保存 | P0 | 已实现并单测 | Demo 用本地演示 extractor；真实业务端点未接 |
| FR-13 | 账号能力：导出账号 JSON、注销账号并清理 Keychain/本地库/文件缓存 | P0 | 已实现，编译通过 | 端到端待验证 |
| FR-14 | DemoApp：依赖全部模块，覆盖游客 CRUD、登录迁移、同步、租户切换、Paywall、上传、OCR/AI 演示、导出/注销 | P0 | 已实现并编译通过 | 未在模拟器/真机点按验证 |
| FR-15 | 通用 UI：同步状态、配额进度、账户摘要、可注入购买/恢复闭包的 Paywall | P1 | 已实现，编译通过 | 仍以示例样式为主 |
| FR-16 | 业务接入文档与模板：首个业务 App 接入 SOP、真实 AI endpoint 示例、冲突解决 UI 参考 | P1 | 未开始 | M3 阶段 |
| FR-17 | 网络恢复监听（`NWPathMonitor`）与统一重试调度 | P1 | 部分实现（回到前台/本地写防抖触发） | 规格提到，当前未接 NWPathMonitor |
| FR-18 | 冲突人工解决页面 / `SyncConflictRecord` UI | P1 | 已实现基础版（在 DemoApp 内） | Demo“条目”页展示本地/远端摘要并支持保留本地、采用远端及孤儿冲突忽略；尚未抽象为 `StarterUI` 通用组件 |
| FR-19 | 后台 URLSession 跨进程恢复与上传队列恢复 | P2 | 未验证 | 服务层已建后台 session，Demo 仅前台触发 |
| FR-20 | 主题注册/切换、设置页、诊断日志增强 | P2 | 未实现 | 按业务 App 需求再抽 |
| FR-21 | 法律与合规骨架：`StarterLegalLinks` 配置隐私政策/用户协议/支持链接；`PaywallView` 展示订阅周期、价格、自动续费/取消说明、恢复购买与条款/隐私入口，缺少隐私政策或用户协议链接时禁用购买；`StarterLegalLinksView` 账户页入口；Demo `Info.plist` 占位 URL；`PrivacyInfo.xcprivacy` 骨架；注销前重新 SIWA 获取 `authorizationCode` | P0 | 已实现骨架并单测/编译通过 | 正式协议文本、URL、隐私清单采集数据类型、App Store 隐私问卷、ICP 备案由各 App 补齐 |

---

## 6. 非功能需求

| 类别 | 要求 |
| --- | --- |
| 兼容性 | 最低 iOS 26；Swift 6 语言模式；Xcode 27.3 / SDK 27.3 已验证编译 |
| 性能 | 本地读写走单 `ModelContext`；同步批量上限 100；拉取分页 200，避免一次性拉全量 |
| 可靠性 | 本地写入与待同步队列同事务；push 幂等 key 持久化；失败保留错误并允许重试；删除走软删墓碑 |
| 安全 | Access/Refresh Token 与业务敏感数据存 Keychain（`AfterFirstUnlockThisDeviceOnly`）；服务端校验 owner 角色与配额；日志不输出 token/密钥 |
| 隐私 | OCR 在本地完成；医疗等敏感图片不默认上传；仅在用户触发 AI 时发送 OCR 文本或按业务规则发送图片；注销时清本地数据与后端数据并支持撤销 Apple 授权；隐私政策/用户协议入口与 `PrivacyInfo.xcprivacy` 骨架随 App 提供，正式内容由各 App 补齐 |
| 可维护性 | 模块单向依赖；DTO 对齐后端契约；避免在 Starter 中硬编码业务功能；官方能力优先（SwiftData、StoreKit 2、Vision、Observation） |
| 可观测性 | 提供 `StarterLog`；同步摘要含 pushed/applied/conflicts/pulled/cursor；错误类型化 |
| 测试 | 核心纯逻辑与状态机有单测；网络用 `URLProtocol` stub，本地库用内存 `ModelContainer`；端到端依赖手工验收脚本 |
| 构建环境 | 本机嵌套沙箱下 `swift build` / `xcodebuild` 需 `-disable-sandbox`，属本机环境特性，正常 Xcode 通常不需要 |

---

## 7. 技术架构

### 7.1 模块依赖

```text
StarterCore（网络、错误、JSONValue、Keychain、配置、日志）
   ↑
StarterData（SwiftData、SyncableModel、Repository、LocalStore、待同步队列）
   ↑                    ↑
StarterSync       StarterAuth ──► StarterWorkspace
   ↑                    ↑
StarterFiles      StarterBilling ──► StarterEntitlements
   ↑
StarterOCR ──► StarterAI
                   ↑
各业务 App / DemoApp ──► StarterUI（依赖 Auth/Entitlements/Billing/Sync/Files/Workspace/Core）
```

实际 `Package.swift` 依赖：Core 无内部依赖；Data → Core；Sync/Auth/Files/Workspace → Core + Data；Entitlements → Core；Billing → Core + Entitlements；OCR → Core；AI → Core + OCR；UI → Core/Auth/Entitlements/Billing/Sync/Files/Workspace。无循环依赖。

### 7.2 后端接口映射（`nest-svelte-starter`，前缀 `/api/v1`）

| 能力 | 接口 | 客户端模块 | 当前对齐情况 |
| --- | --- | --- | --- |
| Apple 登录与会话 | `POST /tenant/auth/apple`、`POST /tenant/auth/token/refresh`、`POST /tenant/auth/token/revoke`、`GET /tenant/auth/me` | StarterAuth | DTO 与路径已实现 |
| 租户与成员 | `GET /tenants`、`POST /tenants/personal`、`POST /tenants`、`PATCH /tenants/:id`、`GET/PATCH/DELETE /tenants/:id/members...` | StarterWorkspace | DTO 与路径已实现 |
| 同步 | `POST /tenants/:id/sync/push`、`GET /tenants/:id/sync/changes` | StarterSync | Wire DTO 与单测 stub 对齐；真实联调待做 |
| 用量 | `GET /tenants/:id/usage` | StarterEntitlements | 只返回 plan/periodEnd/storage/ai，不含完整 limits |
| 订阅 | `GET /billing/products`、`GET /tenants/:id/billing/subscription`、`POST .../apple/sync`、`POST .../apple/restore` | StarterBilling | 路径已实现；真实商品与验签待做 |
| 文件 | `POST /tenants/:id/files/upload-intents`、`POST .../complete`、`GET .../files`、`GET .../files/:id/url`、`DELETE .../files/:id` | StarterFiles | 路径与流程已实现 |
| 账号 | `GET /users/me/export`、`DELETE /users/me` | StarterAuth | 已实现 |
| AI 提取 | 无通用租户 HTTP 路由 | StarterAI | 由各 App 后端新增业务端点，通过 `HTTPAIExtractionClient` 注入 |
| 法律链接 | 无后端接口 | StarterCore / StarterUI | App 在 `StarterConfiguration.legalLinks` 注入自己的静态页面 URL；App Store Connect 同步填写隐私政策 URL |

### 7.3 关键数据流

1. **本地写入**：UI → `Repository` → `LocalStore` 同一 `ModelContext` 写业务行 + `PendingOperation` → 保存。
2. **同步**：`SyncEngine`（actor）→ push（批量 ≤100）→ `markMutationApplied` / `markConflicts` → pull（since cursor，分页）→ `applyRemoteChanges` → 推进 `SyncCursorState`。
3. **登录迁移**：SIWA → `/tenant/auth/apple` → `/tenants/personal` → `migrateGuestData(to:)` → push → pull（since `"0"`）。
4. **上传**：保存本地 → `/upload-intents` → 单次 PUT（原样 headers）→ `/complete` → 刷新 `/usage`。
5. **OCR/AI**：图片 → Vision OCR → `AIExtractionClient`（各 App 端点）→ JSONSchema 校验 → review 预览编辑 → 保存本地业务模型。

---

## 8. 合规与法律文本（发布前置）

脚手架只提供“接入点与骨架”，**不提供正式法律文本，也不替代法务意见**。Apple 审核与国内上架需要的具体内容由各业务 App 自行准备；脚手架把容易漏掉的入口、披露与清单先固定下来。

### 8.1 Apple 审核相关要求与脚手架分工

| 事项 | 要求来源 / 用途 | 脚手架已提供骨架 | 业务 App 必须补齐 |
| --- | --- | --- | --- |
| 隐私政策链接 | App Review Guidelines 5.1.1(i)：所有 App 必须在 App Store Connect 元数据与 App 内提供隐私政策链接 | `StarterLegalLinks.privacyPolicyURL`；账户页 `StarterLegalLinksView`；付费墙链接；Demo 从 `Info.plist` 的 `PRIVACY_POLICY_URL` 读取 | 当前 App 的正式 HTTPS 隐私政策页面与文本；App Store Connect 隐私政策 URL 与 App 内一致 |
| 用户协议 / Terms of Use（EULA） | 自动续费订阅 App 需在二进制内与元数据提供 Terms of Use/EULA 链接（Guideline 3.1.2） | `StarterLegalLinks.termsOfUseURL`；`PaywallView` 与账户页展示；Demo 默认指向 Apple 标准 EULA | 选择 Apple 标准 EULA 或提供自定义 EULA；确保链接可访问、内容与实际订阅产品一致 |
| 订阅披露 | 自动续费订阅需说明订阅名称、时长、价格、自动续费与取消方式，并支持恢复购买 | `PaywallProduct` 增加 `duration`；`PaywallView` 展示商品名称、周期、价格、`defaultRenewalNotice` 自动续费/取消说明、恢复购买；未同时配置隐私政策与用户协议链接时禁用购买并提示 | 由 StoreKit 商品提供真实名称/价格/周期；按实际产品确认或本地化续费文案；配置 App Store Connect 订阅产品与恢复购买 |
| 账号注销 | App Review Guidelines 5.1.1(v)：支持账号创建的 App 必须支持 App 内注销账号 | `AuthManager.deleteAccount(authorizationCode:clearLocal:)`；Demo 注销前重新走 SIWA 获取新的 `authorizationCode`；注销确认提示“有效订阅需先在 App Store 取消” | 后端配置 `APPLE_TEAM_ID` / `APPLE_KEY_ID` / `APPLE_PRIVATE_KEY` 才能用 `authorizationCode` 撤销 Apple token；确认注销会清理业务数据与订阅提示 |
| 隐私清单 `PrivacyInfo.xcprivacy` | App 及第三方 SDK 需声明 Required Reason API、跟踪与数据采集情况 | Demo 已加入 `Apps/DemoApp/DemoApp/PrivacyInfo.xcprivacy` 并打入 `.app`：`NSPrivacyTracking=false`，声明 `UserDefaults`（`CA92.1`） | 按各 App 实际采集数据补 `NSPrivacyCollectedDataTypes`；新增 Required Reason API（文件时间戳、磁盘空间、系统启动时间、主动键盘等）时补充声明；接入第三方 SDK 时确认其隐私清单 |
| App Store 隐私问卷 | App Store Connect 必填的隐私标签（数据收集、用途、是否跟踪） | 无（线上配置项，不属于代码） | 各 App 按实际数据流填写，并与隐私政策、隐私清单保持一致 |
| 权限用途说明 | 访问相册/相机/麦克风/通知等需提供 `Info.plist` purpose string | Demo 已提供 `NSPhotoLibraryUsageDescription` 示例 | 按实际使用权限补充说明；不要声明未使用的权限 |
| 中国大陆合规 | 上架中国区涉及 ICP 备案、用户协议/隐私政策、敏感个人信息单独同意等 | 无（主体与法务事项） | 由各 App 主体与法务确认并落地；脚手架不做代办或法律意见 |

### 8.2 关键边界与 Demo 占位说明

- **Demo 的链接只是占位**：`PRIVACY_POLICY_URL`、`SUPPORT_URL` 使用 `example.com` 占位；`TERMS_OF_USE_URL` 默认指向 Apple 标准 EULA。正式 App 必须替换为当前 App 自己的页面。
- **缺链接时宁可禁购**：`PaywallView` 在缺少隐私政策或用户协议任一链接时禁用购买按钮并显示橙色提示，避免带缺陷过审；`StarterLegalLinksView` 在缺少隐私政策时显示开发期提示。业务 App 上线前必须填齐链接，不能依赖提示。
- **隐私清单只声明已确认的 API**：当前脚手架代码可确认使用 `UserDefaults`（`StarterConfiguration.userDefaults`、`StarterEntitlements`、Demo 的 clientId 持久化），因此声明 `NSPrivacyAccessedAPICategoryUserDefaults` / `CA92.1`；未发现文件时间戳/磁盘空间/系统启动时间等调用。业务代码新增调用后需自行补充声明。
- **账号注销与订阅是两件事**：注销会删账号与后端数据并撤销 Apple 授权；App Store 订阅由 Apple 计费，必须提示用户到 App Store 订阅管理中取消，否则仍会自动续费。

---

## 9. 验收标准

### 9.1 已完成的自动化验收

- `swift test --disable-sandbox -Xswiftc -Xfrontend -Xswiftc -disable-sandbox`：48 个测试通过。
  - StarterCore：JSONValue 整数/浮点往返、ISO8601 解析、APIError 映射、内存安全存储、APIClient 401 刷新重试、`StarterLegalLinks` 订阅披露链接完整性校验。
  - StarterData：游客/租户隔离、未发送修改合并、未同步删除、已同步软删墓碑、Guest 一次性迁移、远端 upsert/delete 应用、游标作用域。
  - StarterSync：push applied → pull 游标推进、conflict 传策略、push 失败标记并抛错。
  - StarterEntitlements：FeatureCatalog 门控、后端 usage 解码、余量归零与 limits 回退。
  - StarterAI：Schema required/enum/additionalProperties/integer 校验、Schema 往返、提取状态机 review/saved/reset、Schema 失败与空 OCR 失败。
- `xcodebuild ... -destination 'generic/platform=iOS Simulator' ... build`：DemoApp 构建成功，`Apps/DemoApp/DemoApp/PrivacyInfo.xcprivacy` 已打入 `.app`。
- `swift build --disable-sandbox -Xswiftc -Xfrontend -Xswiftc -disable-sandbox`：全部模块编译成功。

### 9.2 待执行的手工端到端验收

前置条件：启动 `nest-svelte-starter`；配置真机 Team / Bundle ID / Sign in with Apple 能力（或模拟器可用配置）；App Store Connect 或本地 StoreKit Configuration 提供产品；`Info.plist` 的 `API_BASE_URL` 指向正确后端。

| 编号 | 验收项 | 步骤 | 预期 |
| --- | --- | --- | --- |
| E2E-01 | 游客本地 CRUD | 不登录，在“条目”新增/编辑/删除；杀进程重开 | 数据保留；待同步队列存在；无网络可操作 |
| E2E-02 | Apple 登录 + 迁移 | 游客建 2 条 → 账户页 Apple 登录 | 登录成功；获得个人租户；2 条记录迁到租户；自动 push 后 pull 成功；无重复数据 |
| E2E-03 | 双设备同步 | 设备 A 新增/修改/删除 → 设备 B 登录或回前台 | B 拉到新增/修改；删除收到墓碑；重复 push 不产生重复数据 |
| E2E-04 | 冲突 | 两台设备离线改同一条后分别同步；在冲突卡片分别测试保留本地与采用远端 | 服务端返回 conflict 或 pull 检出冲突；Demo 按 `.manual` 挂起冲突并在“需要处理”展示；解决后可正常推送/落地远端版本；不无限重试 |
| E2E-05 | 订阅 | owner 在 Paywall 购买月付/年付 → 恢复购买 → 后端查订阅 | JWS 上报成功；plan 更新；恢复返回正确结果；非 owner 被拒 |
| E2E-06 | 文件直传 | 选照片 → 本地保存 → 上传 → 查看列表/URL → 删除 | intent 创建、PUT 成功、complete 入账、usage 更新；失败可重试；配额不足返回 413 |
| E2E-07 | OCR + AI | 选带文字照片 → 识别 → 预览编辑 → 保存条目 | 本地 OCR 有文本；Schema 校验通过；保存为本地条目并进入待同步 |
| E2E-08 | 退出 / 清除 / 注销 | 普通退出 → 重进；显式清除；注销账号 | 普通退出保留本地数据；清除后本地库/文件缓存为空；注销后 Keychain/本地/后端数据清除 |
| E2E-09 | 租户切换 | 创建团队租户并切换 | 当前租户持久化；成员列表刷新；写操作归属正确租户 |
| E2E-10 | 合规骨架 | 打开账户页与付费墙；临时清空 `PRIVACY_POLICY_URL` 后重跑；触发注销 | 账户页展示条款/隐私/支持链接；付费墙展示订阅周期、价格、自动续费/取消说明与恢复购买；缺隐私政策或协议链接时购买禁用并提示；注销前再次 Apple 验证并传新 `authorizationCode`，完成本地与后端清理 |

---

## 10. 里程碑与下一步

| 里程碑 | 目标 | 状态 | 主要交付 |
| --- | --- | --- | --- |
| M0 | 决策确认与规格 | 已完成 | 技术规格 `2026-12-25-ios-client-design.md` |
| M1 | 通用模块 + DemoApp 编译与单测 | 已完成 | 11 个 SPM 模块、合规骨架、同步与冲突加固、48 个单测通过、DemoApp 编译通过且隐私清单已打包、基础 CI workflow |
| M2 | 真实环境端到端验收 | 待开始 | 按 §9.2 完成 E2E-01～10；补齐启动/界面问题；确认 App Store Connect / Apple 能力配置 |
| M3 | 首个业务 App 试点接入 | 待开始 | 选定试点 App；实现 1 个业务 `SyncableModel` + 1 个业务 AI 端点适配器；补接入文档 |
| M4 | 稳定化与发布准备 | 待评估 | 将基础冲突卡片沉淀为 `StarterUI` 通用组件（按需）、NWPathMonitor、后台恢复、CI 在远端跑通与发布流程、生产 ATS/密钥检查；各 App 替换正式法律 URL/文本、补全隐私清单与隐私问卷、完成 ICP 备案 |

**建议的下一步优先级：**

1. 配置 Apple Team、App ID（Sign in with Apple）与本地后端，按 E2E-01～04 先跑通“登录 → 个人租户 → 同步”，这是整个 Local First 链路的核心风险。
2. 同时为 DemoApp 接入一个真实业务 AI 端点模板（先用 `HTTPAIExtractionClient` 指向任一业务路由），验证 OCR → Schema → 预览 → 保存。
3. 选定首个业务 App 试点（建议优先选择有真实后端业务模型、且能尽快提供 StoreKit 测试环境的 App），以真实业务资源验证 `SyncableModel` 扩展与冲突策略。
4. 补齐 P1：网络恢复监听、按需将 Demo 冲突卡片沉淀到 `StarterUI`、文件/登录/订阅的模块级单测或集成测试。
5. 合规内容补齐（可与 M3 并行）：各业务 App 确定隐私政策/用户协议/支持页面正式 URL 与文本，补全隐私清单 `NSPrivacyCollectedDataTypes` 与 App Store 隐私问卷，明确 ICP 备案负责人。

---

## 11. 风险、限制与待决事项

| 类型 | 风险 / 限制 | 影响 | 应对 / 下一步 |
| --- | --- | --- | --- |
| 验证缺口 | 尚未在模拟器/真机启动 DemoApp，Apple 登录 / 订阅 / 上传 / 注销均未真实跑通 | 可能存在只在运行时暴露的配置或交互问题 | 按 §9.2 逐项验收；先完成 E2E-01～04，并补 E2E-10 合规骨架验证 |
| 外部配置 | Apple Team、Bundle ID、Sign in with Apple 能力、App Store Connect 产品、StoreKit Testing 未配置 | 登录/购买无法验收 | 作为 M2 前置条件明确到人；不要用无配置环境判断功能失败 |
| AI 真实端点 | Demo 使用本地演示 extractor，没有真实业务 AI 请求 | 只能证明管线，不证明服务端提取 | 首个业务 App 接入时实现业务端点与 `HTTPAIExtractionClient`（path/body/parser） |
| 业务同步接入 | 当前仅 `DemoItem`/`sample_item` 示例；业务 App 需自己注册 `SyncableModel`、同步处理器，并确保 REST 写路径同事务调用 `SyncRecorder.record` | 业务 App 接入成本高于预期，或 REST 写入漏同步 | M3 写接入 SOP；以 1 个业务资源做样板 |
| 数据迁移 | 当前 `StarterDataSchemaV1` 与 `StarterMigrationPlan`（单版本、stages 为空）依赖 SwiftData/Core Data 自动轻量迁移新增可选/默认值属性 | 破坏性属性修改若误加复用同一模型类的第二版本会因重复 checksum 闪退，或触发数据丢失 | 新增可选/默认值字段直接改模型走轻量迁移；若必须做破坏性版本迁移，旧版本须快照为独立嵌套 `@Model` 类并配真实磁盘库迁移测试 |
| 本地数据语义 | 退出登录默认保留本地数据但清空当前租户选择（回到游客态，重新登录原账号后旧数据仍可见）；登出后游客态新增数据在下次登录时迁移到所选租户；换 Apple 账号后旧租户本地数据不可见但未删除 | 多账号同设备时存储占用与数据隔离需要产品规则 | 明确“显式清除”入口（已提供）；评估按账号/租户清理策略 |
| 冲突处理 | DemoApp 已有基础冲突解决卡片（保留本地/采用远端/孤儿忽略），但位于 DemoApp 内、非 `StarterUI` 通用组件 | 业务 App 仍需按自身交互定制或迁移该组件 | 业务 App 参考 `ItemsTabView` 的冲突分区实现，或后续抽公共组件到 `StarterUI` |
| 文件上传 | 无断点续传；后台 URLSession 跨进程恢复未验证；Demo 仅前台触发 | 大文件弱网体验受限；切后台可能中断 | 保持单文件 ≤50 MiB 与明确重试提示；必要时再评估后台恢复 |
| 权益数据 | 租户 `/usage` 不返回完整 `PlanLimits`；客户端主要依赖 usage + FeatureCatalog | 无法在客户端直接判断 storesMax/membersMax 等未返回上限 | 需要时让后端补字段或由业务接口返回 403 再提示 |
| 工具链 | 本机 Xcode 27.3 嵌套沙箱需 `-disable-sandbox`；DemoApp 的 `OTHER_SWIFT_FLAGS` 与 `xcodebuild` 命令行参数需带绕过 | 其他开发者或 CI 直接构建可能失败 | README 已写明；在正常 Xcode/CI 环境验证是否需要保留该 flag |
| 安全配置 | Demo `Info.plist` 仅打开 `NSAllowsLocalNetworking` 用于本地 HTTP 联调 | 生产误用会降低 ATS 安全性 | 正式 App 必须移除本地网络例外并改 HTTPS；M4 加入发布检查清单 |
| 合规占位 | Demo 的隐私政策/支持 URL 为 `example.com` 占位，隐私清单 `NSPrivacyCollectedDataTypes` 为空；未做 ICP 备案 | 直接提审会因缺少正式隐私政策/条款或隐私清单不实被拒，国内上架可能受阻 | 各 App 上线前替换正式 URL 与文本、补全隐私清单与 App Store 隐私问卷、完成 ICP 备案；以法务意见为准 |
| Apple token 撤销 | Demo 注销会重新 SIWA 取 `authorizationCode`，但后端未配置 `APPLE_TEAM_ID`/`APPLE_KEY_ID`/`APPLE_PRIVATE_KEY` 时会跳过撤销 | 账号删了但 Apple 授权未撤销，不符合 5.1.1(v) 最佳实践 | 各 App 后端配置三项 Apple 密钥并验收注销后撤销链路 |
| 代码卫生 | 已清理各模块与测试的空 `Placeholder.swift`；演示工程仍有开发期产物 | 仓库整洁度与后续维护 | 发布前清理演示工程开发期产物 |
| 测试覆盖 | Auth/Billing/Files/Workspace/OCR/UI 无独立单测；StoreKit/Apple 登录依赖手工验收 | 回归风险集中在这些模块 | M2 补关键 DTO/状态机单测；基础 CI workflow 已加入（待远端跑通验证） |

**待决事项：**

1. 首个试点业务 App 选谁（myhospital / 天使排班 / danna），以及对应真实 AI 提取端点路径与请求格式。
2. 是否需要在脚手架中补 `NWPathMonitor` 自动同步与后台 URLSession 恢复，还是首轮由业务 App 自行处理。
3. 是否把 DemoApp `ItemsTabView` 中的冲突解决分区进一步抽象成 `StarterUI` 通用组件供业务 App 直接复用。
4. 基础 CI workflow（macOS runner + `swift test` + DemoApp 构建）已加入 `.github/workflows/`，需在远端跑通确认 runner 环境并决定是否加发布前检查清单。
5. 各 App 的隐私政策/用户协议文本、支持页面与 ICP 备案由谁负责（建议各 App 负责人牵头、法务确认），以及是否统一使用 Apple 标准 EULA。

---

## 12. 附录

- iOS 仓库：`https://github.com/hankaibo/ios-starter.git`（`main` 分支）。
- 后端仓库：本地开发目录 `/Users/hankaibo/project/nest-svelte-starter`（`main` 分支，含 iOS 客户端补充规格）。
- 技术规格：`docs/superpowers/specs/2026-12-25-ios-client-design.md`（后端仓库）。
- 使用说明：`README.md`（iOS 仓库，含构建命令、联调步骤与限制）。
- DemoApp：`Apps/DemoApp/DemoApp.xcodeproj`；工程生成脚本：`Apps/DemoApp/generate_project.rb`；隐私清单：`Apps/DemoApp/DemoApp/PrivacyInfo.xcprivacy`。
- 构建/测试命令（本机）：
  ```bash
  cd ~/project/ios-starter
  swift test --disable-sandbox -Xswiftc -Xfrontend -Xswiftc -disable-sandbox
  xcodebuild -project Apps/DemoApp/DemoApp.xcodeproj \
    -scheme DemoApp -configuration Debug \
    -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath /tmp/ios-starter-derived-data \
    CODE_SIGNING_ALLOWED=NO \
    OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -disable-sandbox' \
    build
  ```