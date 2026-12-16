# Gaze

**Eye-tracked Vimium + Mac hardware feedback** — a local-first macOS menu-bar utility that pairs webcam gaze estimation with system-wide Accessibility link hints and Force Touch trackpad haptics.

Instead of trying to use imprecise laptop webcam eye tracking as a pixel-level cursor, **Gaze** uses your eyes as a coarse ~200px spotlight: look anywhere on screen, tap a trigger key (or press the Force Touch trackpad), and only the **4–6 clickable UI elements near your gaze** light up with **1-letter home-row hints** (`f`, `d`, `s`, `j`, `k`) plus tactile confirmation under your palm.

## Core Pillars
1. **Local Eye + Head-Pose Tracking (`AVFoundation` + Apple `Vision`)** — 30–60fps on Apple Silicon Neural Engine, zero cloud, fast 5-point calibration + exponential/One-Euro smoothing.
2. **Gaze-Filtered Vimium Hints (`AXUIElement` + transparent overlay)** — Works system-wide (Chrome, Arc, Safari, Finder, Slack, KLI, terminals) with ultra-short 1-letter home-row labels scoped strictly to your gaze cone.
3. **Mac Hardware Toys** — Force Touch trackpad haptics (`NSHapticFeedbackManager` / `MultitouchSupport`), analog pressure triggers (light press = show hints, deep press = click top match), look-to-focus windows/panes, plus optional experiments (keyboard backlight HUD, palm-rest knock shortcuts, lid-angle sensor).

See [SPEC.md](./SPEC.md) for the full architecture and exploration milestones.
