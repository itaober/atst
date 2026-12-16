<div align="center">

<img src="Resources/AppIconSource.png" alt="atst" width="128" height="128" />

# atst

**a(i)-text-select-translate** — macOS 菜单栏轻量翻译工具

`a`(i) · `t`ext · `s`elect · `t`ranslate

[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white)](#安装)
[![Version](https://img.shields.io/badge/version-v0.5.0-blue)](https://github.com/itaober/atst/releases/latest)
[![License](https://img.shields.io/badge/license-Apache--2.0-orange)](./LICENSE)

选中文字按 **⌥D**，框选截图按 **⌥S**。也可以直接在菜单栏输入。新安装默认用 Google 在线翻译，无需注册。

[English](./README.md) · [安装](#安装) · [使用](#使用) · [翻译服务](#翻译服务) · [隐私](#隐私)

</div>

## 安装

需要 **macOS 14 或更高版本**。发布包适用于 Apple Silicon，Intel Mac 可从源码构建。

1. 从 [GitHub Releases](https://github.com/itaober/atst/releases/latest) 下载 `atst.dmg`，打开并将 **atst** 拖到「应用程序」。
2. 启动后点击菜单栏的 **atst**，选择「试译示例」，按回车查看译文。
3. 用全局快捷键时，在「系统设置 → 隐私与安全性 → 辅助功能」允许 atst。只有截图需要屏幕录制权限。

发布包使用临时签名，未经 Apple 公证。macOS 可能阻止打开，升级后也可能要求重新授权。请先核对发布页的 SHA-256，参阅 [Apple 的应用打开说明](https://support.apple.com/zh-cn/102445)。

## 更新

发现新版时，点菜单栏面板右上角的 **更新**。左侧圆环显示进度。atst 验证更新包、安装并自动重启，保留设置和术语表。下载失败可重试，签名验证失败会保留旧版。

v0.5.0 及更早版本只会打开 GitHub。请按上面的安装步骤再手动升级一次。以后看到 **更新** 就能在应用内升级。

## 使用

| 想做什么 | 操作 |
| --- | --- |
| 划词翻译 | 选中原文，按 **⌥D**。读不到选区时打开输入框。 |
| 手动输入 | 点击菜单栏 **atst → 输入翻译**。回车翻译，Shift + 回车换行。 |
| 翻译截图 | 按 **⌥S** 框选，或按空格选窗口。默认在本机识字，支持复制原文和按原行编辑。 |
| 修改原文或方向 | 点浮窗的铅笔，或点语言名称更改本次目标语言。日常方向在「目标语言」和「反向翻译」设置。 |
| 对照译文 | 在「在线翻译」开启「多源对照」。相同结果合并，失败时可以只重试某一项。 |
| 重译或固定 | 读到缓存时点刷新跳过缓存。点图钉后，便签会等本次结果完成，后续查询不影响它。按 Esc 关闭浮窗。 |
| 记住术语 | 点书本图标，确认译法和目标语言后添加。完全匹配区分大小写，直接在本机返回，支持撤销。 |

快捷键可在首页修改。支持中英文界面、外观切换和登录时启动。

<details>
<summary>查看翻译浮窗、识别原文和翻译源设置</summary>

以下是使用示例数据离屏渲染的中文界面。系统材质会因 macOS 版本而异。

<img src="docs/screenshots/tooltip-1.png" alt="切换翻译方向、编辑原文、保存术语、刷新和固定" width="330">

<img src="docs/screenshots/tooltip-2.png" alt="复制或按原行编辑本机识别出的文字" width="490">

<img src="docs/screenshots/settings.png" alt="启用单源翻译或多源对照" width="360">

</details>

## 翻译服务

| 服务 | 接入方式 |
| --- | --- |
| Google、Microsoft | 免配置的实验性接口，可能限流或不可用。新安装只开启 Google，升级保留原来的选择。 |
| [Azure Translator](https://learn.microsoft.com/azure/ai-services/translator/text-translation/overview) | 填写自己的访问凭据。按资源设置填写区域，全球资源可留空。 |
| [Google Cloud Translation Basic](https://cloud.google.com/translate/docs/basic/translating-text) | 需开通服务和计费，按项目配额使用。 |
| [DeepL API](https://developers.deepl.com/api-reference/translate) | 按账户选择服务地址，免费版和付费版地址不同。 |
| OpenAI 兼容服务 | 在「AI 翻译」填写服务地址和模型，点击「试译示例」。可单独开启音标、智能注释或编辑翻译偏好。 |

新增云服务都默认关闭，需自行申请，使用可能产生费用。在线翻译和 AI 可同时启用。只想用已安装的本机模型时，关闭「在线翻译」，为 AI 配置本机地址，例如 Ollama 的 `http://localhost:11434/v1`。模型需要支持流式聊天和指定的输出格式，图片翻译还需支持图像输入。远程服务地址须使用 HTTPS。

## 隐私

- **文字**　语言判断和识字在本机完成。缓存未命中时，原文会发给启用的服务。AI 还会收到翻译偏好和句子中匹配的术语及译法。
- **图片**　框选时短暂写入私有临时目录，读取后即清理。本机识字关闭或未识别出文字时，会先显示接收方，只有点击「仅这次发图」才会发送整张选区图。
- **剪贴板**　优先通过辅助功能读取选区。需要模拟复制时，先保存可还原的格式。遇到受保护或无法安全保留的内容时改用手动输入。
- **本机数据**　服务凭据保存在 macOS 钥匙串。翻译偏好和术语保存在应用设置中。短译文缓存和每日计数可在「本地数据」分别清除。关闭缓存不会删除已有译文。
- **其他连接**　应用从 GitHub 查询更新，启用 AI 时会尝试预连接服务。诊断日志不记录原文、译文、截图或服务响应正文。

## 排障

- **快捷键没反应**　查看首页授权状态和快捷键冲突提示。安全输入开启时先用菜单栏输入。
- **翻译失败**　点失败行的「重试」。连续失败三次后，该服务暂停自动请求一分钟，期间可以手动重试或切换服务。
- **截图没字**　检查屏幕录制权限和识别语言，重新框选清晰的文字。发图前请先检查选区。
- **AI 没有完整译文**　用「试译示例」检查地址、模型和输出格式。未完成的回复不会写入缓存。

## 从源码构建

使用带 macOS SDK 的 Swift 工具链。Swift Package Manager 会下载 [Sparkle](https://sparkle-project.org/)。本地构建默认关闭更新，只有配置更新签名的发布包才会检查新版。

```bash
git clone https://github.com/itaober/atst.git
cd atst

# 快速调试运行
swift test
swift run atst

# 打包成 .app（带图标 / Info.plist / 代码签名）
bash Scripts/build-app.sh
open .build/atst.app

# 打包成 DMG 安装包
bash Scripts/build-dmg.sh
open .build/atst.dmg
```

## License

Apache 2.0 — 详见 [LICENSE](./LICENSE)。

## 致谢

- macOS [Vision framework](https://developer.apple.com/documentation/vision) 提供 OCR 能力
- OpenAI Chat Completions 协议 —— 几乎所有现代 LLM 接口都兼容
- 与作者协作使用 [Claude Code](https://claude.com/claude-code) 完成
