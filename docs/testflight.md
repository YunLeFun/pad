# 云板 iOS 本地发布检查

## 版本与范围

- 使用 XcodeGen 工程 `apps/ios/YunPad.xcodeproj`、Scheme `YunPad` 和 Release 配置。版本来自 `apps/ios/project.yml`，本次为 0.1.0（3），最低版本 iOS 17.0。
- 正式标识为 `fun.yunle.pad`。开发版为 `fun.yunle.pad.dev`，数据容器独立。只在被忽略的 `Config/Local.xcconfig` 维护本机团队配置。
- 本次仅分发到「云板内测组」，未新增成员或发送邀请。Mac 菜单栏端仍需独立安装，不在 iOS 归档中。

## 本轮核验

- Xcode 27.3 完成真机 Release 归档。归档签名校验通过，主程序和 dSYM 的 UUID 一致，内含的隐私清单与源码一致。签名为 Apple Development，不能直接用作分发包。
- 复核权限文案、本地网络用途、Bonjour TCP 服务和 UserDefaults 声明。Mac 端采用辅助功能注入按键，首次使用需在 Mac 端授权。发布前仍需核对 App Store 隐私问卷与加密出口合规答复。
- 共享包 149 项测试通过。Mac 和 iPhone 15 Pro 已原位安装开发版 0.1.0（2），启动后观察到 TCP 连接。
- 之前的界面检查使用模拟器。iPhone 15 Pro 模拟器验证了竖屏和横屏长按菜单、底排按键可达性。iPhone Duo 模拟器使用 Device Hub 切换内外屏，在两种尺寸下验证菜单及键盘。测试环境使用模拟连接状态，不会把演示按键发往实际桌面。
- 使用现有的 `YunPad AppStore` 分发描述文件导出仅限内测的 IPA，已核验正式标识、版本、签名、调试权限和隐私清单。同一 IPA 已通过 Apple `altool --validate-app` 验证。导出时将 `/usr/bin` 放在 PATH 首位，避免 Xcode 打包时混用两种 rsync。
- 构建 2 上传后因 Siri 描述含设备名称被拒（90626）。构建 3 已改用“电脑”和“手机”，通过服务器处理（`VALID`），仅关联「云板内测组」。本次核验时组内 0 人，状态为 `READY_FOR_BETA_TESTING`。

## 真机回归与发布

控制协议已升至 v2。测试前先更新 Mac，旧版会在握手时提示协议不兼容。Mac 需单独分发。

1. 选定窗口和画质后切到其他应用，连续切回几次，确认看屏恢复且没有重复开流。
2. 后台期间重启 Mac 端云板，回前台确认能重连并恢复原窗口。探活等待 1 秒，重新发现主机、握手和首帧加载另计。
3. 主动关闭看屏后再切换应用，确认不自动看屏。手动断开后确认不会重连。
4. 确认内测组有获授权的测试员后，再核验构建状态是否为 `IN_BETA_TESTING`。
5. 使用 TestFlight 正式标识复验首次启动、设备码配对、撤销授权、前后台重连、横竖屏和折叠过程中草稿留存。在真实 Mac 上复验语音快捷键、会话切换、Codex 排队和 Skydive。

参考 [Apple TestFlight](https://developer.apple.com/testflight/) 和 [iPhone Duo 适配说明](https://developer.apple.com/videos/play/tech-talks/111461/)。
