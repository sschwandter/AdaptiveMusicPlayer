# Architecture Notes

This document is the authoritative architecture reference for Adaptive Music Player. The root `README.md` stays focused on project overview, setup, and links; implementation details for the app target, UI layer, and core framework live here.

At a high level, playback flows like this:

```text
ContentView
  -> AudioPlayer
  -> AudioPlayerSessionController
       ├─ off-main async preparation: TrackPreparationService & sample-rate sync
       └─ atomic @MainActor commit: AudioPlaybackEngine (AVAudioPlayer) + AudioPlayerStateStore
```

`ContentView` presents the macOS interface and forwards user actions as commands. `AudioPlayer` is the `@Observable` bridge used by SwiftUI. `AudioPlayerSessionController` owns app-level playback orchestration, runs off-main preparation and sample-rate sync inside a single replaceable transition slot, and commits results synchronously to `AudioPlaybackEngine` and the reducer-backed `AudioPlayerSessionState`. `AudioPlaybackEngine` is a passive `@MainActor` runtime wrapper around `AVAudioPlayer` plus a stateless `nonisolated` sample-rate sync helper.

## Targets

### AdaptiveMusicPlayer

`AdaptiveMusicPlayer/` contains the app shell and SwiftUI-facing playback layer.

Responsibilities:

- Create the macOS app scene and commands.
- Present playback state through SwiftUI.
- Route user intent as commands.
- Own app-level orchestration, UI-facing state, and presentation models.

Non-responsibilities:

- Direct `AVAudioPlayer` ownership.
- Core Audio hardware manipulation.
- Audio session creation, folder scanning, and sample-rate switching rules.
- Playlist domain rules that can live independently of the UI.

### AdaptiveMusicPlayerCore

`AdaptiveMusicPlayerCore/` contains the UI-free, AppKit-free playback framework used by the app target.

Responsibilities:

- Playback domain models (`AudioInfo`, `LoadedAudioData`, `PlaybackError`, `PlaybackPlaylist`, `PlaylistSession`).
- Passive synchronous `AVAudioPlayer` runtime (`AudioPlaybackEngine`), progress tracking, and focused engine operations.
- Off-main-actor media loading (`TrackPreparationService`, `AudioSessionManager`, file loading, folder scanning, security-scoped folder access).
- Core Audio hardware integration (`SampleRateManager`, `SampleRateSupport`, `AudioHardwareObserver`).

Non-responsibilities:

- SwiftUI view state and display formatting (`TimeFormatter`).
- AppKit / macOS desktop actions (`FinderItemRevealer`).
- App menu command routing.
- User-facing presentation text and banner state.
- Window-scoped command focus.

## Current Structure

The app target is organized into a small macOS shell under `AdaptiveMusicPlayer/App/` and feature slices under `AdaptiveMusicPlayer/Features/` (currently `Features/Playback/`, split cleanly into `Session/`, `Presentation/`, and `Views/`). `AdaptiveMusicPlayerCore/` is organized into four cohesive subsystems: `Domain/`, `Engine/`, `Loading/`, and `Hardware/`.

### App Layer

- `AdaptiveMusicPlayer/App/AdaptiveMusicPlayerApp.swift`
  Creates the single player `Window`, installs app commands, and owns the
  shared `AudioPlayer`. Because the player is app-scoped rather than
  window-scoped, playback continues when the window closes, and reopening it
  binds back to the live session state. The `Window` scene (instead of
  `WindowGroup`) means there is exactly one player window.
- `AdaptiveMusicPlayer/App/PlaybackCommands.swift`
  Defines menu items and keyboard shortcuts and dispatches them to the focused player scene.
- `AdaptiveMusicPlayer/App/PlaybackCommandActions.swift`
  Defines the focused-value bridge used to expose window-local playback actions from `ContentView` to `PlaybackCommands`.
- `AdaptiveMusicPlayer/App/FinderItemRevealer.swift`
  AppKit desktop integration (`NSWorkspace`) for revealing the current track in Finder.

### Playback Feature (`AdaptiveMusicPlayer/Features/Playback/`)

#### Session (no SwiftUI)

- `AdaptiveMusicPlayer/Features/Playback/Session/AudioPlayer.swift`
  Acts as the `@Observable` view model used by SwiftUI. It exposes projected UI state (derived entirely from `AudioPlayerStateStore`) plus a single `send(_:)` command entry point for the view layer.
- `AdaptiveMusicPlayer/Features/Playback/Session/AudioPlayerSessionController.swift`
  Central app-level orchestrator for loading, playlist navigation, playback commands, sample-rate startup, progress tracking, and periodic hardware refresh. Owns one replaceable async transition slot (`activeTransitionTask` + `transitionGeneration`) so loads and playback starts are mutually exclusive and stale async work cannot commit.
- `AdaptiveMusicPlayer/Features/Playback/Session/PlaybackPolicy.swift`
  Centralizes app-level playback behavior rules (currently unified autoplay decisions across file loads, folder loads, drops, playlist navigation, playlist row selection, and natural track finish), keeping `AudioPlayerCommand` limited to pure user intent.
- `AdaptiveMusicPlayer/Features/Playback/Session/AudioPlayerHardwareMonitor.swift`
  Observes Core Audio hardware changes with latest-wins refresh ordering and provides pure hardware snapshots for atomic transition commits.
- `AdaptiveMusicPlayer/Features/Playback/Session/AudioPlayerCommand.swift`
  Defines the command set sent from SwiftUI into the session controller.
- `AdaptiveMusicPlayer/Features/Playback/Session/AudioPlayerSessionState.swift`
  Holds the authoritative UI-facing session state and its state-slice types (including playback state, loading/startup activity, playlist session, hardware diagnostics, progress, seek latch, and volume).
- `AdaptiveMusicPlayer/Features/Playback/Session/AudioPlayerSessionReducer.swift`
  Pure reducer applying atomic session actions to `AudioPlayerSessionState`.
- `AdaptiveMusicPlayer/Features/Playback/Session/AudioPlayerStateStore.swift`
  Stores `@Observable` session state, maintains `PlaybackCommandCapabilities`, and exposes presentation helpers to the rest of the UI layer.

App-level playback rules and state live solely in `AudioPlayerSessionController`, `PlaybackPolicy`, and `AudioPlayerSessionState`. `AudioPlaybackEngine` does not maintain a second playback state machine or push event stream.

#### Presentation (no SwiftUI)

- `AdaptiveMusicPlayer/Features/Playback/Presentation/ContentViewState.swift`
  Defines view-facing display projection structs (`ContentViewState`, `SampleRateBannerPresentation`, `TransportControlsPresentation`, `PlaylistBrowserPresentation`, `PlaylistTrackRow`).
- `AdaptiveMusicPlayer/Features/Playback/Presentation/ContentViewStatePresenter.swift`
  Builds the main `ContentViewState` projection used by the view.
- `AdaptiveMusicPlayer/Features/Playback/Presentation/PlayerStatusPresenter.swift`
  Builds status and error presentation outputs.
- `AdaptiveMusicPlayer/Features/Playback/Presentation/SampleRatePresenter.swift`
  Builds sample-rate diagnostics and banner state.
- `AdaptiveMusicPlayer/Features/Playback/Presentation/TimeFormatter.swift`
  Formats playback elapsed and remaining times for display.

#### Views (SwiftUI)

- `AdaptiveMusicPlayer/Features/Playback/Views/ContentView.swift`
  Main player window shell. Binds to the app-owned `AudioPlayer`, wires file/folder importers, drag-and-drop, and focused command actions, and composes the playback subviews.
- `AdaptiveMusicPlayer/Features/Playback/Views/PlayerHeaderCardView.swift`
  Track header card with metadata title, Finder context menu, file/folder picker buttons, playlist position badge, and scrub slider (owning local scrub state).
- `AdaptiveMusicPlayer/Features/Playback/Views/SampleRateBannerView.swift`
  Renders the sample-rate status banner and loading indicator from `SampleRateBannerPresentation`.
- `AdaptiveMusicPlayer/Features/Playback/Views/TransportControlsView.swift`
  Transport glass button bar and volume slider pill.
- `AdaptiveMusicPlayer/Features/Playback/Views/PlaylistBrowserView.swift`
  Scrollable playlist browser card and track rows.
- `AdaptiveMusicPlayer/Features/Playback/Views/PlaybackTheme.swift`
  Color-scheme-aware palette, card surface styles, and ambient background view.

### Core Domain (`AdaptiveMusicPlayerCore/Domain/`)

- `AdaptiveMusicPlayerCore/Domain/PlaybackTypes.swift`
  Defines `AudioInfo`, `LoadedAudioData`, and typed `PlaybackError` values.
- `AdaptiveMusicPlayerCore/Domain/PlaybackPlaylist.swift`
  Defines playlist data structures used by folder- and drop-based playback.
- `AdaptiveMusicPlayerCore/Domain/PlaylistSession.swift`
  Tracks current playlist position, navigation rules, and retained `ScopedFolderAccess` handles.

### Core Engine (`AdaptiveMusicPlayerCore/Engine/`)

- `AdaptiveMusicPlayerCore/Engine/AudioPlaybackEngine.swift`
  Passive `@MainActor` runtime wrapper around `AVAudioPlayer` (`install`, `startPlaying`, `pause`, `stop`, `seek`, `setVolume`, `trackProgress`) plus a `nonisolated` `syncSampleRateIfNeeded(for:)` helper. Every player mutation is synchronous with zero `await`s.
- `AdaptiveMusicPlayerCore/Engine/PlaybackControlOperation.swift`
  Stateless play/pause/stop mutations on `AVAudioPlayer`.
- `AdaptiveMusicPlayerCore/Engine/PlaybackProgressTracker.swift`
  Tracks `AVAudioPlayer` playback progress, natural completion, and decode errors as an `AsyncStream<ProgressEvent>`.
- `AdaptiveMusicPlayerCore/Engine/SeekingOperation.swift`
  Clamped seeking and fixed-interval skip helpers on `AVAudioPlayer`.
- `AdaptiveMusicPlayerCore/Engine/SyncSampleRateOperation.swift`
  Synchronizes hardware sample rate to match the target track.

### Core Loading (`AdaptiveMusicPlayerCore/Loading/`)

- `AdaptiveMusicPlayerCore/Loading/TrackPreparationService.swift`
  Pure off-main-actor preparation service for resolving files, folders, and drag-and-drop playlists (including folder scoping, recursive scanning, loose-file classification, canonical-path deduplication, and sorting) and loading `LoadedAudioData`.
- `AdaptiveMusicPlayerCore/Loading/LoadFileOperation.swift`
  Wraps `AudioSessionManaging` loading and error mapping for `TrackPreparationService`.
- `AdaptiveMusicPlayerCore/Loading/AudioSessionManager.swift`
  Loads audio bytes, probes sample rate/duration, and extracts title metadata into `Sendable` `LoadedAudioData`.
- `AdaptiveMusicPlayerCore/Loading/AudioFileLoader.swift`
  Handles security-scoped file loading.
- `AdaptiveMusicPlayerCore/Loading/AudioPlaylistFolderScanner.swift`
  Scans folders recursively for supported audio files.
- `AdaptiveMusicPlayerCore/Loading/ScopedFolderAccess.swift`
  Manages security-scoped folder access lifetime.

### Core Hardware (`AdaptiveMusicPlayerCore/Hardware/`)

- `AdaptiveMusicPlayerCore/Hardware/SampleRateSupport.swift`
  Pure hardware sample-rate types (`SampleRateRange`, `AudioDeviceInfo`), range matching/expansion (`SampleRateSupport`), and settling poll helper (`SampleRateSettling`).
- `AdaptiveMusicPlayerCore/Hardware/SampleRateManager.swift`
  Core Audio actor (`CoreAudioSampleRateManager`) for querying and switching hardware sample rates.
- `AdaptiveMusicPlayerCore/Hardware/AudioHardwareObserver.swift`
  Observes Core Audio default-device and sample-rate changes so the UI can refresh device state.

## Command Flow

Keyboard shortcuts and menu commands are defined at the app layer in `PlaybackCommands`. Window-scoped file/folder pickers (`Open Audio File...`, `Open Folder...`) use SwiftUI focused values (`PlaybackCommandActions`) published by the active `ContentView`. Playback commands live in a dedicated `Playback` menu (plus `Show in Finder` under `File`) and bind directly to the app-owned `AudioPlayer` through `AudioPlayerStateStore.commandCapabilities` — a separate Equatable `@Observable` slice that only updates when command availability changes, keeping controls usable when the player window is closed without triggering 10 Hz menu rebuilds during playback.

## Two-Phase Prepare -> Atomic Commit Flow

All asynchronous work (file/folder/drop loading and hardware sample-rate sync) follows one pattern owned by `AudioPlayerSessionController`:

1. **Synchronous entry on `@MainActor`:** Cancel any prior active transition, bump `transitionGeneration`, stop current playback if loading, and dispatch the entering activity (`.scanningFolder`, `.loadingTrack`, or `.startingPlayback`) directly into `AudioPlayerStateStore` *before* spawning any `Task`.
2. **Pure off-main-actor async work:** `TrackPreparationService` resolves/deduplicates playlists and loads `LoadedAudioData`; `AudioPlaybackEngine.syncSampleRateIfNeeded` switches and settles the hardware rate; `fetchHardwareInfo` gathers a fresh `AudioDeviceInfo?` snapshot. None of these mutate `AudioPlaybackEngine.player` or committed `AudioPlayerSessionState`.
3. **Atomic synchronous commit on `@MainActor`:** After one `isCurrentTransition(generation)` guard and with zero further `await`s, the controller calls synchronous `engine.install(...)` or `engine.startPlaying(isAtEnd:)` and dispatches `.trackCommitted` / `.playbackStarted` into `AudioPlayerStateStore`.

Because committed `playlistSession`, `AVAudioPlayer`, and `playback` state are never touched until preparation succeeds, cancellation or failure leaves the previously loaded track and playlist completely intact without rollback logic.

## Playback Progress & Hardware Updates

While actively playing, `AudioPlayerSessionController` runs two lifetime tasks tied strictly to the playing state (torn down on pause, stop, finish, load start, or controller `deinit`):

- `progressTrackingTask` consumes `PlaybackProgressTracker`'s `AsyncStream<ProgressEvent>`, dispatching `.progressChanged` ticks and handling `.finished` (auto-advancing to the next playlist track or dispatching `.playbackFinished`).
- `hardwareRefreshTask` periodically refreshes `AudioDeviceInfo` alongside unsolicited change notifications from `AudioPlayerHardwareMonitor`.

## Design Principles

- Views send commands; they should not own playback rules.
- `PlaybackPolicy` owns app-level playback behavior rules (such as autoplay triggers) so behavioral features and future preferences have one explicit home.
- `AudioPlayerSessionState` is the sole authoritative playback & UI state.
- Reducer-style synchronous transitions are the only way to update session state.
- `AudioPlayerSessionController` owns app-level orchestration and the single replaceable async transition slot.
- `AudioPlaybackEngine` is a passive, synchronous `@MainActor` player runtime plus stateless sample-rate sync.
- Async preparation runs off `@MainActor` and never mutates committed state before the final generation-checked commit.
- Services and engine operations stay narrow and focused.

## Testing Overview

For build and test commands, see the root README. This section only summarizes the current test coverage areas.

Tests live in:

- `AdaptiveMusicPlayerTests`
- `AdaptiveMusicPlayerUITests`

The unit tests currently cover:

- `AudioPlayer` end-to-end workflows, synchronous volume, and observation updates
- `AudioPlayerSessionController` transition races, stale load/startup suppression, failure preservation, autoplay, seeking from finished, and controller deallocation
- `PlaybackPolicy` autoplay rules across external loads, playlist navigation, playlist selection, and track finish
- `TrackPreparationService` off-main-actor scanning/loading/classification, cancellation, drop deduplication, and non-file URL filtering
- `AudioPlayerSessionReducer` and session-state transitions
- `AudioPlaybackEngine` synchronous install/control/volume and stateless sample-rate sync
- `PlaybackControlOperation` and `PlaybackProgressTracker`
- Playlist and folder-scanning behavior
- Presentation helpers and sample-rate UI logic
- `SampleRateManager` helper logic
- `TimeFormatter`

Some behavior still depends on the runtime environment, especially hardware audio state. Tests should prefer injected doubles over assumptions about available devices or sample-rate information.
