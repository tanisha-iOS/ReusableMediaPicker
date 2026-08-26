//
//  MediaPickerView.swift
//  ReusableMediaPicker
//
//  Public entry point for the reusable media picker. Contains no business logic beyond
//  wiring taps to the view model and choosing which sheet to present.
//
//      MediaPickerView(configuration: .init(maximumVideoDuration: 30)) { result in
//          // handle MediaPickerResult
//      }
//
//  The actual picker/trim/crop presentation logic lives in MediaPickerPresentationModifier
//  below so MediaPickerManager's hidden host view can share it without duplicating the
//  sheet/dismiss-handling code.
//

import SwiftUI
import PhotosUI

public struct MediaPickerView: View {

    @StateObject private var viewModel: MediaPickerViewModel
    @State private var isPresentingActionSheet = false

    private let configuration: MediaPickerConfiguration

    /// - Parameters:
    ///   - configuration: Controls allowed media types, compression, trimming, and presentation.
    ///   - onResult: Called once per selection with the final `MediaPickerResult`.
    public init(
        configuration: MediaPickerConfiguration = .default,
        onResult: @escaping (MediaPickerResult) -> Void
    ) {
        self.configuration = configuration
        _viewModel = StateObject(wrappedValue: MediaPickerViewModel(configuration: configuration, onResult: onResult))
    }

    public var body: some View {
        Button(action: primaryButtonTapped) {
            if viewModel.isProcessing {
                ProgressView()
            } else {
                Label("Select Media", systemImage: "photo.on.rectangle.angled")
            }
        }
        .disabled(viewModel.isProcessing)
        .confirmationDialog(
            configuration.actionSheetTitle,
            isPresented: $isPresentingActionSheet,
            titleVisibility: .visible
        ) {
            if configuration.allowsImage {
                Button("Select Image") { viewModel.selectImageTapped() }
            }
            if configuration.allowsVideo {
                Button("Select Video") { viewModel.selectVideoTapped() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if let message = configuration.actionSheetMessage {
                Text(message)
            }
        }
        .modifier(MediaPickerPresentationModifier(viewModel: viewModel, configuration: configuration))
        .alert("Couldn't Select Media", isPresented: viewModel.errorBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
    }

    private func primaryButtonTapped() {
        if viewModel.isActionSheetRequired {
            isPresentingActionSheet = true
        } else if configuration.allowsImage {
            viewModel.selectImageTapped()
        } else if configuration.allowsVideo {
            viewModel.selectVideoTapped()
        }
    }
}

// MARK: - Shared presentation plumbing

/// Applies the sheet/full-screen-cover presentation for whatever `viewModel.activeSheet` is,
/// including interactive-dismiss handling. Extracted out of `MediaPickerView` so
/// `MediaPickerManager`'s invisible host view can drive the exact same picker/crop/trim
/// presentation without a visible button or duplicated dismiss-handling code.
struct MediaPickerPresentationModifier: ViewModifier {
    @ObservedObject var viewModel: MediaPickerViewModel
    let configuration: MediaPickerConfiguration

    func body(content: Content) -> some View {
        content.background(pickerPresenter)
    }

    /// An invisible view carrying the presentation modifier. Isolating this behind `.background`
    /// lets `presentationStyle` switch between `.sheet` and `.fullScreenCover` without duplicating
    /// the button/dialog/alert chain in `MediaPickerView`.
    @ViewBuilder
    private var pickerPresenter: some View {
        switch configuration.presentationStyle {
        case .sheet:
            Color.clear.sheet(item: activeSheetBinding) { sheet in
                pickerContent(for: sheet)
            }
        case .fullScreenCover:
            Color.clear.fullScreenCover(item: activeSheetBinding) { sheet in
                pickerContent(for: sheet)
            }
        }
    }

    /// Routes interactive (swipe-to-dismiss) sheet dismissal back into the view model. This
    /// matters most for the trim sheet: without it, swiping away `UIVideoEditorController`
    /// would leak the pending continuation and leave `isProcessing` stuck forever.
    private var activeSheetBinding: Binding<MediaPickerViewModel.ActiveSheet?> {
        Binding(
            get: { viewModel.activeSheet },
            set: { newValue in
                guard newValue == nil else { return }
                switch viewModel.activeSheet {
                case .videoTrimmer:
                    viewModel.handleTrimResult(.failure(.cancelled))
                case .imagePicker:
                    viewModel.handleImageSelection([])
                case .videoPicker:
                    viewModel.handleVideoSelection([])
                case .none:
                    break
                }
            }
        )
    }

    @ViewBuilder
    private func pickerContent(for sheet: MediaPickerViewModel.ActiveSheet) -> some View {
        switch sheet {
        case .imagePicker:
            if viewModel.usesCroppingImagePicker {
                CroppingImagePickerRepresentable { image in
                    viewModel.handleCroppedImageSelection(image)
                }
            } else {
                PHPickerRepresentable(
                    filter: .images,
                    selectionLimit: configuration.maximumImageSelectionCount
                ) { results in
                    viewModel.handleImageSelection(results)
                }
            }
        case .videoPicker:
            PHPickerRepresentable(filter: .videos, selectionLimit: 1) { results in
                viewModel.handleVideoSelection(results)
            }
        case .videoTrimmer(let path):
            VideoEditorRepresentable(
                videoPath: path,
                maximumDuration: configuration.maximumVideoDuration ?? 0,
                quality: .typeHigh
            ) { result in
                viewModel.handleTrimResult(result)
            }
            .ignoresSafeArea()
        }
    }
}
