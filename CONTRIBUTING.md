# Contributing

Thanks for your interest in contributing to Adaptive Music Player.

## Before You Start

- Please open an issue first for significant changes.
- Keep pull requests focused and small when possible.
- Make sure the app builds and tests pass before submitting.

## Development Setup

1. Open `AdaptiveMusicPlayer.xcodeproj` in Xcode.
2. Use the `AdaptiveMusicPlayer` scheme.
3. Enable the tracked Git hooks with `git config core.hooksPath .githooks`.
4. Run unit tests with:

```sh
xcodebuild test -project AdaptiveMusicPlayer.xcodeproj -scheme AdaptiveMusicPlayer -destination 'platform=macOS' -only-testing:AdaptiveMusicPlayerTests
```

The repository currently tracks a `commit-msg` hook under `.githooks/` to help enforce Conventional Commit messages.

## Issue Workflow

1. Pick an issue and check its acceptance criteria, evidence and milestone. For a risk, record what you can reproduce before changing behavior.
2. Branch from current `main` for one focused change. Use a short name such as `fix/38-stale-playback-events`.
3. Add a regression test for a bug, implement the change and run the relevant tests. Use a Conventional Commit such as `fix: prevent stale playback events from overriding stop`.
4. Open a pull request against `main`. Use `Closes #38` when the change completes issue 38. Use `Refs #38` for partial work or a related investigation.
5. Review the diff and CI results before merging. After merge, check issue status and remove the merged branch. Release Please handles release proposals.

Review snapshots preserve the original findings. Track current work in GitHub Issues. See the [12 December 2026 review](docs/reviews/2026-12-12-code-review.md) for an example.

## Pull Requests

- Describe the user-facing change clearly.
- Mention testing performed.
- Include screenshots for UI changes when helpful.
- Avoid unrelated refactors in the same PR.
- Releases are created from `main` with `release-please` plus the GitHub release jobs; do not create release tags manually.
- For review expectations, see `docs/REVIEW-GUIDELINES.md`.

## Style

- Follow the existing Swift and SwiftUI patterns in the project.
- Keep orchestration in the existing session-controller and reducer flow unless there is a clear reason to move it.
- Prefer small, readable helpers over large rewrites.
- Add or update tests when behavior changes.
- Use Conventional Commit messages such as `fix: ...` and `feat: ...`.
