# TASR

A lightweight, offline macOS menu bar dictation app powered by Telegram's [TinyASR](https://huggingface.co/TelegramMessenger/TinyASR) bilingual **English / Persian (`en-fa`)** model, featuring a native **SwiftUI Liquid Glass** floating HUD with an audio-reactive cute blob face.

Everything runs locally on your Mac — your audio never leaves your device.

---

## Functionality

- **Global Shortcut Anywhere**: Press **`⌥ Space`** (configurable to `⌃ Space`, `⌘⇧ Space`, or `⌥ D`) in any app to start or stop dictation. Press **`Esc`** while recording to cancel without pasting.
- **Automatic English & Persian Detection**: Uses the bilingual `en-fa` model with `language="auto"`. No manual language switching is required — it detects whether you speak English or Persian automatically and switches text direction (**LTR** for English, **RTL** for Persian) on the fly.
- **Liquid Glass Floating HUD**:
  - Top **scalloped gradient orb** with a **cute animated blob face** (blinking eyes, gentle smile when idle, talking mouth synced to voice volume).
  - The orb's scale and multi-layer blue/cyan glow shadow **pulse in real time with microphone volume**.
  - Bottom **native SwiftUI Liquid Glass pill** (`.glassEffect`) that shows **`Listening`** with a clickable Stop button when quiet, then seamlessly expands to write your live transcript as you speak.
  - Auto-scrolls smoothly so long speech stays visible in full.
- **Auto-Copy & Auto-Paste**: Copies the final transcript to your clipboard automatically and simulates **`⌘V`** to insert it directly into whichever text field was focused (when Accessibility permission is enabled).
- **Minimal Menu Bar Control**: Compact popover with live status, Start/Stop button, shortcut picker, auto-paste toggle, recent transcripts (click to copy), and Quit.
- **Trailing Word Preservation**: Any remaining partial tail at the end of a recording is preserved and appended on stop so the last words aren't lost.

---

## How It Works

TASR splits work into two lightweight processes connected over **line-delimited JSON on stdin/stdout**:

```mermaid
flowchart LR
    A["Global Hotkey (Carbon)"] --> B["AppState (SwiftUI)"]
    B --> C["AudioRecorder (AVAudioEngine)"]
    C -- "16 kHz mono Int16 PCM\n(base64 chunks ~160 ms)" --> D["stt_helper.py (Python + TinyASR)"]
    C -- "Normalized RMS level" --> E["Liquid Glass HUD & Blob Face"]
    D -- "partial / commit / language /\ndone JSON events" --> B
    B --> E
    B -- "Copy + optional Cmd+V" --> F["Active macOS App"]
```

### 1. Warm Background Worker (`backend/stt_helper.py`)
- At app launch, the Swift app spawns `backend/.venv/bin/python backend/stt_helper.py en-fa 2`.
- The worker loads the quantized INT4 `en-fa` TinyASR model and Silero VAD **once** and keeps them warm in memory so pressing the shortcut starts listening immediately.
- Commands received over stdin:
  - `start` (`language: "auto"`) — opens a new streaming session.
  - `audio` (`pcm: "<base64>"`) — splits incoming PCM into `<= 1 s` chunks and feeds them to `stream.push()`.
  - `stop` — calls `stream.finish()`, flushes remaining committed/partial words, and emits `done`.
  - `cancel` — discards the current stream without flushing.
  - `load` / `ping` / `quit` — lifecycle and model control.
- Events emitted over stdout: `status`, `ready`, `started`, `language`, `partial`, `commit`, `done`, `cancelled`, `limit`, `error`.

### 2. Native macOS App (`macos-app/Sources/`)
- **`HotKeyManager.swift`**: Registers global shortcuts using Carbon `RegisterEventHotKey` (works reliably across apps without requiring Input Monitoring permission). Registers `Esc` only while actively recording.
- **`AudioRecorder.swift`**: Captures microphone input via `AVAudioEngine`, converts it in real time to 16 kHz mono signed 16-bit little-endian PCM using `AVAudioConverter`, buffers ~160 ms chunks for streaming, and computes normalized RMS volume for the orb glow and blob mouth animation.
- **`TinyASRClient.swift`**: Manages the persistent helper subprocess, writes JSON commands on a serial background queue, and decodes JSON events back onto the main actor.
- **`OverlayWindowController.swift`**: Renders a non-activating floating `NSPanel` so the previously focused app keeps keyboard focus (making `⌘V` auto-paste seamless). Combines the animated `ScallopedOrbView` / `CuteBlobFaceView` with a native SwiftUI Liquid Glass pill (`macOS 26+`).
- **`AppState.swift` & `MenuBarView.swift`**: Coordinates state, permissions (Microphone & optional Accessibility), clipboard/paste actions, recent history (`UserDefaults`), and the minimal menu bar popover.

---

## Requirements & Quick Start

- **macOS 26.0+** on Apple Silicon (`arm64`) for native SwiftUI Liquid Glass.
- [`uv`](https://docs.astral.sh/uv/) (for managing the Python backend with prebuilt `tinyasr` wheel) and Swift compiler (`swiftc`).

### Build & Run

```bash
./scripts/build-app.sh
open build/TASR.app
```

On first launch:
1. Grant **Microphone** permission when prompted.
2. *(Optional)* Grant **Accessibility** permission (**System Settings → Privacy & Security → Accessibility**) to enable automatic `⌘V` pasting into the active app. Without it, transcripts are still copied to the clipboard.
3. The `en-fa` model and `silero_vad` are downloaded once and cached locally with SHA-256 verification.

---

## Limitations & Notes

- TinyASR's live streaming preview caps a single continuous session at **5 minutes**; if reached, TASR automatically flushes and finishes with the transcribed text up to that point.
- To use a custom fine-tuned `.tzf.gz` checkpoint (e.g., trained via [TinyASR `train/README.md`](https://huggingface.co/TelegramMessenger/TinyASR/blob/main/train/README.md)), pass its local file path directly to `Model("<path/to/model.tzf.gz>", vad="<path/to/silero_vad.onnx.gz>", offline=True)` in `backend/stt_helper.py`.
