"""Sparky's language, as the user chose it: "H more wisp", 2026-12-30.

    python -I -X utf8 skins/tools/make_voice.py <out.wav> <mood> "<the line>"

Moods: ready, ask, pleased, sad, idle. Needs numpy. This is the reference the device's
own maker is to be matched to by ear (FUTURE_WORK.md, "Talking to the desk device", 1a);
nothing ships from it. Every number below was picked by listening, so change none in passing.

The line's letters become syllables and every second one of a phrase is kept. A phrase is
one gliding breath: a glowing tone, air, a glass note on each syllable, and under them a
throat with mouth shapes and a little metal. The echo swells in before the line and
shimmers an octave up after it. The same line always gives the same sound."""
import re, sys, wave
import numpy as np

R = 16000
BASE = 350                      # Hz, the pitch the steps stand on
SYLLABLE = 142                  # ms, before the mood and the length of the line
LONGEST = 4.0                   # s: a longer line is said faster
GLIDE = .045                    # s, from one pitch to the next
GLOW, AIR, GLASS, SPARK, THROAT = 1.0, .55, .45, .12, .55       # how loud each part is
METAL = .1                      # of the throat: ringing at 930 Hz and a 2.1 ms body
AFTER, BEFORE, TAIL = .42, .26, .5      # the echo behind, the swell ahead, their length in s
# the steps a syllable may stand on and where a phrase ends (semitones), and slowness
MOOD = {"ready": ((0, 5, 7, 12), 7, 1.0), "ask": ((0, 5, 7, 12), 17, 1.0), "pleased": ((0, 4, 7, 12, 14), 16, .92),
        "sad": ((0, 3, 5, 7), -4, 1.17), "idle": ((0, 2, 5, 7), 0, 1.15)}
# each vowel: how bright its breath is, and its mouth shape (three resonances, Hz)
BREATH = {"a": 1.0, "e": 1.5, "i": 2.2, "o": .7, "u": .5, "y": 1.9}
MOUTH = {"a": (700, 1150, 2500), "e": (500, 1750, 2500), "i": (320, 2200, 3000),
         "o": (480, 850, 2400), "u": (340, 750, 2250), "y": (330, 1900, 2600)}
WIDE = 1.5                      # the mouth shapes, moved up for a small creature
DIGIT = "zero one two three four five six seven eight nine".split()
HARD, SOFT = tuple("ptkbdgqxc"), tuple("sfzhj")


def syllables(word):
    """[(letters before the vowel, the vowels)]"""
    word = re.sub(r"\d", lambda m: DIGIT[int(m[0])] + " ", word.lower())
    out = []
    for w in word.split():
        w = re.sub(r"[^a-z]", "", w)
        w = re.sub(r"(?<=[^aeiouy])e$", "", w) if len(w) > 3 else w
        out += re.findall(r"([^aeiouy]*)([aeiouy]+)", w) or ([(w, "e")] if w else [])
    return out


def smooth(x, seconds):
    n = max(int(R * seconds), 1) | 1
    w = np.hanning(n + 2)[1:-1]
    return np.convolve(np.pad(x, n // 2, "edge"), w / w.sum(), "valid")


def level(x):
    return x / (np.sqrt(np.mean(x ** 2)) + 1e-9)


def wash(x):
    """An echo of thinning noise, the same every time."""
    n = int(R * TAIL * 2)
    ir = np.random.default_rng(7).normal(size=n) * np.exp(-6.9 * np.arange(n) / n)
    ir = np.convolve(ir, np.ones(3) / 3, "same")
    ir /= np.sqrt(np.sum(ir ** 2))
    size = len(x) + n
    return np.fft.irfft(np.fft.rfft(x, size) * np.fft.rfft(ir, size), size)


def throat(f, a, shape):
    n = len(f)
    x = np.zeros(n)
    form = [smooth(np.array(c, float)[shape], .03) * WIDE for c in zip(*MOUTH.values())]
    for ratio, loud in ((1, 1), (1.498, .25), (2.01, .38)):
        ph = 2 * np.pi * np.cumsum(f * ratio) / R
        for h in range(1, 25):
            fh = f * ratio * h
            if fh.min() > 6500:
                break
            g = sum(q * np.exp(-((fh - c) / w) ** 2) for q, c, w in zip((1, .8, .5), form, (170, 230, 300)))
            x += loud * np.where(fh < 6500, g + .03, 0) * np.sin(h * ph + h * h * .3)
    x = level(x * a)
    x = x * (1 - METAL) + 1.4 * METAL * x * np.sin(2 * np.pi * 930 * np.arange(n) / R)
    y = x.copy()
    d = int(R * .0021)
    for j in range(1, 7):
        y[d * j:] += x[:-d * j] * (METAL * 2) ** j
    return level(y)


def speak(mood, text):
    steps, end, slow = MOOD[mood]
    end = BASE * 2 ** (end / 12)
    phrases = [[s for w in p.split() for s in syllables(w)][::2] for p in re.findall(r"[^.:,\n]+", text)]
    phrases = [p for p in phrases if p]
    ms = min(SYLLABLE * slow, LONGEST * 850 / sum(map(len, phrases)))

    pitch, loud, bright, shape, hits, at = [], [], [], [], [], 0
    def add(hz, n, amp, v):
        nonlocal at
        pitch.append(np.full(n, np.log2(hz)))
        loud.append(np.full(n, amp))
        bright.append(np.full(n, BREATH[v]))
        shape.append(np.full(n, list(MOUTH).index(v)))
        at += n
    for p in phrases:
        for i, (c, v) in enumerate(p):
            seed = sum(ord(ch) * 31 ** j for j, ch in enumerate((c + v)[::-1])) % 99991
            hz = BASE * 2 ** (steps[seed % len(steps)] / 12)
            n = int(R * ms / 1000 * (.75 + .5 * np.random.default_rng(seed).random()))
            hits.append((at, hz, seed, c[-1:] in HARD))
            add(hz, n, .35 if c[-1:] in HARD + SOFT else .8, v[0])
            add(hz, n // 2, 1, v[-1])
            if i == len(p) - 1:
                add(end, int(n * .9), .8, v[-1])
        add(end, int(R * .14), 0, "a")

    t = np.arange(at) / R
    f = 2 ** smooth(np.concatenate(pitch), GLIDE) * (1 + .009 * np.sin(2 * np.pi * 5.5 * t))
    a = smooth(np.concatenate(loud), .05)
    ph = 2 * np.pi * np.cumsum(f) / R
    # a few soft partials, two of them slightly apart so they beat slowly
    def glow(m):
        return level(a * sum(g * np.sin(m * r * ph) for r, g in ((1, 1), (1.004, .7), (2.003, .35), (3, .12))))
    rng = np.random.default_rng(11)
    one, two = smooth(rng.normal(size=at), .0012), smooth(rng.normal(size=at), .0012)
    c = 2 * np.pi * np.cumsum(np.clip(1500 * smooth(np.concatenate(bright), .06), 700, 4200)) / R
    air = level(a * (one * np.cos(c) + two * np.sin(c)) * (1 + .4 * np.sin(2 * np.pi * 9 * t)))
    glass, spark = np.zeros(at + R), np.zeros(at + R)
    for start, hz, seed, hard in hits:
        n = int(R * .5)
        u = np.arange(n) / R
        x = sum(g * np.sin(2 * np.pi * hz * 2 * r * u) * np.exp(-u / d)
                for r, g, d in ((1, 1, .16), (2.76, .45, .08), (5.4, .2, .04)) if hz * 2 * r < 7000)
        glass[start:start + n] += x * np.minimum(1, u / .004)
        if hard:
            g, m = np.random.default_rng(seed), int(R * .05)
            spark[start:start + m] += np.diff(g.normal(size=m) * (g.random(m) > .93), prepend=0) * np.linspace(1, 0, m)
    glass, spark = level(glass[:at]), spark[:at] / (np.abs(spark).max() + 1e-9) * 3

    y = level(GLOW * glow(1) + AIR * air + GLASS * glass + SPARK * spark)
    y = level(y + THROAT * throat(f, a, np.concatenate(shape)))
    sent = y * .6 + glow(2) * .5 + glass * .3               # what the echo repeats: an octave up
    after, before = wash(sent), wash(sent[::-1])[::-1]
    lead = len(before) - at
    z = np.zeros(lead + len(after))
    z[lead:lead + at] += y
    z[lead:] += AFTER * after
    z[:len(before)] += BEFORE * before
    fr = np.fft.rfftfreq(len(z), 1 / R)                     # the speaker has no lows to waste power on
    z = np.fft.irfft(np.fft.rfft(z) / (1 + (350 / np.maximum(fr, 1)) ** 4), len(z))
    z = np.tanh(level(z) * .25) * .95
    on = np.flatnonzero(np.abs(z) > .03)
    z = z[on[0]:on[-1] + 1]
    e = min(400, len(z) // 4)
    z[:e] *= np.linspace(0, 1, e)
    z[-e:] *= np.linspace(1, 0, e)
    return z


if __name__ == "__main__":
    out, mood, text = sys.argv[1:]
    with wave.open(out, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(R)
        w.writeframes((speak(mood, text) * 32767).astype("<i2").tobytes())
