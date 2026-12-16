# Gaze

**Eye-tracked Vimium + Mac hardware feedback** — a local-first macOS menu-bar utility that pairs webcam gaze estimation with system-wide Accessibility link hints, a companion Chrome extension, and Force Touch trackpad haptics.

Instead of trying to use imprecise laptop webcam eye tracking as a pixel-level cursor, **Gaze** uses your eyes as a coarse ~200px spotlight: look anywhere on screen, tap `Right ⌘` or `⌥G`, and only the **top 6 clickable UI elements near your gaze** light up with **1-letter home-row hints** (`F`, `D`, `S`, `J`, `K`, `A`) plus tactile confirmation from your Force Touch trackpad.

## Core Pillars
1. **Local Eye + Head-Pose Tracking (`AVFoundation` + Apple `Vision`)** — 30fps on Apple Silicon Neural Engine (`VNDetectFaceLandmarksRequest` Rev 3 iris + yaw/pitch), zero cloud, 5-point ridge-regression calibration + One-Euro smoothing.
2. **System-Wide Gaze-Filtered Hints (`AXUIElement` + transparent overlay)** — Fast radial hit-testing across native macOS apps, Finder, terminals, and Chromium/Electron apps (`AXEnhancedUserInterface` auto-enabled).
3. **Companion Chrome Extension (`chrome-extension/`)** — Optional MV3 extension synced over localhost WebSocket (`ws://127.0.0.1:41923`) for sub-5ms DOM-native hints (or standalone via `Option+G`).
4. **Mac Hardware Toys** — Force Touch trackpad haptics via both `NSHapticFeedbackManager` and direct `MultitouchSupport.framework` (`MTActuatorActuate`, works even without active finger click), plus optional `CoreBrightness` keyboard backlight pulses.

## Quick Start (macOS 14+ / Apple Silicon)

### 1. Build & Launch `Gaze.app`
```bash
chmod +x scripts/bundle.sh
./scripts/bundle.sh
open build/Gaze.app
```
> Packaging as `Gaze.app` ensures macOS prompts cleanly for **Camera** (`NSCameraUsageDescription`) and remembers **Accessibility** permission across rebuilds.

### 2. Calibrate & Use
1. Click the **eye icon** in your macOS menu bar → **Start**.
2. Click **5-Point Calibrate** and look steadily at each glowing dot (press `Esc` to cancel).
3. Toggle **Show 3×2 Zone Grid** to feel Force Touch haptic ticks as your gaze crosses screen regions.
4. Click **Grant** next to *Accessibility* so Gaze can discover clickable elements across all apps.
5. Look at a button or link, tap **`Right ⌘`** (or **`⌥G`**), then press **`F` / `D` / `S` / `J` / `K` / `A`** to click.

### 3. Optional: Load the Companion Chrome Extension
1. Open `chrome://extensions` in Chrome and enable **Developer mode**.
2. Click **Load unpacked** and select [`chrome-extension/`](./chrome-extension).
3. Reload any open tab — the popup badge switches to **Gaze.app Live** when `Gaze.app` is running (or works standalone with **`Option+G`**).

## Development & Tests
```bash
swift test
swift build
```

See [SPEC.md](./SPEC.md) for the architecture and exploration milestones.
