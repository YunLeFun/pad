# 云板（YunPad）协作规范（AGENTS.md）

> 遵循云乐坊 Apple 原生独立产品工程规范。

## 命名约定

中文名为「云板」。本项目遵循云乐坊「内短外全」命名规范：

- **内部短名（带组织/域名上下文）**：GitHub 仓库与本地目录 `YunLeFun/pad`、npm 工作区 `@yunlefun/pad`、站点 `pad.yunle.fun`、目录 ID `pad`、Bundle ID `fun.yunle.pad`（iOS，`Debug` 自动追加 `.dev`）与 `fun.yunle.pad.mac`（macOS，`Debug` 自动追加 `.dev`）、DispatchQueue 标签 `fun.yunle.pad.{server,injector,client}`。
- **对外全名与稳定契约（禁止粗暴替换）**：中文名「云板」、英文展示名与 Xcode Target 保持 `YunPad` / `YunPadMac`、外部检索与分发（如 Homebrew Cask）突出 `YunPad` / `yunpad`、Swift Package 与模块保持 `PadApple` / `PadProtocol` / `PadHostCore` / `PadClientCore`、Bonjour 服务保持 `_yunpad._tcp`（预留 `_yunpad._udp`）、自动化标识保持 `yunpad.*`（含 `yunpad.touchpad`）、UserDefaults 主机记忆键保持 `yunpad.lastHostName`。

## 工作区命令

在仓库根目录运行 `pnpm apple:test` 测试共享包，运行 `pnpm generate` 生成两个 Xcode 工程。提交前可运行 `pnpm check`，依次执行共享包测试、工程生成和下方的双端构建检查。

## 仓库导航

| 路径 | 职责 |
| :--- | :--- |
| `packages/pad-apple/Sources/PadProtocol/` | 跨端共享协议、键码、修饰键、配对握手与粘贴回执、帧编解码与默认按键面板（非隔离 `Sendable`，禁止引入 UI/平台依赖） |
| `packages/pad-apple/Sources/PadHostCore/` | macOS 宿主核心：完整 `flagsChanged` 语义的 `CGEvent` 注入器、剪贴板安全还原粘贴、`NWListener` Bonjour/AWDL 服务与首次配对授权 |
| `packages/pad-apple/Sources/PadClientCore/` | iOS/通用客户端核心：`NWBrowser` 自动发现、`NWConnection` 会话与重连状态机、草稿提交修订控制与长按连发控制器 |
| `packages/pad-apple/Tests/PadProtocolTests/` | Swift Testing 协议单元测试（协议往返、分片流式解帧、超长帧防护、设备码与默认按键断言） |
| `packages/pad-apple/Tests/PadHostCoreTests/` | macOS 宿主核心回归测试（剪贴板安全备份/还原、协议版本校验、未授权拦截、信任持久化与撤销、粘贴回执） |
| `packages/pad-apple/Tests/PadClientCoreTests/` | 客户端核心回归测试（EOF/错误重连、手动断开隔离、发现失败恢复、草稿修订保护、超时与连发取消） |
| `apps/mac/` | macOS 菜单栏应用 `YunPadMac`（`fun.yunle.pad.mac`，XcodeGen 管理） |
| `apps/ios/` | iOS 遥控应用 `YunPad`（`fun.yunle.pad`，XcodeGen 管理） |
| `docs/` | 实践手册与架构说明 |

## 核心架构不变量（禁止破坏）

1. **彻底与小云 Bot 解耦**：严禁引入 `YunLeFun/bot` 业务依赖、账号登录态、点数预算或云端中转；保持零登录、纯本地、即开即用。
2. **显示与操控分离（含按需轻看屏子模式）**：主界面专注局域网 / AWDL 原生触控、快捷键与语音闭环；可选的「随身看屏」子模式必须保持**完全按需**（关闭时零采集、零编码、零监听），优先采集目标应用/窗口，并走独立加密二进制视频通道（`PadLiveViewTransport`）而非复用控制通道。
3. **独立可测的协议包**：`packages/pad-apple` 必须保持 `swift test` 脱离 Xcode 即可全绿通过；`PadProtocol` 不得启用全局 `@MainActor` 隔离。
4. **完整修饰键语义**：macOS `CGEvent` 注入必须成对发送 `flagsChanged`（包括单按裸 `Shift` 切中英文），确保微信输入法等第三方输入法可正确识别。
5. **非沙盒宿主约束**：`apps/mac` 必须保持 `ENABLE_APP_SANDBOX: NO`，以正常使用辅助功能权限注入全局键鼠事件。
6. **本地签名隔离**：开发者团队标识等本地签名配置只写入被 `.gitignore` 忽略的 `Local.xcconfig`；`Info.plist` 放在 `Config/` 目录，隐私清单与资源放在 `Resources/` 目录。
7. **本地信任边界与协议校验**：Mac 宿主必须校验 `.hello` 的 `protocolVersion`，未信任设备必须先经 Mac 端人工确认并显示一致的 6 位设备码后才可执行指令，且不得挤掉已授权会话。
8. **应用层粘贴确认与剪贴板所有权校验**：文本直传必须等待 Mac 端返回 `.pasteResult` 后才允许按修订号清理草稿；剪贴板每次写入/回滚前都必须再次校验 `changeCount` 并传播失败状态。

## 编码规范

- **语言**：代码、注释与 API 文档使用英文；`docs/`、`README.md`、`AGENTS.md` 与面向用户的 UI 文案使用简体中文；提交信息遵循 Conventional Commits。
- **并发安全**：全工程启用 Swift 6 严格并发检查；跨线程回调统一通过 `@Sendable` 与 `Task { @MainActor in ... }` 回到主线程。
- **验证门禁**：改动提交前必须通过：
  - `cd packages/pad-apple && swift test`
  - `xcodebuild -project apps/mac/YunPadMac.xcodeproj -scheme YunPadMac -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build`
  - `xcodebuild -project apps/ios/YunPad.xcodeproj -scheme YunPad -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build`
