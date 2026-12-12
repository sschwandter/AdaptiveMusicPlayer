# Adaptive Music Player review · 12 December 2026

Reviewed **0.9.0** at [`6c00df3`](https://github.com/sschwandter/AdaptiveMusicPlayer/tree/6c00df38b4fa18eb4435fd511bb633225524064e). This document records findings and evidence at that revision. Follow the linked issues for current status and acceptance criteria.

## Architecture

Keep the existing separation between the SwiftUI application and the UI-free core framework. [The architecture guide](../ARCHITECTURE.md) describes the runtime components.

- The controller prepares a track asynchronously, checks transition ownership and installs it synchronously. A failed replacement leaves the previous track available.
- The reducer owns visible session state. The passive engine owns player mutations. Centralizing autoplay in PlaybackPolicy keeps the two responsibilities clear.
- ScopedPlaylist retains folder grants across navigation. Injected loaders, device providers and trackers let tests exercise timing and failure paths without a physical DAC.

The main weakness is inconsistent ownership of asynchronous results. Load commits check their generation, but a queued playback event can survive cancellation. Hardware observations, polls and transition reads also lack a common ordering rule. Address these gaps before extracting more components.

| ID | Architectural recommendation | Follow-up |
| --- | --- | --- |
| A1 | Separate playlist metadata work and playback lifetime tasks from the controller. Keep transition decisions there. | [#49](https://github.com/sschwandter/AdaptiveMusicPlayer/issues/49) |
| A2 | Share command availability between menus and buttons while retaining independent observation for menus. | [#48](https://github.com/sschwandter/AdaptiveMusicPlayer/issues/48) |
| A3 | Coordinate hardware snapshots across observers, polls and transition reads. | [#46](https://github.com/sschwandter/AdaptiveMusicPlayer/issues/46) |
| A4 | Reuse playlist rows when only the elapsed time changes. | [#47](https://github.com/sschwandter/AdaptiveMusicPlayer/issues/47) |
| A5 | When editing nearby code, review the single-field playlist wrapper, forwarded store properties, test synchronization helpers and unused error cases. Check callers before removal. | Incremental maintenance |

## Findings and evidence

The priority reflects the suggested order of work. An inspection finding describes a code path. A risk still needs validation.

| ID | Priority | Finding | Evidence | Issue |
| --- | --- | --- | --- | --- |
| B1 | high | A queued finish can restart playback after Stop or override an opened file. | Reproduced with a test double | [#38](https://github.com/sschwandter/AdaptiveMusicPlayer/issues/38) |
| B2 | high | The component-prefixed tag produces a bundle version of 1.0. | Reproduced in two builds | [#39](https://github.com/sschwandter/AdaptiveMusicPlayer/issues/39) |
| B3 | high | The delegate is installed after play starts, leaving a gap for immediate callbacks. | Timing risk | [#40](https://github.com/sschwandter/AdaptiveMusicPlayer/issues/40) |
| B4 | medium | A pending DAC switch could finish after a replacement track starts. | Hardware risk | [#46](https://github.com/sschwandter/AdaptiveMusicPlayer/issues/46) |
| B5 | medium | Unknown device support produces contradictory banner and tooltip text. | Inspection | [#41](https://github.com/sschwandter/AdaptiveMusicPlayer/issues/41) |
| B6 | medium | An incidental picker error clears an active transition’s visible activity. | Inspection | [#42](https://github.com/sschwandter/AdaptiveMusicPlayer/issues/42) |
| B7 | medium | Title updates scale quadratically as the playlist grows. | Measured below | [#47](https://github.com/sschwandter/AdaptiveMusicPlayer/issues/47) |
| B8 | medium | External changes to mapped audio could invalidate playback data. | Conditional risk, no crash reproduced | [#50](https://github.com/sschwandter/AdaptiveMusicPlayer/issues/50) |
| B9 | low | Play is shown while the action cancels startup. | Inspection | [#43](https://github.com/sschwandter/AdaptiveMusicPlayer/issues/43) |
| B10 | low | Stop is disabled during a cancellable scan or load. | Usability gap | [#44](https://github.com/sschwandter/AdaptiveMusicPlayer/issues/44) |
| B11 | low | Height reductions may persist after switching to a shorter playlist. | UI risk | [#45](https://github.com/sschwandter/AdaptiveMusicPlayer/issues/45) |

### Playback reproduction

Load a two-track folder with a recording tracker. Yield a finish event, finish the stream and issue a new command in the same main-actor turn before the consumer resumes.

| Command | Expected | Observed |
| --- | --- | --- |
| Stop | First track stopped at zero | Second track playing |
| Open a replacement with a 50 ms importer delay | Replacement playing | Second track playing |

The tracker protects its own cleanup. The consumer still needs to reject events delivered to an obsolete session. Preserve both orderings as regression tests.

### Release reproduction

Both Debug and unsigned Release builds recorded `AdaptiveGitTag` as `AdaptiveMusicPlayer-v0.9.0`. Both `CFBundleShortVersionString` and `CFBundleVersion` read `1.0`. The [version script](../../tools/sync_git_tag_version.sh) strips a leading v and falls back to the marketing version when the component prefix remains.

### Playlist measurements

A temporary Debug probe on a Mac Studio committed synthetic playlists, dispatched one title per URL, then built ten content projections. Values are elapsed milliseconds. They exclude disk reads and SwiftUI rendering.

| Tracks | All title updates | Ten projections |
| ---: | ---: | ---: |
| 1,000 | 43 | 2.9 |
| 2,000 | 163 | 5.8 |
| 4,000 | 689 | 11.8 |

Each doubling roughly quadrupled the title processing time. Investigate linear membership searches and dictionary copying separately. Repeat the same measurements after changes.

## Verification and limits

Xcode reported 142 existing tests passed, zero failed and zero skipped, with 144 individual executions. The temporary playback probes failed as described above. The performance probe completed. The temporary probes were removed after review.

The unsigned Release build succeeded. Interactive UI automation, physical DAC switching, file mutation during playback and signed packaging were outside the verified results.

## Recommended sequence

1. [Playback & Release Reliability](https://github.com/sschwandter/AdaptiveMusicPlayer/milestone/1) — Land regression coverage and fix #38 and #39 first. Close the delegate gap, then address capability messaging and picker errors.
2. [Performance & Hardware Reliability](https://github.com/sschwandter/AdaptiveMusicPlayer/milestone/2) — Exercise delayed switches, measure playlist improvements and assess mapped reads using disposable files.
3. [Architecture & Usability](https://github.com/sschwandter/AdaptiveMusicPlayer/milestone/3) — Centralize command availability before changing Stop behavior. Address startup controls and window sizing. Extract task ownership after playback behavior is covered.

Use the [contribution workflow](../../CONTRIBUTING.md#issue-workflow) for each change. Release Please determines version numbers when changes reach main.
