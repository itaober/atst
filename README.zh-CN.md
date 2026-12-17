<div align="center">

<img src="docs/icon.png" alt="" width="88" height="88">

# atst

macOS 菜单栏翻译工具。划词、截图、手动输入，装好就能用，无需注册。

[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white)](#安装)
[![Version](https://img.shields.io/badge/version-v0.10.0-blue)](https://github.com/itaober/atst/releases/latest)
[![License](https://img.shields.io/badge/license-Apache--2.0-orange)](./LICENSE)

**[下载 atst.dmg](https://github.com/itaober/atst/releases/latest/download/atst.dmg)** · [English](./README.md) · [更新](#更新) · [使用](#使用) · [隐私](#隐私)

</div>

<p align="center">
  <img src="docs/screenshots/popover-light.png" alt="气泡指向选中的单词" width="720">
</p>
<p align="center">
  <img src="docs/screenshots/popover-dark.png" alt="深色模式下的 AI 解释" width="49%">
  <img src="docs/screenshots/pinned.png" alt="拖出来放在文字旁边的译文" width="49%">
</p>

## 安装

**Apple 芯片 · macOS 14 或更高版本**。Intel Mac 请[从源码构建](#从源码构建)。

只需下载 `atst.dmg`。打开后将 **atst** 拖到「应用程序」，再从那里启动。发布页上的 `appcast.xml` 由应用自动读取。

> **首次打开提示「Apple 无法验证」？** atst 尚未经过 Apple 公证。
>
> 1. 关闭提示，核对安装包与[发布页](https://github.com/itaober/atst/releases/latest)的 SHA-256 是否一致。
> 2. 确认一致且信任来源后，在 **系统设置 → 隐私与安全性** 找到 atst，点 **仍要打开** 并确认。[查看 Apple 说明](https://support.apple.com/zh-cn/102445)

<details>
<summary>如何核对下载的文件</summary>

如果文件在「下载」文件夹，在终端运行 `shasum -a 256 ~/Downloads/atst.dmg`。将结果开头的 64 个字符与对应版本发布页末尾的校验值对比。不一致就不要安装。

</details>

**试一下**　点击菜单栏 **atst → 试译示例**，按回车查看译文。

## 更新

从 **v0.7.0** 起，atst 启动时会从 GitHub 检查一次更新，运行期间每小时检查一次。无需登录 GitHub 或配置签名。

| 你看到的入口 | 怎么更新 |
| --- | --- |
| 版本号（v0.7.0 及以后） | 在菜单栏打开 atst，点版本号，在弹出的菜单中选「检查更新」或「查看发布说明」。 |
| 菜单栏 **atst → 更新** | 点「更新」后，atst 才会下载、验证、安装并重启。左侧圆环显示进度，设置和术语表会保留。 |
| v0.6.0 没看到「更新」 | 退出并重新打开 atst 可立即检查，也可以在距上次检查满 4 小时后打开菜单。 |
| 点「新版」跳到 GitHub（v0.5.0 及更早版本） | 退出 atst，按[安装步骤](#安装)手动升级一次。在访达选「替换」后重新打开，之后就能在应用内更新。 |

下载或验证失败会保留当前版本。升级后，macOS 可能要求重新授权。

## 使用

| 翻译方式 | 操作 |
| --- | --- |
| 划词 | 选中文字，按 **⌥D**。读不到选区时可以手动输入。 |
| 截图 | 按 **⌥S** 框选区域，或按空格键选择窗口。 |
| 手动输入 | 点击 **atst → 输入翻译**。回车翻译，**Shift + 回车**换行。 |

划词需要「辅助功能」（macOS 27 叫「设备控制和数据访问」，27.3 起叫「系统与 App 保护覆盖」），截图需要「屏幕录制」（macOS 15 起叫「录屏与系统录音」）。第一次按快捷键时，atst 会说明要开什么并打开系统设置，把 atst 拖进列表就行。macOS 27.3 起改为点列表下方的 + 添加 atst，并选对整台 Mac 生效的那项，atst 会在系统设置旁列出步骤。

<details>
<summary>浮窗操作和设置</summary>

译文以气泡弹出，箭头指向选中的文字。点铅笔修改原文。点原文或译文的语言名称，可以只为这次翻译换语言。点图钉固定译文，点书本把词语加入术语表。鼠标停在图标上会显示用途。

术语表用来固定词语的译法，区分大小写。单独翻译这个词时，直接在本机返回你的译法。词语出现在句子里时，AI 翻译会照用，在线翻译不会。

<img src="docs/screenshots/settings.png" alt="翻译服务和多译文对照设置" width="360">

</details>

## 翻译服务

默认使用 Google。Google 和 Microsoft 采用非官方接口，可能限流或暂时不可用。想比较译文，在「在线翻译」开启「同时显示多个译文」。

<details>
<summary>接入云服务、AI 或本机模型</summary>

以下服务按需开启，云服务可能收费。

| 服务 | 设置 |
| --- | --- |
| [Azure Translator](https://learn.microsoft.com/azure/ai-services/translator/text-translation/overview) | 按资源填写区域，全球资源留空。 |
| [Google Cloud Translation Basic](https://cloud.google.com/translate/docs/basic/translating-text) | 开通服务与计费，检查项目配额。 |
| [DeepL](https://developers.deepl.com/api-reference/translate) | 按账户选择免费版或付费版。 |
| OpenAI 兼容服务 | 在「AI 翻译」填写地址和模型，点「试译示例」。远程地址须使用 HTTPS。 |
| 本机模型 | 关闭「在线翻译」，在「AI 翻译」填写本机服务地址。 |

Ollama 的本机地址通常是 `http://localhost:11434/v1`。模型需支持流式对话并按指定格式输出。要直接发图，还需支持图片输入。

</details>

## 隐私

- **文字**　语言检测和截图识字在本机完成。没有缓存时，原文发给启用的翻译服务。AI 还会收到翻译偏好和匹配的术语。
- **图片**　截图临时文件读取后即删除。只有点击「仅这次发图」，才会把选区图片发给界面显示的服务。
- **剪贴板**　优先通过辅助功能读取选区。无法安全还原剪贴板时，改用手动输入。
- **本机数据**　服务凭据保存在系统钥匙串。译文缓存和每日计数可在「本地数据」分别清除。关闭缓存会保留已有记录。
- **AI 和日志**　启用 AI 时可能预连接服务。诊断日志不记录原文、译文、图片或服务响应正文。

## 排障

<details>
<summary>快捷键、截图、翻译失败和更新问题</summary>

| 遇到的问题 | 处理方式 |
| --- | --- |
| 快捷键没反应 | 在 atst 检查权限和快捷键冲突。安全输入开启时，改用「输入翻译」。 |
| 截图没有文字 | 检查屏幕录制权限和识别语言，重新框选清晰的区域。 |
| 翻译失败 | 点对应服务的「重试」。AI 译文不完整时，在「AI 翻译」里点「试译示例」。 |
| 无法更新 | 从「应用程序」打开 atst。下载失败可再点「更新」，也可查看[最新版本](https://github.com/itaober/atst/releases/latest)。 |

</details>

## 从源码构建

<details>
<summary>需要 Swift 工具链和 macOS SDK</summary>

Swift Package Manager 会下载 [Sparkle](https://sparkle-project.org/)。本地构建默认关闭应用内更新。

```bash
git clone https://github.com/itaober/atst.git
cd atst
swift test
bash Scripts/build-app.sh
open .build/atst.app
```

要生成安装包，运行 `bash Scripts/build-dmg.sh`。

</details>

[Apache 2.0](./LICENSE) · [更新日志](./CHANGELOG.zh-CN.md) · [Apple Vision](https://developer.apple.com/documentation/vision) · [Claude Code](https://claude.com/claude-code)
