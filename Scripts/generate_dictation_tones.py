#!/usr/bin/env python3
"""Generate the cues EvenPhrase plays through external audio when dictation starts and stops.

Each cue is two soft mallet notes, rising to start and falling to stop. A note sums the partials of
a tuned bar, so its brightness fades faster than its pitch, and a small stereo room gives it space.
The start cue stays short because capture records silence while it plays.
"""

from array import array
import math
from pathlib import Path
import random
import sys
import wave


KEYBOARD = Path(__file__).resolve().parents[1] / "EvenPhraseKeyboard"
SAMPLE_RATE = 48_000
# Cues play at media volume, so they peak well below full scale.
PEAK = 0.2
ATTACK = 0.003
FADE = 0.04

# Tuned-bar partials: frequency ratio, level, and decay time relative to the fundamental's.
PARTIALS = ((1.0, 1.0, 1.0), (4.0, 0.16, 0.3), (10.0, 0.035, 0.12))
MALLET_LEVEL = 0.03
MALLET_LENGTH = 0.004

ROOM_SCALE = 0.6
ROOM_FEEDBACK = 0.7
ROOM_DAMPING = 0.4
ROOM_LEVEL = 0.15
ROOM_PREDELAY = 0.006
# Freeverb's comb and allpass lengths at 44.1 kHz, and its right-channel offset.
COMBS = (1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617)
ALLPASSES = (556, 441, 341, 225)
STEREO_SPREAD = 23

C5, G5 = 523.25, 783.99
CUES = {
    "DictationStart.wav": {
        "notes": ((C5, 0.8), (G5, 1.0)), "gap": 0.07, "decay": 0.10, "length": 0.26,
    },
    "DictationStop.wav": {
        "notes": ((G5, 1.0), (C5, 0.85)), "gap": 0.09, "decay": 0.14, "length": 0.5,
    },
}


def mallet_burst():
    """A short, softened noise burst for the moment the mallet meets the bar."""
    noise = random.Random(7)
    count = round(MALLET_LENGTH * SAMPLE_RATE)
    smoothing = math.exp(-2 * math.pi * 2_500 / SAMPLE_RATE)
    burst, state = [], 0.0
    for index in range(count):
        state = (1 - smoothing) * noise.uniform(-1, 1) + smoothing * state
        burst.append(state * (1 - index / count) ** 2)
    scale = MALLET_LEVEL / max(map(abs, burst))
    return [sample * scale for sample in burst]


def note(frequency, time, decay):
    if time < 0:
        return 0.0
    attack = 0.5 - 0.5 * math.cos(math.pi * min(1.0, time / ATTACK))
    value = sum(
        level * math.exp(-time / (decay * relative)) * math.sin(2 * math.pi * frequency * ratio * time)
        for ratio, level, relative in PARTIALS
    )
    return attack * value


class Comb:
    def __init__(self, length):
        self.buffer = [0.0] * length
        self.index = 0
        self.filtered = 0.0

    def process(self, sample):
        output = self.buffer[self.index]
        self.filtered = output * (1 - ROOM_DAMPING) + self.filtered * ROOM_DAMPING
        self.buffer[self.index] = sample + self.filtered * ROOM_FEEDBACK
        self.index = (self.index + 1) % len(self.buffer)
        return output


class Allpass:
    def __init__(self, length):
        self.buffer = [0.0] * length
        self.index = 0

    def process(self, sample):
        delayed = self.buffer[self.index]
        self.buffer[self.index] = sample + delayed * 0.5
        self.index = (self.index + 1) % len(self.buffer)
        return delayed - sample


def room(dry, offset):
    def length(samples):
        return round((samples + offset) * ROOM_SCALE * SAMPLE_RATE / 44_100)

    combs = [Comb(length(samples)) for samples in COMBS]
    allpasses = [Allpass(length(samples)) for samples in ALLPASSES]
    predelay = round(ROOM_PREDELAY * SAMPLE_RATE)
    wet = []
    for index in range(len(dry)):
        sample = dry[index - predelay] if index >= predelay else 0.0
        value = sum(comb.process(sample) for comb in combs) / len(combs)
        for allpass in allpasses:
            value = allpass.process(value)
        wet.append(value)
    return wet


def render(notes, gap, decay, length):
    count = round(length * SAMPLE_RATE)
    dry = [0.0] * count
    burst = mallet_burst()
    for step, (pitch, velocity) in enumerate(notes):
        start = round(step * gap * SAMPLE_RATE)
        for index in range(start, count):
            dry[index] += velocity * note(pitch, (index - start) / SAMPLE_RATE, decay)
        for index, sample in enumerate(burst):
            if start + index < count:
                dry[start + index] += velocity * sample

    left, right = room(dry, 0), room(dry, STEREO_SPREAD)
    fade_count = round(FADE * SAMPLE_RATE)
    frames = []
    for index in range(count):
        remaining = count - 1 - index
        fade = 0.5 - 0.5 * math.cos(math.pi * remaining / fade_count) if remaining < fade_count else 1
        frames.append(((dry[index] + ROOM_LEVEL * left[index]) * fade,
                       (dry[index] + ROOM_LEVEL * right[index]) * fade))
    scale = PEAK * 32_767 / max(abs(sample) for frame in frames for sample in frame)
    return array("h", (round(sample * scale) for frame in frames for sample in frame))


def write_cue(path, samples):
    if sys.byteorder == "big":
        samples.byteswap()
    with wave.open(str(path), "wb") as file:
        file.setnchannels(2)
        file.setsampwidth(2)
        file.setframerate(SAMPLE_RATE)
        file.writeframes(samples.tobytes())


if __name__ == "__main__":
    for name, cue in CUES.items():
        write_cue(KEYBOARD / name, render(**cue))
