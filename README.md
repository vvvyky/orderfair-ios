# 订货会 iOS 客户端 · 一键云编译（GitHub Actions）

不需要 Mac。GitHub 的 macOS 机器负责**编译**，你自己的 Windows 只负责**签名安装**（爱思助手 + Apple ID，免费，7 天有效）。

## 一键跑法（推荐）

1. 打开 GitHub → Settings → Developer settings → **Personal access tokens (classic)** → Generate new token，勾选 **repo** 和 **workflow** 两个权限，复制生成的令牌（只显示一次）。
2. 在本机 PowerShell 里执行：
   ```powershell
   cd E:\订货会系统\iOS云编译
   powershell -ExecutionPolicy Bypass -File .\一键云编.ps1
   ```
   按提示粘贴令牌（输入不回显），脚本会自动：建仓库 → 推代码 → 触发编译 → 等结果 → 把 `OrderFair-unsigned.ipa` 下载到项目根目录 `E:\订货会系统\`。
3. 产物出来后，用爱思助手「IPA 签名」→ 选 Apple ID → 签名 → 安装到 iPad。

## 手动跑法（不想给令牌）

1. 在 GitHub 网页 New repository 建一个仓库（Private 即可，免费每月 2000 分钟，一次编译约 5 分钟）；
2. 把本文件夹里的 **`.github`** 和 **`工程`** 两个目录整个拖进仓库上传；
3. 仓库 → Actions → 左侧 `build-unsigned-ipa` → Run workflow；
4. 跑完在该次运行页面底部下载 `OrderFair-unsigned-ipa`，解压得到 ipa。

## 参数

| 参数 | 默认 | 说明 |
| --- | --- | --- |
| arch | arm64 | 新 iPhone / 新 iPad 用 arm64 |
| deployment | 12.0 | 云端 Xcode 支持的最低系统版本 |

## 会编不出来 / 编了也装不上的情况

- **iPad 4（armv7 / iOS 10.3.3）**：云端 Xcode 15+ 已不支持 armv7，编不出可用包。这台只能用真 Mac + Xcode 11.7，或者直接用免证书 WebClip（`http://服务器IP:8080/orderfair.mobileconfig`）。
- **签名**：云端只出未签名 ipa，装不上是正常的，必须自己签。免费 Apple ID 7 天有效，到期重签一次（App 数据不丢）。
- 免费 Apple ID 同时最多 3 个自签 App，设备数量也有限制；正式对外分发才需要 99 美元/年的开发者账号。

## 私有仓库的注意点

- Private 仓库跑 Actions 会消耗每月 2000 分钟额度（macOS 按 10 倍计费），一次编译约 5 分钟 ≈ 50 分钟额度，够跑几十次；
- Public 仓库额度不限，但代码公开（只是这个 WebView 壳，不含服务端与数据）。
