import CoreGraphics
import Testing
@testable import GazeCore

@Suite("GazeCore Math & Hint Selection")
struct GazeCoreTests {
    @Test("One-Euro filter reduces fixation jitter and tracks saccades")
    func oneEuroFilterReducesJitterAndTracksStep() {
        let filter = OneEuroFilter2D(minCutoff: 1.0, beta: 0.05)

        // Feed jittery fixation around (0.5, 0.5) at 30fps
        var maxDeviation: CGFloat = 0
        for i in 0..<30 {
            let t = Double(i) / 30.0
            let jitter: CGFloat = (i % 2 == 0) ? 0.04 : -0.04
            let out = filter.filter(point: CGPoint(x: 0.5 + jitter, y: 0.5 - jitter), timestamp: t)
            if i > 10 {
                maxDeviation = max(maxDeviation, abs(out.x - 0.5))
            }
        }
        #expect(maxDeviation < 0.025)

        // Feed a rapid saccade to (0.9, 0.2) and verify fast convergence
        var last = CGPoint.zero
        for i in 30..<45 {
            let t = Double(i) / 30.0
            last = filter.filter(point: CGPoint(x: 0.9, y: 0.2), timestamp: t)
        }
        #expect(last.x > 0.80)
        #expect(last.y < 0.30)
    }

    @Test("5-point ridge calibration fits synthetic iris+head gaze model")
    func ridgeCalibrationFitsSyntheticLinearGazeModel() throws {
        let calibrator = GazeCalibrator()
        let targets = GazeCalibrator.fivePointTargets
        var samples: [CalibrationSample] = []

        for target in targets {
            for k in 0..<8 {
                let noise = Double(k - 4) * 0.001
                let yaw = (target.x - 0.5) * 0.6 + noise
                let pitch = (target.y - 0.5) * 0.5 - noise
                let irisX = (target.x - 0.5) * 0.35
                let irisY = (target.y - 0.5) * 0.30
                let fv = GazeFeatureVector(
                    leftIrisX: irisX,
                    leftIrisY: irisY,
                    rightIrisX: irisX,
                    rightIrisY: irisY,
                    yaw: yaw,
                    pitch: pitch,
                    faceCenterX: 0.5,
                    faceCenterY: 0.5
                )
                samples.append(CalibrationSample(features: fv, target: target))
            }
        }

        let model = try #require(calibrator.fit(samples: samples, lambda: 0.005))
        #expect(model.residualRMS < 0.03)

        // Verify generalization at an unseen point (0.7, 0.3)
        let testFV = GazeFeatureVector(
            leftIrisX: 0.2 * 0.35,
            leftIrisY: -0.2 * 0.30,
            rightIrisX: 0.2 * 0.35,
            rightIrisY: -0.2 * 0.30,
            yaw: 0.2 * 0.6,
            pitch: -0.2 * 0.5
        )
        let pred = calibrator.predict(features: testFV)
        #expect(abs(pred.x - 0.7) < 0.04)
        #expect(abs(pred.y - 0.3) < 0.04)
    }

    @Test("ScreenZone maps normalized coordinates into 3x2 grid")
    func screenZoneMapping() {
        #expect(ScreenZone.from(normalizedPoint: CGPoint(x: 0.1, y: 0.1)) == ScreenZone(col: 0, row: 0))
        #expect(ScreenZone.from(normalizedPoint: CGPoint(x: 0.5, y: 0.2)) == ScreenZone(col: 1, row: 0))
        #expect(ScreenZone.from(normalizedPoint: CGPoint(x: 0.9, y: 0.9)) == ScreenZone(col: 2, row: 1))
        #expect(ScreenZone.from(normalizedPoint: CGPoint(x: 0.9, y: 0.9)).label == "Bottom-Right")
    }

    @Test("HintSelector filters by gaze radius, deduplicates, and ranks nearest-first")
    func hintSelectorFiltersDeduplicatesAndRanksByGaze() {
        let gaze = CGPoint(x: 500, y: 500)
        let candidates: [HintTarget] = [
            HintTarget(id: "far", title: "Far", role: "AXButton", frame: CGRect(x: 900, y: 900, width: 80, height: 30), source: .accessibility),
            HintTarget(id: "c1", title: "Close 1", role: "AXButton", frame: CGRect(x: 490, y: 490, width: 40, height: 24), source: .accessibility),
            HintTarget(id: "c1_dup", title: "Close 1 Dup", role: "AXStaticText", frame: CGRect(x: 494, y: 492, width: 38, height: 22), source: .accessibility),
            HintTarget(id: "c2", title: "Close 2", role: "AXLink", frame: CGRect(x: 560, y: 500, width: 60, height: 24), source: .accessibility),
            HintTarget(id: "c3", title: "Close 3", role: "AXLink", frame: CGRect(x: 380, y: 520, width: 60, height: 24), source: .accessibility)
        ]

        let assigned = HintSelector.selectHints(from: candidates, gazePoint: gaze, radius: 200, maxHints: 6)
        #expect(assigned.count == 3)
        #expect(assigned[0].key == "f")
        #expect(assigned[0].target.id == "c1")
        #expect(assigned[1].key == "d")
        #expect(assigned[1].target.id == "c2")
        #expect(assigned[2].key == "s")
        #expect(assigned[2].target.id == "c3")
    }
}
