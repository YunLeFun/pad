# 云板（YunPad）个人开发者发布与上架手册

云板完全支持**个人 Apple Developer Program 账号（\$99/年）**独立打包、公证、测试与上架。双端发布路线如下：

- **iOS 端（`fun.yunle.pad`）**：通过 **TestFlight**（内部/公开测试）与 **App Store** 正式上架。
- **macOS 伴侣端（`fun.yunle.pad.mac`）**：由于需要非沙盒（`ENABLE_APP_SANDBOX: NO`）调用辅助功能注入全局键鼠事件，**不走 Mac App Store**；采用个人账号的 **Developer ID Application** 签名 + Apple 公证（Notarize）+ DMG 分发（GitHub Releases / `pad.yunle.fun` / Homebrew Cask）。

---

## GitHub Actions 自动发版

- **iOS** 每次推送到 `main` 后，等待 CI 全部通过。仅发布仍是主分支最新提交的构建，PR 不发版。按营销版本查询 App Store Connect 已处理和上传中的构建号，取下一个可用号与工程构建号中的较大值，只改运行器工作区。上传前验证内测标记、签名、隐私清单、Apple 校验结果和哈希。仅关联「云板内测组」，回读确认 `IN_BETA_TESTING`。重新运行发布会分配新构建号，上传后超时先查 App Store Connect。
- **macOS** 先递增 `apps/mac/project.yml` 中的营销版本和构建号，运行 `pnpm generate` 并提交工程。确认提交已进入 `main` 后，在该提交上创建并推送 `macos-vX.Y.Z` 标签。标签工作流只负责调度，发布工作流从 `main` 启动，校验标签祖先和版本，检出对应提交，运行检查、签名、公证并发布 GitHub Release 和 R2。不可覆盖已发布的 DMG。
- **手动运行** 在 Actions → Apple Release 选择 `main`、平台和模式。`verify` 只检查，`publish` 需要填写说明。Mac 发布需指定已存在的版本标签。请勿在标签已触发自动发版时重复调度。
- **应用内更新** 从 Mac 0.1.2 起，正式版按 Sparkle 默认周期检查并下载更新，菜单栏「更新」可手动检查或更改偏好。旧版需要先手动安装一次带更新功能的版本。开发版不查更新。iOS 仍由 TestFlight 管理。
- **凭据** 仅在限制为 `main` 的 GitHub Environment 中配置。两个平台各自需要 `APPLE_TEAM_ID`、`APPLE_P12_BASE64`、`APPLE_P12_PASSWORD`、`ASC_KEY_ID`、`ASC_ISSUER_ID` 和 `ASC_PRIVATE_KEY_BASE64`。`apple-ios` 使用 Apple Distribution 和 `APPLE_PROFILE_BASE64`（YunPad AppStore）。`apple-macos` 使用 Developer ID Application、R2 发布凭据和 `SPARKLE_PRIVATE_KEY`。更新签名钥匙串账号为 `fun.yunle.pad.mac`，私钥必须匹配已安装版本的公钥。不要随版本重新生成。
- **更新源** 先验证 DMG 对外可下载，再上传签名清单 `https://dl.yunle.fun/pad/appcast.xml`。发布工作流保留签名清单、DMG 和校验文件 30 天。上传中断后优先用同一批产物恢复，避免重新公证导致同版本哈希冲突。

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
     homepage "https://pad.yunle.fun/"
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
   - **隐私政策 URL**：`https://pad.yunle.fun/privacy`（对应 [apps/site/privacy.md](../apps/site/privacy.md)）
   - **技术支持 URL**：`https://pad.yunle.fun/` 或 `https://github.com/YunLeFun/pad/issues`
   - **App 隐私营养标签**：选择「不从此 App 收集数据」（与 `apps/ios/Resources/PrivacyInfo.xcprivacy` 一致）
   - **屏幕截图**：准备 iPhone 6.7"/6.9" 真实无隐私数据截图（建议包含主触控板、长按组合键、随身看屏）

4. **App Review 补充资料（Guideline 2.1）**

   云板 1.0（11）的[英文审核备注与回复正文](app-review-notes.txt)覆盖用途、配对与操作、外部依赖、地区、内容授权和内购。后续版本先核对版本号、伴侣端链接和功能变化。

   - 在最新正式版系统的真机上测试送审构建。Mac 打开空白的「文本编辑」文档，避免录入私人信息。开启勿扰，在主屏幕开始系统录屏，第一步点开云板。展示选择 Mac、首次配对时核对六位码并在 Mac 批准、连接成功、开启看屏并选中文档、移动指针、发送 Hello、看到文字出现、关闭看屏。保留启动过程与操作结果。不得用模拟器或模拟连接代替。
   - 回放确认清晰、无隐私信息后，上传至审核附件并注明文件名，或提供经未登录验证可播放的链接。在 App Review Information 的 Notes 和原审核对话中都写明视频位置，并附完整英文正文。上传前不要声称已附视频。
   - 回复开头可用 “Hello App Review, thank you for reviewing YunPad. The physical-device recording starts with app launch and demonstrates pairing and remote control.” 紧接着填入实际附件名或链接和英文正文。确认两处材料一致后再回复。


---

## 4. 上架与更新 `pad.yunle.fun`

1. **自动部署**：`apps/site/` 基于 VitePress 构建（`pnpm site:build`，产物输出至 `apps/site/.vitepress/dist`），已通过 Cloudflare Pages 项目 `pad-yunle-fun` 绑定 GitHub 仓库 `YunLeFun/pad`（`main` 分支），推送到 `main` 后自动构建并发布到 `https://pad.yunle.fun/`；公共品牌与预览资源位于 `apps/site/public/`（`icon.svg`、`favicon.ico`、`apple-touch-icon.png`、`yunpad.webp`、`duo-outer.webp`、`duo-inner.webp`、`return.webp`）。
2. **自定义域名与 DNS**：Cloudflare Zone `yunle.fun` 已配置 DNS only CNAME `pad` → `pad-yunle-fun.pages.dev`，并在 Pages 项目绑定 `pad.yunle.fun`。
3. **更新下载地址**：
   同步更新 [DownloadDialog.vue](../apps/site/.vitepress/theme/components/DownloadDialog.vue) 与 [apps/site/download/index.md](../apps/site/download/index.md) 中的 TestFlight / Mac DMG 下载链接后提交并推送至 `main`，即可自动更新站点。

---

## 5. 公开发布前安全提示

如 [docs/architecture.md](architecture.md) 所述，当前 V1 控制通道仍为明文 TCP（随身看屏媒体流已采用每会话随机密钥 `AES-256-GCM` 加密，但密钥目前经 V1 控制通道下发）。正式面向大众推广前，请保持在下载页与隐私政策中明示「仅建议在可信个人局域网使用」，并在 V2 优先升级控制通道为认证加密传输。

### 从已签名的 GitHub Release 恢复 R2

当 GitHub 上已有公证 DMG 和对应的签名 `appcast.xml`，但 R2 尚未发布时，在 Apple Release 中选择 `main`、`macos`、`publish`，填写原标签和恢复说明，勾选 `restore`。此路径使用 Linux 运行器，验证标签、版本、公钥签名、下载地址和体积后复用原文件，不重新签名，不改写 GitHub Release。正式更新源已经具有同等或更高构建号时会停止。
