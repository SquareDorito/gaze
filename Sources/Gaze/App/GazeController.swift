import AppKit
import ApplicationServices
import Combine
import Foundation
import GazeCore

/// Main app state coordinator connecting Webcam → Vision → Ridge Calibration → One-Euro Filter →
/// Spotlight HUD → Force Touch Haptics → AXUIElement Scanner + Chrome WebSocket Bridge.
@MainActor
final class GazeController: ObservableObject {
    // MARK: - Published UI & HUD State
    @Published var isTracking: Bool = false
    @Published var faceDetected: Bool = false
    @Published var fps: Double = 0
    @Published var inferenceMs: Double = 0
    @Published var lastScanMs: Double = 0

    @Published var showSpotlight: Bool = true
    @Published var showCenterDot: Bool = false
    @Published var spotlightOpacity: Double = 0.25
    @Published var showZoneGrid: Bool = false
    @Published var spotlightRadius: CGFloat = 210
    @Published var smoothingMinCutoff: Double = 0.45 {
        didSet { filter.minCutoff = smoothingMinCutoff }
    }
    @Published var hapticMode: HapticMode = .directActuator
    @Published var pulseKeyboardBacklight: Bool = false

    @Published var gazeNormalized: CGPoint = CGPoint(x: 0.5, y: 0.5)
    @Published var gazeScreenPoint: CGPoint = CGPoint(x: 720, y: 450)
    @Published var currentZone: ScreenZone?

    @Published var isCalibrated: Bool = false
    @Published var calibrationRMS: Double?
    @Published var isCalibrating: Bool = false
    @Published var calibrationStepIndex: Int = 0
    @Published var calibrationStepProgress: Double = 0

    @Published var hintsActive: Bool = false
    @Published var activeHints: [AssignedHint] = []
    @Published var hintsAnchorPoint: CGPoint = CGPoint(x: 720, y: 450)
    @Published var hintsHUDMessage: String = ""

    @Published var cameraAuthState: CameraAuthState = CameraCapture.authorizationState
    @Published var accessibilityTrusted: Bool = AXTargetScanner.isTrusted
    @Published var eventTapActive: Bool = false
    @Published var chromeBridgeListening: Bool = false
    @Published var chromeConnectedClients: Int = 0
    @Published var statusBanner: String = "Ready — click Start Tracking"

    // MARK: - Hardware & Subsystems
    let calibrationTargets = GazeCalibrator.fivePointTargets
    var currentCalibrationTarget: CGPoint {
        guard calibrationStepIndex < calibrationTargets.count else { return CGPoint(x: 0.5, y: 0.5) }
        return calibrationTargets[calibrationStepIndex]
    }

    var directActuatorAvailable: Bool { hapticEngine.directActuatorAvailable }
    var keyboardBacklightAvailable: Bool { hapticEngine.keyboardBacklightAvailable }

    private let camera = CameraCapture()
    private let visionExtractor = VisionGazeExtractor()
    private let calibrator = GazeCalibrator()
    private let filter = OneEuroFilter2D(minCutoff: 0.45, beta: 0.015, dCutoff: 0.8)
    private var settledNormalizedPoint: CGPoint?
    private let hapticEngine = HapticEngine()
    private let axScanner = AXTargetScanner()
    private let chromeBridge = ChromeBridgeServer()
    private let hotkeyMonitor = GlobalHotkeyMonitor()
    private lazy var overlayController = OverlayWindowController(controller: self)

    private var activeElementMap: [String: AXUIElement] = [:]
    private var permissionTimer: Timer?
    private var calibrationSamples: [CalibrationSample] = []
    private var calibrationStepStartTime: CFAbsoluteTime = 0
    private var currentStepCollectedCount: Int = 0
    private let calibrationSettleSeconds: TimeInterval = 0.45
    private let samplesPerCalibrationPoint: Int = 22

    private let calibrationDefaultsKey = "com.squaredorito.gaze.calibrationModel.v1"

    init() {
        loadSavedCalibration()
        if !hapticEngine.directActuatorAvailable {
            hapticMode = .standard
        }

        setupChromeBridge()
        setupHotkeys()
        refreshPermissions()
        startPermissionWatcher()

        if let screen = NSScreen.screens.first {
            gazeScreenPoint = CGPoint(x: screen.frame.width * 0.5, y: screen.frame.height * 0.5)
        }
    }

    // MARK: - Tracking Lifecycle

    func toggleTracking() {
        if isTracking {
            stopTracking()
        } else {
            startTracking()
        }
    }

    func startTracking() {
        refreshPermissions()
        CameraCapture.requestAccessIfNeeded { [weak self] granted in
            guard let self else { return }
            self.cameraAuthState = CameraCapture.authorizationState
            guard granted else {
                self.statusBanner = "Camera permission denied — allow Gaze in System Settings > Privacy > Camera"
                return
            }

            self.filter.reset()
            self.settledNormalizedPoint = nil
            self.currentZone = nil
            self.isTracking = true
            self.statusBanner = self.isCalibrated ? "Tracking active (calibrated)" : "Tracking active — run 5-Point Calibrate for best accuracy"
            self.overlayController.show()

            self.camera.start(
                onFrame: { [weak self] pixelBuffer, timestamp in
                    guard let self else { return }
                    let result = self.visionExtractor.process(pixelBuffer: pixelBuffer, timestamp: timestamp)
                    DispatchQueue.main.async {
                        self.handleVisionFrame(result)
                    }
                },
                onError: { [weak self] errMsg in
                    self?.isTracking = false
                    self?.statusBanner = "Camera error: \(errMsg)"
                }
            )
        }
    }

    func stopTracking() {
        camera.stop()
        isTracking = false
        faceDetected = false
        isCalibrating = false
        dismissHints()
        overlayController.hide()
        statusBanner = "Tracking paused"
    }

    // MARK: - 5-Point Calibration

    func startCalibration() {
        if !isTracking {
            startTracking()
        }
        dismissHints()
        calibrationSamples.removeAll()
        calibrationStepIndex = 0
        calibrationStepProgress = 0
        currentStepCollectedCount = 0
        calibrationStepStartTime = CFAbsoluteTimeGetCurrent()
        isCalibrating = true
        overlayController.show()
        statusBanner = "Calibrating — look at each glowing dot"
        hapticEngine.perform(.calibrationStep, mode: hapticMode, pulseKeyboardBacklight: pulseKeyboardBacklight)
    }

    func cancelCalibration() {
        guard isCalibrating else { return }
        isCalibrating = false
        calibrationSamples.removeAll()
        statusBanner = "Calibration cancelled"
    }

    func resetCalibration() {
        calibrator.clear()
        isCalibrated = false
        calibrationRMS = nil
        UserDefaults.standard.removeObject(forKey: calibrationDefaultsKey)
        statusBanner = "Calibration cleared (using uncalibrated head+iris mapping)"
    }

    // MARK: - Gaze-Filtered Hints (Native AXUIElement + Chrome Bridge)

    func triggerHints() {
        if hintsActive {
            dismissHints()
            return
        }

        refreshPermissions()
        // If tracking isn't running yet, fall back to current mouse position (global top-left) so user can test immediately.
        let anchorPoint: CGPoint = isTracking && faceDetected ? gazeScreenPoint : currentMouseTopLeft()
        hintsAnchorPoint = anchorPoint

        // If Google Chrome is frontmost AND extension is connected, delegate to the <5ms Chrome DOM bridge too
        let frontBundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        if frontBundle.hasPrefix("com.google.Chrome") && chromeConnectedClients > 0 {
            chromeBridge.broadcastShowHints(point: anchorPoint, radius: spotlightRadius)
        }

        let scanResult = axScanner.scan(around: anchorPoint, radius: spotlightRadius, maxHints: 6)
        lastScanMs = scanResult.scanMs
        activeHints = scanResult.hints
        activeElementMap = scanResult.elementMap
        hintsActive = true
        overlayController.show()

        hapticEngine.perform(.hintsShown, mode: hapticMode, pulseKeyboardBacklight: pulseKeyboardBacklight)

        if activeHints.isEmpty {
            if !accessibilityTrusted {
                let msg = "Accessibility permission needed — click Grant in Gaze menu bar (Esc to dismiss)"
                statusBanner = msg
                hintsHUDMessage = msg
            } else if chromeConnectedClients > 0 && frontBundle.hasPrefix("com.google.Chrome") {
                let msg = "Chrome DOM hints active — press F D S J K A or Esc"
                statusBanner = msg
                hintsHUDMessage = msg
            } else {
                let msg = "No clickable targets within \(Int(spotlightRadius))pt — press Esc or ⌥G"
                statusBanner = msg
                hintsHUDMessage = msg
            }
        } else {
            let keys = activeHints.map { $0.key.uppercased() }.joined(separator: " ")
            let msg = "\(activeHints.count) targets (\(Int(lastScanMs.rounded()))ms) — press \(keys) • Esc to cancel"
            statusBanner = msg
            hintsHUDMessage = msg
        }
    }

    func dismissHints() {
        guard hintsActive else { return }
        hintsActive = false
        activeHints = []
        activeElementMap = [:]
        hintsHUDMessage = ""
        chromeBridge.broadcastHideHints()
        if !isTracking && !isCalibrating {
            overlayController.hide()
        }
    }

    func activateHint(key: String) {
        let lower = key.lowercased()
        let frontBundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        if frontBundle.hasPrefix("com.google.Chrome") && chromeConnectedClients > 0 && activeHints.isEmpty {
            chromeBridge.broadcastTriggerKey(lower)
            hapticEngine.perform(.targetClick, mode: hapticMode, pulseKeyboardBacklight: pulseKeyboardBacklight)
            dismissHints()
            return
        }

        guard let match = activeHints.first(where: { $0.key == lower }) else {
            return
        }
        let element = activeElementMap[lower]
        let frame = match.target.frame
        dismissHints()

        hapticEngine.perform(.targetClick, mode: hapticMode, pulseKeyboardBacklight: pulseKeyboardBacklight)
        axScanner.activate(element: element, fallbackFrame: frame)
        statusBanner = "Clicked [\(lower.uppercased())] \(match.target.title)"
    }

    // MARK: - Permissions & Diagnostics

    func refreshPermissions() {
        cameraAuthState = CameraCapture.authorizationState
        accessibilityTrusted = AXTargetScanner.isTrusted
        if accessibilityTrusted && !hotkeyMonitor.isEventTapActive {
            hotkeyMonitor.installEventTapIfPossible()
        }
        eventTapActive = hotkeyMonitor.isEventTapActive
    }

    private func startPermissionWatcher() {
        permissionTimer?.invalidate()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let wasTrusted = self.accessibilityTrusted
                let wasTap = self.eventTapActive
                self.refreshPermissions()
                if !wasTrusted && self.accessibilityTrusted {
                    self.statusBanner = "Accessibility granted — Right ⌘ and ⌥G hotkeys active!"
                } else if !wasTap && self.eventTapActive {
                    self.statusBanner = "Global hotkeys active (Right ⌘ and ⌥G)"
                }
            }
        }
    }

    func requestAccessibilityPermission() {
        AXTargetScanner.promptForPermission()
        openAccessibilitySettings()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.refreshPermissions()
        }
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func relaunchApp() {
        let bundlePath = Bundle.main.bundlePath
        guard bundlePath.hasSuffix(".app") else { return }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = ["-n", bundlePath]
        try? task.run()
        NSApp.terminate(nil)
    }

    func testHapticTick() {
        hapticEngine.perform(.targetClick, mode: hapticMode, pulseKeyboardBacklight: pulseKeyboardBacklight)
    }

    // MARK: - Private Pipeline

    private func handleVisionFrame(_ frame: VisionGazeFrame) {
        fps = frame.fps
        inferenceMs = frame.inferenceMs

        guard let features = frame.features else {
            faceDetected = false
            return
        }
        faceDetected = true

        if isCalibrating {
            handleCalibrationFrame(features)
            return
        }

        let rawNorm = calibrator.predict(features: features)
        let smoothedNorm = filter.filter(point: rawNorm, timestamp: features.timestamp)

        // Subtle fixation deadband + soft glide so the spotlight rests rock-steady while reading
        let finalNorm: CGPoint
        if let prev = settledNormalizedPoint {
            let delta = hypot(smoothedNorm.x - prev.x, smoothedNorm.y - prev.y)
            if delta < 0.012 {
                // Inside fixation deadband: hold steady with a tiny 10% drift so it never locks permanently
                finalNorm = CGPoint(
                    x: prev.x + (smoothedNorm.x - prev.x) * 0.10,
                    y: prev.y + (smoothedNorm.y - prev.y) * 0.10
                )
            } else {
                // Smooth glide proportional to distance (faster on large saccades, velvety on small moves)
                let blend = min(max(delta * 4.5, 0.22), 0.72)
                finalNorm = CGPoint(
                    x: prev.x + (smoothedNorm.x - prev.x) * blend,
                    y: prev.y + (smoothedNorm.y - prev.y) * blend
                )
            }
        } else {
            finalNorm = smoothedNorm
        }
        settledNormalizedPoint = finalNorm
        gazeNormalized = finalNorm

        let screenSize = NSScreen.screens.first?.frame.size ?? CGSize(width: 1440, height: 900)
        let screenPt = CGPoint(
            x: finalNorm.x * screenSize.width,
            y: finalNorm.y * screenSize.height
        )
        gazeScreenPoint = screenPt

        // Haptic tick when gaze transitions across screen regions (M1 tactile region feedback)
        let nextZone = ScreenZone.from(normalizedPoint: finalNorm, columns: 3, rows: 2)
        if let prevZone = currentZone, prevZone != nextZone {
            hapticEngine.perform(.zoneCross, mode: hapticMode, pulseKeyboardBacklight: false)
        }
        currentZone = nextZone

        if chromeConnectedClients > 0 {
            chromeBridge.broadcastGaze(point: screenPt, radius: spotlightRadius, screenSize: screenSize)
        }
    }

    private func handleCalibrationFrame(_ features: GazeFeatureVector) {
        let elapsed = CFAbsoluteTimeGetCurrent() - calibrationStepStartTime
        if elapsed < calibrationSettleSeconds {
            calibrationStepProgress = 0
            return
        }

        calibrationSamples.append(CalibrationSample(features: features, target: currentCalibrationTarget))
        currentStepCollectedCount += 1
        calibrationStepProgress = Double(currentStepCollectedCount) / Double(samplesPerCalibrationPoint)

        if currentStepCollectedCount >= samplesPerCalibrationPoint {
            hapticEngine.perform(.calibrationStep, mode: hapticMode, pulseKeyboardBacklight: pulseKeyboardBacklight)
            if calibrationStepIndex + 1 < calibrationTargets.count {
                calibrationStepIndex += 1
                currentStepCollectedCount = 0
                calibrationStepProgress = 0
                calibrationStepStartTime = CFAbsoluteTimeGetCurrent()
            } else {
                finishCalibration()
            }
        }
    }

    private func finishCalibration() {
        isCalibrating = false
        if let trained = calibrator.fit(samples: calibrationSamples, lambda: 0.02) {
            isCalibrated = true
            calibrationRMS = trained.residualRMS
            saveCalibration(trained)
            filter.reset()
            let errPct = Int((trained.residualRMS * 100.0).rounded())
            statusBanner = "Calibrated (\(trained.sampleCount) samples, ~\(errPct)% RMS error)"
            hapticEngine.perform(.targetClick, mode: hapticMode, pulseKeyboardBacklight: pulseKeyboardBacklight)
        } else {
            statusBanner = "Calibration failed — try again with steady lighting"
        }
        calibrationSamples.removeAll()
    }

    private func setupChromeBridge() {
        chromeBridge.onStatusChange = { [weak self] listening, count in
            self?.chromeBridgeListening = listening
            self?.chromeConnectedClients = count
        }
        chromeBridge.start()
    }

    private func setupHotkeys() {
        hotkeyMonitor.isHintsActive = { [weak self] in
            MainActor.assumeIsolated { self?.hintsActive ?? false }
        }
        hotkeyMonitor.isCalibrating = { [weak self] in
            MainActor.assumeIsolated { self?.isCalibrating ?? false }
        }
        hotkeyMonitor.onToggleHints = { [weak self] in
            self?.triggerHints()
        }
        hotkeyMonitor.onHintKeyPressed = { [weak self] key in
            self?.activateHint(key: key)
        }
        hotkeyMonitor.onCancelPressed = { [weak self] in
            guard let self else { return }
            if self.isCalibrating {
                self.cancelCalibration()
            } else if self.hintsActive {
                self.dismissHints()
            }
        }
        hotkeyMonitor.start()
    }

    private func currentMouseTopLeft() -> CGPoint {
        let loc = NSEvent.mouseLocation
        let screenHeight = NSScreen.screens.first?.frame.height ?? 900
        return CGPoint(x: loc.x, y: screenHeight - loc.y)
    }

    private func saveCalibration(_ model: CalibrationModel) {
        if let data = try? JSONEncoder().encode(model) {
            UserDefaults.standard.set(data, forKey: calibrationDefaultsKey)
        }
    }

    private func loadSavedCalibration() {
        guard let data = UserDefaults.standard.data(forKey: calibrationDefaultsKey),
              let saved = try? JSONDecoder().decode(CalibrationModel.self, from: data) else {
            return
        }
        calibrator.load(model: saved)
        isCalibrated = true
        calibrationRMS = saved.residualRMS
    }
}
