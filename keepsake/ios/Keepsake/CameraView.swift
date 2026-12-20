import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum CameraResult {
    case photo(Data)
    case video(URL)
    case cancelled
}

struct CameraView: UIViewControllerRepresentable {
    let onFinish: (CameraResult) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = .camera
        p.mediaTypes = [UTType.image.identifier, UTType.movie.identifier]
        p.videoQuality = .typeHigh
        p.delegate = context.coordinator
        return p
    }

    func updateUIViewController(_ vc: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onFinish: (CameraResult) -> Void
        init(onFinish: @escaping (CameraResult) -> Void) { self.onFinish = onFinish }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let url = info[.mediaURL] as? URL {
                let dst = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
                try? FileManager.default.copyItem(at: url, to: dst)
                onFinish(.video(dst))
            } else if let img = info[.originalImage] as? UIImage, let data = img.jpegData(compressionQuality: 0.92) {
                onFinish(.photo(data))
            } else {
                onFinish(.cancelled)
            }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onFinish(.cancelled) }
    }
}
