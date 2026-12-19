# 云板（YunPad）

云乐坊家族原生小产品 **YunPad**（`YunLeFun/pad`，`fun.yunle.pad` / `fun.yunle.pad.mac`）：面向 **Mac 投屏电视 / 桌前 Magic Trackpad 语音编程** 的零中转局域网（LAN / Apple AWDL）原生遥控与语音输入中枢。

## 为什么做云板？

- **显示与操控分离**：画面继续由 Mac 通过 HDMI / AirPlay 投到电视或大屏，iPhone 不做耗电视频解码，专注把**局域网直连、触控板跟手度、震动反馈、近场语音与高频按键**做到极致。
- **零账号、零中转、纯原生**：基于 Swift 6 + SwiftUI + `Network.framework`（开启 `includePeerToPeer = true`），同一 Wi-Fi 或 Apple 点对点（AWDL）直接连通。
- **真·原生事件注入**：macOS 伴侣端通过 `CGEvent` 完整发送 `flagsChanged` 事件，彻底解决第三方输入法（如微信输入法）无法识别模拟组合键或单按裸 `Shift` 切中英文的问题。

## 目录结构

| 路径 | 职责 |
| :--- | :--- |
| `packages/pad-apple/` | Apple 共享 Swift Package（`PadProtocol`、`PadHostCore`、`PadClientCore`），支持脱离 Xcode 独立运行 `swift test` |
| `apps/mac/` | macOS 菜单栏伴侣端（`YunPadMac`，`fun.yunle.pad.mac`），负责 Bonjour 广播、首次配对授权、前台 App 感知与 `CGEvent` 注入 |
| `apps/ios/` | iOS 原生遥控端（`YunPad`，`fun.yunle.pad`），提供 120Hz 多指触控板、Core Haptics 震动、语音/文本直传与前台感知按键面板 |
| `docs/mac-voice-trackpad-playbook.md` | 微信输入法 + Magic Trackpad（OpenGestures）实战沉淀手册 |
| `docs/architecture.md` | 局域网 / AWDL 双通道通信架构设计 |

## 快速开始

在仓库根目录使用 Node.js ≥ 24.15.0、pnpm 10.34.9、Xcode 和 XcodeGen。

```bash
pnpm apple:test  # 运行共享包测试
pnpm generate    # 生成 macOS 和 iOS 工程
pnpm check       # 依次执行测试、工程生成和双端无签名构建
```

生成后可分别打开 `apps/mac/YunPadMac.xcodeproj` 和 `apps/ios/YunPad.xcodeproj`。仅测试共享包时也可直接运行 `swift test --package-path packages/pad-apple`。

- 在 Mac 上首次运行 `YunPadMac` 后，点击菜单栏「云板」图标授权「辅助功能」权限。
- 将 iPhone 与 Mac 置于同一局域网（或保持 Wi-Fi/蓝牙开启以走 AWDL 点对点），打开 `YunPad` 后在顶部快捷卡片或菜单中选择目标 Mac 发起首次连接；连接成功并记住主机后，下次打开才会自动重连。
- 首次从新 iPhone 发起连接时，Mac 会弹出授权确认框并显示 6 位设备码；核对与手机一致后点击「允许并记住」，后续自动重连无需重复确认，也可随时在菜单栏「已信任设备」中撤销。
- 桌前仅使用 Magic Trackpad 时，可先参考 [docs/mac-voice-trackpad-playbook.md](docs/mac-voice-trackpad-playbook.md) 搭配 OpenGestures 使用。

## 触控板

拖动触控板下边缘的短条可放大触控区，向上拖可缩回。分栏时拖动右边缘的短条调整宽度。双击短条可恢复当前布局的默认大小，也可在「设置 → 触控与手势」调整或重置。高度和宽度分别保存在手机上。按键区放不下时，上下滑动即可查看更多按键。键盘打开时暂时使用自动布局。

在指针模式下，单指滑动移动指针，轻点左键，双击并按住第二下可拖拽。两指同时轻点时，第一根手指抬起即触发右键。双指静止按住约 180 毫秒也会触发一次右键。要滚动，请在双指落下后直接滑动。三指同时轻点发送中键。在文本光标模式下双指仍用于按词跳转。

在「设置 → 连接与安全 → 连接质量」查看指针当前使用的通道、往返时间和抖动。先在触控区滑动几秒再查看。统计复用已有 UDP 回包，屏幕显示时间不在测量范围内。

若同一 Wi-Fi 下出现周期性停顿，可在 iPhone 的「设置 → 连接与安全」和 Mac 的云板菜单同时打开「仅用局域网」。切换会重建连接。需要无路由器的点对点连接时，请在两端关闭此项。

## 粘贴手机图片

两端更新并连接后，先在 Mac 上点入支持图片的输入框。点手机输入栏左侧的图片按钮，从相册选择一张图片，或用系统「粘贴」按钮读取手机刚复制的图片。核对预览及应用名，再点「粘贴到…」。图片不触发自动回车，也不会清空文字草稿。

图片经手机缩放或压缩为单张静态图（最长边 2560 像素，最多 700 KiB），经现有 TCP 连接传到已配对的 Mac。请在可信网络中使用。Mac 临时写入 PNG，执行 ⌘V 后尝试恢复原剪贴板。回执只能确认 Mac 执行了粘贴，无法确认具体会话是否接收附件，请在发送前检查。

## 按键面板

点左上角齿轮，进入「关于与使用指南」查看首次连接步骤和常见问题。短按回车发送按钮上显示的按键，长按打开 Shift、Command、Option 等回车组合键菜单。

顶部显示已连接的 Mac 和当前应用的小图标。退格在回车下方靠右，按住连删，滑出按钮或抬手停止。左下方依次为撤回、复制、全选和更多功能。主面板保留 Tab（⇥）、Shift+Tab（⇧⇥）、全选（⌘A）、复制（⌘C）等常用操作。「更多功能」提供单独的 Shift 切换中英文、粘贴（⌘V）以及 Shift+回车。复制和粘贴使用 Mac 本机剪贴板。终端前台时「撤回」改为「清空行」，「中断」移到主面板。

长按语音按钮可切换默认输入方式。默认向 Mac 发 F6，需要在 Mac 输入法中绑定语音快捷键。选择「iPhone 听写」时，点「手机听写」打开输入框，再点系统键盘麦克风，确认文字后发送。云板不传输声音。

点「输入文字或听写」进入编辑，输入栏上方可切换「仅粘贴」和「粘贴并回车」。手机键盘回车只换行，有草稿时点纸飞机传送文字。面板回车默认发送 Return。在「设置 → 语音、回车与文字」可修改默认键，为 Codex 单独选择默认键，或在长按菜单置顶常用快捷键。自动回车和三指回车仍使用普通 Return。请在 Codex 通用设置里确认后续消息处理方式，只有同一对话有任务进行时才涉及排队，空闲时会直接发送。云板无法确认入队。需要先检查草稿时，关闭「文字粘贴后自动回车」再点纸飞机。

横滑快捷栏，点「切换应用」发送 ⌘Tab，前后切换会话或标签发送 ⌃⇧Tab 和 ⌃Tab。实际作用由前台应用决定。「设置 → 自定义快捷键」支持新增、编辑、删除与排序。Skydive 预设发送 ⌘D，请先确认 Mac 上的快捷键绑定。字母和数字扩展键需新版 Mac 端。开启敏感按键身份确认后，所有自定义按键都会请求验证。

「更多功能」也提供剪切、重做、查找、保存、新建标签、恢复标签和聚焦搜索。点「编辑」可混排内置操作和自定义快捷键，拖动右侧手柄排序，点眼睛切换显示。点「完成」将排列保存在本机。「恢复默认排列」会重新显示全部操作，不删除自定义快捷键，也不改变主面板。

### 可选的编程手势

从设置或「更多功能」开启，仅作用于云板指针模式。开启后取代三指中键。按住单指至少 0.2 秒，另一指轻点右边发送 Tab、左边发送 Shift+Tab。三指按住 0.36 秒后松开发送回车，三指双拍为 ⌘Z。四指轻点触发所选语音入口，四指按住后松开发送 Esc。五指轻点退格。系统辅助功能可能优先处理多指手势。

这些操作在 iPhone 上不依赖 OpenGestures。云板不会监听实体 Magic Trackpad 的触摸和压力，实体触控板上的自定义绑定仍由 OpenGestures 提供。

## 命名约定

中文名为「云板」。遵循云乐坊「内短外全」规范：仓库、目录、npm 包与域名在组织上下文内使用短名（`YunLeFun/pad`、`@yunlefun/pad`、`pad.yunle.fun`、目录 ID `pad`），Apple Bundle ID 为 `fun.yunle.pad`（iOS）与 `fun.yunle.pad.mac`（macOS）；英文展示名、Target 与对外分发突出全名 `YunPad` / `YunPadMac` / `yunpad`，协议与稳定标识（`_yunpad._tcp`、`_yunpad._udp`、`yunpad.*`、`yunpad.lastHostName`、`PadApple` 模块名）保持不变。

## 许可

[MIT](LICENSE)
