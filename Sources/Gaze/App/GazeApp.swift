import AppKit
import SwiftUI

@main
struct GazeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var controller = GazeController()

    var body: some Scene {
        MenuBarExtra {
            GazeMenuPopover(controller: controller)
        } label: {
            Image(systemName: controller.isTracking ? "eye.circle.fill" : "eye.slash")
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Keep Gaze menu-bar-only even when launched directly via `swift run`
        NSApp.setActivationPolicy(.accessory)
    }
}

struct GazeMenuPopover: View {
    @ObservedObject var controller: GazeController

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack {
                Image(systemName: controller.isTracking ? "eye.fill" : "eye.slash")
                    .foregroundColor(controller.isTracking ? .cyan : .secondary)
                    .font(.title3)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Gaze")
                        .font(.headline)
                    Text(controller.isTracking
                         ? String(format: "%.0f fps • %.1f ms • %@", controller.fps, controller.inferenceMs, controller.faceDetected ? (controller.currentZone?.label ?? "Locked") : "No Face")
                         : "Paused")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button(controller.isTracking ? "Pause" : "Start") {
                    controller.toggleTracking()
                }
                .buttonStyle(.borderedProminent)
                .tint(controller.isTracking ? .orange : .cyan)
            }

            Text(controller.statusBanner)
                .font(.caption)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            // Calibration & Hints actions
            HStack(spacing: 8) {
                Button {
                    controller.startCalibration()
                } label: {
                    Label("5-Point Calibrate", systemImage: "scope")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button {
                    controller.triggerHints()
                } label: {
                    Label(controller.hintsActive ? "Hide Hints" : "Show Hints", systemImage: "keyboard")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }

            HStack {
                Text(controller.isCalibrated
                     ? String(format: "Calibration: Saved (RMS %.0f%%)", (controller.calibrationRMS ?? 0) * 100)
                     : "Calibration: Uncalibrated")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                if controller.isCalibrated {
                    Button("Reset") {
                        controller.resetCalibration()
                    }
                    .font(.caption)
                    .buttonStyle(.plain)
                    .foregroundColor(.orange)
                }
            }

            Divider()

            // Visual & Smoothing Controls
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Translucent Gaze Spotlight", isOn: $controller.showSpotlight)
                Toggle("Show Center Dot", isOn: $controller.showCenterDot)
                Toggle("Show 3×2 Zone Grid (Haptic Regions)", isOn: $controller.showZoneGrid)

                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("Spotlight Visibility")
                            .font(.caption)
                        Spacer()
                        Text("\(Int(controller.spotlightOpacity * 100))%")
                            .font(.caption.monospacedDigit())
                            .foregroundColor(.secondary)
                    }
                    Slider(value: $controller.spotlightOpacity, in: 0.05...1.0, step: 0.05)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("Spotlight Radius")
                            .font(.caption)
                        Spacer()
                        Text("\(Int(controller.spotlightRadius)) pt")
                            .font(.caption.monospacedDigit())
                            .foregroundColor(.secondary)
                    }
                    Slider(value: $controller.spotlightRadius, in: 120...340, step: 10)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("Smoothing (Lower = Smoother)")
                            .font(.caption)
                        Spacer()
                        Text(String(format: "%.2f Hz", controller.smoothingMinCutoff))
                            .font(.caption.monospacedDigit())
                            .foregroundColor(.secondary)
                    }
                    Slider(value: $controller.smoothingMinCutoff, in: 0.15...2.0, step: 0.05)
                }
            }

            Divider()

            // Mac Hardware Toys: Force Touch Haptics + Keyboard Backlight
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Force Touch Haptics")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Button("Test Tick") {
                        controller.testHapticTick()
                    }
                    .font(.caption)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Picker("Haptic Mode", selection: $controller.hapticMode) {
                    ForEach(HapticMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)

                if controller.keyboardBacklightAvailable {
                    Toggle("Keyboard Backlight Pulse (Toy)", isOn: $controller.pulseKeyboardBacklight)
                        .font(.caption)
                }
            }

            Divider()

            // Permissions & Bridge Status
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Camera: \(controller.cameraAuthState.rawValue)", systemImage: "camera")
                        .font(.caption)
                        .foregroundColor(controller.cameraAuthState == .authorized ? .green : .orange)
                    Spacer()
                    Button("Refresh") {
                        controller.refreshPermissions()
                    }
                    .font(.caption2)
                    .buttonStyle(.plain)
                    .foregroundColor(.secondary)
                }

                HStack {
                    Label(
                        controller.accessibilityTrusted ? "Accessibility: Granted" : "Accessibility: Needed for Hints",
                        systemImage: "accessibility"
                    )
                    .font(.caption)
                    .foregroundColor(controller.accessibilityTrusted ? .green : .orange)
                    Spacer()
                    if !controller.accessibilityTrusted {
                        Button("Grant") {
                            controller.requestAccessibilityPermission()
                        }
                        .font(.caption2)
                        .buttonStyle(.bordered)
                        .controlSize(.mini)

                        Button("Restart") {
                            controller.relaunchApp()
                        }
                        .font(.caption2)
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }

                HStack {
                    Label(
                        controller.chromeConnectedClients > 0
                            ? "Chrome Bridge: \(controller.chromeConnectedClients) tab(s) live"
                            : (controller.chromeBridgeListening ? "Chrome Bridge: Listening :41923" : "Chrome Bridge: Off"),
                        systemImage: "network"
                    )
                    .font(.caption)
                    .foregroundColor(controller.chromeConnectedClients > 0 ? .cyan : .secondary)
                    Spacer()
                }

                HStack {
                    Label(
                        controller.eventTapActive
                            ? "Hotkeys: Right ⌘ & ⌥G active"
                            : "Hotkeys: ⌥G only (grant Accessibility for Right ⌘)",
                        systemImage: "command"
                    )
                    .font(.caption2)
                    .foregroundColor(controller.eventTapActive ? .green : .orange)
                    Spacer()
                }
            }

            Divider()

            HStack {
                Spacer()
                Button("Quit Gaze") {
                    NSApp.terminate(nil)
                }
                .keyboardShortcut("q")
            }
        }
        .padding(14)
        .frame(width: 310)
    }
}
