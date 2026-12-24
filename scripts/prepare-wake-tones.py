#!/usr/bin/env python3
"""Retime and level the app's original three-second alarm for the four wake stages."""

from array import array
from math import sqrt
from pathlib import Path
import sys
import wave

APP = Path(__file__).resolve().parents[1] / "app" / "Tagwerk"
ORIGINAL = APP / "Assets.xcassets" / "WakeBackup.dataset" / "Original.wav"
RATE = 22050
STAGE = 6 * RATE
LEVELS = (0.62, 0.74, 0.85, 0.96)
# The variants start at different speeds and converge on the same sustained loop.
REPETITIONS = {"Dawn": (2, 3, 4, 6), "Rise": (3, 4, 5, 6)}


def read_original() -> array:
    with wave.open(str(ORIGINAL), "rb") as track:
        if (track.getnchannels(), track.getsampwidth(), track.getframerate(), track.getnframes()) != (1, 2, RATE, 3 * RATE):
            raise ValueError("Expected the original three-second Tagwerk alarm, 16-bit mono at 22050 Hz")
        samples = array("h", track.readframes(track.getnframes()))
    if sys.byteorder == "big":
        samples.byteswap()
    return samples


def stage(original: array, repetitions: int, level: float) -> array:
    length, remainder = divmod(STAGE, repetitions)
    if remainder:
        raise ValueError("The clip must repeat exactly within one stage")
    gain = level * 32767 / max(map(abs, original))
    clip = array("h")
    for frame in range(length):
        # Linear interpolation keeps the original waveform and timing within each pass.
        index, fraction = divmod(frame * len(original), length)
        value = original[index]
        if fraction:
            value += (original[index + 1] - value) * fraction / length
        clip.append(round(value * gain))
    return clip * repetitions


def write(path: Path, samples: array) -> None:
    print(f"Writing {path.name}")
    if sys.byteorder == "big":
        samples.byteswap()
    with wave.open(str(path), "wb") as track:
        track.setparams((1, 2, RATE, len(samples), "NONE", "not compressed"))
        track.writeframes(samples.tobytes())


def main(output: Path = APP / "Alarm") -> None:
    original = read_original()
    for name, repetitions in REPETITIONS.items():
        samples = array("h")
        for index, passes in enumerate(repetitions):
            resized = stage(original, passes, LEVELS[index])
            rms = sqrt(sum(value**2 for value in resized) / len(resized)) / 32767
            print(f"{name} stage {index + 1}: {passes} passes, RMS {rms:.3f}")
            samples.extend(resized)
        write(output / f"{name}.wav", samples)
    write(output / "Pulse.wav", stage(original, REPETITIONS["Rise"][-1], LEVELS[-1]))


if __name__ == "__main__":
    main()
