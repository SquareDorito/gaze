# Gaze — Architecture & Exploration Spec

## Goal
Build a fast, tactile, native macOS hardware playground centered on **eye-tracked Vimium ("Gaze")** using Apple Silicon's built-in sensors and actuators:
- **Camera + Neural Engine**: `AVFoundation` + Apple `Vision` (`VNDetectFaceLandmarksRequest` iris landmarks + head yaw/pitch/roll) for coarse screen-space gaze estimation (~150–250px accuracy).
- **Force Touch Trackpad Haptics & Pressure**: `NSHapticFeedbackManager` (and optional `MultitouchSupport` / `NSEvent.pressure` exploration) for tactile lock-on ticks and analog trigger stages.
- **System-Wide Accessibility (`AXUIElement`)**: Discover clickable elements (buttons, links, tabs, text fields, menu items) in the frontmost app / window under your gaze without needing browser-specific extensions.
- **Transparent Click-Through Overlay (`NSWindow` / SwiftUI or CoreAnimation)**: Render a subtle gaze spotlight + crisp 1-letter home-row hint pills (`f`, `d`, `s`, `a`, `j`, `k`, `l`) only for the closest 4–6 targets inside your gaze radius.

## Hardware & Sensor Exploration Checklist
Let's test what's reliable and low-latency on this exact Mac first:
1. **Toolchain check**: Verify `swift --version`, `xcode-select -p`, and whether SwiftPM executable / `.app` bundle builds cleanly.
2. **Webcam Gaze Baseline**:
   - Measure FPS, CPU %, and raw iris + head-pose stability using `VNDetectFaceLandmarksRequest`.
   - Build a quick 5-point (or 9-point) calibration routine mapping `(irisOffsetX, irisOffsetY, yaw, pitch)` → screen `(x, y)` via ridge/polynomial regression + One-Euro filter smoothing.
   - Verify whether head-pose + iris fusion beats iris-only at normal laptop viewing distance.
3. **Force Touch Haptics**:
   - Test `NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)` and `.levelChange` / `.generic` (and verify whether haptics fire while palms rest on the trackpad or only during touch contact!).
   - Explore `MultitouchSupport.framework` (`MTActuatorActuate`) if needed for background haptics without active finger click.
4. **System-Wide Clickable Element Discovery (`AXUIElement`)**:
   - Prototype fast spatial scanning of the frontmost app (plus Chromium/Electron `AXEnhancedUserInterface` attribute so Chrome/Arc/KLI web links are exposed!).
   - Measure scan latency (<30ms target) and caching strategies.
5. **Bonus Mac Hardware Toy Experiments (Optional Phase 4)**:
   - Look-to-Focus windows/splits (glance at a window + tap modifier to focus).
   - Analog Force Touch clutch (light pressure = preview gaze hints, deep click = click #1 target).
   - Keyboard backlight ambient pulse (`CoreBrightness`) or palm-rest knock detector (mic / Apple Silicon SPU accelerometer).

## Milestones
- **M1 — Gaze HUD Prototype**: SwiftPM menu-bar macOS app with 5-point calibration, translucent gaze spotlight overlay, and haptic tick when crossing screen regions.
- **M2 — Gaze-Filtered Hints**: Global hotkey (e.g. hold `Right Cmd` or double-tap `Option`) → query `AXUIElement` targets near gaze → display 1-letter home-row hints → keypress performs `AXPress` (or synthetic click) + haptic confirmation.
- **M3 — Look-to-Focus & Hardware Polish**: Window/pane focus-by-gaze, pressure trigger, preferences popover, and smooth micro-interactions.
