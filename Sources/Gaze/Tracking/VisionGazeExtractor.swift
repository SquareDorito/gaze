import CoreGraphics
import CoreVideo
import Foundation
import GazeCore
import Vision

struct VisionGazeFrame {
    let features: GazeFeatureVector?
    let inferenceMs: Double
    let fps: Double
}

/// Runs Apple Vision `VNDetectFaceLandmarksRequest` (Rev 3, 65-point constellation with pupils)
/// to extract normalized iris offsets + head yaw/pitch/roll on the Apple Silicon Neural Engine.
final class VisionGazeExtractor {
    private let sequenceHandler = VNSequenceRequestHandler()
    private var frameTimestamps: [TimeInterval] = []
    private var lastValidLeftIris: CGPoint = .zero
    private var lastValidRightIris: CGPoint = .zero

    func process(pixelBuffer: CVPixelBuffer, timestamp: TimeInterval) -> VisionGazeFrame {
        let start = CFAbsoluteTimeGetCurrent()

        let request = VNDetectFaceLandmarksRequest()
        request.revision = VNDetectFaceLandmarksRequestRevision3
        request.constellation = .constellation65Points

        var extracted: GazeFeatureVector?
        do {
            try sequenceHandler.perform([request], on: pixelBuffer, orientation: .up)
            if let faces = request.results, !faces.isEmpty {
                // Pick the largest / closest face in frame
                if let primaryFace = faces.max(by: {
                    ($0.boundingBox.width * $0.boundingBox.height) < ($1.boundingBox.width * $1.boundingBox.height)
                }) {
                    extracted = extractFeatures(from: primaryFace, timestamp: timestamp)
                }
            }
        } catch {
            extracted = nil
        }

        let inferenceMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        let fps = updateFPS(now: timestamp)
        return VisionGazeFrame(features: extracted, inferenceMs: inferenceMs, fps: fps)
    }

    private func extractFeatures(from face: VNFaceObservation, timestamp: TimeInterval) -> GazeFeatureVector? {
        guard let landmarks = face.landmarks else { return nil }

        let leftOffset = normalizedIrisOffset(
            eye: landmarks.leftEye,
            pupil: landmarks.leftPupil,
            fallback: lastValidLeftIris
        )
        let rightOffset = normalizedIrisOffset(
            eye: landmarks.rightEye,
            pupil: landmarks.rightPupil,
            fallback: lastValidRightIris
        )
        lastValidLeftIris = leftOffset
        lastValidRightIris = rightOffset

        // Vision yaw: positive turns user's nose toward image right; because front webcam is mirrored
        // relative to screen coordinates, negate X & yaw so looking right on screen yields +X.
        let rawYaw = face.yaw?.doubleValue ?? 0.0
        let rawPitch = face.pitch?.doubleValue ?? 0.0
        let rawRoll = face.roll?.doubleValue ?? 0.0

        let mirroredFaceX = 1.0 - Double(face.boundingBox.midX)
        let screenFaceY = 1.0 - Double(face.boundingBox.midY)

        return GazeFeatureVector(
            leftIrisX: -leftOffset.x,
            leftIrisY: -leftOffset.y,
            rightIrisX: -rightOffset.x,
            rightIrisY: -rightOffset.y,
            yaw: -rawYaw,
            pitch: rawPitch,
            roll: rawRoll,
            faceCenterX: mirroredFaceX,
            faceCenterY: screenFaceY,
            timestamp: timestamp
        )
    }

    /// Computes pupil center relative to eye contour bounding box, normalized to [-0.5, 0.5].
    /// Holds the previous offset during blinks (very low eye aspect ratio) to prevent sudden downward spikes.
    private func normalizedIrisOffset(
        eye: VNFaceLandmarkRegion2D?,
        pupil: VNFaceLandmarkRegion2D?,
        fallback: CGPoint
    ) -> CGPoint {
        guard let eye, let pupil, eye.pointCount >= 4, pupil.pointCount >= 1 else {
            return fallback
        }
        let eyePts = eye.normalizedPoints
        let pupilPts = pupil.normalizedPoints

        var minX = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude

        for pt in eyePts {
            minX = min(minX, pt.x)
            maxX = max(maxX, pt.x)
            minY = min(minY, pt.y)
            maxY = max(maxY, pt.y)
        }

        let width = max(maxX - minX, 1e-4)
        let height = max(maxY - minY, 1e-4)

        // Blink / squint guard: if eyelids are mostly closed, keep prior steady iris reading
        if (height / width) < 0.14 {
            return fallback
        }

        var sumX: CGFloat = 0
        var sumY: CGFloat = 0
        for pt in pupilPts {
            sumX += pt.x
            sumY += pt.y
        }
        let pupilX = sumX / CGFloat(pupilPts.count)
        let pupilY = sumY / CGFloat(pupilPts.count)

        let normX = min(max(((pupilX - minX) / width) - 0.5, -0.45), 0.45)
        let normY = min(max(((pupilY - minY) / height) - 0.5, -0.45), 0.45)
        return CGPoint(x: normX, y: normY)
    }

    private func updateFPS(now: TimeInterval) -> Double {
        frameTimestamps.append(now)
        let windowStart = now - 1.0
        frameTimestamps.removeAll { $0 < windowStart }
        return Double(frameTimestamps.count)
    }
}
