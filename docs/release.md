# 云板（YunPad）个人开发者发布与上架手册

云板完全支持**个人 Apple Developer Program 账号（\$99/年）**独立打包、公证、测试与上架。双端发布路线如下：

- **iOS 端（`fun.yunle.pad`）**：通过 **TestFlight**（内部/公开测试）与 **App Store** 正式上架。
- **macOS 伴侣端（`fun.yunle.pad.mac`）**：由于需要非沙盒（`ENABLE_APP_SANDBOX: NO`）调用辅助功能注入全局键鼠事件，**不走 Mac App Store**；采用个人账号的 **Developer ID Application** 签名 + Apple 公证（Notarize）+ DMG 分发（GitHub Releases / `www.yunle.fun/apps/pad/` / Homebrew Cask）。

---

## 1. 个人开发者账号前置准备

1. **本地签名配置（绝不提交 Git）**
   在被 `.gitignore` 忽略的两个本地文件中写入你的 10 位个人 Team ID：
   - `apps/ios/Config/Local.xcconfig`
   - `apps/mac/Config/Local.xcconfig`
   ```xcconfig
   DEVELOPMENT_TEAM = YOURTEAMID
   ```
2. **macOS 公证证书与钥匙串凭证（仅需一次）**
   - 在 Xcode → Settings → Accounts → Manage Certificates 中创建 **Developer ID Application** 证书。
   - 在 [appleid.apple.com](https://appleid.apple.com) 生成 App 专用密码，保存到本机钥匙串（示例名称 `yunpad-notary`）：
     ```bash
     xcrun notarytool store-credentials "yunpad-notary" \
       --apple-id "your@email.com" \
       --team-id "YOURTEAMID" \
       --password "xxxx-xxxx-xxxx-xxxx"
     ```
3. **发布前全量自检**
   ```bash
   pnpm check
   ```
   确认共享包测试、XcodeGen 生成及双端构建全部通过，再核对 `apps/ios/project.yml` 与 `apps/mac/project.yml` 的 `MARKETING_VERSION` 与 `CURRENT_PROJECT_VERSION`。

---

## 2. macOS 伴侣端公证与 DMG 打包

仓库已内置本地脚本 [scripts/release-mac.sh](../scripts/release-mac.sh)，执行 archive → Developer ID 导出 → 制作 DMG → 可选公证与装订 → 签名/Gatekeeper 验证（不自动上传）：

```bash
# 先干跑检查参数与命令
pnpm release:mac --dry-run

# 仅本地导出 Developer ID App + DMG
pnpm release:mac

# 导出并自动提交 Apple 公证与装订（钥匙串凭证）
pnpm release:mac --notarize-profile yunpad-notary

# 或直接复用本机 ~/.asc/config.json 中的 App Store Connect API 密钥公证
pnpm release:mac --notarize-asc
```

产物默认输出至 `build/release/mac/YunPadMac-<version>.dmg`。完成后：

1. 在干净的 macOS 用户/虚拟机验证双击打开 DMG、拖入「应用程序」并无 Gatekeeper 拦截。
2. 上传至 [GitHub Releases](https://github.com/YunLeFun/pad/releases)，记下直链与 SHA-256（`shasum -a 256 build/release/mac/YunPadMac-*.dmg`）。
3. （可选）维护个人 Homebrew Tap 时，可参考以下 Cask 模板：
   ```ruby
   cask "yunpad" do
     version "0.1.0"
     sha256 "<SHA256>"
     url "https://github.com/YunLeFun/pad/releases/download/v#{version}/YunPadMac-#{version}.dmg"
     name "YunPad"
     desc "Local LAN/AWDL companion host for YunPad iPhone trackpad"
     homepage "https://www.yunle.fun/apps/pad/"
     app "YunPadMac.app"
   end
   ```

---

## 3. iOS 端 TestFlight 与 App Store 上架

1. **本地导出 IPA**
   仓库已内置 [scripts/export-ios.sh](../scripts/export-ios.sh)（读取 `apps/ios/Config/Local.xcconfig`）：
   ```bash
   # 先干跑检查命令
   pnpm export:ios --dry-run

   # 仅导出 TestFlight 内部测试包
   pnpm export:ios --internal-only

   # 导出 TestFlight 公开测试 / App Store 正式包
   pnpm export:ios

   # 指定本机已安装的 App Store 分发描述文件（离线/手动签名导出）
   pnpm export:ios --profile "YunPad AppStore"
   ```
   产物位于 `build/release/ios/`（`*.ipa`）。

2. **上传至 App Store Connect**
   使用 Apple **Transporter** 或 Xcode Organizer 上传导出的 `.ipa`。`apps/ios/Config/Info.plist` 已声明 `ITSAppUsesNonExemptEncryption = false`，避免每次构建卡在出口合规确认。

3. **App Store Connect 填写清单**
   - **Bundle ID**：`fun.yunle.pad`
   - **隐私政策 URL**：`https://www.yunle.fun/apps/pad/privacy.html`（对应 [apps/site/privacy.html](../apps/site/privacy.html)）
   - **技术支持 URL**：`https://www.yunle.fun/apps/pad/` 或 `https://github.com/YunLeFun/pad/issues`
   - **App 隐私营养标签**：选择「不从此 App 收集数据」（与 `apps/ios/Resources/PrivacyInfo.xcprivacy` 一致）
   - **屏幕截图**：准备 iPhone 6.7"/6.9" 真实无隐私数据截图（建议包含主触控板、长按组合键、随身看屏）

4. **App Review 审核备注模板（规避 Guideline 2.1 / 4.2 打回）**
   > 云板（YunPad）是一款无需登录、纯本地局域网/AWDL 的 iPhone 无线触控板与随身看屏工具，需配合免费的 macOS 菜单栏伴侣端（`YunPadMac`，下载地址：`https://www.yunle.fun/apps/pad/`）使用。
   >
   > 由于审核环境可能无法直接配对局域网 Mac，我们已附上真机实拍操作演示视频（演示首次 6 位设备码配对、单指移动/双指滚动/右键、语音与文本直传、自定义快捷键及按需随身看屏）：`<在此填写视频链接>`。
   >
   > 所有网络通信仅在用户个人局域网或 Apple 点对点连接中进行，零账号、零追踪、零云端中转。

---

## 4. 上架与更新 `www.yunle.fun/apps/pad/`

1. **部署静态目录**：将 `apps/site/` 下全部文件部署到 `www.yunle.fun/apps/pad/`：
   - `index.html`、`privacy.html`、`site.css`、`wave.svg`、`yunpad.webp`、`duo-outer.webp`、`duo-inner.webp`、`return.webp`
2. **尾斜杠 301 重定向（必做）**：确保访问 `/apps/pad` 自动 **301 重定向到 `/apps/pad/`**，否则相对路径 `site.css` / `wave.svg` / `*.webp` 会解析错误。
3. **上线后追加下载地址**：
   打开 [apps/site/index.html](../apps/site/index.html)，在 `<dialog id="download">` 中找到两处 `TODO` 注释，把占位 `.dl-badge` 替换为真实的 `.dl-link`（TestFlight 公开链接 & Mac DMG Release 链接），重新部署 `apps/site/` 即可。

---

## 5. 公开发布前安全提示

如 [docs/architecture.md](architecture.md) 所述，当前 V1 控制通道仍为明文 TCP（随身看屏媒体流已采用每会话随机密钥 `AES-256-GCM` 加密，但密钥目前经 V1 控制通道下发）。正式面向大众推广前，请保持在下载页与隐私政策中明示「仅建议在可信个人局域网使用」，并在 V2 优先升级控制通道为认证加密传输。
