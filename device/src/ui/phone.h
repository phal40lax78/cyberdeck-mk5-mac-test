// How a card's messages move, for both views, as on the PC
// (native/overlay/src/card/phone.rs, whose clip of the game's phone these
// figures are off): one that comes slides up from under its place, passes it
// and settles, and while the chat works three dots rise one after the other.
#pragma once

#include <math.h>
#include <stdint.h>
#include <string.h>

#include "../link/snap.h"

namespace hud {
namespace phone {

constexpr int kSlideSteps = 7;  // of 1/30 s
struct Slide {
  float up;  // how far under its place, in heights of a one-line message
  float o;   // its strength
};

inline int stepOf(uint32_t ms) { return static_cast<int>(ms * 30 / 1000); }

inline Slide slideAt(uint32_t ms) {
  static constexpr Slide kAt[kSlideSteps] = {{49 / 44.0f, 0.61f}, {15 / 44.0f, 0.82f},  {-3 / 44.0f, 0.92f}, {-10 / 44.0f, 0.95f},
                                             {-9 / 44.0f, 0.98f}, {-5 / 44.0f, 0.99f}, {-1 / 44.0f, 1}};
  const int k = stepOf(ms);
  return k < kSlideSteps ? kAt[k] : Slide{0, 1};
}

// How far up dot `n` (0 to 2) is at `ms`, of its whole rise.
inline float dotAt(uint32_t ms, int n) {
  const float t = static_cast<float>(static_cast<int>(ms % 1000) - n * 100);
  const auto ease = [](float k) { return (1 - cosf(k * static_cast<float>(M_PI))) / 2; };
  if (t < 0 || t >= 360) return 0;
  if (t < 100) return ease(t / 100);
  return t < 230 ? 1 : 1 - ease((t - 230) / 130);
}

inline bool said(const cqlink::Turn& t) { return !strcmp(t.who, "me") || !strcmp(t.who, "ai"); }

// Which messages came while the card was open.
class Arrivals {
 public:
  void forget() { seen_ = false; }  // another card: what it opens with stands still

  // The first turn that is new in `c`, or its turnCount: nothing is in the first card
  // seen, nor in one without the newest message known (another stretch of the talk).
  int take(const cqlink::Card& c) {
    int from = c.turnCount, last = -1;
    if (seen_ && !*last_.who) from = 0;
    for (int i = c.turnCount - 1; i >= 0; i--) {
      const cqlink::Turn& t = c.turns[i];
      if (!said(t)) continue;
      if (last < 0) last = i;
      if (!seen_ || !*last_.who) break;
      // its words may have grown since
      if (!strcmp(t.who, last_.who) && !strcmp(t.at, last_.at) && !strncmp(t.text, last_.text, strlen(last_.text))) {
        from = i + 1;
        break;
      }
    }
    if (last >= 0) last_ = c.turns[last];
    else last_.who[0] = 0;
    seen_ = true;
    return from;
  }

 private:
  bool seen_ = false;
  cqlink::Turn last_ = {};  // no `who`: a talk with no message yet
};

// The chat is at work, and the PC says who it is with: it is typing, with its call, in a
// bubble under the talk (typing.h). For a PC before that the call is named there alone.
inline bool typing(const cqlink::Card& c) { return *c.who && !strcmp(c.tone, "busy"); }

}  // namespace phone
}  // namespace hud
