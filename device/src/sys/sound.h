// The ES8311 and its one owner: two notes when something asks for the user, the
// skin's voice, and the speech the PC makes (spec 8.2, Settings; 9.5, "A voice"
// and "Speech"). One thing sounds at a time.
#pragma once

#include <stddef.h>
#include <stdint.h>

#include "voice.h"

namespace sound {

// Both return at once. A chime that comes while another sounds is dropped, unless
// it is to be louder or softer: then it follows. `percent`: store::Num::Chime, 0 for none.
void chime(int percent);
// The line in the skin's voice, once it is made; it cuts off the one before.
// False: it has no letters, and nothing sounds. `spare`: the chime's level, for
// when there is no memory to make it.
bool say(const voice::Shape& shape, const char* mood, bool asks, const char* text, int percent, int spare);
// No more of a line, said, being made or still to come.
void hush();

// Speech from the PC: 16-bit samples at voice::kRate, for one line at a time.
// It is said as it comes, from kSpeechHead samples on.
constexpr size_t kSpeechHead = voice::kRate / 5;
// What may wait to be said. The PC keeps 2 s ahead, and what a stalled network
// then brings at once is the rest; more than fits ends the line.
constexpr size_t kSpeechRoom = voice::kRate * 8;
// Line `id` was asked for: what sounds is cut off, and speech for any other
// line is let go by from now on.
void speechAsked(int64_t id, int percent);
void speech(int64_t id, const int16_t* pcm, size_t n);
// All of it has come; -1: of whichever line it is, as when the session ends.
void speechEnd(int64_t id);

}  // namespace sound
