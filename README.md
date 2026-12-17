<div align="center">

<img src="docs/icon.png" alt="" width="88" height="88">

# atst

Translate selections, screenshots, or text you type in the macOS menu bar. No account needed.

[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white)](#install)
[![Version](https://img.shields.io/badge/version-v0.10.0-blue)](https://github.com/itaober/atst/releases/latest)
[![License](https://img.shields.io/badge/license-Apache--2.0-orange)](./LICENSE)

**[Download atst.dmg](https://github.com/itaober/atst/releases/latest/download/atst.dmg)** · [简体中文](./README.zh-CN.md) · [Updates](#updates) · [Usage](#usage) · [Privacy](#privacy)

</div>

<p align="center">
  <img src="docs/screenshots/popover-light.png" alt="A popover pointing at the selected word" width="720">
</p>
<p align="center">
  <img src="docs/screenshots/popover-dark.png" alt="Dark mode with an AI explanation" width="49%">
  <img src="docs/screenshots/pinned.png" alt="A result dragged out to sit next to the text" width="49%">
</p>

## Install

**Apple silicon · macOS 14 or later.** On an Intel Mac, [build from source](#build-from-source).

Open `atst.dmg`, drag **atst** into **Applications**, then open it from there. You can ignore `appcast.xml` on the release page.

> **“Apple could not verify…” on first launch?** atst isn’t notarized.
>
> 1. Dismiss the alert. Check the file against the SHA-256 on [GitHub Releases](https://github.com/itaober/atst/releases/latest).
> 2. If it matches and you trust the source, find atst in **System Settings → Privacy & Security**. Click **Open Anyway** and confirm. [Apple’s guide](https://support.apple.com/en-us/102445)

<details>
<summary>How to check the download</summary>

If the file is in Downloads, run `shasum -a 256 ~/Downloads/atst.dmg` in Terminal. Compare the first 64 characters with the checksum for the same release. If they differ, discard the file.

</details>

**Try it** · Click **atst → Try a sample** in the menu bar and press **Return** to see a translation.

## Updates

Starting with **v0.7.0**, atst checks GitHub for updates on launch and every hour while it’s running. You don’t need a GitHub account or signing tools.

| What you see | What to do |
| --- | --- |
| Version number in v0.7.0 or later | Open atst from the menu bar and click the version number. Choose **Check for Updates** or **View Release Notes** from the menu. |
| **Update** in the atst menu | Click when you’re ready. Only then does atst download, verify, install, and restart. The ring shows progress. Your settings and glossary stay intact. |
| No **Update** button in v0.6.0 | Quit and reopen atst to check now, or open its menu once four hours have passed since the last check. |
| The button opens GitHub (v0.5.0 or earlier) | Quit atst and [install the newer release](#install) once. Select **Replace** in Finder, then reopen atst. Future updates run in the app. |

A failed download or signature check leaves your current version in place. macOS may ask for permissions again.

## Usage

| To translate | What to do |
| --- | --- |
| Selected text | Select text and press **⌥D**. If atst can’t read the selection, type or paste it. |
| A screenshot | Press **⌥S** and drag over an area, or press **Space** to select a window. |
| Typed text | Choose **atst → Type or paste**. **Return** translates. **Shift + Return** adds a line. |

Selected text needs **Accessibility** (**Device Control and Data Access** on macOS 27, **System & App Protection Override** from macOS 27.3). Screenshots need **Screen Recording** (**Screen & System Audio Recording** on macOS 15 and later). The first time you press a shortcut, atst says what to allow and opens System Settings: drag atst into the list. From macOS 27.3, add atst with + under the list and choose the option for the whole Mac; atst lists the steps beside System Settings.

<details>
<summary>Result controls and settings</summary>

The result opens in a popover that points at the selected text. Edit the source with the pencil. Click either language to change it for this translation only. Pin the result to keep it on screen, or click the book to add a term to the glossary. Hover over any icon to see what it does.

The glossary fixes how a term is translated. Matching is case-sensitive. Translating the term on its own returns your version from your Mac. In a sentence, AI translation follows it, but online services don’t.

<img src="docs/screenshots/settings.png" alt="Translation services and comparison settings" width="360">

</details>

## Services

Google is on by default. Google and Microsoft use unofficial endpoints and may rate-limit requests. To compare results, enable **Online translation → Compare translations**.

<details>
<summary>Set up a cloud service, AI, or a local model</summary>

Optional services may charge for usage.

| Service | Setup |
| --- | --- |
| [Azure Translator](https://learn.microsoft.com/azure/ai-services/translator/text-translation/overview) | Use your resource’s region. Leave it blank for a global resource. |
| [Google Cloud Translation Basic](https://cloud.google.com/translate/docs/basic/translating-text) | Enable the service and billing, then check your quota. |
| [DeepL](https://developers.deepl.com/api-reference/translate) | Choose Free or Pro to match your plan. |
| OpenAI-compatible AI | In **AI Translation**, enter the endpoint and model, then click **Test model**. Remote endpoints require HTTPS. |
| Local model | Turn off **Online translation** and point **AI Translation** at your local server. |

For Ollama, use `http://localhost:11434/v1`. Models must support streaming chat and the requested output format. Sending images requires a vision model.

</details>

## Privacy

- **Text** · Language detection and screenshot text recognition run locally. Enabled services receive text that needs translating. AI also receives translation preferences and matching glossary terms.
- **Images** · atst removes temporary screenshots after reading them. Only **Send this once** sends the selected image to the service shown.
- **Clipboard** · atst tries Accessibility first. If it can’t safely restore the clipboard after copying, it asks you to type or paste instead.
- **On your Mac** · Service credentials stay in Keychain. Clear cached translations and daily counts separately in **Storage & activity**. Turning off caching keeps existing entries.
- **AI and logs** · atst may preconnect to an enabled AI service. Diagnostic logs omit source text, translations, images, and service responses.

## Troubleshooting

<details>
<summary>Shortcuts, screenshots, translation errors, and updates</summary>

| Problem | Try this |
| --- | --- |
| Shortcuts don’t work | Check permissions and shortcut conflicts in atst. Use **Type or paste** during Secure Keyboard Entry. |
| No text in a screenshot | Check Screen Recording and recognition languages, then select a clearer area. |
| A translation fails | Click **Retry** for that service. For incomplete AI output, use **Test model**. |
| Updates are unavailable | Reopen atst from **Applications**. Retry a failed download or check [GitHub Releases](https://github.com/itaober/atst/releases/latest). |

</details>

## Build from source

<details>
<summary>Swift and the macOS SDK</summary>

Swift Package Manager fetches [Sparkle](https://sparkle-project.org/). Local builds have in-app updates disabled by default.

```bash
git clone https://github.com/itaober/atst.git
cd atst
swift test
bash Scripts/build-app.sh
open .build/atst.app
```

For a disk image, run `bash Scripts/build-dmg.sh`.

</details>

[Apache 2.0](./LICENSE) · [Changelog](./CHANGELOG.md) · [Apple Vision](https://developer.apple.com/documentation/vision) · [Claude Code](https://claude.com/claude-code)
