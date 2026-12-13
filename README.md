# Adaptive Music Player

Adaptive Music Player is a macOS audio player focused on sample-rate-aware playback. It plays local audio files, shows both file and hardware sample rates, and attempts to switch the output device to the file's rate for bit-perfect playback when possible.

Download the current release from [Latest release](https://github.com/sschwandter/AdaptiveMusicPlayer/releases/latest) and choose the packaged app asset from the release page.

## Updates

Unzip the app and move it to Applications. If your version has no **Check for Updates…** command, install the first release with Sparkle manually.

On the second launch, Sparkle asks whether it may check for updates automatically. Choose **Adaptive Music Player → Automatic Updates** to change that choice or enable automatic downloads and installation. Choose **Check for Updates…** in the same app menu to check immediately, even when automatic checks are off.

![Adaptive Music Player screenshot](docs/screenshots/app-screenshot.png)

Technical details: [Architecture notes](docs/ARCHITECTURE.md)

## Features

- Local audio playback on macOS
- File and hardware sample-rate display
- Automatic hardware sample-rate switching when needed
- Playback progress, transport controls, and volume control
- Playlist and folder playback support
- The playlist grows down from the window’s top edge until all tracks fit or it reaches the usable bottom of the display. Scroll to see any remaining tracks. Drag the window edge to choose a height for this window. Shorter lists still shrink to fit.
- When opening a folder or dropping several files, the player tries each track in order until one opens. Skipped tracks stay in the playlist. Selecting a specific track reports any error for that track.
- Keyboard shortcuts for common playback actions
- Stop (⌘.) cancels an active folder scan or file load. If a track was already loaded, it stays ready at the beginning.

## Requirements

- macOS 26 or later
- Xcode with macOS 26 SDK support

## Build And Run

1. Open `AdaptiveMusicPlayer.xcodeproj` in Xcode.
2. Select the `AdaptiveMusicPlayer` scheme.
3. Build and run the app on macOS.

## Run Tests

```sh
xcodebuild test -project AdaptiveMusicPlayer.xcodeproj -scheme AdaptiveMusicPlayer -destination 'platform=macOS' -only-testing:AdaptiveMusicPlayerTests
```

UI tests exist, but command-line execution may depend on the local environment and permissions available to the test runner.

## Code Structure

The project is split into two primary targets:

### AdaptiveMusicPlayer (App)
The main application target, located under `AdaptiveMusicPlayer/`.
- Contains the SwiftUI app shell, menu commands, session orchestration, and playback UI layer.
- Views and menu commands send `PlaybackCommand` actions through `AudioPlayer` instead of owning playback rules directly.

### AdaptiveMusicPlayerCore (Framework)
The playback framework target, located under `AdaptiveMusicPlayerCore/`.
- Contains playback domain models, the passive synchronous playback engine, off-main-actor loading services, and Core Audio hardware management.
- Does not contain SwiftUI presentation or app command routing.

For the authoritative contributor-focused walkthrough of both targets, see [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Releases

Releases are managed with `release-please` and GitHub Actions.

- Pushes to `main` update or create a release PR based on Conventional Commits after CI passes.
- When the release PR lands and CI passes for that merge commit, the release jobs create the tag, sign and notarize the app, then publish the signed ZIP and Sparkle update feed to the GitHub release.

Examples:

- `fix: handle missing output device` -> patch release
- `feat: add folder playback shortcuts` -> minor release
- `feat!: redesign playback session model` or a commit body containing `BREAKING CHANGE:` -> major release (or minor release while pre-1.0, per `release-please-config.json`)

## Sample Rate Behavior

When playback starts, the app compares the file sample rate with the current hardware sample rate.

- If they already match, playback starts without a hardware change.
- If they differ, the app tries to switch the output device to the file sample rate before playback continues.
- If the switch fails, playback still starts and the UI shows that hardware and file rates differ.

## Supported Formats

The app relies on system audio support through `AVAudioPlayer` and Core Audio. In practice, that includes common formats such as:

- MP3
- WAV
- AIFF
- AAC / M4A
- Other formats supported by the current macOS audio stack

## Contributing

Please read [CONTRIBUTING.md](CONTRIBUTING.md) before opening a pull request.

## Security

Please read [SECURITY.md](SECURITY.md) for how to report security issues.

## License

This project is licensed under the MIT License. See [LICENSE](LICENSE).
