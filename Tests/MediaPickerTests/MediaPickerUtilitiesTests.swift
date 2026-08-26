//
//  MediaPickerUtilitiesTests.swift
//  MediaPickerTests
//
//  Deliberately small: these cover the pure, deterministic pieces of the public API and one
//  internal mapping table, reachable without any UIKit/PhotosUI/AVFoundation I/O (no picker,
//  no real image/video file needed). They exist to prove the test target itself is wired up
//  correctly — both `import MediaPicker` (public API) and `@testable import MediaPicker`
//  (internal API) — as a template for adding real coverage over time.
//
//  See the package README's "Testing the SDK independently" section for what belongs in
//  MediaPickerUtilities' async functions instead (they need file/NSItemProvider fixtures and
//  are a natural next addition here, not included yet to keep this an honest starting point).
//

import XCTest
import AVFoundation
@testable import MediaPicker

final class MediaPickerUtilitiesTests: XCTestCase {

    // MARK: - Public API: MediaExtensions

    func testFormattedDurationUnderAMinute() {
        XCTAssertEqual(TimeInterval(45).formattedDuration, "0:45")
    }

    func testFormattedDurationOverAnHour() {
        XCTAssertEqual(TimeInterval(3725).formattedDuration, "1:02:05")
    }

    func testFormattedFileSize() {
        // ByteCountFormatter's exact wording can vary slightly by locale/OS version, so this
        // asserts the substantive part (the number and unit) rather than an exact string.
        let formatted = (5 * 1_000_000).formattedFileSize
        XCTAssertTrue(formatted.contains("5"))
        XCTAssertTrue(formatted.contains("MB"))
    }

    // MARK: - Public API: MediaPickerConfiguration defaults

    func testDefaultConfigurationIsSingleImageNoCropping() {
        let configuration = MediaPickerConfiguration.default
        XCTAssertEqual(configuration.maximumImageSelectionCount, 1)
        XCTAssertFalse(configuration.allowsImageCropping)
        XCTAssertTrue(configuration.allowsVideoTrimming)
    }

    // MARK: - Public API: MediaPickerError messages never crash and are non-empty

    func testInvalidVideoDurationMessageIncludesBothNumbers() {
        let error = MediaPickerError.invalidVideoDuration(actual: 90, maximum: 60)
        let message = error.errorDescription ?? ""
        XCTAssertTrue(message.contains("90"))
        XCTAssertTrue(message.contains("60"))
    }

    // MARK: - Internal API: MediaVideoQuality → AVAssetExportSession preset mapping

    func testResolutionPresetsMapToAVFoundationConstants() {
        XCTAssertEqual(MediaVideoQuality.resolution1280x720.exportPreset, AVAssetExportPreset1280x720)
        XCTAssertEqual(MediaVideoQuality.highestQuality.exportPreset, AVAssetExportPresetHighestQuality)
    }
}
