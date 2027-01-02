// The ES8311 and its one owner: two notes when something asks for the user, the
// skin's voice, and the speech the PC makes (spec 8.2, Settings; 9.5, "A voice"
// and "Speech"). One thing sounds at a time. And the ES7210, the microphones',
// which shares its clocks (9.5, "Listening"): nothing sounds while it is on.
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
// Something sounds, or is being made here.
bool busy();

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

// The microphone, for the loop task: 16-bit samples at voice::kRate, in memory only.
// On from now on as recording `id`, above 0; it cuts off a line. A chime that comes
// meanwhile follows it, and a line is not said.
void listen(int64_t id);
void listenEnd();  // the key is up: what was said last is taken yet
void listenDrop();  // called off, with what was taken
constexpr int kListenMost = 60;  // seconds; it ends by itself there
enum class Take : uint8_t { None, On, Over, Failed };
Take take();  // how the last one stands; Failed: no memory, no microphone, or read too slowly
// For the link task: the next samples of recording `id`, `n` of them, or fewer at its
// end. None: not yet so many. Over: that was all. Lost: it failed or was called off.
enum class Got : uint8_t { None, Piece, Over, Lost };
Got taken(int64_t id, int16_t* out, size_t& n);

}  // namespace sound
