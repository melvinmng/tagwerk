"""Verify the bundled waveforms without an audio device."""

from array import array
import contextlib
import io
from pathlib import Path
import runpy
import tempfile
import unittest
import wave

ROOT = Path(__file__).resolve().parents[2]
SOUNDS = ROOT / "app" / "Tagwerk" / "Alarm"
RATE = 22050
STAGE = 6 * RATE


def samples(path):
    with wave.open(str(path), "rb") as track:
        if (track.getnchannels(), track.getsampwidth(), track.getframerate()) != (1, 2, RATE):
            raise ValueError(f"{path.name} must be 16-bit mono at {RATE} Hz")
        return array("h", track.readframes(track.getnframes()))


class WakeToneTests(unittest.TestCase):
    def test_bundled_audio_matches_the_generator(self):
        generate = runpy.run_path(str(ROOT / "scripts" / "generate-wake-tones.py"))["main"]
        with tempfile.TemporaryDirectory() as folder, contextlib.redirect_stdout(io.StringIO()):
            generate(Path(folder))
            for name in ("Rise.wav", "Dawn.wav", "Pulse.wav"):
                with self.subTest(file=name):
                    shipped, rendered = samples(SOUNDS / name), samples(Path(folder) / name)
                    self.assertEqual(len(shipped), len(rendered))
                    # Permit one quantization step for platform differences in the math library.
                    self.assertLessEqual(max(abs(x - y) for x, y in zip(shipped, rendered)), 1)

    def test_each_stage_has_more_attacks_and_the_loop_keeps_the_final_stage(self):
        for name in ("Rise.wav", "Dawn.wav"):
            signal = samples(SOUNDS / name)
            self.assertEqual(len(signal), 4 * STAGE)
            for index, attacks in enumerate([12, 18, 24, 36]):
                with self.subTest(file=name, stage=index + 1):
                    phrase = signal[STAGE * index:STAGE * (index + 1)]
                    # Five-millisecond peak windows distinguish attacks from individual wave cycles.
                    width = round(RATE / 200)
                    loud = [max(map(abs, phrase[i:i + width])) > 0.36 * 32768
                            for i in range(0, STAGE, width)]
                    self.assertEqual(sum(value and (i == 0 or not loud[i - 1]) for i, value in enumerate(loud)), attacks)
        self.assertEqual(samples(SOUNDS / "Pulse.wav"), samples(SOUNDS / "Rise.wav")[-STAGE:])
