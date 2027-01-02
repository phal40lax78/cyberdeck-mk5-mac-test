"""Makes the overlay's built-in sounds, native/overlay/sounds/*.wav.

    py tools/make_sounds.py [OUT_DIR]

Every sound is computed here from sines and noise: nothing is sampled, so
the files are this repo's own (docs/sound-spec.md, D1). The same script
gives the same bytes. Peaks are full scale; how loud a slot plays is
sound.rs's `Slot::level`.
"""

import math
import random
import struct
import sys
import wave
from pathlib import Path

RATE = 44100


def env(t, length, attack=0.002, curve=5.0):
    """A quick rise, then an exponential fall that ends at silence."""
    if t < 0 or t >= length:
        return 0.0
    rise = min(1.0, t / attack)
    tail = min(1.0, (length - t) / 0.008)
    return rise * tail * math.exp(-curve * t / length)


def tone(out, start, length, f0, f1=None, gain=1.0, curve=5.0, fm=0.0, ratio=2.0):
    """A sine gliding f0 to f1, with an optional FM bite that fades first."""
    f1 = f0 if f1 is None else f1
    phase = mod = 0.0
    at = int(start * RATE)
    for i in range(int(length * RATE)):
        t = i / RATE
        f = f0 * (f1 / f0) ** (t / length)
        phase += 2 * math.pi * f / RATE
        mod += 2 * math.pi * f * ratio / RATE
        bite = fm * math.exp(-9 * t / length)
        out[at + i] += gain * env(t, length, curve=curve) * math.sin(phase + bite * math.sin(mod))


def noise(out, start, length, low, high, gain=1.0, curve=7.0, seed=1):
    """Noise between two one-pole filters: the click and the static."""
    rnd = random.Random(seed)
    a, b = (1 - math.exp(-2 * math.pi * f / RATE) for f in (high, low))
    smooth = slow = 0.0
    at = int(start * RATE)
    for i in range(int(length * RATE)):
        smooth += a * (rnd.uniform(-1, 1) - smooth)
        slow += b * (smooth - slow)
        out[at + i] += gain * env(i / RATE, length, 0.0005, curve) * (smooth - slow)


def card_open(o):
    noise(o, 0, 0.02, 3000, 12000, 0.6)
    tone(o, 0.004, 0.08, 1100, 1900, 0.8, fm=0.8)


def card_close(o):
    noise(o, 0, 0.02, 2000, 9000, 0.5)
    tone(o, 0.004, 0.11, 1500, 760, 0.8, fm=0.8)


def press(o):
    noise(o, 0, 0.015, 2500, 12000, 1.0)
    tone(o, 0, 0.055, 1760, 1660, 0.7, fm=1.2)


def refused(o):
    for start in (0, 0.095):
        tone(o, start, 0.085, 196, 185, 0.9, 3, fm=2.5, ratio=1.41)
        noise(o, start, 0.05, 300, 2500, 0.5, seed=3)


def ask(o):
    # two rising calls, the second higher, each with its octave
    for start, f in ((0, 880), (0.16, 1318.5)):
        noise(o, start, 0.02, 3000, 12000, 0.4, seed=5)
        length = 0.15 if start == 0 else 0.42
        tone(o, start, length, f, f, 1.0, 4, fm=1.6)
        tone(o, start, length, f * 2, f * 2, 0.35, 6)


def sent(o):
    noise(o, 0, 0.2, 800, 7000, 0.7, 3, seed=7)
    tone(o, 0, 0.3, 420, 1680, 0.9, 3, fm=0.7)


def reset(o):
    for i, f in enumerate((523.3, 784.0, 1046.5)):
        tone(o, i * 0.07, 0.28, f, f, 0.8, 5, fm=0.6)


def complete(o):
    noise(o, 0, 0.12, 200, 3000, 0.8, seed=9)
    tone(o, 0, 0.25, 110, 82, 0.9, 4, fm=1.0)
    for i, f in enumerate((587.3, 880.0, 1174.7)):
        tone(o, 0.05 + i * 0.075, 0.45, f, f, 0.7, 4, fm=0.9)
        tone(o, 0.05 + i * 0.075, 0.45, f * 1.006, f * 1.006, 0.35, 4)


def quest_new(o):
    # a riser, then a fifth that opens: something begins
    noise(o, 0, 0.16, 600, 6000, 0.5, 2, seed=11)
    tone(o, 0, 0.18, 293.7, 587.3, 0.7, 2, fm=0.6)
    for start, f in ((0.14, 587.3), (0.24, 880.0)):
        tone(o, start, 0.36, f, f, 0.8, 4, fm=1.1)
        tone(o, start, 0.36, f * 1.006, f * 1.006, 0.35, 4)


def quest_failed(o):
    # a buzz, then two steps down that sag at their ends
    noise(o, 0, 0.09, 300, 3500, 0.7, 4, seed=13)
    tone(o, 0, 0.12, 155.6, 147, 0.9, 3, fm=2.5, ratio=1.41)
    for start, f in ((0.12, 440.0), (0.28, 311.1)):
        tone(o, start, 0.36, f, f * 0.94, 0.8, 4, fm=1.3)
        tone(o, start, 0.36, f / 2, f * 0.47, 0.5, 3)


def flatlined(o):
    # one heartbeat, then the line that does not stop
    noise(o, 0, 0.14, 60, 900, 0.9, 5, seed=15)
    tone(o, 0, 0.3, 98, 49, 1.0, 4, fm=0.8)
    tone(o, 0.17, 0.77, 987.8, 987.8, 0.55, 0.8)
    tone(o, 0.17, 0.77, 990.8, 990.8, 0.25, 0.8)


def level_up(o):
    # a swell, a fifth that climbs three times as the badge's chevron does,
    # and a glitter falling off its top
    noise(o, 0, 0.2, 300, 5000, 0.5, 2, seed=21)
    tone(o, 0, 0.2, 98, 146.8, 0.8, 2, fm=0.8)
    for i, f in enumerate((440.0, 587.3, 880.0)):
        tone(o, 0.04 + i * 0.09, 0.32, f, f, 0.6, 4, fm=1.0)
        tone(o, 0.04 + i * 0.09, 0.32, f * 1.5, f * 1.5, 0.4, 4)
    for i, f in enumerate((3520.0, 2637.0, 1760.0)):
        tone(o, 0.48 + i * 0.05, 0.09, f, f, 0.3, 4, fm=0.5)


def created(o):
    noise(o, 0, 0.02, 2500, 10000, 0.5, seed=17)
    for start, f in ((0, 784.0), (0.05, 1174.7)):
        tone(o, start, 0.1, f, f, 0.8, 5, fm=0.8)


def deleted(o):
    # crumbles away: static over a fall
    noise(o, 0, 0.2, 500, 8000, 0.8, 4, seed=19)
    tone(o, 0, 0.21, 880, 165, 0.8, 3, fm=1.4, ratio=1.41)


# the slot's file name, its seconds and what fills them
SOUNDS = {
    "card-open": (0.09, card_open),
    "card-close": (0.12, card_close),
    "press": (0.06, press),
    "refused": (0.19, refused),
    "ask": (0.6, ask),
    "sent": (0.31, sent),
    "reset": (0.44, reset),
    "complete": (0.7, complete),
    "quest-new": (0.61, quest_new),
    "quest-failed": (0.65, quest_failed),
    "flatlined": (0.95, flatlined),
    "level-up": (0.68, level_up),
    "created": (0.16, created),
    "deleted": (0.22, deleted),
}


def main():
    here = Path(__file__).resolve().parent.parent
    folder = Path(sys.argv[1]) if len(sys.argv) > 1 else here / "native/overlay/sounds"
    folder.mkdir(parents=True, exist_ok=True)
    for name, (seconds, fill) in SOUNDS.items():
        out = [0.0] * int(seconds * RATE)
        fill(out)
        peak = max(abs(s) for s in out)
        data = b"".join(struct.pack("<h", round(s / peak * 32767)) for s in out)
        with wave.open(str(folder / f"{name}.wav"), "wb") as w:
            w.setnchannels(1)
            w.setsampwidth(2)
            w.setframerate(RATE)
            w.writeframes(data)
        print(f"{name}.wav {len(data) + 44} bytes")


if __name__ == "__main__":
    main()
