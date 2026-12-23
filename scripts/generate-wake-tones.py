#!/usr/bin/env python3
"""Regenerate the two mono PCM alarm sounds bundled with the iOS app."""

from array import array
from math import exp, pi, sin, sqrt
from pathlib import Path
import sys
import wave

OUTPUT = Path(__file__).resolve().parents[1] / "app" / "Tagwerk" / "Alarm"
SAMPLE_RATE = 22050
STAGE_SECONDS = 6
# Each phrase lasts a whole number of samples. The last stage also loops independently in the app.
STAGES = (
    # Notes per phrase, gain, decay, second harmonic.
    (12, 0.66, 3.40, 0.12),
    (18, 0.75, 2.45, 0.20),
    (24, 0.83, 1.65, 0.26),
    (36, 0.92, 0.95, 0.31),
)
MELODIES = {
    "Dawn": (440.00, 554.37, 659.25, 880.00, 659.25, 554.37),
    "Rise": (659.25, 880.00, 987.77, 1318.51, 987.77, 880.00),
}


def render(melody: tuple[float, ...]) -> array:
    samples = array("h")
    levels = []
    for count, gain, decay, harmonic in STAGES:
        phrase = array("h")
        frames = STAGE_SECONDS * SAMPLE_RATE
        for note in range(count):
            length = frames * (note + 1) // count - frames * note // count
            frequency = melody[note % len(melody)]
            for index in range(length):
                seconds = index / SAMPLE_RATE
                # Short ramps around each note avoid clicks without delaying the first audible signal.
                envelope = min(1.0, seconds / 0.006, (length - 1 - index) / (0.012 * SAMPLE_RATE))
                phase = 2 * pi * frequency * seconds
                tone = (1 - harmonic) * sin(phase) + harmonic * sin(2 * phase)
                sample = gain * envelope * exp(-decay * index / length) * tone
                phrase.append(round(sample * 32767))
        assert len(phrase) == STAGE_SECONDS * SAMPLE_RATE
        levels.append(sqrt(sum(value**2 for value in phrase) / len(phrase)) / 32767)
        samples.extend(phrase)
    assert all(earlier < later for earlier, later in zip(levels, levels[1:]))
    print("  RMS by stage", *(f"{value:.3f}" for value in levels))
    if sys.byteorder == "big":
        samples.byteswap()
    return samples


def write(name: str, samples: array) -> None:
    path = OUTPUT / f"{name}.wav"
    print(f"Writing {path.name}")
    with wave.open(str(path), "wb") as track:
        track.setparams((1, 2, SAMPLE_RATE, len(samples), "NONE", "not compressed"))
        track.writeframes(samples.tobytes())


def main() -> None:
    for name, melody in MELODIES.items():
        samples = render(melody)
        write(name, samples)
        if name == "Rise":
            write("Pulse", samples[-STAGE_SECONDS * SAMPLE_RATE :])


if __name__ == "__main__":
    main()
