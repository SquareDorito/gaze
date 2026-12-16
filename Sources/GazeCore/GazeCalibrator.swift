import CoreGraphics
import Foundation

/// A single collected calibration sample linking extracted eye/head features to a normalized target point.
public struct CalibrationSample: Codable, Equatable, Sendable {
    public let features: GazeFeatureVector
    /// Target screen position in normalized [0, 1] × [0, 1] (top-left origin).
    public let targetX: Double
    public let targetY: Double

    public init(features: GazeFeatureVector, target: CGPoint) {
        self.features = features
        self.targetX = target.x
        self.targetY = target.y
    }
}

/// Trained ridge-regression weights mapping a 7-element feature basis to normalized screen (x, y).
public struct CalibrationModel: Codable, Equatable, Sendable {
    public let weightsX: [Double]
    public let weightsY: [Double]
    public let sampleCount: Int
    public let residualRMS: Double
    public let calibratedAt: Date

    public init(
        weightsX: [Double],
        weightsY: [Double],
        sampleCount: Int,
        residualRMS: Double,
        calibratedAt: Date = Date()
    ) {
        self.weightsX = weightsX
        self.weightsY = weightsY
        self.sampleCount = sampleCount
        self.residualRMS = residualRMS
        self.calibratedAt = calibratedAt
    }

    /// Predicts normalized screen point in [0, 1] × [0, 1] (top-left origin), clamped with a small margin.
    public func predict(features: GazeFeatureVector) -> CGPoint {
        let basis = features.regressionBasis
        guard basis.count == weightsX.count, basis.count == weightsY.count else {
            return CGPoint(x: 0.5, y: 0.5)
        }
        var x = 0.0
        var y = 0.0
        for i in 0..<basis.count {
            x += basis[i] * weightsX[i]
            y += basis[i] * weightsY[i]
        }
        return CGPoint(
            x: min(max(x, 0.0), 1.0),
            y: min(max(y, 0.0), 1.0)
        )
    }
}

/// Manages 5-point calibration targets, ridge regression fitting, and uncalibrated fallback mapping.
public final class GazeCalibrator {
    /// Default 5-point calibration anchors in normalized screen coordinates (top-left origin).
    public static let fivePointTargets: [CGPoint] = [
        CGPoint(x: 0.50, y: 0.50), // Center
        CGPoint(x: 0.12, y: 0.14), // Top-Left
        CGPoint(x: 0.88, y: 0.14), // Top-Right
        CGPoint(x: 0.88, y: 0.86), // Bottom-Right
        CGPoint(x: 0.12, y: 0.86)  // Bottom-Left
    ]

    public private(set) var model: CalibrationModel?

    public init(model: CalibrationModel? = nil) {
        self.model = model
    }

    public func clear() {
        model = nil
    }

    public func load(model: CalibrationModel) {
        self.model = model
    }

    /// Maps features to normalized screen coordinates [0, 1] × [0, 1] (top-left origin).
    /// Uses trained model when calibrated, or a sensible heuristic head+iris mapping before calibration.
    public func predict(features: GazeFeatureVector) -> CGPoint {
        if let model {
            return model.predict(features: features)
        }
        // Uncalibrated fallback: combine head yaw/pitch with normalized iris offset so HUD responds immediately.
        let estX = 0.5 + features.yaw * 1.15 + features.meanIrisX * 1.4
        let estY = 0.5 + features.pitch * 1.45 + features.meanIrisY * 1.6
        return CGPoint(
            x: min(max(estX, 0.0), 1.0),
            y: min(max(estY, 0.0), 1.0)
        )
    }

    /// Fits ridge regression weights `(X^T X + lambda * I)^-1 X^T y` with no penalty on the intercept term.
    @discardableResult
    public func fit(samples: [CalibrationSample], lambda: Double = 0.02) -> CalibrationModel? {
        guard samples.count >= 5 else { return nil }
        let dim = samples[0].features.regressionBasis.count
        guard dim > 1 else { return nil }

        // Accumulate normal equations A = X^T X + diag(0, lambda, ...) and bX = X^T yX, bY = X^T yY
        var a = Array(repeating: Array(repeating: 0.0, count: dim), count: dim)
        var bX = Array(repeating: 0.0, count: dim)
        var bY = Array(repeating: 0.0, count: dim)

        for s in samples {
            let row = s.features.regressionBasis
            for i in 0..<dim {
                bX[i] += row[i] * s.targetX
                bY[i] += row[i] * s.targetY
                for j in 0..<dim {
                    a[i][j] += row[i] * row[j]
                }
            }
        }

        // Ridge regularization on non-bias terms
        for i in 1..<dim {
            a[i][i] += lambda
        }
        // Tiny numerical stability epsilon on bias term
        a[0][0] += 1e-8

        guard let wX = Self.solveLinearSystem(matrix: a, rhs: bX),
              let wY = Self.solveLinearSystem(matrix: a, rhs: bY) else {
            return nil
        }

        // Compute RMS residual error in normalized screen units
        var sqErr = 0.0
        for s in samples {
            let basis = s.features.regressionBasis
            var px = 0.0
            var py = 0.0
            for i in 0..<dim {
                px += basis[i] * wX[i]
                py += basis[i] * wY[i]
            }
            let dx = px - s.targetX
            let dy = py - s.targetY
            sqErr += dx * dx + dy * dy
        }
        let rms = sqrt(sqErr / Double(samples.count))

        let trained = CalibrationModel(
            weightsX: wX,
            weightsY: wY,
            sampleCount: samples.count,
            residualRMS: rms
        )
        self.model = trained
        return trained
    }

    /// Gaussian elimination with partial pivoting for small dense systems (7×7).
    static func solveLinearSystem(matrix: [[Double]], rhs: [Double]) -> [Double]? {
        let n = rhs.count
        guard matrix.count == n, n > 0 else { return nil }

        var aug = matrix
        for i in 0..<n {
            aug[i].append(rhs[i])
        }

        for col in 0..<n {
            // Find pivot
            var pivotRow = col
            var maxAbs = abs(aug[col][col])
            for r in (col + 1)..<n {
                let candidate = abs(aug[r][col])
                if candidate > maxAbs {
                    maxAbs = candidate
                    pivotRow = r
                }
            }
            guard maxAbs > 1e-12 else { return nil }

            if pivotRow != col {
                aug.swapAt(col, pivotRow)
            }

            let pivot = aug[col][col]
            for c in col...n {
                aug[col][c] /= pivot
            }

            for r in 0..<n where r != col {
                let factor = aug[r][col]
                if abs(factor) < 1e-15 { continue }
                for c in col...n {
                    aug[r][c] -= factor * aug[col][c]
                }
            }
        }

        return (0..<n).map { aug[$0][n] }
    }
}
