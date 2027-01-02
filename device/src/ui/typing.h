// A chat at work types, in both views: a message's bubble under the talk with "Claude is
// typing", three dots, the call it makes and that call's clock, as typing() of the PC's
// native/overlay/src/card/phone.rs. Each view draws the bubble itself its own way.
#pragma once

#include <ctype.h>

#include "hud_in.h"
#include "phone.h"

namespace hud {
namespace phone {

constexpr float kDotRise = 5, kDotStep = 5.5f;
constexpr float kTypingIn = 10;  // the words, from the bubble's side

// Its parts in font_s, each from the bubble's left.
struct Typing {
  char who[sizeof(cqlink::Card::who) + 12];
  char call[cqlink::textSize(cqlink::kToolChars + cqlink::kWhatChars) + 8];  // "" between two calls
  char when[24];
  float dots, callX, whenX, w;
};

// At most `most` wide: the call is cut, its clock never. `says`: the call is said, not only
// how long the chat has been at work. Good until the next call.
inline const Typing& typingOf(const cqlink::Card& c, float most, bool says) {
  static Typing t;
  snprintf(t.who, sizeof(t.who), "%s is typing", c.who);
  t.dots = kTypingIn + pen::width(&font_s, t.who) + 5;
  t.callX = t.dots + 2 * kDotStep + 9;
  says = says && *c.tool;
  const cqlink::Row* r = cardRow();
  char up[16];
  upText(!says && r && r->clockFrom ? r->clockFrom : c.from, up, sizeof(up));
  // every digit as wide as a 0, or the bubble would change its width each second
  const auto wide = [](const char* s) {
    char z[sizeof(t.when)];
    strlcpy(z, s, sizeof(z));
    for (char* p = z; *p; p++) *p = isdigit(static_cast<uint8_t>(*p)) ? '0' : *p;
    return static_cast<float>(pen::width(&font_s, z));
  };
  snprintf(t.when, sizeof(t.when), " \xC2\xB7 %s", up);
  t.call[0] = 0;
  if (says) {
    char all[cqlink::textSize(cqlink::kToolChars + cqlink::kWhatChars) + 2];
    snprintf(all, sizeof(all), "%s%s%s", c.tool, *c.what ? " " : "", c.what);
    const float room = most - t.callX - kTypingIn - (*up ? wide(t.when) : 0);
    uint16_t at;
    if (!pen::wrap(&font_s, all, static_cast<int>(room), 1, t.call, sizeof(t.call), &at)) t.call[0] = 0;
  }
  if (!*up || !*t.call) strlcpy(t.when, up, sizeof(t.when));
  t.whenX = t.callX + (*t.call ? pen::width(&font_s, t.call) : 0);
  const float end = *t.when ? t.whenX + wide(t.when) : *t.call ? t.whenX : t.dots + 2 * kDotStep + 1.4f;
  t.w = ceilf(end + kTypingIn);
  return t;
}

// The words on a bubble whose left is at `x`, on this baseline.
inline void typingWords(lv_layer_t* l, const Typing& t, float x, float y, uint32_t rgb, uint32_t said, uint32_t clock) {
  pen::text(l, t.who, &font_s, x + kTypingIn, y, rgb);
  for (int n = 0; n < 3; n++) {
    pen::disc(l, x + t.dots + n * kDotStep, y - 1.5f - (g.anim ? dotAt(g.ms, n) * kDotRise : 0), 1.4f, rgb);
  }
  pen::text(l, t.call, &font_s, x + t.callX, y, said);
  pen::text(l, t.when, &font_s, x + t.whenX, y, clock);
}

// True once a dot has moved; then dotsArea() is to be drawn again.
inline bool dotsMoved() {
  static int was = 0;
  int up = 0;
  for (int n = 0; n < 3; n++) up = up * 32 + static_cast<int>(lroundf(dotAt(g.ms, n) * kDotRise * 3));
  if (up == was) return false;
  was = up;
  return true;
}
inline lv_area_t dotsArea(const Typing& t, float x, float y) { return pen::area(x + t.dots - 2, y - 9, 16, 11); }

}  // namespace phone
}  // namespace hud
