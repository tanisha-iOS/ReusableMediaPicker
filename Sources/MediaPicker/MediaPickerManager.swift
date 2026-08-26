//
//  MediaPickerManager.swift
//  ReusableMediaPicker
//
//  Imperative alternative to MediaPickerView: call a method, get a completion callback —
//  no SwiftUI button, no view model to hold, no state to own. Every screen (SwiftUI or
//  UIKit) that wants a picker can call MediaPickerManager.shared directly instead of
//  embedding a MediaPickerView, which is the point of this class: one reusable entry point
//  that keeps calling screens free of picker/crop/compression/trim logic entirely.
//
//  All three methods below reuse the exact same MediaPickerViewModel + MediaPickerUtilities
//  pipeline MediaPickerView uses. The only new piece here is *presentation*: since there's
//  no SwiftUI button to hang a `.sheet` off of, this attaches a tiny invisible SwiftUI host
//  to the app's key window, purely so MediaPickerPresentationModifier has somewhere to
//  present from.
//

import SwiftUI
import UIKit

@MainActor
public final class MediaPickerManager {

    /// Convenience shared instance — safe to use across the whole app since each call is a
    /// one-shot, self-contained flow. Nothing prevents creating your own instance instead if
    /// you'd rather not use a singleton.
    public static let shared = MediaPickerManager()

    public init() {}

    private var activeSession: Session?

    // MARK: - Public API

    /// Presents single-image selection. Set `allowsCropping` to route through Apple's native
    /// crop UI (`UIImagePickerController`) instead of `PHPickerViewController` — see
    /// `MediaPickerConfiguration.allowsImageCropping` for the permission implication.
    public func selectSingleImage(
        allowsCropping: Bool = false,
        imageCompressionQuality: CGFloat = 0.8,
        maximumImageDimension: CGFloat? = 2048,
        completion: @escaping (MediaPickerResult) -> Void
    ) {
        let configuration = MediaPickerConfiguration(
            allowsImage: true,
            allowsVideo: false,
            imageCompressionQuality: imageCompressionQuality,
            maximumImageDimension: maximumImageDimension,
            maximumImageSelectionCount: 1,
            allowsImageCropping: allowsCropping
        )
        present(configuration: configuration, trigger: .image, completion: completion)
    }

    /// Presents multi-image selection, capped at `maximumSelectionCount` (pass `0` for
    /// unlimited). Delivers `.images(_:)` — see `MediaPickerConfiguration.maximumImageSelectionCount`.
    public func selectMultipleImages(
        maximumSelectionCount: Int,
        imageCompressionQuality: CGFloat = 0.8,
        maximumImageDimension: CGFloat? = 2048,
        completion: @escaping (MediaPickerResult) -> Void
    ) {
        let configuration = MediaPickerConfiguration(
            allowsImage: true,
            allowsVideo: false,
            imageCompressionQuality: imageCompressionQuality,
            maximumImageDimension: maximumImageDimension,
            maximumImageSelectionCount: max(0, maximumSelectionCount)
        )
        present(configuration: configuration, trigger: .image, completion: completion)
    }

    /// Presents video selection and routes straight to the native trim UI — no "video is too
    /// long, rejected" validation step, no alert. Any video the user picks is accepted; the
    /// only enforcement is `maximumVideoDuration`, which caps how much of it the trim UI lets
    /// them keep (its drag handles simply can't be pulled past that cap). Pass `nil` for an
    /// unrestricted trim range.
    ///
    /// `maximumVideoDuration` is read fresh on every call, so a caller can back it with a
    /// small set of presets (10s / 15s / 30s, say) and get a different cap on each tap without
    /// maintaining any picker state itself.
    public func selectVideo(
        maximumVideoDuration: TimeInterval?,
        allowsTrimming: Bool = true,
        videoQuality: MediaVideoQuality = .resolution1280x720,
        completion: @escaping (MediaPickerResult) -> Void
    ) {
        let configuration = MediaPickerConfiguration(
            allowsImage: false,
            allowsVideo: true,
            videoQuality: videoQuality,
            // Deliberately not set: maximumSourceVideoDuration is the outright-rejection gate,
            // and this method exists specifically to avoid ever showing that rejection alert.
            maximumVideoDuration: maximumVideoDuration,
            allowsVideoTrimming: allowsTrimming
        )
        present(configuration: configuration, trigger: .video, completion: completion)
    }

    // MARK: - Presentation plumbing

    private enum Trigger {
        case image
        case video
    }

    /// Holds everything a single in-flight picker flow needs alive: the view model driving
    /// it, and the hosting controller presenting it. Torn down once `completion` fires.
    private final class Session {
        let viewModel: MediaPickerViewModel
        let hostingController: UIHostingController<MediaPickerHostView>

        init(viewModel: MediaPickerViewModel, hostingController: UIHostingController<MediaPickerHostView>) {
            self.viewModel = viewModel
            self.hostingController = hostingController
        }
    }

    private func present(
        configuration: MediaPickerConfiguration,
        trigger: Trigger,
        completion: @escaping (MediaPickerResult) -> Void
    ) {
        guard let presenter = Self.topPresentableViewController() else {
            completion(.failure(.temporaryFileFailed(underlying: "No view controller available to present from.")))
            return
        }

        // Only one picker flow at a time. A second call while one is already in flight cancels
        // the first rather than silently dropping the new request or leaking the old session.
        // Cancellation is routed per the actual active sheet — critically, a mid-trim session
        // must resolve via handleTrimResult, or its pending continuation (and the trim sheet
        // itself) would leak instead of resolving.
        if let activeSession {
            switch activeSession.viewModel.activeSheet {
            case .videoTrimmer:
                activeSession.viewModel.handleTrimResult(.failure(.cancelled))
            case .imagePicker:
                activeSession.viewModel.handleImageSelection([])
            case .videoPicker:
                activeSession.viewModel.handleVideoSelection([])
            case .none:
                break
            }
            teardown()
        }

        let viewModel = MediaPickerViewModel(configuration: configuration) { [weak self] result in
            completion(result)
            self?.teardown()
        }

        let hostingController = UIHostingController(
            rootView: MediaPickerHostView(viewModel: viewModel, configuration: configuration)
        )
        hostingController.view.backgroundColor = .clear
        // A REAL modal presentation, not addChild/addSubview: this is what makes a second sheet
        // in the same flow reliable. Video needs exactly that — the PHPicker sheet dismisses,
        // then the trim sheet presents — and .sheet(item:) only behaves predictably across a
        // dismiss-then-present-again sequence when its host is a properly presented view
        // controller in UIKit's own presentation chain, not a manually spliced-in child view.
        hostingController.modalPresentationStyle = .overFullScreen

        activeSession = Session(viewModel: viewModel, hostingController: hostingController)

        presenter.present(hostingController, animated: false) {
            switch trigger {
            case .image: viewModel.selectImageTapped()
            case .video: viewModel.selectVideoTapped()
            }
        }
    }

    private func teardown() {
        guard let session = activeSession else { return }
        activeSession = nil
        session.hostingController.dismiss(animated: false)
    }

    private static func keyWindowRootViewController() -> UIViewController? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?
            .rootViewController
    }

    /// Walks to the topmost already-presented view controller, so a picker request never
    /// collides with something else already on screen — presenting on a view controller that
    /// already has a presented child is a UIKit misuse that silently no-ops.
    private static func topPresentableViewController() -> UIViewController? {
        guard var top = keyWindowRootViewController() else { return nil }
        while let presented = top.presentedViewController {
            top = presented
        }
        return top
    }
}

/// Invisible SwiftUI root for `MediaPickerManager`'s hosting controller. It renders nothing —
/// it exists purely so `MediaPickerPresentationModifier` has a SwiftUI view (and, through the
/// hosting controller, a real `UIViewController`) to present the picker/crop/trim sheet from.
struct MediaPickerHostView: View {
    @ObservedObject var viewModel: MediaPickerViewModel
    let configuration: MediaPickerConfiguration

    var body: some View {
        Color.clear
            .modifier(MediaPickerPresentationModifier(viewModel: viewModel, configuration: configuration))
    }
}
