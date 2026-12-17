import AppKit
import GazeCore
import SwiftUI

/// Manages a full-screen, transparent, click-through `NSWindow` overlay for the Gaze spotlight,
/// 5-point calibration UI, zone grid debug lines, and 1-letter Vimium hint pills.
@MainActor
final class OverlayWindowController {
    private var window: NSWindow?
    private let controller: GazeController

    init(controller: GazeController) {
        self.controller = controller
    }

    func show() {
        if window == nil {
            createWindow()
        }
        updateFrameToPrimaryScreen()
        window?.orderFrontRegardless()
    }

    func hide() {
        window?.orderOut(nil)
    }

    func updateFrameToPrimaryScreen() {
        guard let screen = NSScreen.screens.first else { return }
        window?.setFrame(screen.frame, display: true)
    }

    private func createWindow() {
        let screenFrame = NSScreen.screens.first?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let win = NSWindow(
            contentRect: screenFrame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = false
        win.ignoresMouseEvents = true
        win.level = .statusBar
        win.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]
        win.contentView = NSHostingView(rootView: OverlayRootView(controller: controller))
        self.window = win
    }
}

struct OverlayRootView: View {
    @ObservedObject var controller: GazeController

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                if controller.showZoneGrid && controller.isTracking && !controller.isCalibrating {
                    ZoneGridOverlay(
                        activeZone: controller.currentZone,
                        size: geo.size
                    )
                }

                if controller.hintsActive {
                    GazeSpotlightView(
                        position: controller.hintsAnchorPoint,
                        radius: controller.spotlightRadius,
                        faceDetected: true,
                        hintsActive: true,
                        opacityScale: max(controller.spotlightOpacity, 0.55),
                        showCenterDot: controller.showCenterDot
                    )

                    ForEach(controller.activeHints) { hint in
                        HintPillView(hint: hint)
                    }

                    if !controller.hintsHUDMessage.isEmpty {
                        Text(controller.hintsHUDMessage)
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundColor(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().stroke(Color.orange.opacity(0.6), lineWidth: 1))
                            .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
                            .position(x: geo.size.width * 0.5, y: 56)
                    }
                } else if controller.showSpotlight && controller.isTracking && !controller.isCalibrating {
                    GazeSpotlightView(
                        position: controller.gazeScreenPoint,
                        radius: controller.spotlightRadius,
                        faceDetected: controller.faceDetected,
                        hintsActive: false,
                        opacityScale: controller.spotlightOpacity,
                        showCenterDot: controller.showCenterDot
                    )
                }

                if controller.isCalibrating {
                    CalibrationOverlayView(
                        stepIndex: controller.calibrationStepIndex,
                        totalSteps: controller.calibrationTargets.count,
                        targetNormalized: controller.currentCalibrationTarget,
                        progress: controller.calibrationStepProgress,
                        faceDetected: controller.faceDetected,
                        size: geo.size
                    )
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

private struct GazeSpotlightView: View {
    let position: CGPoint
    let radius: CGFloat
    let faceDetected: Bool
    let hintsActive: Bool
    let opacityScale: Double
    let showCenterDot: Bool

    var body: some View {
        let tint: Color = hintsActive ? .orange : (faceDetected ? .cyan : .gray)
        let diameter = radius * 2.0
        let fillPeak = (hintsActive ? 0.12 : 0.10) * opacityScale
        let ringOpacity = (hintsActive ? 0.48 : 0.24) * opacityScale
        let dotOpacity = (faceDetected ? 0.45 : 0.18) * opacityScale

        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        gradient: Gradient(colors: [
                            tint.opacity(fillPeak),
                            tint.opacity(fillPeak * 0.35),
                            tint.opacity(0.0)
                        ]),
                        center: .center,
                        startRadius: 2,
                        endRadius: radius
                    )
                )
                .frame(width: diameter, height: diameter)

            Circle()
                .strokeBorder(
                    tint.opacity(ringOpacity),
                    lineWidth: hintsActive ? 1.5 : 1.0
                )
                .frame(width: diameter, height: diameter)

            if showCenterDot {
                Circle()
                    .fill(tint.opacity(dotOpacity))
                    .frame(width: 5, height: 5)
            }
        }
        .position(x: position.x, y: position.y)
        .animation(.easeOut(duration: 0.14), value: position)
    }
}

private struct ZoneGridOverlay: View {
    let activeZone: ScreenZone?
    let size: CGSize
    let columns = 3
    let rows = 2

    var body: some View {
        let cellW = size.width / CGFloat(columns)
        let cellH = size.height / CGFloat(rows)

        ZStack(alignment: .topLeading) {
            ForEach(0..<rows, id: \.self) { row in
                ForEach(0..<columns, id: \.self) { col in
                    let isActive = activeZone?.col == col && activeZone?.row == row
                    let zone = ScreenZone(col: col, row: row, columns: columns, rows: rows)
                    ZStack(alignment: .topLeading) {
                        Rectangle()
                            .fill(isActive ? Color.cyan.opacity(0.06) : Color.clear)
                            .border(Color.white.opacity(isActive ? 0.28 : 0.10), width: 1)

                        Text(zone.label)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundColor(isActive ? .cyan : .white.opacity(0.35))
                            .padding(10)
                    }
                    .frame(width: cellW, height: cellH)
                    .offset(x: CGFloat(col) * cellW, y: CGFloat(row) * cellH)
                }
            }
        }
    }
}

private struct CalibrationOverlayView: View {
    let stepIndex: Int
    let totalSteps: Int
    let targetNormalized: CGPoint
    let progress: Double
    let faceDetected: Bool
    let size: CGSize

    var body: some View {
        let pt = CGPoint(x: targetNormalized.x * size.width, y: targetNormalized.y * size.height)

        ZStack {
            Color.black.opacity(0.52)

            VStack(spacing: 8) {
                Text("Gaze Calibration — Point \(stepIndex + 1) of \(totalSteps)")
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                    .foregroundColor(.white)
                Text(faceDetected ? "Look steadily at the glowing ring" : "Face not detected — center yourself in front of the webcam")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(faceDetected ? .white.opacity(0.8) : .orange)
                Text("Press Esc to cancel")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.white.opacity(0.5))
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
            .position(x: size.width * 0.5, y: 74)

            // Target dot + progress ring
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.22), lineWidth: 5)
                    .frame(width: 54, height: 54)

                Circle()
                    .trim(from: 0, to: CGFloat(min(max(progress, 0), 1)))
                    .stroke(Color.cyan, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 54, height: 54)

                Circle()
                    .fill(faceDetected ? Color.cyan : Color.orange)
                    .frame(width: 14, height: 14)
                    .shadow(color: .cyan.opacity(0.9), radius: 10)
            }
            .position(x: pt.x, y: pt.y)
            .animation(.easeInOut(duration: 0.25), value: stepIndex)
        }
    }
}

private struct HintPillView: View {
    let hint: AssignedHint

    var body: some View {
        let frame = hint.target.frame

        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6)
                .stroke(Color.orange.opacity(0.75), lineWidth: 1.5)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.orange.opacity(0.08)))
                .frame(width: max(frame.width, 16), height: max(frame.height, 16))
                .position(x: frame.midX, y: frame.midY)

            HStack(spacing: 4) {
                Text(hint.key.uppercased())
                    .font(.system(size: 13, weight: .heavy, design: .monospaced))
                    .foregroundColor(.black)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 5)
                            .fill(Color(red: 1.0, green: 0.82, blue: 0.22))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .stroke(Color.black.opacity(0.75), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.45), radius: 4, y: 2)
            }
            .position(x: max(frame.minX + 12, 16), y: max(frame.minY + 12, 16))
        }
    }
}
