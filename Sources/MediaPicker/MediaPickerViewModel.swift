//
//  MediaPickerViewModel.swift
//  ReusableMediaPicker
//
//  Owns all picker state: which sheet is presented, processing/loading state, and the last
//  error. Orchestrates the image and video pipelines by calling into MediaPickerUtilities.
//  The SwiftUI view (MediaPickerView) only reads this state and forwards user taps.
//

import SwiftUI
import PhotosUI
import UIKit

@MainActor
final class MediaPickerViewModel: ObservableObject {

    enum ActiveSheet: Identifiable {
        case imagePicker
        case videoPicker
        case videoTrimmer(path: String)

        var id: String {
            switch self {
            case .imagePicker: return "imagePicker"
            case .videoPicker: return "videoPicker"
            case .videoTrimmer(let path): return "videoTrimmer-\(path)"
            }
        }
    }

    @Published private(set) var activeSheet: ActiveSheet?
    @Published private(set) var isProcessing = false
    @Published var errorMessage: String?

    let configuration: MediaPickerConfiguration
    private let onResult: (MediaPickerResult) -> Void
    private var pendingTrimContinuation: CheckedContinuation<URL, Error>?

    init(configuration: MediaPickerConfiguration, onResult: @escaping (MediaPickerResult) -> Void) {
        self.configuration = configuration
        self.onResult = onResult
    }

    // MARK: - User intent

    func selectImageTapped() {
        activeSheet = .imagePicker
    }

    func selectVideoTapped() {
        activeSheet = .videoPicker
    }

    // MARK: - PHPicker callbacks

    /// An empty `results` array means the image picker was dismissed with nothing selected.
    func handleImageSelection(_ results: [PHPickerResult]) {
        activeSheet = nil
        guard !results.isEmpty else {
            onResult(.cancelled)
            return
        }
        Task { await processImages(from: results.map(\.itemProvider)) }
    }

    /// An empty `results` array means the video picker was dismissed with nothing selected.
    /// Video selection is always single-item, so only the first result is used.
    func handleVideoSelection(_ results: [PHPickerResult]) {
        activeSheet = nil
        guard let result = results.first else {
            onResult(.cancelled)
            return
        }
        Task { await processVideoSelection(from: result.itemProvider) }
    }

    /// `nil` means the crop UI was dismissed without saving a crop.
    func handleCroppedImageSelection(_ image: UIImage?) {
        activeSheet = nil
        guard let image else {
            onResult(.cancelled)
            return
        }
        Task { await processCroppedImage(image) }
    }

    private func processCroppedImage(_ image: UIImage) async {
        isProcessing = true
        defer { isProcessing = false }
        do {
            let (finalImage, data) = try await MediaPickerUtilities.processCroppedImage(image, configuration: configuration)
            onResult(.image(MediaImageResult(image: finalImage, data: data, fileSizeBytes: data.count)))
        } catch let error as MediaPickerError {
            deliver(error)
        } catch {
            deliver(.imageLoadFailed(underlying: error.localizedDescription))
        }
    }

    /// Processes each item sequentially rather than concurrently — simpler and avoids any
    /// cross-task handling of `UIImage`/`NSItemProvider`, at the cost of some wall-clock time
    /// for large multi-selections. Stops and reports the first failure it hits.
    private func processImages(from itemProviders: [NSItemProvider]) async {
        isProcessing = true
        defer { isProcessing = false }

        var results: [MediaImageResult] = []
        for itemProvider in itemProviders {
            do {
                let (image, data) = try await MediaPickerUtilities.processImage(
                    from: itemProvider,
                    configuration: configuration
                )
                results.append(MediaImageResult(image: image, data: data, fileSizeBytes: data.count))
            } catch let error as MediaPickerError {
                deliver(error)
                return
            } catch {
                deliver(.imageLoadFailed(underlying: error.localizedDescription))
                return
            }
        }

        if configuration.maximumImageSelectionCount > 1 {
            onResult(.images(results))
        } else if let first = results.first {
            onResult(.image(first))
        } else {
            onResult(.cancelled)
        }
    }

    private func processVideoSelection(from itemProvider: NSItemProvider) async {
        isProcessing = true
        defer { isProcessing = false }
        do {
            let result = try await processVideo(from: itemProvider)
            onResult(.video(result))
        } catch let error as MediaPickerError {
            deliver(error)
        } catch {
            deliver(.videoLoadFailed(underlying: error.localizedDescription))
        }
    }

    private func deliver(_ error: MediaPickerError) {
        if case .cancelled = error {
            onResult(.cancelled)
            return
        }
        errorMessage = error.errorDescription
        onResult(.failure(error))
    }

    // MARK: - Video pipeline

    private func processVideo(from itemProvider: NSItemProvider) async throws -> MediaVideoResult {
        let sourceURL = try await MediaPickerUtilities.loadVideoFileURL(from: itemProvider)

        // Source-length gate runs first and regardless of trimming — it answers "is this video
        // even eligible to pick," independent of "how much of it can be kept" (maximumVideoDuration).
        if let maximumSourceDuration = configuration.maximumSourceVideoDuration {
            let sourceDuration = try await MediaPickerUtilities.videoDuration(url: sourceURL)
            guard sourceDuration <= maximumSourceDuration else {
                MediaPickerUtilities.removeTemporaryFile(at: sourceURL)
                throw MediaPickerError.invalidVideoDuration(actual: sourceDuration, maximum: maximumSourceDuration)
            }
        }

        var workingURL = sourceURL
        var wasTrimmed = false

        if configuration.allowsVideoTrimming {
            // Trimming is on: always route through the native trim UI so the user can pick the
            // exact in/out points, regardless of whether the source is already short enough.
            let trimResult = try await trim(sourceURL: sourceURL, maximumDuration: configuration.maximumVideoDuration)
            workingURL = trimResult.url
            wasTrimmed = trimResult.wasTrimmed
        } else if let maximumDuration = configuration.maximumVideoDuration {
            // Trimming is off: fall back to reject-if-too-long, validated before any compression work.
            let sourceDuration = try await MediaPickerUtilities.videoDuration(url: sourceURL)
            guard sourceDuration <= maximumDuration else {
                MediaPickerUtilities.removeTemporaryFile(at: sourceURL)
                throw MediaPickerError.invalidVideoDuration(actual: sourceDuration, maximum: maximumDuration)
            }
        }

        let exportedURL: URL
        do {
            exportedURL = try await MediaPickerUtilities.compressVideo(
                sourceURL: workingURL,
                quality: configuration.videoQuality
            )
        } catch {
            MediaPickerUtilities.removeTemporaryFile(at: sourceURL)
            if wasTrimmed { MediaPickerUtilities.removeTemporaryFile(at: workingURL) }
            throw error
        }

        MediaPickerUtilities.removeTemporaryFile(at: sourceURL)
        if wasTrimmed { MediaPickerUtilities.removeTemporaryFile(at: workingURL) }

        let finalDuration = try await MediaPickerUtilities.videoDuration(url: exportedURL)
        let finalSize = try MediaPickerUtilities.fileSize(url: exportedURL)
        return MediaVideoResult(url: exportedURL, duration: finalDuration, fileSizeBytes: finalSize, wasTrimmed: wasTrimmed)
    }

    /// Prefers the native `UIVideoEditorController` trim UI, letting the user drag in/out
    /// handles to any range up to `maximumDuration`. Falls back to a programmatic
    /// `AVAssetExportSession` head-clip only if the source file's container isn't editable
    /// natively — and only if there's a `maximumDuration` to clip to; otherwise the source
    /// passes through untouched.
    private func trim(sourceURL: URL, maximumDuration: TimeInterval?) async throws -> (url: URL, wasTrimmed: Bool) {
        guard UIVideoEditorController.canEditVideo(atPath: sourceURL.path) else {
            guard let maximumDuration else { return (sourceURL, false) }
            let trimmedURL = try await MediaPickerUtilities.trimVideo(sourceURL: sourceURL, toMaximumDuration: maximumDuration)
            return (trimmedURL, true)
        }
        let trimmedURL: URL = try await withCheckedThrowingContinuation { continuation in
            self.pendingTrimContinuation = continuation
            self.activeSheet = .videoTrimmer(path: sourceURL.path)
        }
        return (trimmedURL, true)
    }

    // MARK: - UIVideoEditorController callback

    func handleTrimResult(_ result: Result<String, MediaPickerError>) {
        activeSheet = nil
        guard let continuation = pendingTrimContinuation else { return }
        pendingTrimContinuation = nil
        switch result {
        case .success(let path):
            continuation.resume(returning: URL(fileURLWithPath: path))
        case .failure(let error):
            continuation.resume(throwing: error)
        }
    }

    // MARK: - Derived UI state

    var isActionSheetRequired: Bool {
        configuration.allowsImage && configuration.allowsVideo
    }

    /// Cropping only makes sense for a single image, so it's ignored once multi-select is on.
    var usesCroppingImagePicker: Bool {
        configuration.allowsImageCropping && configuration.maximumImageSelectionCount <= 1
    }

    var errorBinding: Binding<Bool> {
        Binding(
            get: { self.errorMessage != nil },
            set: { isPresented in if !isPresented { self.errorMessage = nil } }
        )
    }
}
