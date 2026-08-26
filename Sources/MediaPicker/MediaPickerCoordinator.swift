//
//  MediaPickerCoordinator.swift
//  ReusableMediaPicker
//
//  UIKit <-> SwiftUI bridging only. Each representable wraps exactly one UIKit view
//  controller and forwards its delegate callbacks through a plain closure. No media
//  processing or app state lives here — see MediaPickerUtilities / MediaPickerViewModel.
//

import SwiftUI
import PhotosUI
import UIKit
import UniformTypeIdentifiers

// MARK: - PHPickerViewController (image or video selection)

/// Wraps `PHPickerViewController`. Used for both image and video selection — PHPicker runs
/// out-of-process and requires no photo-library permission or Info.plist entry.
struct PHPickerRepresentable: UIViewControllerRepresentable {
    let filter: PHPickerFilter
    /// Forwarded to `PHPickerConfiguration.selectionLimit` as-is: `1` for single selection,
    /// `0` for unlimited, or any other count as a cap.
    let selectionLimit: Int
    /// An empty array means the user picked nothing (cancelled).
    let onCompletion: ([PHPickerResult]) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration(photoLibrary: .shared())
        configuration.filter = filter
        configuration.selectionLimit = selectionLimit
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onCompletion: onCompletion)
    }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        private let onCompletion: ([PHPickerResult]) -> Void

        init(onCompletion: @escaping ([PHPickerResult]) -> Void) {
            self.onCompletion = onCompletion
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            onCompletion(results)
        }
    }
}

// MARK: - UIImagePickerController (native single-image cropping)

/// Wraps `UIImagePickerController` with `allowsEditing = true` — the only Apple-native way to
/// get a crop UI for a picked photo. `PHPickerViewController` has no crop capability at all.
/// Unlike `PHPickerRepresentable`, this drives the *photo library* source type directly, which
/// means it requires `NSPhotoLibraryUsageDescription` (see README's Permissions section).
/// Used only when `MediaPickerConfiguration.allowsImageCropping` is `true`.
struct CroppingImagePickerRepresentable: UIViewControllerRepresentable {
    /// `nil` means the user cancelled without picking/cropping anything.
    let onCompletion: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .photoLibrary
        picker.mediaTypes = [UTType.image.identifier]
        picker.allowsEditing = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onCompletion: onCompletion)
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let onCompletion: (UIImage?) -> Void

        init(onCompletion: @escaping (UIImage?) -> Void) {
            self.onCompletion = onCompletion
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            // .editedImage is the cropped result; fall back to .originalImage defensively —
            // it should always be present alongside .editedImage when allowsEditing is true.
            let image = (info[.editedImage] as? UIImage) ?? (info[.originalImage] as? UIImage)
            onCompletion(image)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onCompletion(nil)
        }
    }
}

// MARK: - UIVideoEditorController (native video trimming)

/// Wraps `UIVideoEditorController`, the native Apple UI for trimming an existing local video
/// file. This is a distinct class from `PHPickerViewController` and `UIImagePickerController` —
/// PHPicker has no built-in trim UI, so this is the correct native API for that capability.
/// Caller must verify `UIVideoEditorController.canEditVideo(atPath:)` before presenting.
struct VideoEditorRepresentable: UIViewControllerRepresentable {
    let videoPath: String
    let maximumDuration: TimeInterval
    let quality: UIImagePickerController.QualityType
    let onCompletion: (Result<String, MediaPickerError>) -> Void

    func makeUIViewController(context: Context) -> UIVideoEditorController {
        let editor = UIVideoEditorController()
        editor.videoPath = videoPath
        if maximumDuration > 0 {
            editor.videoMaximumDuration = maximumDuration
        }
        editor.videoQuality = quality
        editor.delegate = context.coordinator
        return editor
    }

    func updateUIViewController(_ uiViewController: UIVideoEditorController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onCompletion: onCompletion)
    }

    final class Coordinator: NSObject, UIVideoEditorControllerDelegate, UINavigationControllerDelegate {
        private let onCompletion: (Result<String, MediaPickerError>) -> Void

        init(onCompletion: @escaping (Result<String, MediaPickerError>) -> Void) {
            self.onCompletion = onCompletion
        }

        func videoEditorController(_ editor: UIVideoEditorController, didSaveEditedVideoToPath editedVideoPath: String) {
            onCompletion(.success(editedVideoPath))
        }

        func videoEditorControllerDidCancel(_ editor: UIVideoEditorController) {
            onCompletion(.failure(.cancelled))
        }

        func videoEditorController(_ editor: UIVideoEditorController, didFailWithError error: Error) {
            onCompletion(.failure(.trimmingFailed(underlying: error.localizedDescription)))
        }
    }
}
