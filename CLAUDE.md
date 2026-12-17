# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

**atst** (`a(i)-text-select-translate`) is a tiny macOS menu-bar translator written in pure Swift + SwiftUI + AppKit. Dependencies: Sparkle (updates) and PermissionFlow (permission guide). macOS 14+. The manifest is Swift 5.9, but PermissionFlow needs a Swift 6.1+ toolchain. The product is shipped as a signed `.app` inside a DMG.

## Commands

```bash
# Build for debug + run inline (fastest dev loop)
swift run atst

# Compile only
swift build

# Package a fully-formed .app bundle (release config, icons, Info.plist,
# ad-hoc codesign). Output: .build/atst.app
bash Scripts/build-app.sh

# Same as above, then wrap in a compressed DMG with /Applications symlink.
# Output: .build/atst.dmg
bash Scripts/build-dmg.sh

# Cut a release. Reads ## vX.Y.Z sections from both CHANGELOG files,
# builds DMG, tags, pushes tag, creates GitHub release titled "vX.Y.Z"
# with bilingual notes auto-stitched from CHANGELOG + sha256 in body.
# Refuses on dirty tree / missing CHANGELOG section / duplicate tag.
bash Scripts/release.sh v0.1.3
```

Run swift test, then bash Scripts/build-dmg.sh. The macOS workflow exercises the automated tests and release build. Use temporary stores and isolated pasteboards in tests.

## High-level architecture

### Input and translation

Selection, menu-bar input and screenshot text all use TranslatorViewModel.translateSelection. SelectedTextProvider prefers Accessibility and snapshots supported clipboard items before simulating Copy. ScreenshotProvider removes each private temporary capture after reading. VisionOCRService retains the original lines as well as merged paragraphs. Image requests require a fresh confirmation for the selected image, model and service.

TranslatorViewModel owns the active TranslationRun. Each provider streams into its own row. Replacing a query cancels its tasks. Pinning hands the run to a pinned window with its own view model (`makePinned`), so editing, the glossary, other languages and retries keep working there while the next query uses the popover.

### Providers

ProviderFactory creates the configured services. GoogleProvider and MicrosoftProvider use experimental channels. CloudProvider handles Azure Translator, Google Cloud Basic and DeepL. OnlineTranslation and LineBatch enforce limits and align translated lines with the original. Add new online services disabled by default, including during migration. OpenAIProvider assembles context-specific rules and only matching glossary entries. Preview parsing is permissive. Final parsing rejects incomplete results before caching. Exact glossary matches stay local.

### Cache schema (v3)

TranslationCache hashes the case-sensitive source, provider and target. AI entries also depend on the endpoint, model and actual messages. The cache persists results without a separate copy of the source. TranslationStats stores independent daily counters. Each store has a separate clear action.

### Bilingual UI

Every user-facing string uses `L.pick("English", "中文")` (in `Sources/atst/Support/L.swift`). `L.override` is set from `AppConfiguration.uiLanguage` (`.auto` follows system, `.english` / `.chinese` lock). `AppDelegate` keeps the override in sync via the `settingsStore.$configuration` sink. **Don't** introduce raw user-facing strings — they break the language toggle.

### Tooltip mechanics

`FloatingPanelController` shows the live tooltip as an `NSPopover` hung off an invisible `AnchorWindow` placed over the selection, so the arrow points at the text and AppKit picks the side and keeps it on screen. `SelectedTextProvider` reads the selection's on-screen bounds through Accessibility (`SelectionAnchor` flips them into AppKit coordinates and points at the end of a multi-line selection); apps that don't report bounds, and screenshot regions too large to sit beside, fall back to the pointer. Screenshots feed in via a `recognisedRect` reverse-engineered from PNG dimensions + mouse-release position in `ScreenshotProvider`.

AppKit resizes a popover in one jump, so the popover's `animates` is off once it is shown and SwiftUI drives every frame of a size change (`readSize` in `TranslationResultView` → `popover.contentSize`). The pin button, or dragging the popover out (`popoverShouldDetach` → `detachableWindow(for:)`), moves the page into a `PinnedPanel`: the same `TranslationResultView` with a `PinnedWindowState`, on the popover material without the arrow, so only the arrow goes away. The pin button opens it pinned and a drag opens it unpinned; its pin toggles between the two. Unpinned, the window closes on an outside click, Esc or the next popover, like a popover. A close button shows in its top-right corner while the pointer is over it.

The popover window is a nonactivating panel created by AppKit; `configurePopoverWindow` sets `becomesKeyOnlyIfNeeded`, `.fullScreenAuxiliary` and `allowsToolTipsWhenApplicationIsInactive` on it after each show. It takes key status only while the manual-input editor or the glossary form is showing (`makeKey`), and `NSApp.deactivate()` hands the keyboard back as soon as the state moves on, so the user's app stays frontmost. `behavior` is `.applicationDefined` because `.transient` doesn't close reliably while atst is in the background: outside clicks are caught by atst's own monitors, and any close AppKit starts is routed through `close()` via `popoverShouldClose`. Because the popover is not key after `⌥D`, **Esc is a global hot key** registered only while the popover, an unpinned window or a pending input is up (`GlobalHotKeyMonitor.setEscapeEnabled`, `onEscape` → `FloatingPanelController.closeIfVisible`), not a local key monitor.

A pinned window takes key status only while its editor or glossary form is showing. Empty space drags it through `WindowDragHandle` (in `TooltipShared.swift`). Its content height is capped to the room below its top edge, and closing it cancels its run.

atst stays in the background while a popover or pinned window is up, and SwiftUI's `onHover` and `.help` stay silent then. Floating panels use `HeaderControlStyle` (AppKit pointer tracking) for hover states and `.panelHelp` (AppKit tooltips) for hover text.


### Settings shell

MenuBarSettingsView routes between the general, online, AI, preferences and glossary pages. SettingsStore persists non-sensitive preferences with UserDefaults and service access in Keychain. Do not persist launch overrides. Pass a configuration explicitly for in-memory tests. Restrict reset of all preferences to the main page with confirmation.

## Release workflow

1. Make code changes, commit, push.
2. Add a `## vX.Y.Z` section to **both** `CHANGELOG.md` and `CHANGELOG.zh-CN.md`. The script reads bullets verbatim out of each section.
3. Commit the CHANGELOG update.
4. `bash Scripts/release.sh vX.Y.Z` — builds DMG, tags, pushes tag, creates the GitHub release.

Release titles are version-only (`v0.1.2`, not `v0.1.2 — feature X`). Notes are bilingual changelog excerpts; do **not** duplicate install instructions there — the README already covers them.

`release.sh` sets `ATST_VERSION=$VERSION` before invoking `build-dmg.sh`. That env var threads down to `build-app.sh`, which writes the stripped semver (`0.1.3`) into the .app's `CFBundleShortVersionString`. `Branding.versionDisplay` reads that at runtime to render `atst v0.1.3` in the settings header. Local `swift run` builds and unflagged `build-app.sh` runs fall back to `dev`, which `Branding` displays verbatim.

`UpdateChecker` hits `api.github.com/repos/itaober/atst/releases/latest` once per app launch (and on settings-open, throttled to a 4h TTL). A newer tag → an orange "Update vX.Y.Z" pill next to the title that opens the GitHub release page. Private-repo gotcha: the API returns 403 to unauthenticated requests against private repos, so the pill silently never appears. Make the repo public for this feature to surface anything.

## Conventions worth knowing

Translations use closed atst-result and atst-item tags. Optional metadata follows the result. Only the explicit atst-no-text marker signals a screenshot without readable text. Preserve case and line structure throughout the translation pipeline.

- **Hot keys without permission**: `GlobalHotKeyMonitor` uses Carbon's `RegisterEventHotKey`, which needs no permission, so a shortcut always reaches atst. atst never asks for a permission on launch: a shortcut that needs Accessibility or Screen Recording shows the request in the popover, and its button opens `PermissionGuide` (System Settings plus PermissionFlow's drag panel). Once Accessibility is on, the guide returns to the user's app and translates the selection. From macOS 27.3 Accessibility is System & App Protection Override: the list takes no dragged app and no prompt appears, so `PermissionStepsPanel` lists the + steps under System Settings. Only a whole-Mac grant can post `⌘C` (`CGPreflightPostEventAccess`), and a running process keeps the answer it read before the grant, so once the user leaves System Settings with Accessibility on but posting refused, the guide relaunches atst (after any unfinished work, like an update) and hands the app to return to through a 15-second defaults record, never the command line.

Only changes to the relevant settings reconfigure shortcuts or prewarm an AI connection. Avoid periodic translation requests.

## Signing and diagnostics

The default package uses an ad-hoc signature. A release machine with a Developer ID Application signing identity and a preconfigured notarytool profile named atst-notary can opt into signing and notarization by setting ATST_NOTARIZE=1. Signing or notarization failures stop that build. The packaging script verifies the app inside the mounted image before release.

Launch at login uses SMAppService.mainApp and requires a bundled application. System Settings' Login Items is its only record, so a choice made there sticks; `LoginItem` turns it on once for a new install, never for one with saved settings. Logs use OSLog under the app bundle identifier. Keep source text, responses, images, service credentials and private paths out of diagnostics. Do not attach old log files or screenshots to reports.
