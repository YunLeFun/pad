---
title: 获取体验版
---

# 获取体验版

云板目前处于公开体验阶段，可同时安装 iOS 端与 Mac 菜单栏伴侣端开始使用。

| 平台 | 要求 | 获取方式 |
| :--- | :--- | :--- |
| **iPhone / iPad** | iOS 17.0 或更高版本 | [通过 TestFlight 加入](https://testflight.apple.com/join/7fDMkuy6) |
| **Mac 菜单栏伴侣端** | macOS 14.0 或更高版本（Apple 已公证） | [下载 v0.1.0 DMG](https://github.com/YunLeFun/pad/releases/download/v0.1.0/YunPadMac-0.1.0.dmg) |

## 安装后三步开始

1. 打开 Mac 上的「云板」，按提示授予「辅助功能」权限。
2. 将 iPhone 与 Mac 连入同一 Wi-Fi，或保持蓝牙与 Wi-Fi 开启走 Apple 点对点直连。
3. 在手机右上角选择 Mac，核对两端一致的 **6 位设备码**，在 Mac 上点击「允许并记住」。

## 从源码构建

开发者可以直接访问 [github.com/YunLeFun/pad](https://github.com/YunLeFun/pad) 获取完整源码：

```bash
pnpm apple:test  # 运行共享 Swift Package 单元测试
pnpm generate    # 使用 XcodeGen 生成 macOS 与 iOS 工程
pnpm check       # 依次执行测试、工程生成和双端无签名构建
```

::: tip 纯本地 · 零账号
云板坚持零账号、零广告、零第三方统计、零云端中转。当前 V1 控制通道仍为明文 TCP，建议仅在可信个人局域网或 Apple 点对点连接中使用。详见 [隐私政策](/privacy)。
:::
