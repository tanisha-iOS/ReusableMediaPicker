//
//  MediaPickerUtilities.swift
//  ReusableMediaPicker
//
//  Stateless media processing: image downsampling/compression, video duration/trim/export,
//  and temporary-file management. No UIKit delegate or SwiftUI state lives here.
//

import Foundation
import UIKit
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

enum MediaPickerUtilities {

    // MARK: - Image

    /// Loads the item provider's raw image data, downsamples it with ImageIO (never
    /// materializing a full-resolution `UIImage` for large photos), and compresses it to JPEG.
    static func processImage(
        from itemProvider: NSItemProvider,
        configuration: MediaPickerConfiguration
    ) async throws -> (image: UIImage, data: Data) {
        guard itemProvider.hasItemConformingToTypeIdentifier(UTType.image.identifier) else {
            throw MediaPickerError.unsupportedMediaType
        }

        let rawData = try await loadDataRepresentation(
            from: itemProvider,
            typeIdentifier: UTType.image.identifier
        )
        let image = try downsample(
            data: rawData,
            maxDimensionPixels: configuration.maximumImageDimension
        )
        guard let jpegData = image.jpegData(compressionQuality: configuration.imageCompressionQuality) else {
            throw MediaPickerError.compressionFailed(underlying: "Unable to produce a JPEG representation.")
        }
        return (image, jpegData)
    }

    /// Finishes processing an already-cropped `UIImage` from `CroppingImagePickerRepresentable`.
    /// Unlike `processImage`, there's no encoded `Data` to downsample from with ImageIO — the
    /// crop UI already handed back a decoded bitmap — so this resizes via `UIGraphicsImageRenderer`
    /// (never upscaling) before compressing, keeping the same size/quality guarantees.
    static func processCroppedImage(
        _ image: UIImage,
        configuration: MediaPickerConfiguration
    ) async throws -> (image: UIImage, data: Data) {
        let resized = resize(image: image, maxDimensionPixels: configuration.maximumImageDimension)
        guard let jpegData = resized.jpegData(compressionQuality: configuration.imageCompressionQuality) else {
            throw MediaPickerError.compressionFailed(underlying: "Unable to produce a JPEG representation.")
        }
        return (resized, jpegData)
    }

    private static func resize(image: UIImage, maxDimensionPixels: CGFloat?) -> UIImage {
        guard let maxDimensionPixels else { return image }
        let pixelWidth = image.size.width * image.scale
        let pixelHeight = image.size.height * image.scale
        let largestSide = max(pixelWidth, pixelHeight)
        guard largestSide > maxDimensionPixels else { return image }

        let scaleFactor = maxDimensionPixels / largestSide
        let targetSize = CGSize(width: image.size.width * scaleFactor, height: image.size.height * scaleFactor)
        let renderer = UIGraphicsImageRenderer(size: targetSize)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    private static func loadDataRepresentation(
        from itemProvider: NSItemProvider,
        typeIdentifier: String
    ) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            itemProvider.loadDataRepresentation(forTypeIdentifier: typeIdentifier) { data, error in
                if let error {
                    continuation.resume(throwing: MediaPickerError.imageLoadFailed(underlying: error.localizedDescription))
                    return
                }
                guard let data else {
                    continuation.resume(throwing: MediaPickerError.imageLoadFailed(underlying: "No image data was returned."))
                    return
                }
                continuation.resume(returning: data)
            }
        }
    }

    /// Downsamples image `data` using ImageIO thumbnail generation. This decodes directly to
    /// the target size, so a 48MP photo never exists as a full-resolution bitmap in memory.
    /// `CGImageSourceCreateThumbnailWithTransform` bakes in EXIF orientation, so the result is
    /// already orientation-correct.
    private static func downsample(data: Data, maxDimensionPixels: CGFloat?) throws -> UIImage {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else {
            throw MediaPickerError.imageLoadFailed(underlying: "Unable to create an image source from the selected item.")
        }

        guard let maxDimensionPixels else {
            guard let cgImage = CGImageSourceCreateImageAtIndex(source, 0, sourceOptions) else {
                throw MediaPickerError.imageLoadFailed(underlying: "Unable to decode the selected image.")
            }
            return UIImage(cgImage: cgImage)
        }

        let thumbnailOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimensionPixels
        ] as CFDictionary

        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions) else {
            throw MediaPickerError.imageLoadFailed(underlying: "Unable to downsample the selected image.")
        }
        return UIImage(cgImage: cgImage)
    }

    // MARK: - Video: load & inspect

    /// Copies the picked video out of the item provider's ephemeral file location into this
    /// app's own temporary directory. `loadFileRepresentation` deletes its file the moment the
    /// completion handler returns, so the copy must happen synchronously inside that closure.
    static func loadVideoFileURL(from itemProvider: NSItemProvider) async throws -> URL {
        let typeIdentifier = UTType.movie.identifier
        guard itemProvider.hasItemConformingToTypeIdentifier(typeIdentifier) else {
            throw MediaPickerError.unsupportedMediaType
        }
        return try await withCheckedThrowingContinuation { continuation in
            itemProvider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { url, error in
                if let error {
                    continuation.resume(throwing: MediaPickerError.videoLoadFailed(underlying: error.localizedDescription))
                    return
                }
                guard let url else {
                    continuation.resume(throwing: MediaPickerError.videoLoadFailed(underlying: "No file URL was returned."))
                    return
                }
                do {
                    let destination = try copyToTemporaryLocation(from: url)
                    continuation.resume(returning: destination)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    static func videoDuration(url: URL) async throws -> TimeInterval {
        let asset = AVURLAsset(url: url)
        do {
            let duration = try await asset.load(.duration)
            return CMTimeGetSeconds(duration)
        } catch {
            throw MediaPickerError.videoLoadFailed(underlying: error.localizedDescription)
        }
    }

    // MARK: - Video: trim fallback

    /// Programmatic trim used only when `UIVideoEditorController.canEditVideo(atPath:)` returns
    /// `false` for the source file (e.g. an unsupported container). Clips to `[0, maximumDuration]`
    /// via `AVAssetExportSession.timeRange` — no re-encode logic of our own, no full-file load.
    static func trimVideo(sourceURL: URL, toMaximumDuration maximumDuration: TimeInterval) async throws -> URL {
        let asset = AVURLAsset(url: sourceURL)
        let duration: CMTime
        do {
            duration = try await asset.load(.duration)
        } catch {
            throw MediaPickerError.trimmingFailed(underlying: error.localizedDescription)
        }

        let clampedSeconds = min(CMTimeGetSeconds(duration), maximumDuration)
        let timeRange = CMTimeRange(start: .zero, end: CMTime(seconds: clampedSeconds, preferredTimescale: 600))

        guard let exportSession = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw MediaPickerError.trimmingFailed(underlying: "Unable to create a trim session for this video.")
        }
        let destination = try temporaryFileURL(pathExtension: "mov")
        exportSession.outputURL = destination
        exportSession.outputFileType = .mov
        exportSession.timeRange = timeRange

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            exportSession.exportAsynchronously { continuation.resume() }
        }

        guard exportSession.status == .completed else {
            throw MediaPickerError.trimmingFailed(underlying: exportSession.error?.localizedDescription ?? "The trim export ended without completing.")
        }
        return destination
    }

    // MARK: - Video: compression

    /// Compresses `sourceURL` to `quality`'s preset via `AVAssetExportSession`, writing to a
    /// unique temporary file so the source (and any caller-held reference to it) is untouched.
    static func compressVideo(
        sourceURL: URL,
        quality: MediaVideoQuality,
        onProgress: (@Sendable (Float) -> Void)? = nil
    ) async throws -> URL {
        let asset = AVURLAsset(url: sourceURL)
        guard let exportSession = AVAssetExportSession(asset: asset, presetName: quality.exportPreset) else {
            throw MediaPickerError.exportFailed(underlying: "The \"\(quality.rawValue)\" preset isn't compatible with this video.")
        }

        let destination = try temporaryFileURL(pathExtension: "mp4")
        exportSession.outputURL = destination
        exportSession.outputFileType = exportSession.supportedFileTypes.contains(.mp4) ? .mp4 : .mov
        exportSession.shouldOptimizeForNetworkUse = true

        let progressTask: Task<Void, Never>? = onProgress.map { callback in
            Task {
                while !Task.isCancelled {
                    callback(exportSession.progress)
                    if exportSession.status != .waiting && exportSession.status != .exporting {
                        break
                    }
                    try? await Task.sleep(nanoseconds: 200_000_000)
                }
            }
        }
        defer { progressTask?.cancel() }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            exportSession.exportAsynchronously { continuation.resume() }
        }

        switch exportSession.status {
        case .completed:
            return destination
        case .cancelled:
            throw MediaPickerError.exportFailed(underlying: "The export was cancelled.")
        default:
            throw MediaPickerError.exportFailed(underlying: exportSession.error?.localizedDescription ?? "The export ended without completing.")
        }
    }

    // MARK: - Temporary files

    private static func copyToTemporaryLocation(from url: URL) throws -> URL {
        let destination = (try? temporaryFileURL(pathExtension: url.pathExtension.isEmpty ? "mov" : url.pathExtension))
            ?? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.copyItem(at: url, to: destination)
            return destination
        } catch {
            throw MediaPickerError.temporaryFileFailed(underlying: error.localizedDescription)
        }
    }

    private static func temporaryFileURL(pathExtension: String) throws -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(pathExtension)
    }

    static func fileSize(url: URL) throws -> Int {
        do {
            let values = try url.resourceValues(forKeys: [.fileSizeKey])
            return values.fileSize ?? 0
        } catch {
            throw MediaPickerError.temporaryFileFailed(underlying: error.localizedDescription)
        }
    }

    /// Best-effort cleanup. Intentionally silent: a leftover temp file is not worth surfacing
    /// as a user-facing error once the caller already has the final result.
    static func removeTemporaryFile(at url: URL) {
        try? FileManager.default.removeItem(at: url)
    }
}
