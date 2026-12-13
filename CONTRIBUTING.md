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

## Sparkle updates

Release builds use Sparkle 2. Debug builds skip the updater unless you add `-EnableSparkle` to the scheme's launch arguments. Add `-SUEnableAutomaticChecks NO` to test the menu without scheduled checks. The player uses Sparkle's installer and downloader XPC services inside its sandbox.

CI builds a local Release app and runs `DERIVED_DATA_PATH=.build/DerivedData bash tools/ci/test_appcast.sh`. This tests feed generation and rejects a mismatched key using a temporary copy and disposable credentials. When upgrading Sparkle, refresh `AdaptiveMusicPlayer/Sparkle-LICENSE.txt` from the package artifact's `LICENSE`.

The signed release job uses the private Ed25519 key in the `SPARKLE_PRIVATE_KEY` Actions secret. Its matching public key is in `Configuration/Info.plist`. The original key is stored in the maintainer’s login Keychain under the account `at.schwandter.AdaptiveMusicPlayer`. This command prints the public key after resolving packages in the CI build directory.

```sh
.build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys --account at.schwandter.AdaptiveMusicPlayer -p
```

Keep an encrypted backup of the original key. Never commit or log it. Existing installations require the original signature to accept a ZIP update. See [Sparkle's signing guidance](https://sparkle-project.org/documentation/#3-segue-for-security-concerns) before changing any keys.

The release job signs the final stapled ZIP, verifies both signatures, then uploads the ZIP followed by `appcast.xml`. The [latest feed](https://github.com/sschwandter/AdaptiveMusicPlayer/releases/latest/download/appcast.xml) can be unavailable between release creation and upload. After publication, check the feed from the previous Sparkle-enabled release and verify that the app relaunches with the expected version. If an upload failed, recover the matching files from that run’s artifact. Changing either file invalidates its signature.

## Recovering a blocked release

If the release SHA is missing or differs from the tested commit, CI stops before signing or uploading. It also checks the actual tag checkout before installing signing credentials. Leave the release, tag and existing assets in place while investigating.

1. Save the failed run URL, tested commit, reported release SHA and tag. Identify the merged release PR, its merge commit and the successful test job for that commit.
2. Inspect the release author, creation time, target and assets with `gh release view "$tag" --json author,createdAt,targetCommitish,assets,url`. Resolve the actual remote commit with `git ls-remote --tags origin "refs/tags/$tag" "refs/tags/$tag^{}"`. For an annotated tag use the peeled `^{}` entry. The release target can name a branch.
3. Compare both SHAs with the release PR and workflow history. Confirm who created the tag and release, whether another run owns them and whether anyone has downloaded or distributed the assets. If ownership is uncertain, leave everything intact and involve a maintainer.
4. Correct the cause through a reviewed change. Prefer a new version through Release Please for a published or conflicting tag. Any cleanup requires separate maintainer approval after confirming ownership and preserving the evidence. Never move a published tag to make a check pass.
5. Verify the new run tested the same commit that the tag resolves to and confirm signing, notarization and upload succeeded. A rerun that reports no new release skips signing.

## Style

- Follow the existing Swift and SwiftUI patterns in the project.
- Keep orchestration in the existing session-controller and reducer flow unless there is a clear reason to move it.
- Prefer small, readable helpers over large rewrites.
- Add or update tests when behavior changes.
- Use Conventional Commit messages such as `fix: ...` and `feat: ...`.
