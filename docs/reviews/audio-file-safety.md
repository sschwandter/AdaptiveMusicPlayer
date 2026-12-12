# Audio file loading investigation · issue #50

**Keep `.mappedIfSafe` for now.** On this Mac it reduced startup peak resident memory by about 66 MiB for WAV and 39 MiB for Apple Lossless. Both read strategies survived the same file changes. These results cover a local filesystem and one OS version. They cannot establish that all mapped files remain safe after an external edit.

## Reproduction

Run `python3 tools/probe_audio_reads.py` from the repository root on macOS with Swift, Python 3.9+ and an available audio output. The [runner](../../tools/probe_audio_reads.py) generates temporary 180-second stereo 96 kHz 16-bit low-amplitude noise, adds a WAV INFO title and uses afconvert for Apple Lossless. Each [Swift process](../../tools/audio_read_probe.swift) tests a fresh copy. Only its private copy is modified. Player volume is zero. The probe leaves the system volume and device rate alone.

This is an opt-in experiment outside CI. File mutation can cause a process fault on some systems. The runner reports a nonzero result for child failures, changed bytes or stopped playback. It uses no files from a music library.

## Startup observations

Mac Studio, macOS 26.7.3, 12 December 2026. Median of three separate processes per combination. Each run opened a newly copied local file, so these are warm-cache observations. Start time includes reading the data, constructing AVAudioPlayer, preparing it and returning from play(). Peak RSS is the process high-water mark at that point, before inspecting player data.

| Format | Bytes | Read option | Read (ms) | Start (ms) | Peak RSS (MiB) |
| --- | ---: | --- | ---: | ---: | ---: |
| WAV | 69,120,070 | mappedIfSafe | 0.06 | 87.91 | 29.38 |
| WAV | 69,120,070 | full read | 10.71 | 99.37 | 94.94 |
| ALAC in M4A | 41,220,044 | mappedIfSafe | 0.07 | 99.23 | 31.30 |
| ALAC in M4A | 41,220,044 | full read | 6.52 | 99.32 | 70.20 |

The initial Data buffer had a virtual memory region associated with the source file for every mapped run. Full reads returned no associated pathname. Foundation may choose a different strategy elsewhere. The baseline player.data accessor exposed a different address with no file path for both options. That observation does not establish when or whether the decoder copies its input. Mapped reads can defer I/O, and the small sample and variable startup latency preclude a general speed claim.

## Changes during playback

After play() returned, each mutation process changed its private file, sought to 179 seconds, waited 200 ms, and checked playback state and a sample byte from player.data against the pristine source. The getter was first called after mutation to avoid a diagnostic copy affecting the test.

| Independent operation | WAV | ALAC |
| --- | --- | --- |
| Atomic replacement with a one-byte file | Both passed | Both passed |
| In-place byte edit at 75% of the file | Both passed | Both passed |
| Truncation to 1,024 bytes | Both passed | Both passed |
| Edit the last WAV title character | Both passed | Inapplicable |

All 14 mutation runs stayed in playback around 179.2 seconds with the sampled byte unchanged. No crash was reproduced. The checks do not compare decoded samples or cover the full duration, network storage, removable media or edits before player construction. No failure-specific follow-up was warranted.

A full read offers a stable byte snapshot once the read completes, at a measurable memory cost. If very large recordings cause memory pressure, evaluate streaming separately with startup, seeking, sandbox access lifetime and mid-playback file changes included. Revisit this decision if a real failure or different platform behavior emerges.
