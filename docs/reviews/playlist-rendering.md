# Playlist rendering during metadata updates · issue #76

At 2,000 tracks, preparing the visible playlist took a total of 574.75 ms across 250 updates before the change and 2.16 ms afterwards. The slowest projection fell from 8.65 ms to 0.04 ms. This leaves more of the main thread available for other work between updates. The experiment controls the arrival rate, so it cannot establish a faster folder open.

## What changed

The [earlier measurements](playlist-performance.md) covered title insertion and progress ticks separately. During a stream of titles, each accepted result used to discard the whole row cache. The next projection rebuilt every row.

The playlist now indexes URLs by position in place of its membership set. When the reducer accepts a title, the store updates the corresponding cached row immediately. The first projection after a track commit still builds the full array. Progress ticks continue to reuse it. If the list contains repeated URLs, the store invalidates all rows on a title update so every occurrence changes.

Incremental updates shift some work into dispatch. Swift arrays may copy storage when a view still holds an earlier snapshot. The index also stores an integer per URL. There is no timer delaying title visibility.

## Measurements

Single runs in Debug on macOS 26.7.3 with Xcode 27.2. The baseline was [6ee75ff](https://github.com/sschwandter/AdaptiveMusicPlayer/tree/6ee75ff65425deaf6466d5ecaebe2883c54e9fef). The comparison used that source with the row update change. Each pair shows **before → after** in milliseconds unless marked as a count.

| Tracks | Separate metadata read | Forced projection after every title, including dispatch | Visible browser elapsed | Projection count | Full rebuilds during title updates |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 500 | 62.20 → 65.32 | 188.98 → 2.85 | 330.42 → 341.62 | 63 → 63 | 63 → 0 |
| 1,000 | 110.75 → 119.76 | 765.02 → 5.66 | 645.27 → 644.68 | 125 → 125 | 125 → 0 |
| 2,000 | 230.54 → 242.77 | 3,047.09 → 11.62 | 1,281.55 → 1,308.59 | 250 → 250 | 250 → 0 |

| Tracks | Dispatch total | Projection total | Longest projection | Host layout total | Longest layout | Layout count |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 500 | 6.80 → 10.39 | 72.11 → 0.54 | 2.09 → 0.02 | 13.95 → 10.05 | 1.00 → 0.68 | 40 → 20 |
| 1,000 | 9.18 → 21.48 | 240.27 → 0.99 | 6.09 → 0.02 | 14.71 → 24.99 | 0.71 → 0.63 | 77 → 79 |
| 2,000 | 15.48 → 49.72 | 574.75 → 2.16 | 8.65 → 0.04 | 19.83 → 63.50 | 0.74 → 0.97 | 151 → 158 |

- The [probe](../../tools/PlaylistRenderingProbe.swift) creates disposable WAVs with unique paths. It times the production metadata reader first, including file access, parsing or filename fallback, and stream delivery. Fixture creation and playlist construction are outside the timed intervals.
- The forced run requests a projection after each title without retaining the previous output. It is a stress case. It has no window.
- The visible run uses a 520 × 400 point SwiftUI playlist in an AppKit window. After warm-up, it replays the collected results with visibly changed titles, pausing for 4 ms every eight updates. The first track already has a title. This separates disk timing from SwiftUI scheduling.
- The probe counts one projection per distinct batch observed by the SwiftUI body. Rebuild counts follow from those observations and the cache rules for unique URLs. The initial warm-up is excluded. Layout measures time inside the hosting view's layout method after subtracting nested measured projection time. It excludes GPU compositing and other SwiftUI work outside that method. Elapsed time includes deliberate sleeps and scheduling. These measurements are diagnostic, with no fixed CI timing threshold.

## Reproduction

Run in a logged-in macOS session from the repository root with the probe committed. The following uses an isolated copy and briefly displays the playlist. For the baseline, set `revision=6ee75ff` and keep the probe from the current checkout.

```sh
revision=HEAD
scratch=$(mktemp -d)
git archive "$revision" | tar -xf - -C "$scratch"
cp tools/PlaylistRenderingProbe.swift "$scratch/AdaptiveMusicPlayerTests/"
(
  cd "$scratch" || exit 1
  xcodebuild test -scheme AdaptiveMusicPlayer -destination 'platform=macOS' \
    -only-testing:AdaptiveMusicPlayerTests/PlaylistRenderingProbe \
    -derivedDataPath .build/DerivedData -resultBundlePath Profile.xcresult \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=""
  xcrun xcresulttool export attachments --path Profile.xcresult --output-path metrics
  cat metrics/*.txt
)
```

The regular test suite checks snapshot isolation, selection changes, duplicate URLs, stale titles, progress-only reuse and incremental title delivery. The visible-window probe stays outside the default suite.
