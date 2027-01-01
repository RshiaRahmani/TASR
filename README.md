<p align="center">
  <img src="assets/banner.jpg" alt="Mimiky" width="100%" />
</p>

# Mimiky

A lightweight, offline-first macOS menu bar dictation and live translation app powered by Telegram's [TinyASR](https://huggingface.co/TelegramMessenger/TinyASR), featuring a native **SwiftUI Liquid Glass** floating HUD with an audio-reactive cute blob face.

Everything runs locally on your Mac for speech recognition — your audio never leaves your device.

---

## Functionality

- **Global Shortcuts Anywhere**:
  - **`⌥ Space`** *(configurable)* — dictate in the spoken language.
  - **`⌥ T`** *(configurable)* — dictate **and** live-translate into your target language as you speak.
  - **`⌥ S`** *(configurable)* — capture and live-translate **internal system audio** (YouTube, Zoom, Meet, Telegram voice messages, etc.) via `ScreenCaptureKit`.
  - **`Esc`** — cancel the active recording without pasting.
- **Automatic Input Language Detection**: Download any of the 38 TinyASR language packs inside the menu bar **Languages** drawer. Mimiky streams immediately on the warm model, scores your other downloaded packs in the background after ~2 seconds of speech, and seamlessly switches + replays audio if another pack matches better — no manual input language switching needed.
- **Liquid Glass Floating HUD**:
  - Top **scalloped cyan→blue gradient orb** (violet-blue in translate mode) with a **cute animated blob face** (wide-open blinking eyes with catchlights, gentle smile when idle, talking mouth synced to voice volume).
  - The orb's scale and multi-layer glow shadow **pulse in real time with sound volume**.
  - Bottom **native SwiftUI Liquid Glass pill** (`.glassEffect`) that shows **`Listening`** with a clickable Stop button when quiet, then expands to stream live auto-directional (**LTR/RTL**) text with smooth auto-scrolling.
- **Zero-Delay Live Streaming Translation**: Uses a persistent HTTPS keep-alive connection with a monotonic sequence guard so intermediate translations stream onto the HUD immediately without dropping updates while you keep talking.
- **Auto-Copy & Auto-Paste**: Copies the final transcript (or translation) to your clipboard automatically and simulates **`⌘V`** to paste directly into the active app when Accessibility permission is granted.
- **Minimal Menu Bar Control**: Branded header, gradient Start/Stop button, unified settings card (Shortcut, Translate target & shortcut, System audio shortcut, searchable Languages manager, Auto-paste toggle), borderless recent transcripts list, and Quit.

---

## How It Works

Mimiky splits work into two lightweight processes connected over **line-delimited JSON on stdin/stdout**:

```mermaid
flowchart LR
    A["Global Hotkeys (Carbon)"] --> B["AppState (SwiftUI)"]
    B --> C["AudioRecorder / SystemAudioRecorder"]
    C -- "16 kHz mono Int16 PCM\n(base64 chunks ~160 ms)" --> D["stt_helper.py (Python + TinyASR)"]
    C -- "Normalized RMS level" --> E["Liquid Glass HUD & Blob Face"]
    D -- "partial / commit / language /\nmodel_switched / translation / done" --> B
    B --> E
    B -- "Copy + optional Cmd+V" --> F["Active macOS App"]
```

### 1. Warm Background Worker (`backend/stt_helper.py`)
- At app launch, Mimiky spawns `backend/.venv/bin/python backend/stt_helper.py <model> 2`.
- Keeps an in-memory LRU cache (up to 6 TinyASR `Model` instances) so switching between downloaded packs is near-instant.
- Runs background auto-detection across downloaded packs (deduplicating single-language packs covered by bilingual packs) and replays buffered PCM on switch so no words are lost.
- Runs a dedicated zero-delay streaming translation worker with a persistent HTTPS keep-alive connection when `translate_to` is active.
- Supports `list_models` and background `download` to fetch and SHA-256 verify additional TinyASR language packs directly into cache.

### 2. Native macOS App (`macos-app/Sources/`)
- **`MimikyApp.swift`**: `MenuBarExtra` app entrypoint with custom `MenuBarBlobIcon`.
- **`HotKeyManager.swift`**: Carbon `RegisterEventHotKey` global shortcuts (`⌥ Space`, `⌥ T`, `⌥ S`, and temporary `Esc`).
- **`AudioRecorder.swift` & `SystemAudioRecorder.swift`**: Capture mic (`AVAudioEngine`) or internal system audio (`ScreenCaptureKit`), convert to 16 kHz mono Int16 LE PCM, and compute RMS audio level.
- **`TinyASRClient.swift`**: Manages the persistent helper subprocess and JSON-lines IPC.
- **`OverlayWindowController.swift`**: Non-activating floating `NSPanel` with the pulsing scalloped orb, cute blob face, and native SwiftUI Liquid Glass pill (`macOS 26+`).
- **`AppState.swift` & `MenuBarView.swift`**: Coordinates state, permissions, clipboard/auto-paste, recent history, language manager, and compact menu bar popover.

---

## Requirements & Quick Start

- **macOS 26.0+** on Apple Silicon (`arm64`) for native SwiftUI Liquid Glass.
- [`uv`](https://docs.astral.sh/uv/) and Swift compiler (`swiftc`).

### Install

#### Option 1: One-line `curl` installer (recommended)
```bash
curl -fsSL https://raw.githubusercontent.com/RshiaRahmani/Mimiky/main/scripts/install.sh | bash
```

#### Option 2: Homebrew Cask
```bash
brew install --cask https://raw.githubusercontent.com/RshiaRahmani/Mimiky/main/Casks/mimiky.rb
```

#### Option 3: Download DMG
Grab the latest `Mimiky-*-arm64.dmg` from [GitHub Releases](https://github.com/RshiaRahmani/Mimiky/releases), drag **Mimiky.app** to **Applications**, then set up the backend (or run `./scripts/install.sh`).

### Build from Source

```bash
./scripts/build-app.sh
open build/Mimiky.app
```

To build a distributable DMG release:
```bash
./scripts/build-dmg.sh
```

### Automatic Updates
Mimiky automatically checks [GitHub Releases](https://github.com/RshiaRahmani/Mimiky/releases) on launch and every 6 hours, shows a native macOS notification and an in-menu banner when a newer version is available, and includes a manual **Check updates** button in the menu bar footer.

On first launch:
1. Grant **Microphone** permission when prompted.
2. *(Optional)* Grant **Accessibility** permission (**System Settings → Privacy & Security → Accessibility**) to enable automatic `⌘V` pasting.
3. *(Optional)* Grant **Screen & System Audio Recording** permission when first using **`⌥ S`** for internal system audio translation.
