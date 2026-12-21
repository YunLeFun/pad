# 云板（YunPad）通信与模块架构

## 1. 设计目标

- **极致轻盈**：显示继续交给 Mac → 电视（HDMI / AirPlay），手机端专注触控、震动、近场语音与宏按键。
- **零中转直连**：基于 Apple `Network.framework`（`includePeerToPeer = true`），优先走局域网 Wi-Fi，无路由器场景也能通过 Apple AWDL 点对点直连。
- **高可靠 + 低延迟演进**：
  - **V1 控制通道（`_yunpad._tcp`）**：4 字节大端长度前缀 JSON 帧，负责发现、握手、按键、单修饰键轻点、剪贴板安全文本直传、前台 App 状态广播及基础触控板输入。
  - **UDP 运动通道**：客户端在 `.hello` 中可选声明 `motionV1`。授权后 Mac 用 TCP 下发临时 UDP 端口和会话密钥，复用 TCP 对端地址，无需第二次 Bonjour 发现。收到有效探测回包后，指针移动与滚动的 `.changed` 走 UDP。按键、点击、拖拽按下与释放、滚动起止仍走 TCP。旧端或探测失败时继续使用 TCP。

### 无线输入与显示延迟

每个 UDP 数据报为 80 字节，包含区间编号、序号、指针和滚动的双轴累计值（各 8 字节，大端），以及 32 字节 HMAC-SHA256 标签。密钥随授权会话更换，断开或撤销后关闭端口。现有 TCP 控制通道没有加密，标签不能防止能监听密钥交换的设备伪造数据，建议仅在可信网络使用。

Mac 根据累计值计算差量，忽略重复或过期数据。丢包时可恢复净位移，无法重建丢失的中间轨迹。客户端把区间末尾的累计值、控制命令和下一区间标记放在同一次 TCP 写入中。先到的下一区间 UDP 数据等标记到达后再应用。Mac 回送已校验的数据报，客户端每 40 毫秒检查未确认的发送，空闲超过 35 毫秒时用 TCP 补尾，超过 160 毫秒没有确认进展则本次会话回退 TCP。下次连接重新探测。

TCP 两端开启 `noDelay`，并通过 `responsiveData` 表达交互流量偏好。纯 TCP 模式下，客户端立即发送首个移动样本。若上一次移动仍在等待本地发送完成，客户端累积同向位移，遇到转向、点击或其他命令时先按序发出积累的位移。断线时丢弃未发送的位移。Mac 只在已授权会话的一次接收中合并连续同向移动，不额外等待下一帧。

连接诊断复用运动通道的回包，在手机上用单调时钟记录发送至收到回包的时间。按区间和序号匹配，保留 64 个在途槽位和最近 120 个有效样本，不计握手、过期槽位和已经发起补发的样本。按回包顺序统计相邻往返时间差的绝对值中位数作为抖动，P95 取最近秩。只在连接设置页按秒读取和排序，滑动时不刷新 SwiftUI。此统计不代表丢包率、单向延迟或触摸到屏幕显示的总延迟。

本地发送完成不代表 Mac 已收到数据。以上策略减少应用层排队，TCP 丢包重传和 AirPlay 显示缓冲仍可能造成延迟。

排查时先用同一块 Mac 触控板拖动窗口，对比内屏和 AirPlay 镜像。保持输入设备不变，改用 HDMI 直连并确认刷新率至少为 60 Hz，电视可开启游戏模式。最后保持显示方式不变，分别用原生触控板和云板移动指针，单独比较输入链路。若有慢动作录像，可用两屏相同动作的起始帧差除以拍摄帧率，估算额外显示延迟。

## 2. 分层结构

```text
packages/pad-apple/
  ├── PadProtocol     # 非隔离 Sendable：键码、修饰键、命令模型、帧编解码、默认编程按键组
  ├── PadHostCore     # macOS 宿主：CGEvent 注入器（含完整 flagsChanged）+ Bonjour/AWDL 服务端
  └── PadClientCore   # iOS 客户端：Bonjour/AWDL 浏览器 + 长连接客户端

apps/mac/ (YunPadMac, fun.yunle.pad.mac)
  └── 菜单栏常驻端，无沙盒，申请辅助功能权限，管理首次配对信任、接收指令并推送前台应用状态

apps/ios/ (YunPad, fun.yunle.pad)
  └── 极简暗色原生遥控端，UIKit 120Hz 多指触控板 + Core Haptics 震动 + 前台应用感知按键栏
```

## 3. 帧协议

每条消息采用 **Length-Prefixed JSON** 格式：

```text
[4-byte Big-Endian UInt32 payloadLength][UTF-8 JSON payload]
```

- 最大单帧保护：`1 MiB`（`PadServiceConstants.maxFrameSize`），超过则抛出错误并拒绝分配大缓冲。
- 流式重组：`PadFrameBuffer` 正确处理任意 TCP 分片（含 1 字节拆包与多帧粘包）。

## 4. 信任边界与可靠直传

- **协议校验与本地配对**：连接建立后客户端首先发送 `.hello(clientID, clientName, protocolVersion, motionV1)`；Mac 端校验版本匹配，仅当 `clientID` 已在本地信任列表中时才立即返回 `.helloAck(accepted: true, status: .authorized, ...)`。新设备进入 `.pendingApproval`，Mac 弹出带 6 位设备码的确认面板，未授权前严禁执行任何控制指令，也不会挤掉当前已授权会话。
- **应用层粘贴确认与剪贴板所有权**：`.pasteText(requestID, text, pressReturnAfter)` 由 Mac 在串行执行队列中完成剪贴板快照、写入、`⌘V`（可选 `⏎`）及 `changeCount` 守卫回滚后，回传 `.pasteResult(requestID, ok, message)`。其中 `ok: true` 表示宿主机已成功完成本地按键事件提交（但仍无法绝对保证目标应用已完成粘贴消费）。iOS 仅在收到 `ok: true` 且草稿修订号未变时清理草稿，任何编辑、断连、切换主机或宿主拒绝都会完整保留草稿。

## 5. 前台应用感知

`PadLANServer` 监听 `NSWorkspace.didActivateApplicationNotification`，在用户切换 Mac 前台窗口时自动向已连接的 iPhone 推送 `.hostState(appName:bundleIdentifier:)`。iOS 端在顶部实时展示当前激活的 Mac 应用名称，为后续按 App 动态切换按键面板（终端 / IDE / 浏览器 / 微信）预留扩展点。

## 6. 按需随身看屏（`PadLiveViewTransport`）

针对离桌查看应用进度并轻操作的场景，云板提供**默认关闭、零后台常驻开销**的「随身看屏」子模式：

- **按应用/窗口采集**：默认 `.followFrontmost` 跟随 Mac 当前前台应用，也支持锁定指定窗口（`SCContentFilter(desktopIndependentWindow:)`）或显示器兜底；应用模式下使用 `SCContentFilter(display:including:exceptingWindows:)` 配合 `sourceRect` 裁剪，既能保留右键菜单/弹窗，又屏蔽其他隐私应用。
- **硬件硬编硬解**：Mac 端使用 `ScreenCaptureKit`（`SCStream`）输出 `CVPixelBuffer` → `VideoToolbox` 硬编 H.264（无 B 帧、低延迟、静态画面自动降载），iOS 端使用 `AVSampleBufferDisplayLayer` 直接硬解渲染，不触发 SwiftUI 逐帧重绘。
- **独立加密媒体通道**：控制通道仅下发 `.liveViewOffer` 信令（V1 下会话密钥仍经当前明文控制通道交换，遵循第 1、7 节的可信局域网边界，后续随 V2 控制通道升级为认证加密传输）；媒体数据走临时 TCP 端口（`noDelay = true`、`serviceClass = .interactiveVideo`），客户端先发送 36 字节 `"YPLV"` + HMAC-SHA256 握手校验，后续每个包使用每会话 256-bit 密钥经 `AES-256-GCM` 加密并携带 4 字节大端长度头。在途视频帧（含关键帧）达到上限时丢弃积压帧，恢复前丢弃依赖帧并在排空后补发一次新 IDR，避免弱网拖慢点击指令。
- **直点坐标与隐私提示**：Mac 端记录当前目标窗口的全局坐标矩形 `globalFrame`，将手机归一化触控坐标映射为屏幕落点，并在点击前按需唤醒/置顶目标应用。看屏期间 Mac 菜单栏切换为眼睛图标并展示「停止看屏」按钮；退出看屏、iOS 退到后台或断连时立即停止采集、释放防休眠断言并关闭媒体端口。

## 7. 按需无障碍空间焦点导航（`PadFocusNavigationService`）

针对远距离投屏电视或单手快速点选按钮/弹窗的场景，云板在触控板内提供**按需开启、关闭即销毁**的「焦点」模式：

- **能力协商与协议**：Mac 端在 `.hostState` 中声明 `focusNavigation: true`；控制通道新增 `.focusNavStart`、`.focusNavStop`、`.focusNavRefresh`、`.focusNavMove(direction:)`、`.focusNavJumpToInput`、`.focusNavActivate` 与 `.focusNavState` 指令（见 `PadProtocol/PadFocusNavigation.swift`）。
- **纯值空间导航引擎**：`PadFocusNavigationEngine` 独立于 AX 框架实现，负责可见性裁剪、重叠节点去重、14pt 行分桶阅读序排序、默认按钮/系统焦点优先选择、基于主轴距离与正交重叠的锥形四向空间导航、线性兜底以及主输入框定位与循环。
- **有界后台扫描与高亮框**：`MacFocusNavigationService` 在独立串行队列（`fun.yunle.pad.focusnav`）执行 AX 树扫描（450ms 超时与 1200 节点上限），优先扫描附加 Sheet，遇到 `AXWebArea` 优先使用 `AXUIElementsForSearchPredicate` 检索控件/输入框/链接并带 BFS 回退；开启期间按需挂载主线程 `AXObserver` 监听窗口切换、Sheet 弹出与窗口移动/缩放并防抖重扫；高亮框采用 `.nonactivatingPanel` + `ignoresMouseEvents = true` 的透明 `NSPanel`，按主屏（`frame.origin == .zero`）高度将 AX 左上角坐标精确转换为 AppKit 坐标。
- **激活与零残留**：输入框优先设置 `AXFocused`（点「输入框」跳转时同步自动聚焦），其余控件优先调用 `AXPress`，不生效时回退到控件中心点击；方向边界通过 `boundaryHit` 回传触感反馈；退出焦点模式、Mac 菜单栏点「停止焦点」、断连、服务停止或切换前台应用时立即注销 `AXObserver`、隐藏悬浮框并取消在途任务。

## 8. 安全边界（V1 → V2）

- 新版客户端与 Mac 宿主通过可选的 **Ed25519 长期身份公钥 + 临时 X25519 密钥协商 + `ChaCha20-Poly1305` 双向帧加密** 保护控制通道：
  - 客户端在 `.hello` 中附带 `identityPublicKey` 与 `ephemeralPublicKey`；Mac 返回 `.challengeRequired`（含服务端临时公钥与 32 字节随机挑战）后，双方立即切换为严格递增 nonce 的 AEAD 密文帧；
  - 客户端在密文信道上发送对转录摘要的 `.authProof` 签名，Mac 验签通过并在人工确认后将公钥固定到 `trustedDevices`；后续重连拒绝公钥不匹配及向明文 `.hello` 的降级攻击；
  - 未携带密钥且尚未绑定公钥的旧版 v2 客户端仍保持兼容，确保平滑过渡。
