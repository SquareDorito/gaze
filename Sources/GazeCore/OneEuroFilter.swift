import CoreGraphics
import Foundation

/// 1D One-Euro Filter (Casiez, Roussel, Vogel — CHI 2012).
/// Provides smooth jitter rejection when eyes fixate and low latency during saccades.
public final class OneEuroFilter1D {
    public var minCutoff: Double
    public var beta: Double
    public var dCutoff: Double

    private var prevTimestamp: TimeInterval?
    private var prevValue: Double?
    private var prevDerivative: Double = 0.0

    public init(minCutoff: Double = 1.2, beta: Double = 0.03, dCutoff: Double = 1.0) {
        self.minCutoff = minCutoff
        self.beta = beta
        self.dCutoff = dCutoff
    }

    public func reset() {
        prevTimestamp = nil
        prevValue = nil
        prevDerivative = 0.0
    }

    public func filter(value: Double, timestamp: TimeInterval) -> Double {
        guard let lastTime = prevTimestamp, let lastVal = prevValue else {
            prevTimestamp = timestamp
            prevValue = value
            prevDerivative = 0.0
            return value
        }

        let dt = max(timestamp - lastTime, 1.0 / 240.0)
        let rawDerivative = (value - lastVal) / dt
        let alphaD = Self.alpha(cutoff: dCutoff, dt: dt)
        let smoothedDerivative = Self.lowPass(current: rawDerivative, previous: prevDerivative, alpha: alphaD)

        let cutoff = minCutoff + beta * abs(smoothedDerivative)
        let alphaVal = Self.alpha(cutoff: cutoff, dt: dt)
        let filtered = Self.lowPass(current: value, previous: lastVal, alpha: alphaVal)

        prevTimestamp = timestamp
        prevValue = filtered
        prevDerivative = smoothedDerivative
        return filtered
    }

    private static func alpha(cutoff: Double, dt: Double) -> Double {
        let tau = 1.0 / (2.0 * Double.pi * max(cutoff, 0.001))
        return 1.0 / (1.0 + tau / dt)
    }

    private static func lowPass(current: Double, previous: Double, alpha: Double) -> Double {
        alpha * current + (1.0 - alpha) * previous
    }
}

/// 2D One-Euro Filter for screen-space gaze points.
public final class OneEuroFilter2D {
    private let filterX: OneEuroFilter1D
    private let filterY: OneEuroFilter1D

    public var minCutoff: Double {
        didSet {
            filterX.minCutoff = minCutoff
            filterY.minCutoff = minCutoff
        }
    }

    public var beta: Double {
        didSet {
            filterX.beta = beta
            filterY.beta = beta
        }
    }

    public init(minCutoff: Double = 1.2, beta: Double = 0.03, dCutoff: Double = 1.0) {
        self.minCutoff = minCutoff
        self.beta = beta
        self.filterX = OneEuroFilter1D(minCutoff: minCutoff, beta: beta, dCutoff: dCutoff)
        self.filterY = OneEuroFilter1D(minCutoff: minCutoff, beta: beta, dCutoff: dCutoff)
    }

    public func reset() {
        filterX.reset()
        filterY.reset()
    }

    public func filter(point: CGPoint, timestamp: TimeInterval) -> CGPoint {
        CGPoint(
            x: filterX.filter(value: point.x, timestamp: timestamp),
            y: filterY.filter(value: point.y, timestamp: timestamp)
        )
    }
}
