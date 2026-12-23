# 云板 Windows 宿主端（`apps/windows`）

纯 Go 实现的零依赖 Windows 伴侣端（`YunPadWin`），与现有 **iPhone / iPad / Android** 云板客户端使用**完全相同的 V2 协议**：

- **零额外依赖（兼容 Apple `mDNSResponder` / iOS `NWBrowser`）**：无需安装 Apple Bonjour，内置纯 Go RFC 6762 多网卡 mDNS 广播（`_yunpad._tcp.local.`，支持 `_services._dns-sd._udp.local.` 元查询、多播 `txID=0` 与 50 秒周期刷新）；同时支持手机端手动输入 IP 与端口直连。
- **V2 安全加密 + 80B UDP 极速通道**：完整实现 Ed25519 长期身份校验 + X25519 + `ChaCha20-Poly1305` 双向帧加密，首次连接弹出 Windows 原生 6 位配对码确认框，授权后 80B `HMAC-SHA256` UDP 通道回包测 RTT/抖动。
- **智能键位映射**：`⌘C / ⌘V / ⌘X / ⌘Z / ⌘A / ⌘F / ⌘S / ⌘T / ⌘W` 自动映射为 `Ctrl+*`、`⌘Tab → Alt+Tab`、`⌘Q → Alt+F4`、`⌃⌘Q → 锁屏`、`⌘Space → Win`，终端内保留 `Ctrl+C` / `Ctrl+U`，单按 `Shift` 切中英文。
- **剪贴板与远程截屏**：支持安全文本粘贴（自动备份/还原原剪贴板）、图片（`CF_DIB`）、文件（`CF_HDROP`）、前台应用感知与切换器、主显示器远程截屏与圈选标注。

## 运行与连接（iPhone / Android）

1. 将编译好的 `YunPadWin-amd64.exe`（Intel/AMD 64 位）或 `YunPadWin-arm64.exe`（Windows on ARM）复制到 Windows 电脑双击运行。
2. 首次启动若弹出 **Windows Defender 防火墙**提示，请勾选「专用网络」并点击「允许访问」。
3. 程序常驻右下角系统托盘（右键可点击「连接信息…」查看本机局域网 IP 与端口、清除已信任设备或退出）。
4. **iPhone 连接 Windows**：
   - **同 Wi-Fi 自动发现（推荐）**：打开 iPhone「云板」，轻点右上角电脑图标，在「附近的电脑（Mac / Windows）」中选择这台 Windows。
   - **手动直连（备选）**：若路由器开启 AP 隔离或防火墙拦截 UDP 5353，在「连接电脑 → 手动直连（Windows / 跨网段）」填写 Windows 托盘显示的 IP 和端口，点「直连此电脑」。连接成功后会保存在「常用设备」，下次一键重连。
5. 核对 Windows 弹窗与 iPhone/Android 屏幕上一致的 **6 位配对码**，点击「是」允许并记住即可。

> **iPhone 语音输入小贴士**：控制 Windows 时，推荐点云板输入栏「输入文字」使用 **iPhone 系统键盘听写**（识别准确、说完点纸飞机直接安全粘贴到 Windows 光标处），无需在 Windows 安装微信输入法。

*(命令行调试可加 `--console --port 58956 --name MyPC` 参数。)*

## 构建与测试

在仓库根目录运行：

```bash
pnpm windows:test   # 运行协议、加密、mDNS、键位与端到端集成测试
pnpm windows:build  # 交叉编译 YunPadWin-amd64.exe 与 YunPadWin-arm64.exe 到 apps/windows/dist/
```

## 当前限制

- 暂不支持 Windows 端「随身看屏」（实时 H.264 视频流）、Windows OCR 与无障碍焦点导航；主机在 `.hostState` 中已正确声明能力位，手机端会自动禁用对应未支持入口。
