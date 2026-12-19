# 云板 iOS 本地发布检查

## 版本与范围

- 使用 XcodeGen 工程 `apps/ios/YunPad.xcodeproj`、Scheme `YunPad` 和 Release 配置。版本来自 `apps/ios/project.yml`，本次为 0.1.0（1），最低版本 iOS 17.0。
- 正式标识为 `fun.yunle.pad`。开发版为 `fun.yunle.pad.dev`，数据容器独立。只在被忽略的 `Config/Local.xcconfig` 维护本机团队配置。
- 仅做本地核验，不上传、不改开发者账号、不向测试者发送邀请。Mac 菜单栏端仍需独立安装，不在 iOS 归档中。

## 本轮核验

- Xcode 27.3 完成真机 Release 归档。归档签名校验通过，主程序和 dSYM 的 UUID 一致，内含的隐私清单与源码一致。签名为 Apple Development，不能直接用作分发包。
- 复核权限文案、本地网络用途、Bonjour TCP 服务和 UserDefaults 声明。Mac 端采用辅助功能注入按键，首次使用需在 Mac 端授权。发布前仍需核对 App Store 隐私问卷与加密出口合规答复。
- 共享包 59 项测试通过。iPhone 15 Pro 模拟器验证了竖屏和横屏长按菜单、底排按键可达性。iPhone Duo 模拟器使用 Device Hub 切换内外屏，在两种尺寸下验证菜单及键盘。测试环境使用模拟连接状态，不会把演示按键发往实际桌面。
- 尝试仅在本机导出内部测试 IPA 时，Xcode 找不到匹配正式标识的 iOS App Store 描述文件。未启用在线签名更新，未生成 IPA，未进行 Apple 服务器验证。归档检查不能替代分发验证。

## 后续获准发布时

1. 在目标团队确认正式标识、App Store Connect 记录、内部组及可用构建号。当前构建号未在服务器确认。保存对应源码快照和签名归档。
2. 配置匹配的分发描述文件，按 `method=app-store-connect`、`destination=export`、`testFlightInternalTestingOnly=true`、`manageAppVersionAndBuildNumber=false` 仅导出本地 IPA。
3. 核对分发证书、描述文件、正式标识、版本、内部标记、隐私清单和调试权限。对同一 IPA 完成 Apple 包验证后再上传，并确认后台处理成功及仅分配给指定内部组。
4. 使用 TestFlight 安装验证首次启动、设备码配对、撤销授权、前后台重连、横竖屏和折叠过程中草稿留存。在真实 Mac 上复验语音快捷键、会话切换、Codex 排队和 Skydive。

参考 [Apple TestFlight](https://developer.apple.com/testflight/) 和 [iPhone Duo 适配说明](https://developer.apple.com/videos/play/tech-talks/111461/)。
