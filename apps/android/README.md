# 云板 Android 客户端（`apps/android`）

原生 Kotlin + Jetpack Compose + 原生 `View` / `SurfaceView` 实现的云板（YunPad）安卓遥控端，与现有 macOS 端 `YunPadMac` **协议完全互通**（无需修改 Mac 端）。

## 核心特性

- **120Hz+ 原生触控板**：使用独立 Android `View` 处理多指触控与 `MotionEvent` 历史采样点（避免触发 Compose 重组），支持速度加速度、双击按住拖拽（含租约保活）、双指轻点/按住右键、三指中键、边缘单指滚动（通过 `setSystemGestureExclusionRects` 排除全面屏侧边返回冲突）、`Choreographer` 惯性滚动、光标模式与可选编程手势。
- **双通道低延迟通信**：
  - mDNS (`_yunpad._tcp`) 自动发现（兼容 API 28–36，持有 `MulticastLock` 与低延迟 `WifiLock`）。
  - V2 加密控制通道（Ed25519 长期身份 + X25519 临时协商 + `ChaCha20-Poly1305` 双向帧加密）。
  - 80 字节 `HMAC-SHA256` 认证 UDP 运动通道，支持区间同步与超时自动回退 TCP。
  - **直连 / USB-C 有线模式**：支持手动输入 IP 与端口，或配合 `adb reverse` 连接 `127.0.0.1`。
- **完整功能对齐**：随身看屏（`AES-256-GCM` + `MediaCodec` H.264 低延迟硬解直出 `SurfaceView`）、远程截屏与标注/OCR/分享、无障碍焦点导航、Mac 弹窗快捷提示、前台应用感知快捷栏与切换器、语音输入（跟随 Mac 上豆包或微信输入法的图标和快捷键，支持 48kHz 加密手机麦克风）、文本/图片/文件粘贴、飞鼠（已修正 Android 重力传感器轴向）、连接质量诊断与自定义快捷键。

## 模块结构

| 路径 | 职责 |
| :--- | :--- |
| `apps/android/pad-protocol/` | 纯 JVM Kotlin 协议、加密通道（`ControlWire`、`MotionWire`、`MicrophoneWire`、`LiveViewWire`）、手势运动学与单元测试 |
| `apps/android/app/` | Android 原生应用（`fun.yunle.pad`，`Debug` 自动追加 `.dev`），包含 NSD 发现、网络会话、硬件控制、`TouchpadView` 与 Compose UI |

## 构建与测试

在仓库根目录运行：

```bash
pnpm android:test   # 运行 pad-protocol 与 app 单元测试
pnpm android:build  # 编译 Debug APK（apps/android/app/build/outputs/apk/debug/app-debug.apk）
```

或在 `apps/android/` 目录下直接运行：

```bash
./gradlew :pad-protocol:test :app:testDebugUnitTest :app:assembleDebug
```

## 连接 Mac

1. **同一 Wi-Fi（推荐）**：打开 Mac 上的 `YunPadMac`，打开安卓版「云板」，点左上角「连接 Mac」选择发现的设备。首次连接请在 Mac 端核对 6 位设备码并点击「允许并记住」。
2. **USB-C 有线 / 公共 Wi-Fi 直连**：在「连接电脑 → 直连 / USB-C 有线模式」填入目标 IP 与端口；若通过 USB 线连接，可先在电脑端执行 `adb reverse tcp:<手机端口> tcp:<电脑云板端口>`，再连接 `127.0.0.1:<手机端口>`。
