//
//  DemoContentView.swift
//  MediaPickerExample
//
//  Deliberately thin: three buttons, each calling straight into MediaPickerManager.shared
//  with fixed parameters — no toggle, stepper, or any other config control on screen.
//  Cropping, selection count, and both video durations are supplied as method arguments,
//  not as UI state. This view owns only what it needs to display the last result.
//
//  `import MediaPicker` is the whole integration: everything below (MediaPickerManager,
//  MediaPickerConfiguration, MediaPickerResult, MediaVideoResult, .formattedDuration,
//  .formattedFileSize) comes from the package, not from any local source file.
//

import SwiftUI
import AVKit
import MediaPicker

struct DemoContentView: View {

    private enum Selection {
        case image(UIImage)
        case images([UIImage])
        case video(MediaVideoResult)
    }

    @State private var selection: Selection?
    @State private var videoPlayer: AVPlayer?
    @State private var statusText: String?
    @State private var isShowingError = false
    @State private var errorText = ""

    // Fixed configuration, passed straight through to the Manager as method parameters —
    // not UI state, and deliberately not backed by any toggle/stepper/slider.
    private let singleImageAllowsCropping = true
    private let multiImageMaximumSelectionCount = 3

    /// The one control this screen does have: a discrete trim-length preset, not a
    /// stepper/slider. Selecting one doesn't reject any video — it only caps how much of
    /// whatever video the user picks the native trim UI lets them keep.
    private static let trimDurationPresets: [TimeInterval] = [10, 15, 30]
    @State private var selectedTrimDuration: TimeInterval = 15

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Button("Select Single Image") {
                    MediaPickerManager.shared.selectSingleImage(
                        allowsCropping: singleImageAllowsCropping,
                        completion: handle
                    )
                }
                .frame(maxWidth: .infinity)
                .buttonStyle(.borderedProminent)

                Button("Select Multiple Images") {
                    MediaPickerManager.shared.selectMultipleImages(
                        maximumSelectionCount: multiImageMaximumSelectionCount,
                        completion: handle
                    )
                }
                .frame(maxWidth: .infinity)
                .buttonStyle(.borderedProminent)

                Picker("Trim length", selection: $selectedTrimDuration) {
                    ForEach(Self.trimDurationPresets, id: \.self) { duration in
                        Text("\(Int(duration))s").tag(duration)
                    }
                }
                .pickerStyle(.segmented)

                Button("Select Video") {
                    MediaPickerManager.shared.selectVideo(
                        maximumVideoDuration: selectedTrimDuration,
                        completion: handle
                    )
                }
                .frame(maxWidth: .infinity)
                .buttonStyle(.borderedProminent)

                if let statusText {
                    Text(statusText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                ScrollView {
                    resultView
                        .padding(.top, 8)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .navigationTitle("Media Picker Demo")
            .alert("Couldn't Select Media", isPresented: $isShowingError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorText)
            }
        }
    }

    // MARK: - Result preview

    @ViewBuilder
    private var resultView: some View {
        switch selection {
        case .image(let image):
            VStack(alignment: .leading, spacing: 8) {
                Text("Selected Image").font(.headline)
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 260)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .frame(maxWidth: .infinity, alignment: .leading)

        case .images(let images):
            VStack(alignment: .leading, spacing: 8) {
                Text("Selected \(images.count) Images").font(.headline)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(images.enumerated()), id: \.offset) { _, image in
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 120, height: 120)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

        case .video(let video):
            VStack(alignment: .leading, spacing: 6) {
                Text("Selected Video").font(.headline)
                if let videoPlayer {
                    VideoPlayer(player: videoPlayer)
                        .frame(height: 260)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                Text(video.url.lastPathComponent)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Duration: \(video.duration.formattedDuration)")
                Text("Size: \(video.fileSizeBytes.formattedFileSize)")
                if video.wasTrimmed {
                    Label(
                        "Trimmed to \(video.duration.formattedDuration) (\(Int(selectedTrimDuration))s max)",
                        systemImage: "scissors"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

        case nil:
            EmptyView()
        }
    }

    // MARK: - Result handling (display only — no picker/processing logic)

    private func handle(_ result: MediaPickerResult) {
        videoPlayer?.pause()
        videoPlayer = nil

        switch result {
        case .image(let imageResult):
            selection = .image(imageResult.image)
            statusText = "Image ready — \(imageResult.fileSizeBytes.formattedFileSize)"
        case .images(let imageResults):
            selection = .images(imageResults.map(\.image))
            let totalBytes = imageResults.reduce(0) { $0 + $1.fileSizeBytes }
            statusText = "\(imageResults.count) images ready — \(totalBytes.formattedFileSize) total"
        case .video(let videoResult):
            selection = .video(videoResult)
            videoPlayer = AVPlayer(url: videoResult.url)
            statusText = "Video ready — \(videoResult.fileSizeBytes.formattedFileSize)"
        case .cancelled:
            statusText = "Selection cancelled."
        case .failure(let error):
            errorText = error.errorDescription ?? "An unknown error occurred."
            isShowingError = true
            statusText = nil
        }
    }
}

#Preview {
    DemoContentView()
}
