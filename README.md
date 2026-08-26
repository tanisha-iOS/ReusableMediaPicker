# MediaPicker

A Swift Package: pick an image, multiple images, or a video (with native
cropping/trimming), get back a compressed, ready-to-upload result — no UIKit
knowledge required by the consuming app, and no source files to copy in.

```swift
import MediaPicker

MediaPickerManager.shared.selectSingleImage(allowsCropping: true) { result in
    if case .image(let image) = result {
        // image.data is already-compressed JPEG, ready to upload
    }
}
```

## Is the existing implementation actually suitable for this? Yes — verified, not assumed

Before restructuring anything, the existing `MediaPicker/` module was audited
file-by-file for what's `public` vs. internal (`grep -n "^public "` across
every source file). The verdict: **the access-control boundary was already
correct.** Every type a consumer needs — `MediaPickerManager`,
`MediaPickerView`, `MediaPickerConfiguration`, `MediaPickerResult`,
`MediaImageResult`, `MediaVideoResult`, `MediaPickerError`, `MediaVideoQuality`,
`MediaPickerPresentationStyle`, and the `TimeInterval`/`Int` display helpers —
was already marked `public`. Everything else (the view model, the three
`UIViewControllerRepresentable` wrappers, the presentation modifier, the
processing utilities) was already plain internal `struct`/`class`/`enum`
with no modifier.

**That means turning this into a package required zero changes to the
Swift source itself for access control** — only moving files into the
layout Swift Package Manager expects. The only real code fix that came out
of this pass was a pre-existing bug the new test target caught (see
**Testing the SDK independently** below) — unrelated to packaging, a genuine
behavioral bug that had never been unit-tested until now.

## Repository layout

```
MediaPicker/                              (this repo — the package itself)
├── Package.swift
├── README.md
├── LICENSE
├── .gitignore
│
├── Sources/
│   └── MediaPicker/                      *** the SDK — what consumers get ***
│       ├── MediaPickerManager.swift      Public: imperative entry point
│       ├── MediaPickerView.swift         Public: declarative SwiftUI entry point
│       ├── MediaPickerViewModel.swift    Internal: state + orchestration
│       ├── MediaPickerCoordinator.swift  Internal: UIViewControllerRepresentable wrappers
│       ├── MediaPickerTypes.swift        Public: Configuration, Result, Error types
│       ├── MediaPickerUtilities.swift    Internal: image/video processing
│       └── MediaExtensions.swift         Public: display-formatting helpers
│
├── Tests/
│   └── MediaPickerTests/
│       └── MediaPickerUtilitiesTests.swift
│
└── Example/                              *** NOT part of the package — a consumer of it ***
    ├── project.yml                       XcodeGen spec; depends on MediaPicker via `path: ../`
    ├── MediaPickerExample.xcodeproj      Generated — run `xcodegen generate` after editing project.yml
    └── ExampleApp/
        ├── ExampleApp.swift
        └── DemoContentView.swift         `import MediaPicker` — uses the package, contains none of it
```

`Example/` is the proof this actually works as a dependency, not just files
sitting next to each other: its `project.yml` declares
`packages: { MediaPicker: { path: ../ } }` and the app target lists
`dependencies: [{ package: MediaPicker }]` — the exact same mechanism as
depending on a Git URL, just pointed at a local path instead. Verified with a
real, from-scratch `xcodebuild build`: the Example target compiles only its
own two files; `MediaPicker` builds separately as a linked package product.
Swap `path: ../` for a Git `url:` + version requirement and nothing else
about the Example app changes.

## Quick start (as a consumer)

```swift
// Package.swift
dependencies: [
    .package(url: "https://github.com/yourusername/MediaPicker.git", from: "1.0.0")
],
targets: [
    .target(name: "YourApp", dependencies: ["MediaPicker"])
]
```

Or in Xcode: **File → Add Package Dependencies…**, paste the repo URL, pick
a version rule (see **Updating** below), and add `MediaPicker` to your
app target.

```swift
import MediaPicker

// Declarative — a self-contained SwiftUI button:
MediaPickerView(configuration: MediaPickerConfiguration(maximumImageSelectionCount: 5)) { result in
    // handle MediaPickerResult
}

// Imperative — call from your own button, anywhere:
MediaPickerManager.shared.selectVideo(maximumVideoDuration: 15) { result in
    // handle MediaPickerResult
}
```

No other setup. See **Permissions / Info.plist** below for the one
conditional exception.

## Public API surface

| Type | Kind | Purpose |
|---|---|---|
| `MediaPickerManager` | `public final class` | Imperative entry point — `selectSingleImage`, `selectMultipleImages`, `selectVideo` |
| `MediaPickerView` | `public struct` (SwiftUI `View`) | Declarative entry point — a self-contained button |
| `MediaPickerConfiguration` | `public struct` | Every knob: compression, cropping, selection count, video quality/duration/trimming |
| `MediaPickerResult` | `public enum` | `.image` / `.images` / `.video` / `.cancelled` / `.failure` |
| `MediaImageResult` | `public struct` | Processed image + compressed `Data` |
| `MediaVideoResult` | `public struct` | Final video file `URL` + duration/size/trim metadata |
| `MediaPickerError` | `public enum`, `LocalizedError` | Every failure mode, with user-facing messages |
| `MediaVideoQuality` | `public enum` | Compression preset selection (resolution-capped vs. quality-tier) |
| `MediaPickerPresentationStyle` | `public enum` | `.sheet` / `.fullScreenCover` |
| `TimeInterval.formattedDuration` / `Int.formattedFileSize` | `public` extensions | Display formatting for results |

Everything else in `Sources/MediaPicker/` — `MediaPickerViewModel`,
`MediaPickerCoordinator`'s three representables, `MediaPickerPresentationModifier`,
`MediaPickerHostView`, `MediaPickerUtilities` — is internal to the package
module and invisible to consumers. That boundary is enforced by the Swift
compiler, not just convention: a consuming app genuinely cannot reference
`PHPickerRepresentable` or `MediaPickerUtilities.processImage` even if it
wanted to.

## Distribution options — and why Swift Package Manager

| Approach | What it means | Verdict for this project |
|---|---|---|
| **Copy source files** | Literally drag the files into each app | What this project *was*. Works, but every bug fix means manually re-copying files into every consuming app — no version tracking, no way to know which app has which fix. |
| **Git submodules** | Each app's repo embeds this repo at a pinned commit | Version-pinned, but painful in practice: submodule init/update is a common source of confusion, Xcode still needs manual project wiring (no native "add as dependency" flow), and there's no semantic-version story — just commit SHAs. |
| **CocoaPods** | A `Podfile` + `.podspec`, `pod install` | Works well and is still common, but requires a `.podspec`, a Pods repo (or Trunk push), and a separate toolchain (Ruby/CocoaPods) alongside Xcode. Being phased out industry-wide in favor of SPM. |
| **Binary framework / XCFramework** | Ship compiled `.xcframework` binaries, no source | Right choice when you need to hide source entirely (commercial SDKs) or ship non-Swift code. Adds a real build/distribution pipeline (`xcodebuild -create-xcframework`), and consumers can't read or step through the implementation. Unnecessary complexity for an open, source-available picker. |
| **Swift Package Manager (source)** | `.package(url:from:)`, native to Xcode | **What this repo uses.** Built into Xcode — no extra tooling, no separate manifest language. Native semantic versioning via Git tags. Consumers get real source (debuggable, steppable). Matches your stated preference and fits this project: pure Swift/SwiftUI/UIKit, zero third-party dependencies, zero binary/resource complexity. |

**Recommendation: Swift Package Manager, source-based, exactly as set up
here.** Nothing about this implementation needs a submodule's raw commit-pin
model, CocoaPods' extra toolchain, or an XCFramework's binary distribution —
SPM's native Git-tag versioning is the closest match to "add a dependency,
declare a version, done."

## Resources

**This package has none, and needs none.** Every icon it uses (e.g.
`"photo.on.rectangle.angled"`) is a system SF Symbol — no asset catalog, no
storyboard, no `.xib`, no localization `.strings` table, no bundled media.
`Package.swift`'s target has no `resources:` entry as a result.

If you ever add one (a custom icon, a `.strings` file), the pattern is:

```swift
.target(
    name: "MediaPicker",
    path: "Sources/MediaPicker",
    resources: [.process("Resources")]   // add a Resources/ folder under Sources/MediaPicker/
)
```

Adding that `resources:` entry is what makes the auto-generated
`Bundle.module` accessor available inside the target's own source files —
e.g. `Image("icon", bundle: .module)` instead of the app-bundle-relative
`Image("icon")`. `Bundle.module` doesn't exist until at least one resource
is declared; there's nothing to wire up preemptively.

## Permissions / Info.plist

**A Swift Package cannot inject Info.plist keys into a consuming app.**
There is no SPM mechanism for a dependency to modify the host app's
manifest — this is a hard platform constraint, not a gap in this package's
setup, and it's true of every SPM library, not just this one.

What that means in practice here, per the existing (unchanged) design:

- `PHPickerViewController` and `UIVideoEditorController` — used for every
  flow except native cropping — need **no permission at all**. A consumer
  who never touches `allowsImageCropping` needs to add nothing to their
  Info.plist.
- `MediaPickerConfiguration.allowsImageCropping: true` (or
  `MediaPickerManager.selectSingleImage(allowsCropping: true)`) routes
  through `UIImagePickerController`'s `.photoLibrary` source, which **does**
  require `NSPhotoLibraryUsageDescription`. The consuming app must add that
  key to its own Info.plist — this package can only document the
  requirement, not fulfill it. Without it, the app crashes the instant that
  picker is presented.

`Example/project.yml` sets this key (`INFOPLIST_KEY_NSPhotoLibraryUsageDescription`)
for exactly this reason, since the example exercises the crop flow.

## Testing the SDK independently

Two layers, both already wired up and passing:

**1. Unit tests — `swift test` / Xcode's test navigator / `xcodebuild test`.**

```sh
cd MediaPicker   # the package root
xcodebuild test -scheme MediaPicker -destination 'platform=iOS Simulator,name=iPhone 17'
```

`Tests/MediaPickerTests/MediaPickerUtilitiesTests.swift` covers the pure,
deterministic pieces — display formatting, configuration defaults, error
messages, the `MediaVideoQuality` → `AVAssetExportSession` preset mapping —
reachable via `@testable import MediaPicker` for internal API. **Writing
this test suite caught a real bug**: `TimeInterval.formattedDuration` was
using `DateComponentsFormatter` with `.pad` zero-formatting, which pads
*every* component including the leftmost (`"00:45"`), contradicting its own
doc comment (`"0:45"`) and the format every video app actually uses. Fixed
to a manual, deterministic computation — this is exactly the value of
having a real test target instead of eyeballing output. All 6 tests pass.

The async, I/O-bound functions in `MediaPickerUtilities` (image
downsampling from real data, video trim/compress against a real file) aren't
covered yet — they need `NSItemProvider`/temp-file fixtures, which is real
but separate follow-up work, not a blocker for this package structure.

**2. Integration — the `Example/` app.** Unit tests can't exercise
`PHPickerViewController`, `UIVideoEditorController`, or actual on-device
compression/trim behavior (system UI, can't be driven headlessly without a
UI-test target). `Example/` is how you manually verify the real picker/crop/
trim flows work end-to-end, consumed exactly the way a real app would
consume it — that's the whole point of it depending on the package via
`path: ../` instead of embedding the source.

## Git repository setup

```sh
cd MediaPicker   # this repo's root — already scaffolded by this pass
git init
git add .
git commit -m "Initial MediaPicker package"
git branch -M main
git remote add origin https://github.com/yourusername/MediaPicker.git
git push -u origin main
```

(`LICENSE` currently says `[Your Name or Organization]` — fill that in
before publishing.)

## Semantic versioning: what MAJOR.MINOR.PATCH mean here

SPM resolves versions against Git **tags**, not commits or branches — a tag
*is* what "version 1.2.0" means to a consumer.

- **PATCH** (`1.0.0` → `1.0.1`) — bug fixes, no API change. E.g. the
  `formattedDuration` fix above, if it shipped after 1.0.0 instead of before.
- **MINOR** (`1.0.0` → `1.1.0`) — new, backward-compatible functionality.
  E.g. adding a new `MediaPickerConfiguration` property with a default value,
  or a new method on `MediaPickerManager` — existing call sites keep
  compiling unchanged.
- **MAJOR** (`1.x.x` → `2.0.0`) — breaking changes. Removing/renaming a
  public type or method, changing a parameter's type, removing a default
  value, changing an enum's cases in a way existing `switch` statements
  don't handle. Anything that makes a consumer's *existing* code stop
  compiling.

## Tagging and publishing a release

```sh
# after committing your changes to main
git tag 1.0.0
git push origin 1.0.0
```

That's the entire "publish" step for source-based SPM — there's no build,
upload, or registry step the way there is for CocoaPods Trunk or npm. The
tag itself *is* the published artifact; SPM clones the repo and checks out
that tag when a consumer resolves it. Optionally, turn the tag into a
GitHub Release (adds release notes, shows up in the repo's Releases tab) —
purely cosmetic, doesn't change how SPM resolves it.

## Installing in another Xcode project

1. **File → Add Package Dependencies…**
2. Paste `https://github.com/yourusername/MediaPicker.git`
3. Choose a version rule — **Up to Next Major Version** starting at `1.0.0`
   is the sensible default (auto-picks up 1.x.x fixes/features, never
   silently jumps to a breaking 2.0.0).
4. Add the `MediaPicker` library product to your app target.
5. `import MediaPicker` and go — no files were copied into the project.

## Updating from 1.0.0 to 1.1.0

With **Up to Next Major Version** selected, Xcode picks this up
automatically the next time it resolves packages (on project open, or
**File → Packages → Update to Latest Package Versions**). Nothing in the
consuming app's source needs to change unless you want to adopt whatever
1.1.0 added.

## Handling a breaking change (2.0.0) without breaking existing consumers

- Existing consumers pinned to `from: "1.0.0"` (Up to Next Major) **never
  get 2.0.0 automatically** — that's the entire point of SemVer MAJOR bumps.
  They stay on the latest 1.x.x until they deliberately widen their version
  requirement.
- Prefer **deprecate, then remove** over a silent rename: mark the old API
  `@available(*, deprecated, message: "Use X instead")` for at least one
  MINOR release before actually removing it in the next MAJOR. Consumers
  see a compiler warning with a migration path well before anything breaks.
- Write migration notes for the MAJOR release (a `CHANGELOG.md` entry or the
  GitHub Release description) — what changed, what to rename, one example.

## Pre-publish checklist

- [ ] `LICENSE`'s copyright holder is filled in (not the `[Your Name or
      Organization]` placeholder).
- [ ] `xcodebuild test -scheme MediaPicker -destination '...'` passes clean
      from a fresh checkout (no leftover local state masking a real failure).
- [ ] `Example/` builds and the picker/crop/trim flows work when manually
      exercised on a simulator or device — this is the part unit tests
      can't cover.
- [ ] `Package.swift`'s `platforms: [.iOS(.v16)]` still matches what the
      source actually requires (check for any newly-added API needing a
      higher minimum).
- [ ] No `import` of anything outside Apple's own frameworks — this package
      has zero third-party dependencies; keep it that way unless a real
      need arises, since every dependency you add becomes every consumer's
      dependency too.
- [ ] `git status` is clean, everything intended is committed.
- [ ] Tag pushed (`git tag 1.0.0 && git push origin 1.0.0`) and matches
      what `CHANGELOG`/release notes describe, if you keep one.

---

Everything below documents the SDK's actual behavior in depth: image
compression, video trimming/compression internals, the MVVM breakdown, and
a full manual testing checklist. Useful when modifying the package itself,
not just consuming it.

## MVVM responsibilities

```
MediaPickerView (SwiftUI) / MediaPickerManager (imperative)
    → owns no logic beyond: which button/dialog is tapped (View) or which method
      was called (Manager); both just create a MediaPickerViewModel and apply
      MediaPickerPresentationModifier to render its current activeSheet
MediaPickerPresentationModifier (ViewModifier, shared by both entry points)
    → owns: zero state of its own. Turns viewModel.activeSheet into a
      .sheet/.fullScreenCover, and routes interactive dismissal back into
      the view model — written once, used by both MediaPickerView and
      MediaPickerManager's hidden host view
MediaPickerViewModel (@MainActor ObservableObject)
    → owns: activeSheet, isProcessing, errorMessage
    → orchestrates the image/video pipelines, awaits MediaPickerUtilities calls
    → bridges PHPickerViewController/UIVideoEditorController delegate callbacks
      (arriving via MediaPickerCoordinator) into the async pipeline via
      CheckedContinuation
MediaPickerCoordinator (UIViewControllerRepresentable + delegate)
    → owns: zero state. Wraps exactly one UIKit view controller each, forwards
      its delegate callback through a plain closure. No processing, no app state.
MediaPickerUtilities (stateless enum)
    → owns: zero state. Pure async functions: downsample, compress, measure
      duration, trim, export, manage temp files.
```

The view never touches `PHPickerResult`, `NSItemProvider`, `AVAssetExportSession`,
or any UIKit type directly — only the coordinator and utilities do.

## Image selection

`PHPickerViewController` (`PhotosUI`), filtered to `.images`.

Processing (`MediaPickerUtilities.processImage`):

1. `NSItemProvider.loadDataRepresentation` pulls the raw image bytes.
2. `ImageIO`'s `CGImageSourceCreateThumbnailAtIndex` downsamples **directly
   from the encoded data** to `maximumImageDimension` — the full-resolution
   bitmap is never materialized. A 48MP HEIC photo never becomes a 48MP
   `UIImage` in memory just to be shrunk afterward.
3. `kCGImageSourceCreateThumbnailWithTransform: true` bakes in EXIF
   orientation during that same decode, so the result is already
   orientation-correct — no separate orientation-fix pass.
4. `UIImage.jpegData(compressionQuality:)` compresses the (already
   downsampled) image.

If `maximumImageDimension` is `nil`, step 2 decodes at full resolution
instead of thumbnailing — still via `ImageIO`, still orientation-corrected.

### Multi-image selection

Set `maximumImageSelectionCount` above `1` (or call
`MediaPickerManager.selectMultipleImages(maximumSelectionCount:)`) to let
the user pick several photos in one go. Delivers `.images(_:)` instead of
`.image(_:)`, in the order picked, even if only one was actually selected.
Each image is processed sequentially, not concurrently — simpler, and avoids
any cross-task handling of `UIImage`/`NSItemProvider`.

### Native image cropping

`allowsImageCropping: true` routes single-image selection through Apple's
native crop UI — `UIImagePickerController` with `allowsEditing = true` (the
same "Move and Scale" editor the system Camera/Photos picker uses) — since
`PHPickerViewController` has no crop capability at all. This is the one flow
in the whole package that needs the photo-library permission described
above. Ignored whenever `maximumImageSelectionCount > 1` (cropping only
makes sense per-image); that combination silently falls back to the
ordinary multi-select `PHPickerViewController` flow.

## Video selection

`PHPickerViewController`, filtered to `.videos`. On selection,
`NSItemProvider.loadFileRepresentation` hands back a URL to a file that
Photos deletes the instant the completion handler returns — the
implementation copies it into the app's own temp directory synchronously
inside that closure before it can be evicted.

## Video trimming — API accuracy

- **`PHPickerViewController` does not provide a trim UI.** It is a selection
  picker only. Nothing in `PhotosUI` trims video as part of picking one.
- **`UIImagePickerController.allowsEditing`** does show a *video* trim UI,
  but only when driving the camera roll picker itself for video — and, like
  any use of `UIImagePickerController`'s `.photoLibrary` source, it requires
  `NSPhotoLibraryUsageDescription`. This package avoids that for video
  specifically by using `UIVideoEditorController` instead. Note this
  package *does* use `UIImagePickerController` elsewhere, for image
  cropping — which is exactly why that one flow needs the permission the
  rest of the package doesn't.
- **The API this implementation actually uses is `UIVideoEditorController`**
  (`UIKit`, available since iOS 3.1) — the exact system trim UI you see in
  Messages, Mail, and Camera when trimming a video attachment. It takes a
  **local file path** you already own and presents Apple's native trim UI
  (drag start/end handles) against that file, independent of Photos or the
  picker flow. `UIVideoEditorController.canEditVideo(atPath:)` reports
  whether the file's container is natively editable before you present it.
  It's a fully closed system UI with no customization API — no delegate
  callback for live drag position, no way to inject subviews or labels onto
  its filmstrip. Getting a live start/end timer next to the trim handles
  would require a custom-built trimmer instead; deliberately not pursued
  here to stay native-first (see the project's own notes for that
  possible future direction).

Flow (`MediaPickerViewModel.processVideo` / `.trim`):

0. If `maximumSourceVideoDuration` is set, it's checked **first, regardless
   of `allowsVideoTrimming`** — a video whose *original* length exceeds it is
   rejected with `MediaPickerError.invalidVideoDuration` before the trim UI
   ever opens and before any compression work begins. This is a separate
   knob from `maximumVideoDuration` below: it gates which videos may be
   picked at all, not how much of a picked video can be kept.
   `MediaPickerManager.selectVideo` deliberately never sets this — see
   below.
1. When `allowsVideoTrimming` is `true` (the default), **every** selected
   video is routed to the trim step — not only ones over the limit. The goal
   is letting the user pick an exact in/out range, not just auto-shortening
   long clips.
   - If `UIVideoEditorController.canEditVideo(atPath:)` is `true`, the native
     trim UI is presented with drag handles (`videoMaximumDuration` is set
     from `maximumVideoDuration` so the user can't save a range longer than
     that cap; leave `maximumVideoDuration` `nil` for an unrestricted range).
   - If it's `false` (unsupported container) *and* `maximumVideoDuration` is
     set, a **documented fallback** kicks in: `MediaPickerUtilities.trimVideo`
     builds an `AVAssetExportSession` with `timeRange = [0, maximumDuration]`
     — a straight head-clip, not an interactive UI, using
     `AVAssetExportPresetHighestQuality` so the later compression pass is
     working from full quality. If there's no cap to clip to in this case,
     the source passes through unedited.
2. When `allowsVideoTrimming` is `false`, no trim UI is ever shown. Duration
   is instead checked (`AVURLAsset.load(.duration)`) *before* any compression
   work begins, and an over-`maximumVideoDuration` video is rejected outright
   with `MediaPickerError.invalidVideoDuration`.

**`MediaPickerManager.selectVideo` never rejects a video outright — by
design.** There is no "this video is too long" validation step and no alert
for it: it deliberately never sets `maximumSourceVideoDuration`. Any video
the user picks is accepted straight into the trim UI; `maximumVideoDuration`
only caps how much of it the trim UI's drag handles let them keep. The
lower-level `maximumSourceVideoDuration` gate still exists on
`MediaPickerConfiguration` for callers who build one directly and want that
outright-rejection behavior.

## Video compression

`MediaPickerUtilities.compressVideo` wraps `AVAssetExportSession`, configured
by `MediaVideoQuality`, which maps 1:1 to stock Apple presets:

| `MediaVideoQuality` case | `AVAssetExportSession` preset |
|---|---|
| `.highestQuality` | `AVAssetExportPresetHighestQuality` |
| `.resolution1920x1080` | `AVAssetExportPreset1920x1080` |
| `.resolution1280x720` | `AVAssetExportPreset1280x720` |
| `.resolution640x480` | `AVAssetExportPreset640x480` |
| `.mediumQuality` | `AVAssetExportPresetMediumQuality` |
| `.lowQuality` | `AVAssetExportPresetLowQuality` |

**Why the default is `.resolution1280x720`, not `.mediumQuality`:** the
`.resolutionWxH` presets cap output resolution, which is what actually drives
file size down for typical 1080p/4K phone footage. The `.lowQuality` /
`.mediumQuality` / `.highestQuality` presets target a *quality tier* instead
and **keep the source resolution** — re-encoding an already-efficient HEVC
recording through one of them (H.264 output) can land at a similar or even
*larger* size for the same visual quality, since H.264 needs more bits than
HEVC to look as good. If you see "the compressed file is basically the same
size as the original," this is almost always why — switch to a
`.resolutionWxH` case, or drop to `.resolution640x480` for a more aggressive
reduction.

It writes to a fresh `UUID()`-named temp file (never the source path, so the
original is never overwritten), runs `exportAsynchronously` bridged into
`async/await` via a checked continuation, supports an optional
`onProgress` polling closure against `exportSession.progress`, and surfaces
`exportSession.error` through `MediaPickerError.exportFailed` on failure. The
video is never loaded into memory as `Data` at any point — everything is
file-URL-to-file-URL.

## Temporary-file management

Every intermediate stage (the copy out of Photos, a trim result) writes to
`FileManager.default.temporaryDirectory` under a unique `UUID()` filename and
is deleted (`MediaPickerUtilities.removeTemporaryFile`) as soon as the next
stage successfully consumes it. Only the **final** result URL is left behind
for the caller — who is expected to move, upload, or otherwise consume it
before the system reclaims temp storage.

## Deployment target

**iOS 16.0**, declared in `Package.swift` as `platforms: [.iOS(.v16)]`. This
uses `AVURLAsset.load(.duration)` (async property loading, iOS 15+),
`Task`/`async`/`await` throughout, and `@MainActor`. All picker and export
APIs used here (`PHPickerViewController`, `UIVideoEditorController`,
`AVAssetExportSession`) have been stable since iOS 14 or earlier, so 16.0 is
a conservative floor chosen for the concurrency APIs, not the media APIs.

## Testing checklist (manual, via `Example/`)

- [ ] Tap "Select Single Image" → PHPicker opens, selecting an image returns
      promptly with correct orientation, under `maximumImageDimension`.
- [ ] Toggle cropping on → native crop UI (`UIImagePickerController`)
      appears instead of PHPicker; saving the crop delivers `.image(_:)`.
- [ ] Pick a very large (e.g. 48MP) photo → memory stays flat (Instruments'
      Allocations).
- [ ] "Select Multiple Images" → PHPicker allows up to the configured count;
      `.images(_:)` arrives in picked order.
- [ ] Cancel any picker → `.cancelled`, no alert shown, `isProcessing`
      returns to `false`.
- [ ] "Select Video" → native trim UI always appears (regardless of source
      length), no "video too long" alert ever fires.
- [ ] Adjusting the trim-length preset control changes the cap
      `UIVideoEditorController` enforces on the next pick.
- [ ] Cancel the trim UI (X or swipe-to-dismiss) → `.cancelled`, no stuck
      spinner.
- [ ] The presented picker/crop/trim sheet fills the whole screen — no
      black bars or squeezed-into-the-middle layout.
- [ ] Call a `MediaPickerManager` method a second time while one is already
      presenting → the first cancels cleanly, no two hidden hosts stick
      around.
- [ ] Force a failure (e.g. airplane mode during export) → a user-readable
      `MediaPickerError`, never a crash.
