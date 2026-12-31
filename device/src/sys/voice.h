// The language of a skin that does not speak: a line's letters become a sound
// (spec 9.5, "A voice"). The recipe is skins/tools/make_voice.py, and the two are
// kept alike: score() by device/test/vectors_voice.h, make() by listening.
// No chip, no task and no log here: sys/sound.h plays what this makes.
#pragma once

#include <stddef.h>
#include <stdint.h>

#include <atomic>

namespace voice {

// What a skin may set of it (docs/skin-pack.md, `device.voice`); as they stand
// here it is the built-in skin's.
struct Shape {
  bool on = false;                // the skin has a voice
  float pitch = 350, speed = 1;   // Hz; times as fast
  float glow = 1, air = .55f, glass = .45f, spark = .12f, throat = .55f;  // how loud each part is
};

constexpr int kRate = 16000;

struct Step { float hz; int n; float loud; int vowel; float octave; };  // n in samples; octave: log2 of hz
struct Note { int at; float hz; bool hard; };
constexpr int kSyllables = 48;

// about 5 KB: in PSRAM
struct Score {
  int steps, notes, n;  // n: samples in all, without the echo
  Step step[kSyllables * 4 + 1];
  Note note[kSyllables];
};

// The line as steps and struck notes. `mood` is the skin's; `asks` for a line that
// waits for the user, which ends going up. False: no letters to say.
bool score(Score& s, const Shape& shape, const char* mood, bool asks, const char* text);

// Memory for make(): floats in PSRAM, and bytes that are quicker in internal RAM.
size_t roomOf(const Score& s);
constexpr size_t kFast = 24 * 1024;

// Makes it, in `room`: 16-bit samples, `n` of them. Null when `stop` came first.
// Both blocks are aligned to 16.
const int16_t* make(const Score& s, const Shape& shape, float* room, uint8_t* fast, const std::atomic<bool>& stop, int& n);

}  // namespace voice
