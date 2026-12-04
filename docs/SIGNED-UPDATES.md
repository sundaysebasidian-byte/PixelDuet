# Pixel Duet 安装更新

正式签名版会在后台下载并验签，准备好后才提示「安装并重启」。点「稍后」可以继续使用，仍可从菜单栏的「更新」安装。不点击就不会安装，正常退出也不会安装。当前版本运行期间，已下载的安装包不需要再次联网；如果退出后重新打开，应用会重新检查。预览包不具备自动安装能力。

## 首次发行

1. 在受控 Mac 上确认已有的 Developer ID Application、Apple 公证配置和 Pixel Duet 专用 Ed25519 签名账户。对照并提交公钥到 `Packaging/Updates/public-ed25519.txt`，不要把私钥放入仓库、日志或聊天。不要复用另一项目的更新密钥。
2. 提升 `CFBundleShortVersionString` 和整数 `CFBundleVersion`。使用干净候选提交，设置 `PIXEL_SIGNED_UPDATES=1`、`PIXEL_DEVELOPER_ID`、`PIXEL_NOTARY_PROFILE`、`PIXEL_UPDATE_TEAM`，运行 `bash Packaging/build.sh <新输出目录>`。
3. 对安装包做同签名、安装及重启验收。第一份正式签名版需手动安装一次，0.1.3 和之前版本不能自行切换到此受信渠道。

## 后续发行

1. 用 `Packaging/Updates/stage-appcast.sh` 从验收后的 ZIP 生成签名更新列表。它要求已验证的 Sparkle 2.10.1 工具目录和专用 `PIXEL_SPARKLE_ACCOUNT`；上一版参数必须是实际发布的签名列表，只有从未发布过列表才可传 `--first-release`。
2. 先把脚本输出的验收 ZIP 上传到与版本完全对应的公开 GitHub Release。用无登录下载验证远端安装包 SHA-256 与本地相同，再把生成的 XML 原样发布至默认分支的 `updates/appcast.xml`。不要覆盖已发布版本的 ZIP，不要手工改签名后的 XML。
3. 用可回滚的隔离安装验收正常退出不安装、无网络立即安装并重开、坏签名或回退版本不安装。安装位置不可写时，遵循 macOS 的授权提示。验证未过则不发布或启用。
