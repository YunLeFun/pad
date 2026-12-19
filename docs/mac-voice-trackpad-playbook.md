# macOS Magic Trackpad + 微信输入法语音编程实战手册

这份手册沉淀了在只有 **Magic Trackpad**（或 Mac 投屏电视、靠在沙发上）场景下，通过 **微信输入法 3.0.4 + OpenGestures 1.0.0** 跑通「语音输入 → 补全/切模式 → 回车发送 → 一键撤回」全流程的实测经验与底层避坑点。

---

## 一、核心踩坑与底层原因

### 1. 为什么用单独的 `F6`，而不是 `Ctrl + Option + V` 或单按 `Fn`？

- **修饰键丢失问题**：微信输入法（`WeType.app` 3.0.4）内部 `ShortcutDetector.syncModifiersWithFlags` 通过独立的 **`flagsChanged` 事件**追踪修饰键状态；而部分手势工具（如 OpenGestures 的 `ActionRunner.tap`）只发带 flag 的 `keyDown` / `keyUp`，不发独立 `flagsChanged`，导致组合键容易漏触发。
- **长按 `Fn` 可能同时唤起微信和微信输入法**。如果两边都绑定了长按 `Fn`，建议在 Mac 版微信设置中关闭或更改语音快捷键，再将微信输入法的「启动语音输入」设为单按 `F6`，与云板默认按键一致。
- **单按 `Fn` 容易冲突**：`Fn`（地球仪键）常被 macOS 绑定给切换输入法、表情面板或听写，模拟触发非常不稳定。
- **为什么选 `F6`（`keyCode = 97`）**：微信输入法 3.0.4 官方允许「首键使用 `Command / Option / Control / Shift / Fn / Tab` 或 `F3-F6`」；单独的 `F6` 无修饰键依赖，且避开了 VS Code 的 `F5` 调试快捷键。

### 2. 微信输入法设置项核对

在 **微信输入法设置 → 语音输入** 中确认：

- **「启动语音输入」**（开关模式，不要选「按住说话」）：设为 **`F6`**（`voiceToggleShortcut_keyCodes = [97]`、`tapCount = 1`）。触控板轻拍是瞬间事件，必须绑开关模式：拍一次开始说话，再拍一次或按任意键结束。
- **「快捷键全局生效」**：必须开启（对应 MMKV 键 **`voiceToggleHotKey = 1`**），这样在英文输入法状态下也能直接拉起语音。
- **辅助功能权限**：`accessibilityPermission = 1`。

### 3. OpenGestures 首次配置坑点

- **预先创建 `~/.config/opengestures/config.json` 会跳过引导**：OpenGestures 检测到配置文件已存在时会判定 `isFirstRun = false`，不会主动弹出辅助功能授权提示，也不会自动注册进「系统设置 → 隐私与安全性 → 辅助功能」。解决方式是打开 OpenGestures 窗口 → 左侧 **`Permissions`** → 点击 **`Open Accessibility Settings…`** 手动勾选开启。
- **关闭自动更新**：本地从源码编译（ad-hoc 签名）后，若把 `checkForUpdates` 设为 `false`，可避免自动更新成 GitHub 签名版本导致代码签名变更、辅助功能授权失效。
- **关闭 `ignoreTapsWhileTyping`**：若希望打完字立刻四指轻拍呼出语音不被吞掉，建议设为 `false`。
- **防止内置默认手势接管系统操作**：在 `offered` 数组中写入 OpenGestures `v1.0.0` 全部 50 个内置 preset UUID，即可只保留自定义的 8 个语音/编程手势。

---

## 二、零延迟 8 绑定方案（Magic Trackpad）

为了避免 OpenGestures 的 `TapArbiter` 因同时绑定「同指数的单击 + 双击」而产生约 `550ms` 的等待延迟，下面这套配置**故意不把 `tap.4` 与 `doubletap.4` 混用，也不把 `tap.3` 与 `doubletap.3` 混用**，每个手势都是零延迟瞬发：

| 手势 | OpenGestures ID | 按键 | 用途 |
| :--- | :--- | :--- | :--- |
| **四指轻拍** | `tap.4` | `F6` | 开关微信输入法语音输入 |
| **三指物理点击（Stage 1）** | `click.3` | `Return` | 回车发送 / 确认提交（推荐日常轻按） |
| **三指重按（Stage 2）** | `forceclick.3` | `Return` | 回车发送 / 确认提交（用力深按） |
| **左指固定 + 右指轻点** | `tiptap.right` | `Tab` | 补全 / 确认建议 |
| **右指固定 + 左指轻点** | `tiptap.left` | `Shift + Tab` | 切换 AI CLI / 编辑器模式 |
| **三指双拍** | `doubletap.3` | `⌘Z` | **一键撤回刚说错的一整段语音** |
| **四指物理点击** | `click.4` | `Escape` | 打断 / 取消 / 关闭浮层 |
| **五指轻拍** | `tap.5` | `delete`（退格 `⌫`） | 向前删除一个字符 |

### 为什么 `click.3` 和 `forceclick.3` 要同时绑 `Return`？

在 OpenGestures 的 `GestureRecognizer.swift` 中：

- 普通三指按压触发的是 **`pressure stage == 1`（`click.3`）**，松手时上报；
- `forceclick.3` 要求继续用力按穿第二段 Force Touch 阻尼达到 **`pressure stage == 2`**，三指并按时往往较难触发或被系统压制；
- 两者在状态机里互斥（`maxStage == 1` 只发 `click.3`，`maxStage == 2` 只发 `forceclick.3`），同时绑定不会触发两次回车。

### 按删除范围选择操作

1. **单个或连续几个字符**。在 Magic Trackpad 上五指轻拍一次，或轻点云板的「退格」`⌫`，删除一个字符。在 iPhone 上按住 `⌫` 380 毫秒后开始连删，每隔 85 毫秒删除一次，松手或滑出按键即停。
2. **一句语音或一行输入**。在编辑器或聊天框中，三指双拍或点「撤回语音」发送 `⌘Z`，通常能撤回刚上屏的一整段语音。切到终端时，云板同一位置自动换成「清空行」`⌃U`，在常见的命令行中删除从光标到行首的内容。
3. **全部内容**。确认焦点在目标文本框内，点「全选」`⌘A`，核对选区后再点「退格」`⌫`。

---

## 三、可复用的 `~/.config/opengestures/config.json` 片段

> 文件权限建议保持 `0600`（目录 `0700`）。

```json
{
  "version": 2,
  "settings": {
    "alwaysShowDetails": false,
    "blockAppResponses": true,
    "checkForUpdates": false,
    "cornerSize": 0.1,
    "enabled": true,
    "ignoreTapsWhileTyping": false,
    "launchAtLogin": true,
    "sensitivity": 0.65,
    "showFeedback": true,
    "showMenuBarIcon": true
  },
  "bindings": [
    {
      "id": "A1B2C3D4-0001-4000-8000-000000000001",
      "gesture": "tap.4",
      "modifiers": [],
      "apps": [],
      "action": { "type": "keyboardShortcut", "key": "f6", "modifiers": [] },
      "enabled": true,
      "name": "语音输入 F6（四指轻拍）",
      "keepPointerStill": true
    },
    {
      "id": "A1B2C3D4-0002-4000-8000-000000000002",
      "gesture": "forceclick.3",
      "modifiers": [],
      "apps": [],
      "action": { "type": "keyboardShortcut", "key": "return", "modifiers": [] },
      "enabled": true,
      "name": "回车发送 ⏎（三指重按）",
      "keepPointerStill": true
    },
    {
      "id": "A1B2C3D4-0003-4000-8000-000000000003",
      "gesture": "tiptap.right",
      "modifiers": [],
      "apps": [],
      "action": { "type": "keyboardShortcut", "key": "tab", "modifiers": [] },
      "enabled": true,
      "name": "Tab 补全（右 TipTap）",
      "keepPointerStill": true
    },
    {
      "id": "A1B2C3D4-0004-4000-8000-000000000004",
      "gesture": "tiptap.left",
      "modifiers": [],
      "apps": [],
      "action": { "type": "keyboardShortcut", "key": "tab", "modifiers": ["shift"] },
      "enabled": true,
      "name": "切模式 Shift+Tab（左 TipTap）",
      "keepPointerStill": true
    },
    {
      "id": "A1B2C3D4-0005-4000-8000-000000000005",
      "gesture": "doubletap.3",
      "modifiers": [],
      "apps": [],
      "action": { "type": "keyboardShortcut", "key": "z", "modifiers": ["cmd"] },
      "enabled": true,
      "name": "撤回误识别语音 ⌘Z（三指双拍）",
      "keepPointerStill": true
    },
    {
      "id": "A1B2C3D4-0006-4000-8000-000000000006",
      "gesture": "click.4",
      "modifiers": [],
      "apps": [],
      "action": { "type": "keyboardShortcut", "key": "escape", "modifiers": [] },
      "enabled": true,
      "name": "取消/中断 Esc（四指点击）",
      "keepPointerStill": true
    },
    {
      "id": "A1B2C3D4-0007-4000-8000-000000000007",
      "gesture": "click.3",
      "modifiers": [],
      "apps": [],
      "action": { "type": "keyboardShortcut", "key": "return", "modifiers": [] },
      "enabled": true,
      "name": "回车发送 ⏎（三指点击）",
      "keepPointerStill": true
    },
    {
      "id": "A1B2C3D4-0008-4000-8000-000000000008",
      "gesture": "tap.5",
      "modifiers": [],
      "apps": [],
      "action": { "type": "keyboardShortcut", "key": "delete", "modifiers": [] },
      "enabled": true,
      "name": "退格删除 ⌫（五指轻拍）",
      "keepPointerStill": true
    }
  ]
}
```

---

## 四、向原生云板（YunPad）演进路线

1. **补齐完整 `flagsChanged` 注入**（已在 `PadHostCore/MacCGEventInjector` 实现）：支持单按裸 `Shift` 切微信输入法中英文、任意组合键与真正的按住说话（`keyState`）。
2. **客厅投屏 + iOS 近场收音**：靠在沙发上通过 `YunPad` iOS 端直接发送 `F6` 遥控 Mac 语音，或直接用 iOS 微信输入法 / 系统听写近场收音后秒传至 Mac 光标处（可选自动补 `Return`）。
3. **语音后自动回车与场景感知**：结合 `NSWorkspace` 当前前台应用动态切换按键面板（终端优先露出 `Ctrl+U`、`Ctrl+C`、`Tab`、`Shift+Tab`；编辑器/浏览器优先露出 `⌘Z`、`⌘+`、`⌘-`）。
4. **本地手势统一收口**：后续可将 `MultitouchSupport` 手势监听直接合入 `YunPadMac`，实现「Mac 桌前手势 + iPhone 局域网遥控 + 手柄」共用同一套编排规则。
