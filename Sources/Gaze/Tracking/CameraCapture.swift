import AVFoundation
import CoreVideo
import Foundation

enum CameraAuthState: String {
    case authorized = "Authorized"
    case notDetermined = "Not Requested"
    case denied = "Denied"
    case restricted = "Restricted"
}

/// Captures 720p @ ~30fps video frames from the built-in FaceTime HD camera on a dedicated serial queue.
final class CameraCapture: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let session = AVCaptureSession()
    private let captureQueue = DispatchQueue(label: "com.squaredorito.gaze.camera", qos: .userInteractive)
    private var isConfigured = false
    private var frameHandler: ((CVPixelBuffer, TimeInterval) -> Void)?

    static var authorizationState: CameraAuthState {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return .authorized
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        case .restricted: return .restricted
        @unknown default: return .denied
        }
    }

    static func requestAccessIfNeeded(completion: @escaping (Bool) -> Void) {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        switch status {
        case .authorized:
            completion(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async {
                    completion(granted)
                }
            }
        case .denied, .restricted:
            completion(false)
        @unknown default:
            completion(false)
        }
    }

    func start(onFrame: @escaping (CVPixelBuffer, TimeInterval) -> Void, onError: @escaping (String) -> Void) {
        self.frameHandler = onFrame
        captureQueue.async { [weak self] in
            guard let self else { return }
            if !self.isConfigured {
                do {
                    try self.configureSession()
                    self.isConfigured = true
                } catch {
                    DispatchQueue.main.async {
                        onError(error.localizedDescription)
                    }
                    return
                }
            }
            if !self.session.isRunning {
                self.session.startRunning()
            }
        }
    }

    func stop() {
        captureQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }

    private func configureSession() throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }

        if session.canSetSessionPreset(.hd1280x720) {
            session.sessionPreset = .hd1280x720
        } else {
            session.sessionPreset = .medium
        }

        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external],
            mediaType: .video,
            position: .unspecified
        )
        guard let device = discovery.devices.first ?? AVCaptureDevice.default(for: .video) else {
            throw NSError(
                domain: "Gaze.Camera",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "No webcam device found."]
            )
        }

        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else {
            throw NSError(
                domain: "Gaze.Camera",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Unable to attach camera input."]
            )
        }
        session.addInput(input)

        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        output.setSampleBufferDelegate(self, queue: captureQueue)

        guard session.canAddOutput(output) else {
            throw NSError(
                domain: "Gaze.Camera",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: "Unable to attach video frame output."]
            )
        }
        session.addOutput(output)
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let timestamp = ProcessInfo.processInfo.systemUptime
        frameHandler?(pixelBuffer, timestamp)
    }
}
