---
title: 快速上手与交互演示
---

# 快速上手与交互演示

安装 iOS 端与 Mac 菜单栏伴侣端后，即可在局域网 Wi-Fi 或 Apple 点对点（AWDL）下零账号、零中转直连使用。

## 首次配对

1. 打开 Mac 菜单栏里的云板，按提示授予「辅助功能」权限。
2. 将 iPhone 和 Mac 连到同一 Wi-Fi（或保持蓝牙与 Wi-Fi 开启走点对点连接），允许本地网络访问，在手机右上角选择电脑。
3. 核对两端的 6 位设备码，在 Mac 上点「允许并记住」。

<DocDemoCard caption="点击按钮逐步体验首次配对与本地直连">
  <PairingDemo />
</DocDemoCard>

## 触控板三种模式

左上角支持在 **指针 / 光标 / 焦点** 间一键切换：

- **指针模式**：单指移动、双指轻点右键、双指滑动滚动，也可从左右边缘单指起滑滚动。
- **光标模式**：单指微调插入点、双指按词跳转。
- **焦点模式**：按需扫描前台窗口与弹窗控件并在 Mac 上显示悬浮高亮框，支持四向键长按连跳或轻扫选按钮、一键直达输入框、窗口变化自动跟随；退出或从 Mac 菜单栏停止即零后台开销。

<DocDemoCard caption="在模拟触控区拖动或点击试试指针与右键">
  <TouchpadDemo mode="move" guide />
</DocDemoCard>

<DocDemoCard caption="体验单指逐字微调与双指按词跳转">
  <CaretDemo />
</DocDemoCard>

<DocDemoCard caption="体验四向焦点跳转、一键输入框与退出零开销">
  <FocusDemo />
</DocDemoCard>

## 语音、草稿与会话

- 长按语音按钮可切换 **Mac 微信输入法（F6）**、**iPhone 听写** 或 **iPhone 麦克风（Core Audio Tap）**。
- 手机键盘回车换行，纸飞机传送草稿，等待 Mac 返回 `.pasteResult` 确认后才清理未改动的草稿。
- 长按回车可选 `Return` / `⇧Return` / `⌘Return` 等组合键；轻点顶部应用名快速切换运行中的应用，Codex 前台时支持项目会话浏览与直达。

<DocDemoCard caption="切换语音源、编辑多行草稿并尝试发送与长按组合键">
  <WritingDemo />
</DocDemoCard>

## 按需看屏与远程截屏

离桌时可在 Mac 端按需开启「屏幕录制」权限，使用随身看屏与远程截屏标注。关闭页面即停止采集，看屏期间 Mac 菜单栏会显示眼睛图标并支持一键停止。

::: warning 安全提示
当前 V1 控制通道（含看屏会话密钥交换）仍为明文 TCP，请仅在可信个人局域网或 Apple 点对点连接中使用。
:::

<DocDemoCard caption="开启后可点按镜像窗口、冻结标注，或从 Mac 菜单栏一键停止">
  <LiveViewDemo />
</DocDemoCard>
