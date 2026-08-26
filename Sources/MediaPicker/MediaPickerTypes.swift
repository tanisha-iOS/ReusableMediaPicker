//
//  MediaPickerTypes.swift
//  ReusableMediaPicker
//
//  Public configuration, result, and error types for the reusable media picker.
//  This file has no dependency on any application-specific model.
//

import Foundation
import AVFoundation
import UIKit

// MARK: - Configuration

/// Configuration for `MediaPickerView`. Every property has a sensible default so the
/// simplest integration is `MediaPickerView { result in ... }`.
public struct MediaPickerConfiguration: Sendable {

    /// Whether the "Select Image" action is offered.
    public var allowsImage: Bool
    /// Whether the "Select Video" action is offered.
    public var allowsVideo: Bool

    /// JPEG compression quality applied to each returned image (0...1).
    public var imageCompressionQuality: CGFloat
    /// Largest pixel dimension (width or height) each returned image is downsampled to.
    /// `nil` disables downsampling and returns the source resolution.
    public var maximumImageDimension: CGFloat?
    /// Maximum number of images a single "Select Image" flow returns. `1` (the default)
    /// keeps single-image selection and delivers `.image(_:)`. Any value greater than `1`
    /// enables multi-selection up to that count and delivers `.images(_:)` instead — even
    /// if the user ends up picking only one. Pass `0` for an unlimited count, matching
    /// `PHPickerConfiguration.selectionLimit`'s own meaning for `0`.
    public var maximumImageSelectionCount: Int
    /// When `true`, single-image selection (`maximumImageSelectionCount <= 1`) is presented
    /// with Apple's native crop UI instead of `PHPickerViewController`. This is a deliberate
    /// trade-off: `PHPickerViewController` has no crop capability at all, so cropping requires
    /// dropping down to `UIImagePickerController` with `allowsEditing = true` — the same
    /// "Move and Scale" editor used by the system Camera/Photos picker. Unlike `PHPicker`,
    /// this **does require `NSPhotoLibraryUsageDescription`** in Info.plist (see README).
    /// Ignored when `maximumImageSelectionCount > 1` — cropping only makes sense per-image.
    public var allowsImageCropping: Bool

    /// AVFoundation export preset used to compress the final video. Prefer a `.resolutionWxH`
    /// case for a *guaranteed* size reduction on typical phone footage — see `MediaVideoQuality`.
    public var videoQuality: MediaVideoQuality
    /// Rejects a selected video outright — before any trim UI or compression work begins — if
    /// its **source** duration exceeds this. `nil` means no bound on how long the original
    /// video may be. Independent of `maximumVideoDuration`, which instead caps the *trimmed
    /// result*: this only gates which videos may be picked at all, regardless of trimming.
    public var maximumSourceVideoDuration: TimeInterval?
    /// Caps how long a trimmed selection (or, with trimming off, the source video) may be.
    /// `nil` means no cap.
    public var maximumVideoDuration: TimeInterval?
    /// When `true` (the default), every selected video is routed through the native trim UI
    /// so the user can pick exact in/out points, up to `maximumVideoDuration`. When `false`,
    /// the source video passes through as-is, subject to `maximumVideoDuration` validation
    /// (an over-long video is rejected with `MediaPickerError.invalidVideoDuration`).
    public var allowsVideoTrimming: Bool

    /// How the picker/trim/editor UI is presented.
    public var presentationStyle: MediaPickerPresentationStyle

    /// Title of the `confirmationDialog` shown when both image and video are allowed.
    public var actionSheetTitle: String
    /// Optional subtitle shown under `actionSheetTitle`.
    public var actionSheetMessage: String?

    public init(
        allowsImage: Bool = true,
        allowsVideo: Bool = true,
        imageCompressionQuality: CGFloat = 0.8,
        maximumImageDimension: CGFloat? = 2048,
        maximumImageSelectionCount: Int = 1,
        allowsImageCropping: Bool = false,
        videoQuality: MediaVideoQuality = .resolution1280x720,
        maximumSourceVideoDuration: TimeInterval? = nil,
        maximumVideoDuration: TimeInterval? = 60,
        allowsVideoTrimming: Bool = true,
        presentationStyle: MediaPickerPresentationStyle = .sheet,
        actionSheetTitle: String = "Select Media",
        actionSheetMessage: String? = nil
    ) {
        self.allowsImage = allowsImage
        self.allowsVideo = allowsVideo
        self.imageCompressionQuality = imageCompressionQuality
        self.maximumImageDimension = maximumImageDimension
        self.maximumImageSelectionCount = maximumImageSelectionCount
        self.allowsImageCropping = allowsImageCropping
        self.videoQuality = videoQuality
        self.maximumSourceVideoDuration = maximumSourceVideoDuration
        self.maximumVideoDuration = maximumVideoDuration
        self.allowsVideoTrimming = allowsVideoTrimming
        self.presentationStyle = presentationStyle
        self.actionSheetTitle = actionSheetTitle
        self.actionSheetMessage = actionSheetMessage
    }

    /// Default configuration: both media types enabled, 2048px images, medium-quality video
    /// capped at 60 seconds with trimming enabled.
    public static let `default` = MediaPickerConfiguration()
}

/// Presentation mechanism used for the underlying picker/trim UI.
public enum MediaPickerPresentationStyle: Sendable {
    case sheet
    case fullScreenCover
}

/// Video compression target. Cases map 1:1 to `AVAssetExportSession` presets so behavior
/// is exactly what the underlying framework documents — no custom bitrate math involved.
///
/// These fall into two families that behave very differently on typical phone footage:
///
/// - **`.resolutionWxH` cases cap the output resolution** and reliably shrink a 1080p/4K
///   source, because downscaling pixels is what actually reduces bitrate. Prefer these when
///   the goal is "make the file smaller."
/// - **`.lowQuality` / `.mediumQuality` / `.highestQuality` target a quality tier, not a
///   size**, and *keep the source resolution*. Modern phones already record efficient
///   HEVC/H.265; re-encoding that through one of these (H.264) presets can land at a
///   *similar or even larger* file size for equivalent visual quality — H.264 needs more
///   bits than HEVC to look the same. Don't reach for these expecting a guaranteed
///   reduction; they're for when quality parity with the source matters more than size.
public enum MediaVideoQuality: String, Sendable, CaseIterable {
    case highestQuality
    case resolution1920x1080
    case resolution1280x720
    case resolution640x480
    case mediumQuality
    case lowQuality

    var exportPreset: String {
        switch self {
        case .highestQuality: return AVAssetExportPresetHighestQuality
        case .resolution1920x1080: return AVAssetExportPreset1920x1080
        case .resolution1280x720: return AVAssetExportPreset1280x720
        case .resolution640x480: return AVAssetExportPreset640x480
        case .mediumQuality: return AVAssetExportPresetMediumQuality
        case .lowQuality: return AVAssetExportPresetLowQuality
        }
    }
}

// MARK: - Result

/// Outcome delivered to the consuming application's completion closure.
public enum MediaPickerResult {
    /// Delivered when `maximumImageSelectionCount == 1` (the default).
    case image(MediaImageResult)
    /// Delivered when `maximumImageSelectionCount > 1`, in the order the user picked them —
    /// even if only one image was actually selected.
    case images([MediaImageResult])
    case video(MediaVideoResult)
    case cancelled
    case failure(MediaPickerError)
}

/// A processed, ready-to-upload image: downsampled, orientation-corrected, and compressed.
public struct MediaImageResult {
    /// Decoded, orientation-corrected image — ready for display.
    public let image: UIImage
    /// Compressed JPEG data — ready for upload.
    public let data: Data
    /// Size of `data` in bytes.
    public let fileSizeBytes: Int

    public init(image: UIImage, data: Data, fileSizeBytes: Int) {
        self.image = image
        self.data = data
        self.fileSizeBytes = fileSizeBytes
    }
}

/// A processed, ready-to-upload video: trimmed (if applicable) and compressed.
public struct MediaVideoResult: Sendable {
    /// File URL of the final video in a temporary directory. The caller owns this file —
    /// move or upload it before it may be cleaned up by the system.
    public let url: URL
    public let duration: TimeInterval
    public let fileSizeBytes: Int
    /// `true` if the source video exceeded `maximumVideoDuration` and was trimmed.
    public let wasTrimmed: Bool

    public init(url: URL, duration: TimeInterval, fileSizeBytes: Int, wasTrimmed: Bool) {
        self.url = url
        self.duration = duration
        self.fileSizeBytes = fileSizeBytes
        self.wasTrimmed = wasTrimmed
    }
}

// MARK: - Errors

/// Strongly typed error surface for every failure mode the picker can produce.
public enum MediaPickerError: LocalizedError, Sendable {
    case permissionDenied
    case cancelled
    case unsupportedMediaType
    case imageLoadFailed(underlying: String)
    case videoLoadFailed(underlying: String)
    case invalidVideoDuration(actual: TimeInterval, maximum: TimeInterval)
    case trimmingFailed(underlying: String)
    case compressionFailed(underlying: String)
    case exportFailed(underlying: String)
    case temporaryFileFailed(underlying: String)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Photo library access is required to select media."
        case .cancelled:
            return "Selection was cancelled."
        case .unsupportedMediaType:
            return "The selected item isn't a supported image or video type."
        case .imageLoadFailed(let underlying):
            return "Couldn't load the selected image. \(underlying)"
        case .videoLoadFailed(let underlying):
            return "Couldn't load the selected video. \(underlying)"
        case .invalidVideoDuration(let actual, let maximum):
            return "This video is \(Int(actual))s long, which exceeds the \(Int(maximum))s limit."
        case .trimmingFailed(let underlying):
            return "Trimming the video failed. \(underlying)"
        case .compressionFailed(let underlying):
            return "Compressing the image failed. \(underlying)"
        case .exportFailed(let underlying):
            return "Exporting the video failed. \(underlying)"
        case .temporaryFileFailed(let underlying):
            return "A temporary file operation failed. \(underlying)"
        }
    }
}
