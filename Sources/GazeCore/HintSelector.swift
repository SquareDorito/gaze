import CoreGraphics
import Foundation

public enum HintTargetSource: String, Codable, Sendable {
    case accessibility
    case chromeDOM
}

/// A clickable UI element discovered via AXUIElement or Chrome DOM bridge.
public struct HintTarget: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let role: String
    /// Bounding box in global top-left screen coordinates (matching CGEvent / AXUIElement).
    public let frame: CGRect
    public let source: HintTargetSource

    public init(id: String, title: String, role: String, frame: CGRect, source: HintTargetSource) {
        self.id = id
        self.title = title
        self.role = role
        self.frame = frame
        self.source = source
    }

    public var center: CGPoint {
        CGPoint(x: frame.midX, y: frame.midY)
    }
}

/// A hint target paired with its 1-letter home-row shortcut badge.
public struct AssignedHint: Identifiable, Equatable, Sendable {
    public let id: String
    public let key: String
    public let target: HintTarget
    public let distanceToGaze: CGFloat

    public init(key: String, target: HintTarget, distanceToGaze: CGFloat) {
        self.id = target.id
        self.key = key
        self.target = target
        self.distanceToGaze = distanceToGaze
    }
}

/// Filters candidate targets strictly to the gaze spotlight cone, deduplicates near-identical frames,
/// ranks by proximity to gaze center, and assigns 1-letter home-row labels.
public enum HintSelector {
    public static let defaultHomeRowKeys: [String] = ["f", "d", "s", "j", "k", "a"]

    public static func selectHints(
        from candidates: [HintTarget],
        gazePoint: CGPoint,
        radius: CGFloat = 220,
        maxHints: Int = 6,
        keys: [String] = defaultHomeRowKeys
    ) -> [AssignedHint] {
        // Compute distance from gazePoint to each candidate's clamped nearest point on its frame
        // (so wide buttons/links whose edge is inside the gaze cone are included fairly).
        struct Scored {
            let target: HintTarget
            let edgeDistance: CGFloat
            let centerDistance: CGFloat
        }

        let scored: [Scored] = candidates.compactMap { target in
            guard target.frame.width >= 6, target.frame.height >= 6 else { return nil }
            let clampedX = min(max(gazePoint.x, target.frame.minX), target.frame.maxX)
            let clampedY = min(max(gazePoint.y, target.frame.minY), target.frame.maxY)
            let edgeDist = hypot(gazePoint.x - clampedX, gazePoint.y - clampedY)
            guard edgeDist <= radius else { return nil }

            let centerDist = hypot(gazePoint.x - target.center.x, gazePoint.y - target.center.y)
            return Scored(target: target, edgeDistance: edgeDist, centerDistance: centerDist)
        }
        .sorted { lhs, rhs in
            if abs(lhs.centerDistance - rhs.centerDistance) > 4 {
                return lhs.centerDistance < rhs.centerDistance
            }
            return lhs.edgeDistance < rhs.edgeDistance
        }

        // Deduplicate nearly identical overlapping frames (within 14pt center proximity)
        var deduped: [Scored] = []
        for item in scored {
            let overlaps = deduped.contains { existing in
                hypot(existing.target.center.x - item.target.center.x,
                      existing.target.center.y - item.target.center.y) < 14
            }
            if !overlaps {
                deduped.append(item)
            }
            if deduped.count >= min(maxHints, keys.count) {
                break
            }
        }

        return zip(keys, deduped).map { key, item in
            AssignedHint(key: key, target: item.target, distanceToGaze: item.centerDistance)
        }
    }
}
