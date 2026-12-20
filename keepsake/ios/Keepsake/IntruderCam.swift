import AVFoundation
import UIKit

/// Silently takes one photo with the front camera (used after a wrong vault password).
/// iOS still shows its green camera-in-use dot; apps can't hide that.
final class IntruderCam: NSObject, AVCapturePhotoCaptureDelegate {
    private let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private var continuation: CheckedContinuation<Data?, Never>?
    private static var current: IntruderCam?

    static var authorized: Bool { AVCaptureDevice.authorizationStatus(for: .video) == .authorized }

    static func requestAccess() async -> Bool {
        if authorized { return true }
        return await AVCaptureDevice.requestAccess(for: .video)
    }

    static func snap() async -> Data? {
        guard authorized else { return nil }
        let cam = IntruderCam()
        current = cam
        defer { current = nil }
        return await cam.capture()
    }

    private func capture() async -> Data? {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
              let input = try? AVCaptureDeviceInput(device: device) else { return nil }
        session.beginConfiguration()
        session.sessionPreset = .photo
        guard session.canAddInput(input), session.canAddOutput(output) else { return nil }
        session.addInput(input)
        session.addOutput(output)
        session.commitConfiguration()

        let s = session
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .userInitiated).async { s.startRunning(); c.resume() }
        }
        // Give auto-exposure a moment so the photo isn't black.
        try? await Task.sleep(nanoseconds: 700_000_000)

        let data: Data? = await withCheckedContinuation { c in
            continuation = c
            output.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
        }
        DispatchQueue.global(qos: .utility).async { s.stopRunning() }
        return data
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        var data = photo.fileDataRepresentation()
        if let d = data, let img = UIImage(data: d) { data = img.jpegData(compressionQuality: 0.85) }
        continuation?.resume(returning: data)
        continuation = nil
    }
}
