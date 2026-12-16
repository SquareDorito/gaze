import CoreGraphics
import Foundation

/// Normalized eye-iris and head-pose features extracted from a single camera frame.
public struct GazeFeatureVector: Codable, Equatable, Sendable {
    /// Horizontal iris offset inside left eye bounding box, roughly [-0.5, 0.5], mirrored so +X = looking right.
    public let leftIrisX: Double
    /// Vertical iris offset inside left eye bounding box, roughly [-0.5, 0.5], +Y = looking down (screen coordinates).
    public let leftIrisY: Double
    /// Horizontal iris offset inside right eye bounding box, +X = looking right.
    public let rightIrisX: Double
    /// Vertical iris offset inside right eye bounding box, +Y = looking down.
    public let rightIrisY: Double
    /// Head yaw in radians (positive = turned right on screen).
    public let yaw: Double
    /// Head pitch in radians (positive = pitched down on screen).
    public let pitch: Double
    /// Head roll in radians.
    public let roll: Double
    /// Normalized face center in camera image [0, 1].
    public let faceCenterX: Double
    public let faceCenterY: Double
    /// Timestamp in seconds (monotonic).
    public let timestamp: TimeInterval

    public init(
        leftIrisX: Double,
        leftIrisY: Double,
        rightIrisX: Double,
        rightIrisY: Double,
        yaw: Double,
        pitch: Double,
        roll: Double = 0,
        faceCenterX: Double = 0.5,
        faceCenterY: Double = 0.5,
        timestamp: TimeInterval = 0
    ) {
        self.leftIrisX = leftIrisX
        self.leftIrisY = leftIrisY
        self.rightIrisX = rightIrisX
        self.rightIrisY = rightIrisY
        self.yaw = yaw
        self.pitch = pitch
        self.roll = roll
        self.faceCenterX = faceCenterX
        self.faceCenterY = faceCenterY
        self.timestamp = timestamp
    }

    /// Average binocular iris offset.
    public var meanIrisX: Double { (leftIrisX + rightIrisX) * 0.5 }
    public var meanIrisY: Double { (leftIrisY + rightIrisY) * 0.5 }

    /// Basis vector used for ridge regression: [1, meanIrisX, meanIrisY, yaw, pitch, faceCenterX, faceCenterY].
    public var regressionBasis: [Double] {
        [
            1.0,
            meanIrisX,
            meanIrisY,
            yaw,
            pitch,
            faceCenterX,
            faceCenterY
        ]
    }
}

/// Coarse screen zone grid (e.g., 3 columns × 2 rows) used for haptic region-crossing ticks in M1.
public struct ScreenZone: Equatable, Hashable, Sendable {
    public let col: Int
    public let row: Int
    public let columns: Int
    public let rows: Int

    public init(col: Int, row: Int, columns: Int = 3, rows: Int = 2) {
        self.col = col
        self.row = row
        self.columns = columns
        self.rows = rows
    }

    public var label: String {
        let rowName = row == 0 ? "Top" : (row == rows - 1 ? "Bottom" : "Mid")
        let colName = col == 0 ? "Left" : (col == columns - 1 ? "Right" : "Center")
        return "\(rowName)-\(colName)"
    }

    /// Maps a normalized screen point in [0, 1] × [0, 1] (top-left origin) to a zone.
    public static func from(normalizedPoint: CGPoint, columns: Int = 3, rows: Int = 2) -> ScreenZone {
        let clampedX = min(max(normalizedPoint.x, 0.0), 0.9999)
        let clampedY = min(max(normalizedPoint.y, 0.0), 0.9999)
        let c = Int(clampedX * Double(columns))
        let r = Int(clampedY * Double(rows))
        return ScreenZone(col: c, row: r, columns: columns, rows: rows)
    }
}
