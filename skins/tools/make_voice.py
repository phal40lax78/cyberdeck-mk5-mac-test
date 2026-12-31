"""Sparky's language, as the user chose it: "H more wisp", 2026-12-30.

    python -I -X utf8 skins/tools/make_voice.py <out.wav> <mood> "<the line>"
    python -I -X utf8 skins/tools/make_voice.py --device

Moods: ready, ask, pleased, sad, idle. Needs numpy. The desk device makes the same sound by
itself (device/src/sys/voice.cpp); this is what it is held to, and --device writes its echo
and its test cases. Every number below was picked by listening, so change none in passing.

The line's letters become syllables and every second one of a phrase is kept. A phrase is
one gliding breath: a glowing tone, air, a glass note on each syllable, and under them a
throat with mouth shapes and a little metal. The echo swells in before the line and
shimmers an octave up after it. The same line always gives the same sound."""
import pathlib, re, sys, wave
import numpy as np

R = 16000
BASE = 350                      # Hz, the pitch the steps stand on
SYLLABLE = 142                  # ms, before the mood and the length of the line
LONGEST = 4.0                   # s: a longer line is said faster
MOST, FULL = 48, 4              # and no more syllables than this, none begun after so many seconds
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


def echo():
    """Thinning noise, the same every time."""
    n = int(R * TAIL * 2)
    ir = np.random.default_rng(7).normal(size=n) * np.exp(-6.9 * np.arange(n) / n)
    ir = np.convolve(ir, np.ones(3) / 3, "same")
    return ir / np.sqrt(np.sum(ir ** 2))


def wash(x):
    ir = echo()
    size = len(x) + len(ir)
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


def score(mood, text):
    """The line as steps [(Hz, samples, loudness, vowel)] and struck notes
    [(sample, Hz, seed, hard)]; None where it has no letters. device/src/sys/voice.cpp
    has the same rules, held to CASES."""
    steps, end, slow = MOOD[mood]
    end = BASE * 2 ** (end / 12)
    phrases = [[s for w in p.split() for s in syllables(w)][::2] for p in re.findall(r"[^.:,\n]+", text)]
    said = [(c, v, i == len(p) - 1) for p in phrases for i, (c, v) in enumerate(p)][:MOST]
    if not said:
        return None
    ms = min(SYLLABLE * slow, LONGEST * 850 / len(said))
    segs, hits, at = [], [], 0
    def add(hz, n, amp, v):
        nonlocal at
        segs.append((hz, n, amp, v))
        at += n
    for c, v, last in said:
        if at > R * FULL:
            break
        seed = sum(ord(ch) * 31 ** j for j, ch in enumerate((c + v)[::-1])) % 99991
        hz = BASE * 2 ** (steps[seed % len(steps)] / 12)
        n = int(R * ms / 1000 * (.75 + .5 * np.random.default_rng(seed).random()))
        hits.append((at, hz, seed, c[-1:] in HARD))
        add(hz, n, .35 if c[-1:] in HARD + SOFT else .8, v[0])
        add(hz, n // 2, 1, v[-1])
        if last:
            add(end, int(n * .9), .8, v[-1])
            add(end, int(R * .14), 0, "a")
    if segs[-1][2]:
        add(end, int(R * .14), 0, "a")
    return segs, hits


def speak(mood, text):
    segs, hits = score(mood, text)
    ns = [n for _, n, _, _ in segs]
    at = sum(ns)
    pitch, loud, bright, shape = (np.repeat(x, ns) for x in zip(
        *((np.log2(hz), float(amp), BREATH[v], list(MOUTH).index(v)) for hz, _, amp, v in segs)))
    t = np.arange(at) / R
    f = 2 ** smooth(pitch, GLIDE) * (1 + .009 * np.sin(2 * np.pi * 5.5 * t))
    a = smooth(loud, .05)
    ph = 2 * np.pi * np.cumsum(f) / R
    # a few soft partials, two of them slightly apart so they beat slowly
    def glow(m):
        return level(a * sum(g * np.sin(m * r * ph) for r, g in ((1, 1), (1.004, .7), (2.003, .35), (3, .12))))
    rng = np.random.default_rng(11)
    one, two = smooth(rng.normal(size=at), .0012), smooth(rng.normal(size=at), .0012)
    c = 2 * np.pi * np.cumsum(np.clip(1500 * smooth(bright, .06), 700, 4200)) / R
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
    y = level(y + THROAT * throat(f, a, shape))
    sent = y * .6 + GLOW * .5 * glow(2) + GLASS / 1.5 * glass               # what the echo repeats: an octave up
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


# for --device: (pitch, speed, mood, line)
CASES = [(350, 1, "ready", "Overlay started."), (350, 1, "ask", "Billing needs permission."),
         (350, 1, "pleased", "Billing done. Fun fact: A blue whale's heart weighs about 180 kilograms."),
         (350, 1, "sad", "Billing failed, exit 1. I believed in it. That's on me."), (350, 1, "sad", "Moved."),
         (350, 1, "idle", "Hmm. 3.5 GB, v2:\nthe apple tree\u2026 (rhythm)"), (250, .5, "ready", "Slow and low, at home."),
         (500, 2, "pleased", "Quick: queue, zip, box, jazz!"),
         (350, 1, "ready", "one two three four five six seven eight nine ten " * 8),       # MOST
         (350, 1, "ready", "Go. " * 40), (300, .5, "sad", "A long and heavy reorganization, " * 6),   # FULL
         (350, 1, "ready", ""), (350, 1, "ready", "\uc548\ub155\ud558\uc138\uc694. ?!")]


def device():
    global BASE, SYLLABLE
    top = pathlib.Path(__file__).resolve().parents[2] / "device"
    head = "// Generated by skins/tools/make_voice.py --device. Do not edit; run it again.\n#pragma once\n\n#include <stdint.h>\n\n"
    ir = echo()
    k = np.abs(ir).max() / 32767
    text = head + "namespace voice {\n\n// the echo: a second of thinning noise at 16 kHz\n"
    text += f"constexpr int kEcho = {len(ir)};\nconstexpr float kEchoScale = {k:.9g}f;\nconstexpr int16_t kEchoes[kEcho] = {{\n"
    ir = [str(int(v)) for v in np.round(ir / k)]
    text += "".join("    " + ", ".join(ir[i:i + 16]) + ",\n" for i in range(0, len(ir), 16)) + "};\n\n}  // namespace voice\n"
    (top / "src/sys/voice_echo.h").write_text(text, encoding="utf-8", newline="\n")

    # what score() gives, a row each: "S <Hz, two decimals> <samples> <loudness in %> <vowel>", "H <sample> <Hz> <hard>"
    text = head + "struct VoiceCase {\n  float pitch, speed;\n  const char* mood;\n  const char* text;\n  const char* score;\n};\n"
    text += "const VoiceCase kVoice[] = {\n"
    quote = lambda s: '"' + "".join(chr(b) if 32 <= b < 127 and b not in b'"\\?' else "\\%03o" % b for b in s.encode()) + '"'
    was = BASE, SYLLABLE
    for BASE, speed, mood, line in CASES:
        SYLLABLE = was[1] / speed
        segs, hits = score(mood, line) or ([], [])
        rows = [f"S {hz:.2f} {n} {round(amp * 100)} {list(MOUTH).index(v)}\n" for hz, n, amp, v in segs]
        rows += [f"H {at} {hz:.2f} {int(hard)}\n" for at, hz, _, hard in hits]
        text += f"    {{{float(BASE)}f, {float(speed)}f, {quote(mood)}, {quote(line)},\n"
        text += "\n".join("     " + quote("".join(rows[i:i + 5])) for i in range(0, max(len(rows), 1), 5)) + "},\n"
    BASE, SYLLABLE = was
    (top / "test/vectors_voice.h").write_text(text + "};\n", encoding="utf-8", newline="\n")


if __name__ == "__main__":
    if sys.argv[1:] == ["--device"]:
        sys.exit(device())
    out, mood, text = sys.argv[1:]
    with wave.open(out, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(R)
        w.writeframes((speak(mood, text) * 32767).astype("<i2").tobytes())
