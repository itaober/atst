<div align="center">

<img src="Resources/AppIconSource.png" alt="atst" width="128" height="128" />

# atst

**a(i)-text-select-translate** — a tiny menu-bar translator for macOS

`a`(i) · `t`ext · `s`elect · `t`ranslate

[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white)](#install)
[![Version](https://img.shields.io/badge/version-v0.5.0-blue)](https://github.com/itaober/atst/releases/latest)
[![License](https://img.shields.io/badge/license-Apache--2.0-orange)](./LICENSE)

Select text and press **⌥D**, capture an area with **⌥S**, or type directly from the menu bar. New installs use Google online translation by default. No account required.

[简体中文](./README.zh-CN.md) · [Install](#install) · [Usage](#usage) · [Services](#services) · [Privacy](#privacy)

</div>

## Install

Requires **macOS 14 or later**. The DMG is for Apple Silicon. On Intel Macs, build from source.

1. Download the disk image from [GitHub Releases](https://github.com/itaober/atst/releases/latest). Drag **atst** into Applications.
2. Open **atst** in the menu bar, choose **Try a sample**, then press Return.
3. Enable atst in **System Settings → Privacy & Security → Accessibility** to use global shortcuts. Only screenshots require Screen Recording permission.

The app uses an ad-hoc signature and has no Apple notarization. macOS may block it or ask you to renew permissions after an update. Check the SHA-256 on the release page and see [Apple’s instructions for opening apps](https://support.apple.com/en-us/102445).

## Updates

When a new version is available, click **Update** in the menu bar panel. A ring shows progress. atst verifies the update, installs it, and restarts with your settings and glossary intact. You can retry a failed download. If verification fails, the current version stays in place.

Versions up to v0.5.0 open GitHub. Follow the installation steps above one more time to get a version with in-app updates.

## Usage

| Goal | Action |
| --- | --- |
| Translate a selection | Press **⌥D**. The editor opens if atst cannot read a selection. |
| Type or paste | Choose **atst → Type or paste**. Press Return to translate or Shift + Return for a new line. |
| Translate a screenshot | Press **⌥S** and drag, or press Space to select a window. Text recognition runs on your Mac by default. Copy or edit the original lines from the result. |
| Correct a translation | Click the pencil to edit the text or click the language pair to change the target for one translation. Configure both directions in settings. |
| Compare results | Turn on **Compare translations** in Online Translation. Identical results appear together. Retry just the service that failed. |
| Refresh or pin | Refresh a cached result to translate again. A pinned note finishes its own translation and stays independent of new requests. Press Esc to dismiss the floating result. |
| Save a term | Click the book icon. Confirm the translation and language, then add it. Exact case-sensitive matches stay on this Mac. You can undo edits. |

Customize shortcuts, choose English or Chinese, switch appearance, or launch at login from the main settings panel.

<details>
<summary>View the translation panel, recognised text and service settings</summary>

These offscreen renders use sample data and the Chinese interface. Window materials vary by macOS version.

<img src="docs/screenshots/tooltip-1.png" alt="Change languages, edit, save a term, refresh or pin" width="330">

<img src="docs/screenshots/tooltip-2.png" alt="Copy or edit recognised lines" width="490">

<img src="docs/screenshots/settings.png" alt="Choose a service or compare multiple translations" width="360">

</details>

## Services

| Service | Setup |
| --- | --- |
| Google and Microsoft | Experimental, unofficial endpoints. Availability and rate limits vary. Only Google starts enabled on new installs. Upgrades preserve your selection. |
| [Azure Translator](https://learn.microsoft.com/azure/ai-services/translator/text-translation/overview) | Use your own resource and region. Leave the region blank for global resources. |
| [Google Cloud Translation Basic](https://cloud.google.com/translate/docs/basic/translating-text) | Enable the service and billing, then check your project quota. |
| [DeepL API](https://developers.deepl.com/api-reference/translate) | Select the endpoint for your plan. Free and Pro accounts use different addresses. |
| OpenAI-compatible services | In AI Translation, enter a service address and model, then choose **Test model**. Pronunciation, explanations and translation preferences are optional. |

New cloud integrations are off by default and may incur charges on your own account. AI and online services can run together. To translate exclusively with an installed local model, turn off Online Translation and configure a local endpoint such as Ollama at `http://localhost:11434/v1`. The model must support streaming chat and follow the output format. Image translation needs a model that accepts images. Remote addresses require HTTPS.

## Privacy

- **Text** — Language detection and text recognition run on your Mac. Each enabled service receives text when it has no cached translation. AI also receives your translation preferences and relevant glossary entries.
- **Images** — A screenshot is briefly stored in a private temporary directory and removed after reading. If recognition is off or finds no text, atst shows the destination. Only **Send this once** sends the full selected image.
- **Clipboard** — atst tries Accessibility first. Before simulating Copy, it preserves restorable formats. Protected or unsupported clipboard data leads to manual entry.
- **Local data** — Service credentials live in macOS Keychain. Preferences and glossary entries live in app settings. Clear cached translations and daily counts separately under Storage & Activity. Turning off caching keeps existing entries.
- **Other connections** — atst checks GitHub for updates and may preconnect to an enabled AI service. Diagnostic logs omit source text, translations, images and response bodies.

## Troubleshooting

- **Shortcut does nothing** — Check permissions and conflicts on the main panel. Use menu-bar input during Secure Keyboard Entry.
- **Service unavailable** — Retry the failed row. Three consecutive failures pause automatic requests to that service for one minute. You can retry manually or choose another service.
- **No readable text** — Check Screen Recording permission and recognition languages. Select a clearer area and review what is in the image before sending it.
- **Incomplete AI translation** — Test the model, address and output format with a sample. Incomplete responses never enter the cache.

## Build from source

Use a Swift toolchain with the macOS SDK. Swift Package Manager downloads [Sparkle](https://sparkle-project.org/). Local builds disable update checks by default. Only releases configured for signed updates check for new versions.

```bash
git clone https://github.com/itaober/atst.git
cd atst

# Quick dev build
swift test
swift run atst

# Build a packaged .app bundle (with icon + Info.plist + codesign)
bash Scripts/build-app.sh
open .build/atst.app

# Build a DMG installer
bash Scripts/build-dmg.sh
open .build/atst.dmg
```

## License

Apache 2.0 — see [LICENSE](./LICENSE) for details.

## Acknowledgments

- macOS [Vision framework](https://developer.apple.com/documentation/vision) for the OCR engine
- The OpenAI Chat Completions protocol — adopted by virtually every modern LLM endpoint
- Built with [Claude Code](https://claude.com/claude-code) in collaboration with the author
