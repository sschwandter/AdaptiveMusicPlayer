"""Run disposable, muted macOS audio-read comparisons in isolated processes."""
from pathlib import Path
import os
import random
import struct
import subprocess
import tempfile
import wave


def generate_wave(path):
    rng = random.Random(47)
    with wave.open(str(path), "wb") as track:
        track.setparams((2, 2, 96000, 0, "NONE", "NONE"))
        for _ in range(180):
            # Low-amplitude signed 16-bit samples, in addition to the player's mute.
            samples = bytearray(rng.randbytes(96000 * 4))
            samples[1::2] = samples[1::2].translate(bytes([0, 255] * 128))
            track.writeframesraw(samples)
    # Add a RIFF INFO title whose final printable byte is at offset -2.
    with path.open("r+b") as track:
        track.seek(0, os.SEEK_END)
        track.write(b"LIST" + struct.pack("<I", 18) + b"INFOINAM" + struct.pack("<I", 6) + b"Title\0")
        size = track.tell()
        track.seek(4)
        track.write(struct.pack("<I", size - 8))


def main():
    with tempfile.TemporaryDirectory() as work:
        root = Path(work)
        probe = root / "probe"
        subprocess.run(["swiftc", "-O", Path(__file__).with_name("audio_read_probe.swift"),
                        "-o", probe], check=True)
        wav = root / "track.wav"
        alac = root / "track.m4a"
        generate_wave(wav)
        subprocess.run(["afconvert", "-f", "m4af", "-d", "alac", wav, alac], check=True)
        print("format strategy operation bytes dataRegion playerRegion shared readMs startMs peakMiB result state time", flush=True)
        failures = []
        for source in (wav, alac):
            operations = ["baseline"] * 3 + ["replace", "rewrite", "truncate"]
            if source == wav:
                operations.append("metadata")
            for operation in operations:
                for strategy in ("mappedIfSafe", "full"):
                    result = subprocess.run([probe, source, strategy, operation], capture_output=True,
                                            env={**os.environ, "TMPDIR": work}, text=True, timeout=30)
                    print(source.suffix, result.stdout.strip(), flush=True)
                    if result.returncode or (operation != "baseline" and "unchanged playing" not in result.stdout):
                        failures.append((source.suffix, strategy, operation, result.returncode, result.stderr[:300]))
        if failures:
            raise SystemExit(f"Probe failures {failures}")


if __name__ == "__main__":
    main()
