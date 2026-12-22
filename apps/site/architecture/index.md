---
title: 通信与模块架构
---

# 通信与模块架构

云板围绕 **极致轻盈、零中转直连、高可靠与低延迟分层** 三个原则设计，全部跨端协议与核心状态机独立封装在可脱离 Xcode 运行 `swift test` 的 `packages/pad-apple` 中。

## 1. 双通道传输设计

- **TCP 控制通道（`_yunpad._tcp`）**：4 字节大端长度前缀 JSON 帧，负责发现、握手、按键、单修饰键轻点、剪贴板安全文本直传、前台 App 状态广播及点击/拖拽起止。
- **UDP 运动通道（`motionV1`）**：授权后 Mac 下发临时 UDP 端口和会话密钥，探测成功后指针移动与滚动的 `.changed` 走 UDP；数据包携带双轴累计值，丢包时由下一包自然补齐净位移，超时自动回退 TCP。

<DocDemoCard caption="体验 UDP 累计位移丢包自愈，以及「仅 TCP 回退」模式">
  <PacketSimDemo />
</DocDemoCard>

### 帧协议

每条控制消息采用 Length-Prefixed JSON 格式，最大单帧保护为 `1 MiB`（`PadServiceConstants.maxFrameSize`）：

```text
[4-byte Big-Endian UInt32 payloadLength][UTF-8 JSON payload]
```

## 2. 分层结构

```text
packages/pad-apple/
  ├── PadProtocol            # 非隔离 Sendable：键码、修饰键、命令模型、帧编解码
  ├── PadMotionTransport     # UDP 运动通道与累计位移校验
  ├── PadLiveViewTransport   # 按需加密视频通道
  ├── PadHostCore            # macOS 宿主：CGEvent 注入器（含完整 flagsChanged）+ Bonjour/AWDL 服务端
  └── PadClientCore          # iOS 客户端：Bonjour/AWDL 浏览器 + 长连接客户端

apps/mac/ (YunPadMac, fun.yunle.pad.mac)
  └── 菜单栏常驻端，无沙盒，申请辅助功能权限，管理首次配对信任并推送前台应用状态

apps/ios/ (YunPad, fun.yunle.pad)
  └── 原生遥控端，120Hz 多指触控板 + Core Haptics 震动 + 前台应用感知按键栏
```

## 3. 信任边界与可靠直传

- **协议校验与本地配对**：连接建立后客户端先发送 `.hello`，新设备进入 `.pendingApproval`，Mac 弹出带 6 位设备码的确认面板，人工核对一致后才可执行指令，且不会挤掉已授权会话。
- **应用层粘贴确认**：`.pasteText` 经过剪贴板快照、写入、`⌘V` 与 `changeCount` 守卫回滚后回传 `.pasteResult`，iOS 仅在收到 `ok: true` 且草稿修订号未变时清理草稿。

## 4. 按需随身看屏（`PadLiveViewTransport`）

针对离桌查看应用进度并轻操作的场景，随身看屏保持**默认关闭、零后台开销**：

- 默认跟随当前前台应用，也可锁定指定窗口或显示器；
- Mac 使用 `ScreenCaptureKit` + `VideoToolbox` 硬编 H.264，iOS 使用 `AVSampleBufferDisplayLayer` 硬解渲染；
- 独立临时 TCP 端口采用 `"YPLV"` + HMAC-SHA256 握手与 `AES-256-GCM` 逐包加密，退出或断连立即释放资源。

<DocDemoCard caption="按需开启与销毁看屏通道的完整生命周期">
  <LiveViewDemo story />
</DocDemoCard>

## 5. 按需无障碍空间焦点导航（`PadFocusNavigationService`）

针对远距离投屏电视或单手快速点选弹窗按钮，焦点模式在独立串行队列执行有界 AX 树扫描（450ms 超时与 1200 节点上限），配合 `.nonactivatingPanel` 透明高亮框与 `AXObserver` 防抖重扫；退出焦点、Mac 菜单栏点「停止焦点」或断连时立即注销并释放状态。

## 6. 安全边界（V1 → V2）

新版客户端与 Mac 宿主通过可选的 **Ed25519 长期身份公钥 + 临时 X25519 密钥协商 + `ChaCha20-Poly1305` 双向帧加密** 保护控制通道；已绑定公钥的设备拒绝公钥不匹配或向明文 `.hello` 的降级攻击，同时兼容尚未绑定公钥的旧版客户端平滑过渡。
