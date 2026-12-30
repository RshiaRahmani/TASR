# TASR — Persian Offline STT for macOS

A lightweight, native macOS menu bar app powered by Telegram's [TinyASR](https://huggingface.co/TelegramMessenger/TinyASR) (`fa` & `en-fa`) models for fast, offline Persian speech-to-text triggered by a global keyboard shortcut.

## Features

- **Global Hotkey**: Press `⌥ Space` (configurable: `⌥ Space`, `⌃ Space`, `⌘⇧ Space`, `⌥ D`) from any app to start/stop dictation. Press `Esc` while recording to cancel.
- **Live RTL Floating HUD**: Displays committed words and live partial drafts in right-to-left Persian with a live microphone waveform.
- **100% Offline & Local**: Uses quantized INT4 TinyASR models via the prebuilt Apple Silicon `tinyasr` engine (~30–35 MB per model). Audio never leaves your Mac.
- **Model Switching**: Switch between standalone Persian (`fa`) and bilingual Persian + English (`en-fa`) from the menu bar.
- **Auto-Copy & Auto-Paste**: Copies the transcript to your clipboard automatically and optionally pastes it (`⌘V`) into the active app (requires Accessibility permission).
- **Recent History**: Click any recent transcript in the menu bar popover to copy it again.

## Quick Start

### 1. Build the app

```bash
./scripts/build-app.sh
```

The script automatically:
- Ensures `backend/.venv` is created with `uv` and `tinyasr` installed (prebuilt arm64 wheel).
- Compiles the Swift/SwiftUI macOS app into `build/TASR.app`.
- Ad-hoc signs the bundle so macOS remembers permissions.

### 2. Launch

```bash
open build/TASR.app
```

On first launch:
- Grant **Microphone** permission when prompted so `TASR` can capture audio.
- *(Optional)* Grant **Accessibility** permission (**System Settings → Privacy & Security → Accessibility**) to enable automatic `⌘V` pasting into the focused app. Without it, transcripts are still copied to the clipboard.
- The `fa` model and `silero_vad` are downloaded once and cached locally with SHA-256 verification.

## Architecture

```
TASR/
├── backend/
│   ├── pyproject.toml        # uv dependency declaration (tinyasr==0.2.0)
│   └── stt_helper.py         # Persistent JSON-lines streaming STT worker
├── macos-app/
│   ├── Info.plist            # Menu bar app metadata & microphone usage prompt
│   └── Sources/
│       ├── TASRApp.swift     # SwiftUI MenuBarExtra + AppDelegate bootstrap
│       ├── AppState.swift    # State coordinator, permissions, clipboard & paste
│       ├── HotKeyManager.swift        # Carbon global hotkey registration
│       ├── AudioRecorder.swift        # AVAudioEngine → 16 kHz mono Int16 PCM
│       ├── TinyASRClient.swift        # Persistent helper process IPC
│       ├── OverlayWindowController.swift # Non-activating RTL floating HUD
│       ├── MenuBarView.swift          # Menu bar popover UI
│       └── Models.swift               # Models, shortcuts, events, history
└── scripts/
    └── build-app.sh          # One-command build & ad-hoc sign script
```

## Using a Custom Fine-Tuned TinyASR Model

If you fine-tune a Persian checkpoint following [TinyASR train/README.md](https://huggingface.co/TelegramMessenger/TinyASR/blob/main/train/README.md) and export a `.tzf.gz` runtime model, you can pass the local path directly to `Model("<path/to/model.tzf.gz>", vad="<path/to/silero_vad.onnx.gz>", offline=True)` in `backend/stt_helper.py`.
