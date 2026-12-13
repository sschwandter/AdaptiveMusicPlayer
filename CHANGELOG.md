# Changelog

## [1.1.0](https://github.com/sschwandter/AdaptiveMusicPlayer/compare/AdaptiveMusicPlayer-v1.0.0...AdaptiveMusicPlayer-v1.1.0) (2026-12-13)


### Features

* add configurable startup folder with remembered track ([000ec0f](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/000ec0f790d4da90ce4cde265646b0ba144745f9))
* add signed automatic updates with Sparkle 2 ([f423dff](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/f423dff3a88d14b290c9d0b72063571a159da5a7))
* add signed automatic updates with Sparkle 2 ([2d67d04](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/2d67d043eda3ce074517fd8cf2ad34d9c7eb8b96)), closes [#102](https://github.com/sschwandter/AdaptiveMusicPlayer/issues/102)


### Bug Fixes

* resolve startup bookmarks asynchronously and preserve active transitions ([19fd2ef](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/19fd2efe10a9d6bfb7ce3c0c052a8ca1da6f08e5))
* restore the first playable track and preserve startup folder memory ([17823b2](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/17823b2672a1a93f60b498f69c40e98f20d0acf1))
* use SwiftUI property bindings to avoid a Swift 6.3 compiler crash ([f7df733](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/f7df7334d167a912f5930d741a85cda176537886))


### Performance Improvements

* make remembered track lookup cancellable ([2374503](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/237450350a763fba25ec2f7c231535edc692d564))

## [1.0.0](https://github.com/sschwandter/AdaptiveMusicPlayer/compare/AdaptiveMusicPlayer-v0.9.3...AdaptiveMusicPlayer-v1.0.0) (2026-12-13)

### Playlists

* The player window grows to show as many tracks as fit above the Dock. Shorter playlists shrink to fit, and the window remembers your manual height until you close it. ([#98](https://github.com/sschwandter/AdaptiveMusicPlayer/pull/98), [#94](https://github.com/sschwandter/AdaptiveMusicPlayer/pull/94))
* Opening a folder or dropping multiple files starts playback at the first playable track. Skipped tracks remain in the playlist for retry. ([#87](https://github.com/sschwandter/AdaptiveMusicPlayer/pull/87))
* Switching folders cancels the previous scan more promptly. Reopening a folder refreshes track titles, and large playlists update more efficiently as metadata arrives. ([#88](https://github.com/sschwandter/AdaptiveMusicPlayer/pull/88), [#89](https://github.com/sschwandter/AdaptiveMusicPlayer/pull/89), [#91](https://github.com/sschwandter/AdaptiveMusicPlayer/pull/91))

### Playback

* Error messages distinguish a file that failed to load from playback that failed to start or stopped unexpectedly. The banner offers a next step and shows more detail on hover. ([#96](https://github.com/sschwandter/AdaptiveMusicPlayer/pull/96))
* The sample-rate banner distinguishes closely spaced rates and reports a match accurately even when playback is stopped. ([#92](https://github.com/sschwandter/AdaptiveMusicPlayer/pull/92))

## [0.9.3](https://github.com/sschwandter/AdaptiveMusicPlayer/compare/AdaptiveMusicPlayer-v0.9.2...AdaptiveMusicPlayer-v0.9.3) (2026-12-12)


### Bug Fixes

* cancel suspended transitions when the playback owner is released ([6fd3193](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/6fd31937d883f310d70c4bc54bc31348c0edad0d))
* cancel suspended transitions when the playback owner is released ([426af54](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/426af5499ec5dc21fcb583a073c416850bf9c7de))
* clear transition activity when a dependency cancels independently ([b92a541](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/b92a5412d1c574465a7b4c5de6bfcebc4098dac1))
* clear transition activity when a dependency cancels independently ([fb297a6](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/fb297a697da3eadc0e49d5cee450d36fd9b0d257))
* enable Stop during scans and file loads ([3deb14b](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/3deb14bcae378cb5618c86f56ed458af5a1bd79d))
* enable Stop during scans and file loads ([0bfc16e](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/0bfc16e31bfe1b32ab72c59bd8a314b632e49221))
* isolate terminal playback callbacks by stream registration ([47ed57c](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/47ed57c5a332d3438f5b7dabc1faf9e33e7a7ad9))
* isolate terminal playback callbacks by stream registration ([489b5ef](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/489b5ef704939303b067b91a50b6b06a4a641b43))
* read the live playhead when delivering progress and transport commands ([6bb403b](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/6bb403bb771bc7a28daf42b36a3543a7646051b7))
* read the live playhead when delivering progress and transport commands ([358d3fc](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/358d3fc25958477768df78aafd129a84595d64da))
* recompute playlist height for the current screen and track count ([a58064b](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/a58064b6512db098cc02a55e6ff4d1697126c09c))
* recompute playlist height for the current screen and track count ([a093520](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/a093520fbb217c02d89b1f3b40950d11986582b1))
* show the cancellation action during playback startup ([5a41899](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/5a418996ef280b4588d0c11dffccd56adb386dff))
* show the cancellation action during playback startup ([b945e5c](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/b945e5c22f50a4cf6a5f68e733bbd4b4410b039a))
* synchronize the playhead before the first replay tick ([a5cb09a](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/a5cb09a7df58c2d573815f8fb89d9b138b147efe))
* synchronize the playhead before the first replay tick ([fa90d39](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/fa90d3981a91f884da4ea29c451b9d07c378f26c))

## [0.9.2](https://github.com/sschwandter/AdaptiveMusicPlayer/compare/AdaptiveMusicPlayer-v0.9.1...AdaptiveMusicPlayer-v0.9.2) (2026-12-12)


### Bug Fixes

* coordinate device snapshots and pending rate changes ([bb6bd00](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/bb6bd00518628a18529fa62c171836340d2842f1))
* coordinate device snapshots and pending rate changes ([eecbf3f](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/eecbf3fc348cd2cfd38fb90c2ff98b437a21c4c8))


### Performance Improvements

* index playlist titles and reuse rows across progress updates ([129b28a](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/129b28a71d1fb8b9f3c011caaf639da2e9d9a617))
* index playlist titles and reuse rows across progress updates ([633375d](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/633375da2ab91b532bed55b7594bedff801a9e10))

## [0.9.1](https://github.com/sschwandter/AdaptiveMusicPlayer/compare/AdaptiveMusicPlayer-v0.9.0...AdaptiveMusicPlayer-v0.9.1) (2026-12-12)


### Bug Fixes

* attach the playback delegate before starting audio ([f1fb768](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/f1fb7686b806184a6ae78c410cec4ce0f9bf8202))
* attach the playback delegate before starting audio ([98b206c](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/98b206c327682086ca87342e7daa8a4c0b3e0c98))
* derive and verify app versions from release tags ([4eeac3c](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/4eeac3ce81df5abf34aeb73a710a42eb2329d3fb))
* derive and verify app versions from release tags ([c5eebfa](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/c5eebfa9a007b863ee61043dee08ad70a026234a))
* distinguish unknown device capabilities from unsupported rates ([389feb8](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/389feb8cbef350a09442771c1f3dddc489d24b75))
* distinguish unknown device capabilities from unsupported rates ([a0d55c8](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/a0d55c8fc8a0cb0db56ddf41acffee307df2a94c))
* ignore queued events after playback cancellation ([640af18](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/640af188427a0aade8c52fb42deea99f6a6da38b))
* ignore queued events after playback cancellation ([a72a092](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/a72a092b850d8114512ac6c1ab4a096c864c5f3e))
* preserve active transitions on file picker errors ([0454b4e](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/0454b4e3d70013f65dc7f2e11718b9a4c5ab41fc))
* preserve active transitions on file picker errors ([eaefa1a](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/eaefa1ad73368f39a0b0acb35cd735be0625dd7e))

## [0.9.0](https://github.com/sschwandter/AdaptiveMusicPlayer/compare/AdaptiveMusicPlayer-v0.8.0...AdaptiveMusicPlayer-v0.9.0) (2026-11-28)


### Features

* auto-start playback on file and folder load via unified PlaybackPolicy ([942587b](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/942587bc0672ca54c0241af0281a96552b7827ee))
* keep player window within screen bounds on resize ([f38df54](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/f38df54daeb2f1e13e8876e1b96f33df1c4312f2))
* load playlist track titles asynchronously after load ([33ef5f0](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/33ef5f0eef12c265897ff20f5d9a8a5b37086e58))


### Bug Fixes

* address remaining UI command, CI script, and test review issues ([9064ddd](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/9064dddda995abf7f8fd02a7d29a39dee3e455ce))
* avoid layout recursion when fitting window to screen on resize ([a23935d](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/a23935d5e2e9a87f835a226dea6695e5e9724a15))
* Fixes and cleanups ([d6f88b9](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/d6f88b9d49917a26bc384f2a5683067840e4673a))
* harden playback failure handling, sample-rate ranges, and UI updates ([d5234a6](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/d5234a632179d54ee503215c1c220b83b7507c74))
* resolve playback lifecycle and playlist review findings ([3980e2a](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/3980e2ab0a76d2e7db4cc9c5e7c1ec42eab2e7a5))

## [0.8.0](https://github.com/sschwandter/AdaptiveMusicPlayer/compare/AdaptiveMusicPlayer-v0.7.4...AdaptiveMusicPlayer-v0.8.0) (2026-07-10)


### Features

* continue playback when the window closes, restore state on reopen ([dabe2ee](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/dabe2eee0b81c0f2fc07f8c450d725972b228a05))
* drag & drop files and folders onto the player window ([6eab040](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/6eab040eb79ca77ebcda2a10b50eede2de5e9c21))
* drag & drop files and folders onto the player window ([08737b4](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/08737b4e38adad60b9bcd8e06f14a8fa7d02e82b))
* make the player a single-window app ([8978715](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/897871510a33c58ce4de967b7648a8e4db05d04b))
* single-window app with playback that survives window close, plus task-lifetime, menu, and seek fixes ([bd2f560](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/bd2f56034b93bd9bf16c42e281412742b7e7acc4))


### Bug Fixes

* hold the security scope across the metadata title read ([533957b](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/533957b4333bbf15f93a7f0cd2aeaf55ca317233))
* hold the security scope across the metadata title read ([222792e](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/222792e2e8c39ef964e9fd5de2acafa32b1195e9)), closes [#19](https://github.com/sschwandter/AdaptiveMusicPlayer/issues/19)
* identity-check the stale-startup stop so it cannot stop a newer player ([5825712](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/5825712f7b1087280782d2072b9acbe60209c2cf))
* identity-check the stale-startup stop so it cannot stop a newer player ([a655e4c](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/a655e4c35fe535d9896b6bb4cb7a793f72c5267c)), closes [#21](https://github.com/sschwandter/AdaptiveMusicPlayer/issues/21)
* keep the app running when the player window closes ([b4429f9](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/b4429f9d5010101abe291be97d83de336ac13a5e))
* prevent stale progress-tracking cleanup from clobbering a newer session ([fac194a](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/fac194a27ba4f8669471b3ae8f0b796baf638248))
* prevent stale progress-tracking cleanup from clobbering a newer session ([5f2aa22](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/5f2aa224970cf1c4f5c71c8813b60d3d6997231a))
* reset playback position to start on stop ([da2239d](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/da2239d6e5471bf4791910c9863aa916bcdbacda))
* reset playback position to start on stop ([0ec3beb](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/0ec3bebf7dd829e5b0d91f7f52f8e68de2b8652d))
* stop menu flicker and crash from focused-value churn ([32925a2](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/32925a2e4e49be32df7d2a7b69c9a3165b5b154d))
* stop playback outliving its window and unstick seek latch ([af6d703](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/af6d7038e9f1f6ddebac91a8acd427fed66c28e7))
* suppress stale load completions after a replacing load takes over ([d5417bc](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/d5417bc840770a57ea4789a7141c89e166e693bb))
* suppress stale load completions after a replacing load takes over ([eca14ff](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/eca14ffa7ea6d71ffafa81fe9461c6f96954d07a))
* tighten playback cancellation, error mapping, and task lifetimes ([2130bf0](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/2130bf07edee05b377e0b6fb5d0b785d66702f11))

## [0.7.4](https://github.com/sschwandter/AdaptiveMusicPlayer/compare/AdaptiveMusicPlayer-v0.7.3...AdaptiveMusicPlayer-v0.7.4) (2026-05-02)


### Bug Fixes

* trigger release pipeline ([c150492](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/c150492b77f9e9e5a4a3742105d32b18ad3d60e4))

## [0.7.3](https://github.com/sschwandter/AdaptiveMusicPlayer/compare/AdaptiveMusicPlayer-v0.7.2...AdaptiveMusicPlayer-v0.7.3) (2026-05-02)


### Bug Fixes

* test release pipeline ([e924697](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/e9246971bf1baace748c10458944d72f8f00d927))

## [0.7.2](https://github.com/sschwandter/AdaptiveMusicPlayer/compare/AdaptiveMusicPlayer-v0.7.1...AdaptiveMusicPlayer-v0.7.2) (2026-05-02)


### Bug Fixes

* tolerate prepare failure in playback tests ([6c0309c](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/6c0309c789d8ba78d134e83e46d1b468b03ba3e5))

## [0.7.1](https://github.com/sschwandter/AdaptiveMusicPlayer/compare/AdaptiveMusicPlayer-v0.7.0...AdaptiveMusicPlayer-v0.7.1) (2026-05-02)


### Bug Fixes

* stabilize playback after sample rate switch ([7b78732](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/7b787327021b95d7a1bf51625788e4500de75fb7))

## [0.7.0](https://github.com/sschwandter/AdaptiveMusicPlayer/compare/AdaptiveMusicPlayer-v0.6.1...AdaptiveMusicPlayer-v0.7.0) (2026-05-02)


### Features

* Phase 2 - AsyncStream modernization with debounce ([47c3670](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/47c36709cc246231fb397b4aa0d132915e8b0014))


### Bug Fixes

* clean up playback finish lifecycle and add review guide ([2ff3172](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/2ff3172294ed0287a25a20f2e7f825f3ddba9c37))
* load audio sessions off main actor ([bf8df2a](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/bf8df2a99acbd03c58d75332eb56908799f488aa))
* remove unsafe observer isolation and harden folder/workflow handling ([0edc485](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/0edc485c2630344d082b7b3e35e58ca46cb8a52b))
* replace invalid playhead symbol ([1e3077f](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/1e3077fe14f12645cae007eafc29ca5ef8637cda))
* restore folder load observation updates ([3cc290f](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/3cc290f0c47352b4fc38b097d9ec76e84051ab85))
* restore live progress updates and offload folder scanning ([92c0010](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/92c001068c3bad4262f1a957c8cbf6237650c528))

## [0.6.1](https://github.com/sschwandter/AdaptiveMusicPlayer/compare/AdaptiveMusicPlayer-v0.6.0...AdaptiveMusicPlayer-v0.6.1) (2026-04-21)


### Bug Fixes

* isolate hardware observation and sample rate access ([2be2422](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/2be24227aa1ae72d29d732a4054c576cf2297ed5))

## [0.6.0](https://github.com/sschwandter/AdaptiveMusicPlayer/compare/AdaptiveMusicPlayer-v0.5.2...AdaptiveMusicPlayer-v0.6.0) (2026-04-17)


### Features

* trigger a fresh release after notarization retry ([6f991a9](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/6f991a9bda6513035ac69314bda476746faa8681))


### Bug Fixes

* **ci:** force node24 for release-please ([b0e3c88](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/b0e3c88389284aa81375b0d97c7793a4be82c71b))

## [0.5.2](https://github.com/sschwandter/AdaptiveMusicPlayer/compare/AdaptiveMusicPlayer-v0.5.1...AdaptiveMusicPlayer-v0.5.2) (2026-04-17)


### Bug Fixes

* build signed app in release-please workflow ([bd57b08](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/bd57b08edd0d2822711b52d1f5b38166f4fc0147))

## [0.5.1](https://github.com/sschwandter/AdaptiveMusicPlayer/compare/AdaptiveMusicPlayer-v0.5.0...AdaptiveMusicPlayer-v0.5.1) (2026-04-17)


### Bug Fixes

* canonicalize finder test URLs in CI ([e6da255](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/e6da255aa0bd47429f6c48831f28c36b0fb6abc8))
* gate release-please on successful CI ([8ca111b](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/8ca111b33fda5c89bab666223de3edd727133741))

## [0.5.0](https://github.com/sschwandter/AdaptiveMusicPlayer/compare/AdaptiveMusicPlayer-v0.4.0...AdaptiveMusicPlayer-v0.5.0) (2026-04-17)


### Features

* redesign sample rate status feedback in the player UI ([c03aef7](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/c03aef7c4b436877c6eeb0d86092a27ec236312f))

## [0.4.0](https://github.com/sschwandter/AdaptiveMusicPlayer/compare/AdaptiveMusicPlayer-v0.3.0...AdaptiveMusicPlayer-v0.4.0) (2026-04-04)


### Features

* context menu for current track: show in finder ([a717e46](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/a717e463029cf8d3903b14d8de847caab5583b6f))


### Bug Fixes

* remaing changes for show in finder feature ([95c7b86](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/95c7b864b8880e8f9a5cfca0bc1ee0e1b907b93d))

## [0.3.0](https://github.com/sschwandter/AdaptiveMusicPlayer/compare/AdaptiveMusicPlayer-v0.2.0...AdaptiveMusicPlayer-v0.3.0) (2026-04-01)


### Features

* show remaining playback time ([3153de7](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/3153de71b9b7c057c67852e320c6d91030af3599))


### Bug Fixes

* clarify release testing workflow ([afa78ef](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/afa78efc52a90f9450fa00932c27458a0655245b))
* note release-please permissions requirement ([43c29ef](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/43c29ef48c67e2fb87a805fea332fb9061d56502))
* sync remaining time with playback progress ([7e35a11](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/7e35a1178effa8da0bb9c6770b2adb5c7ad6a1cc))
* use supported release-please action ([cabf9be](https://github.com/sschwandter/AdaptiveMusicPlayer/commit/cabf9be225752d6dddbfb81568922c64f16ad595))
