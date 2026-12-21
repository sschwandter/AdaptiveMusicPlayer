# Architecture

Authoritative architecture reference for Adaptive Music Player. Build, run, and release instructions live in `README.md`.

```text
AdaptiveMusicPlayerApp (single Window + AppDelegate + app-scoped AudioPlayer)
  ├── PlaybackCommands ──┬─ focused window pickers (WindowFilePickerActions)
  │                      └─ Playback menu & Show in Finder ──┐
  └── ContentView & subviews ────────────────────────────────┤
                                                             ▼
                                                        AudioPlayer (@Observable)
                                                          ├── AudioHardwareMonitor (Core Audio observer)
                                                          ├── PlaybackStateStore (reducer + session state + command capabilities)
                                                          └── PlaybackController (orchestrator + Finder reveal callback)
                                                                ├── TrackPreparationService (off-main I/O & playlist resolution)
                                                                ├── AudioPlaybackEngine (@MainActor AVAudioPlayer + Core Audio rate sync)
                                                                ├── PlaylistTitleLoader (committed playlist metadata)
                                                                └── PlaybackLifetime (hardware polling and progress)
                                                                      └── PlaybackProgressTracker (AsyncStream<ProgressEvent>)
```

## Targets & Layout

Both targets use Swift 6 with `SWIFT_APPROACHABLE_CONCURRENCY = YES` and target macOS 26+.

### `AdaptiveMusicPlayer` (App Target)

Sandboxed macOS app (`ENABLE_APP_SANDBOX = YES`, read-only user-selected files) with default `@MainActor` isolation (`SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`). Owns the macOS shell, SwiftUI views, app-level orchestration, session state, and presentation models. Does not own `AVAudioPlayer` or talk to Core Audio directly.

- **`App/`** — macOS shell and AppKit bridges:
  - `AdaptiveMusicPlayerApp.swift`: Single `Window` scene, app-scoped `AudioPlayer`, `PlaybackCommands`, and `AppDelegate` returning `false` from `applicationShouldTerminateAfterLastWindowClosed(_:)` so playback survives window closure.
  - `PlaybackCommands.swift`: Menu items and keyboard shortcuts (`File` and `Playback` menus).
  - `WindowFilePickerActions.swift`: `@FocusedValue` bridge carrying only the two window-scoped importer triggers (`openFilePicker`, `openFolderPicker`), with constant-true `Equatable` so 10 Hz view updates do not rebuild the menu bar.
  - `FinderItemRevealer.swift`: `NSWorkspace` integration for revealing the current track in Finder.
- **`Features/Playback/Session/`** *(no SwiftUI)* — state and orchestration:
  - `AudioPlayer.swift`: `@Observable` SwiftUI facade exposing `contentViewState`, `commandCapabilities`, writable `volume` (setter sends `.setVolume`), and `send(_:)` (forwarding every `PlaybackCommand` directly to `PlaybackController`). Wires up `AudioHardwareMonitor` and injects `FinderItemRevealer` into `PlaybackController`.
  - `PlaybackController.swift`: Orchestrates loading, playlist navigation, playback control, sample-rate startup, Finder reveal and autoplay decisions.
  - `PlaylistTitleLoader.swift` owns the title stream, cancellation and generation checks for the committed track list.
  - `PlaybackLifetime.swift` registers the progress delegate, consumes playback events and polls the output device. It tears down both tasks and the delegate together.
  - `PlaybackPolicy.swift`: Single home for autoplay rules (`openFile`, `openFolder`, `dropItems`, `navigatePlaylist`, `trackFinished` always autoplay; `selectPlaylistTrack` autoplays only when playback intent is active).
  - `AudioHardwareMonitor.swift`: Subscribes to Core Audio change notifications for the app's lifetime with `refreshGeneration` latest-wins ordering, and exposes `fetchHardwareInfo()` for session transitions and periodic refreshes.
  - `PlaybackCommand.swift`: Command enum sent by views and menu commands through `AudioPlayer.send(_:)` into `PlaybackController`.
  - `PlaybackSessionState.swift` & `PlaybackSessionReducer.swift`: Authoritative domain-fact session state (playback phase, loading/startup activity, `lastError: PlaybackError?`, active `ScopedPlaylist`, hardware info, progress, volume, seek latch, pruned display-title cache) and pure reducer applying `PlaybackAction` with zero UI copy.
  - `PlaybackStateStore.swift`: `@Observable` store holding `sessionState` and a separate tracked `PlaybackCommandCapabilities` (`Equatable` struct), plus presentation builder entry points.
- **`Features/Playback/Presentation/`** *(no SwiftUI)* — pure view projections:
  - `ContentViewState.swift`, `ContentViewStatePresenter.swift`, `SampleRatePresenter.swift`, `TimeFormatter.swift` (`nonisolated`).
- **`Features/Playback/Views/`** *(SwiftUI)*:
  - `ContentView.swift` (window shell, file/folder importers, drop target, focused picker actions), `PlayerHeaderCardView.swift` (header, Finder context menu, local scrub slider state), `SampleRateBannerView.swift`, `TransportControlsView.swift`, `PlaylistBrowserView.swift`, and `PlaybackTheme.swift`.

### `AdaptiveMusicPlayerCore` (Framework Target)

UI-free, AppKit-free playback framework (nonisolated by default; specific types isolate to `@MainActor` or an `actor`).

- **`Domain/`** — `PlaybackTypes.swift` (`AudioInfo`, `LoadedAudioData`, `PlaybackError`), `PlaybackPlaylist.swift`, and `ScopedPlaylist.swift` (pairing a playlist with retained `ScopedFolderAccess` handles).
- **`Engine/`**:
  - `AudioPlaybackEngine.swift`: Passive `@MainActor` wrapper owning `AVAudioPlayer?` and `installedAudioInfo: AudioInfo?` (also defines `ProgressEvent`, with an injectable `AVAudioPlayer` factory for tests). All player mutations (`install`, `startPlaying`, `pause`, `stop`, `seek`, `skipForward`, `skipBackward`, `setVolume`) are synchronous with zero `await`s; `startPlaying` resets to `0` when `isAtEnd` and calls `prepareToPlay()` right before `play()` — intentionally deferred from `install` so the audio queue prepares *after* sample-rate switching. Also provides `nonisolated` `syncSampleRateIfNeeded(for:)` and `getCurrentHardwareSampleRate()`, delegating directly to `SampleRateManaging` without touching `AVAudioPlayer`.
  - `PlaybackProgressTracker.swift` installs a distinct delegate for each stream. Both the timer and terminal callbacks check the registration generation before affecting the stream, even when resuming the same player.
- **`Loading/`**:
  - `TrackPreparationService.swift`: Resolves `TrackLoadSource` (`.file`, `.folder`, `.droppedItems`, `.playlistTrack`) into a `ScopedPlaylist`, loads `LoadedAudioData` via `AudioTrackLoading`, and streams playlist `ResolvedTrackTitle` metadata via `loadDisplayTitles(for:)` with bounded off-main-actor concurrency and per-file security scopes. Folder scans, drop partitioning/classification/canonical-path deduplication/sorting, and file loading run off `@MainActor` via `Task.detached(priority: .userInitiated)` with cooperative cancellation (mapping non-cancellation errors to `PlaybackError.loadFailed`).
  - `AudioTrackLoader.swift`: Holds a security scope across the entire load (`SecurityScopedFileLoader` memory-mapped read via `mappedIfSafe`, `AVAudioFile` header probing with `AVAudioPlayer` fallback, and `AVAssetAudioTitleReader` title extraction) and returns `Sendable` `LoadedAudioData`.
  - `AudioFileLoader.swift`, `AudioPlaylistFolderScanner.swift` (recursive non-hidden/non-package `UTType.audio` scan sorted by standardized path), and `ScopedFolderAccess.swift` (RAII security-scoped folder access).
- **`Hardware/`**:
  - `SampleRateManager.swift`: `CoreAudioSampleRateManager` (`actor`) querying device info, switching nominal sample rate on the default output device, and awaiting settling off `@MainActor`.
  - `SampleRateSupport.swift`: `SampleRateRange`, `AudioDeviceInfo`, shared `1.0 Hz` matching tolerance and range resolution (`SampleRateSupport`), and settling poll (`SampleRateSettling`, 750 ms timeout / 50 ms interval).
  - `AudioHardwareObserver.swift`: `@MainActor` `CoreAudioHardwareObserver` listening for default-device, nominal-rate, and available-rate changes with RAII `ListenerToken` teardown in `deinit`, plus `CoreAudioHardwareInfoProvider`.

## Command & Window Flow

- `AdaptiveMusicPlayerApp` owns `AudioPlayer` at the app level and prevents termination when the window closes (`AppDelegate`). Reopening the window rebinds to live state (and `PlayerHeaderCardView` seeds its scrub slider in `.onAppear`).
- `Open Audio File...` (`⌘O`) and `Open Folder...` (`⇧⌘O`) require an open window and route through `@FocusedValue(\.windowFilePickerActions)`.
- `Show in Finder` (`⇧⌘R`) and the `Playback` menu bind directly to the app-scoped `AudioPlayer`. Menus and transport controls share `PlaybackCommandCapabilities`, which changes only when availability or the toggle action changes. Progress ticks do not rebuild the menus.
- Space and the main transport button both use the same toggle action. During startup they cancel the pending start. Stop (`⌘.`) also cancels a scan or file load.

### Playlist window sizing

Opening a folder or dropping multiple files grows the window downward from its current top edge. A short playlist shows all its rows. A longer one uses the space down to the bottom of the current screen’s visible frame, leaving room for the Dock. The remaining rows scroll. If even the controls and one row cannot fit below the title bar, the window moves up as needed.

The playlist reports its viewport height and the space its rows need. Window fitting subtracts the viewport from the current window height to account for the title bar, header and controls. It recalculates after layout, display changes and changes to the usable screen area. Track titles and playback progress do not drive sizing.

Dragging a window edge chooses a height for that window. Shorter playlists and smaller displays can temporarily reduce it. A longer playlist restores the chosen height when space permits. Closing and reopening the window returns to automatic sizing.

## Async Transitions & Commit Model

`PlaybackController` serializes all loads and playback starts through a **single replaceable transition slot** (`activeTransitionTask` + monotonic `transitionGeneration`):

1. **Synchronous entry on `@MainActor`:**
   - **Loads** (file, folder, drop, playlist navigation/selection, auto-advance on finish) cancel any active transition, bump `transitionGeneration`, stop current playback (`engine.stop()` + stop lifetime tasks), and dispatch `.loadStarted` — preserving any installed `AudioInfo` as `.ready`, resetting `currentTime = 0`, and entering `.scanningFolder` or `.loadingTrack`.
   - **Playback start** (`startPlayback`) ignores requests while `isLoading` or `isStartingPlayback`; otherwise (when a track is installed) bumps `transitionGeneration` and dispatches `.playbackStarting`.
   - Stop, replacement and pause during startup invalidate the old generation before cancellation. If a dependency throws `CancellationError` while its generation is still current, `.transitionCancelled` clears the activity and preserves the committed track.
2. **Async preparation (does not replace `AVAudioPlayer` or `activePlaylist`):**
   - For loads: optional `importerDismissalDelay` sleep, `TrackPreparationService.resolvePlaylist` (dispatching `.loadPhaseUpdated(.loadingTrack)` on `@MainActor` once a folder/drop scan finishes), `TrackPreparationService.loadAudioData` off `@MainActor`, and `fetchHardwareInfo()` (via the `CoreAudioSampleRateManager` actor).
   - For playback start: `engine.syncSampleRateIfNeeded(for:)` switches and settles the hardware rate via `CoreAudioSampleRateManager` (swallowing hardware refusals so playback still starts resampled, while propagating `CancellationError`), followed by `fetchHardwareInfo()`.
3. **Generation-checked synchronous commit on `@MainActor` (zero `await`s):**
   - Guard `isCurrentTransition(generation)` (`generation == transitionGeneration && !Task.isCancelled`).
   - The controller calls `engine.install(audioData:volume:)` and dispatches `.trackCommitted`. Each successful import resets the title cache and starts a fresh `PlaylistTitleLoader` stream, even for identical URLs. Navigation and failed replacements preserve the cache and active reads. When autoplay applies, the same transition dispatches `.playbackStarting` and runs playback startup.
   - `PlaybackLifetime.start` registers the progress delegate synchronously with `Task.immediate` before invoking the controller's startup closure. The controller calls `engine.startPlaying(isAtEnd:)` and dispatches `.playbackStarted` before buffered events are consumed. If startup throws, the lifetime detaches the delegate and finishes the stream.

**Failure & cancellation preservation:** Because `AVAudioPlayer` replacement and `activePlaylist` updates happen only at commit time, a cancelled or failed load leaves the previously installed track (stopped at `0:00`) and playlist intact without rollback logic (if no track was loaded yet, an error transitions `playback` to `.unavailable`). If autoplay startup fails or is cancelled *after* track commit, the newly committed track remains installed.

**Unreadable tracks:** Folder and drop imports try the remaining tracks in playlist order. Auto-advance and Next/Previous try the following entries in their own direction and never wrap around. If none opens, the load fails with an error and the committed track stays installed. Selecting a row or opening a file loads only that track.

## Playback Lifetime Tasks & Hardware Updates

While `.playing`, `PlaybackLifetime` owns two tasks. The controller calls `stop()` on this owner when playback pauses, stops, finishes, fails or gives way to a load. Deallocation performs the same cleanup.

- `progressTrackingTask` checks for cancellation after each event and calls back through a weak controller reference. The controller forwards 10 Hz progress updates to the reducer, handles failures and decides whether to advance on finish. A seek or skip that reaches the end takes the same finish path while playing or starting, because `AVAudioPlayer` restarts some formats when it is moved to its end. While paused, it marks the track finished without advancing.
- `hardwareRefreshTask` polls `fetchHardwareInfo()` every five seconds without retaining the controller or lifetime across a suspended read. It checks for cancellation before dispatching `.hardwareInfoChanged`.

`AudioHardwareMonitor` orders observer, polling and transition reads together. An older response returns the newest completed snapshot, including a disconnect. A cancelled read cannot replace it.

Once Core Audio accepts a rate change, the manager owns its bounded settling task. A replacement waits for the pending write before checking for a match. If the default output changes during the switch, the manager retries once on the new device. See [hardware validation](reviews/hardware-ordering.md).

## Architectural Invariants

- **Unidirectional UI flow:** Views emit `PlaybackCommand`s (and bind `$player.volume`); `PlaybackSessionState` updated via `PlaybackSessionReducer` is the sole authoritative session state.
- **One owner per concern:** `PlaybackController` owns orchestration and the transition slot; `PlaybackPolicy` owns autoplay rules; `AudioPlaybackEngine` is a passive synchronous runtime without a second playback state machine.
- **Explicit concurrency & sandbox boundaries:** File/folder I/O runs off `@MainActor` in `TrackPreparationService`; Core Audio calls run on the `CoreAudioSampleRateManager` actor; security-scoped access is owned by `ScopedFolderAccess` (folder playlists) and balanced per-load scopes (individual files).

## Testing

- **`AdaptiveMusicPlayerTests`** (Swift Testing): Unit and integration coverage for `AudioPlayer`, `PlaybackController` (transition races, stale suppression, failure preservation, autoplay, deallocation), `PlaybackPolicy`, `PlaybackSessionReducer`/`PlaybackSessionState`, `TrackPreparationService`, `AudioTrackLoader`, `SecurityScopedFileLoader`, `ScopedFolderAccess`, `AudioPlaylistFolderScanner`, `PlaybackPlaylist`/`ScopedPlaylist`, `AudioPlaybackEngine`, `PlaybackProgressTracker`, `SampleRateSupport`/`SampleRateSettling`/`SampleRateManagerError`, presenters, `TimeFormatter`, and regression tests. Prefer injected doubles over real hardware assumptions.
- **`AdaptiveMusicPlayerUITests`** (XCTest): Launch and initial window state checks.
