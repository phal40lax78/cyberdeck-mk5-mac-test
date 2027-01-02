// What is said while BOOT is held (spec 9.5, "Listening"): a bar over whatever is on
// show, with the words the PC makes of it. Both firmwares have it, each in its own look.
#include "../m0/ui.h"
#include "../sys/nvs.h"
#include "../sys/sound.h"
#include "hud_in.h"
#if CHATQ_PANEL
#include "panel/panel.h"
#endif

namespace hud {

namespace {

constexpr uint32_t kSaidMs = 8000;    // the words stay for this long
constexpr uint32_t kWaitMs = 20000;   // the PC gives up 15 s after the end, and says so
constexpr int kMost = 4;              // lines; of more, the last
constexpr float kX = 68, kWide = 330, kIn = 18, kFoot = 380;
constexpr float kLine = 25, kOver = 14, kUnder = 13;

enum class Bar : uint8_t { None, On, Wait, Said };
Bar g_bar = Bar::None;
bool g_armed = false;  // the key is down, and it is not known yet whether that is a step back
int64_t g_next = 0;    // the recording the microphone has
int64_t g_id = 0;      // the one the bar is about
uint32_t g_at = 0;     // when g_bar became what it is
uint32_t g_heards = 0;
bool g_sample = false;  // the demo's: nothing is behind it
char g_words[cqlink::textSize(cqlink::kHeardChars)] = "";

char g_lines[sizeof(g_words) + 64];
uint16_t g_starts[24];
int g_first = 0, g_count = 0;  // the lines shown
lv_area_t g_area = {};

void drawBar(lv_layer_t* l) {
  if (!pen::touches(l, g_area)) return;
  const float y = g_area.y1 + 1, h = kFoot - y;
  const bool on = g_bar == Bar::On;
#if CHATQ_PANEL
  const panel::Hue& c = panel::hue;
  panel::rrFill(l, kX, y, kWide, h, 18, panel::blend(c.frame, c.text, 0.1f));
  panel::rrLine(l, kX + 0.5f, y + 0.5f, kWide - 1, h - 1, 18, on ? 2 : 1, on ? c.accent : c.edge.rgb,
                on ? 255 : c.edge.o);
  const uint32_t head = c.accent, words = c.text, live = c.red;
#else
  pen::Pt p[8];
  const int n = pen::cut(p, kX, y, kWide, h, 0, 0, 14, 0);
  pen::poly(l, p, n, 0x12101C, 244);
  pen::loop(l, p, n, 1, on ? pen::kCyan : 0xA8332E);
  const uint32_t head = pen::kCyan, words = pen::kCyan, live = pen::kRed;
#endif
  float base = y + kOver + 15;
  if (on) {
    pen::disc(l, kX + kIn + 6, base - 6, 6, live);
    pen::text(l, "Listening", &font_m, kX + kIn + 20, base, head);
    base += kLine;
  }
  for (int i = 0; i < g_count; i++, base += kLine) {
    pen::text(l, g_lines + g_starts[g_first + i], &font_m, kX + kIn, base, words);
  }
}

// what it says has changed
void lay() {
  const char* s = *g_words || g_bar != Bar::Wait ? g_words : "...";
  const int n = *s ? pen::wrap(&font_m, s, kWide - 2 * kIn, 24, g_lines, sizeof(g_lines), g_starts) : 0;
  g_count = min(n, kMost);
  g_first = n - g_count;
  const float h = kOver + kUnder + kLine * (g_count + (g_bar == Bar::On)) - 5;
  g_area = pen::area(kX, kFoot - h, kWide, h);
  glass::cover(drawBar, g_area);
}

void set(Bar b) {
  g_bar = b;
  g_at = millis();
  if (b == Bar::None) {
    memset(g_words, 0, sizeof(g_words));
    memset(g_lines, 0, sizeof(g_lines));
    glass::cover(nullptr, g_area);
  } else {
    lay();
  }
}

void tell(const char* what) {
  strlcpy(g_words, what, sizeof(g_words));
  set(Bar::Said);
}

// it is lost, and why
void fail(const char* why) {
  sound::listenDrop();
  tell(why);
}

}  // namespace

bool listenReady() {
  return g.v && g.v->up && (g.v->hear || g.v->ble) && store::num(store::Num::Listen) == store::kHeld;
}

bool listening() { return g_armed || g_bar == Bar::On; }

void listenBegin() {
  g_armed = true;
  if (!g.v->hear) return;
#if !CHATQ_PANEL  // which says nothing aloud
  voiceOff();  // the PC's as well, or it is recorded
#endif
  sound::listen(++g_next);
}

void listenKeep() {
  if (!g_armed) return;
  g_armed = g_sample = false;
  g_words[0] = 0;
  if (g.v->ble) return tell("Voice needs WiFi");
  g_id = g_next;
  g_heards = g.v->heards;
  if (!cqlink::tcp::mic(g_id)) return fail("The PC is gone");
  set(Bar::On);
}

void listenLet() {
  if (g_armed) {
    g_armed = false;
    sound::listenDrop();
  } else if (g_bar == Bar::On && !g_sample) {
    sound::listenEnd();
    set(Bar::Wait);
  }
}

bool listenShut() {
  if (g_bar == Bar::None) return false;
  if (g_bar != Bar::Said) sound::listenDrop();
  set(Bar::None);
  return true;
}

void listenOff() {
  if (g_armed) sound::listenDrop();
  g_armed = false;
  listenShut();
}

bool listenTouched(int x, int y) {
  if (g_bar == Bar::None) return false;
  float fx, fy;
  glass::flatOf(x, y, fx, fy);
  if (fx < g_area.x1 || fx > g_area.x2 || fy < g_area.y1 || fy > g_area.y2) return false;
  if (g_bar == Bar::Said) listenShut();
  return true;
}

void listenTick() {
  if (g_bar == Bar::None) return;
  if (ui::dark()) return listenOff();
  const uint32_t gone = millis() - g_at;
  if (g_bar == Bar::Said && gone >= kSaidMs) return set(Bar::None);
  if (g_bar == Bar::Said || g_sample) return;
  if (!g.v->up) return fail("The PC is gone");
  if (!g_armed) {  // else the microphone is a newer one's
    const sound::Take take = sound::take();
    if (take == sound::Take::Failed) return fail("The recording failed");
    if (g_bar == Bar::On && take == sound::Take::Over) set(Bar::Wait);  // as long as one can be
  }
  if (g.v->heards != g_heards) {
    g_heards = g.v->heards;
    static cqlink::Heard h;
    if (cqlink::tcp::heard(h) && h.id == g_id) {
      const bool same = !strcmp(h.text, g_words);
      strlcpy(g_words, h.text, sizeof(g_words));
      if (h.end) {
        if (g_bar == Bar::On) sound::listenDrop();
        tell(*h.why ? h.why : *h.text ? h.text : "Not understood");
      } else if (!same) {
        lay();
      }
    }
    memset(&h, 0, sizeof(h));
    return;
  }
  if (g_bar == Bar::Wait && gone >= kWaitMs) fail("No answer from the PC");
}

void listenDemo() {
  static constexpr struct {
    Bar bar;
    const char* words;
  } kLooks[] = {{Bar::On, ""},
                {Bar::On, "what is waiting for me"},
                {Bar::Wait, ""},
                {Bar::Said, "what is waiting for me and how much of the five hour window is left"},
                {Bar::Said, "tell the chat in the viewer that the release notes are to be tidy and short and that "
                            "nothing of the old list is to stay in them and then run the tests again and say"},
                {Bar::Said, "Not understood"},
                {Bar::Said, "Voice needs WiFi"}};
  static int at = 0;
  listenOff();
  g_sample = true;
  strlcpy(g_words, kLooks[at].words, sizeof(g_words));
  set(kLooks[at].bar);
  at = (at + 1) % (sizeof(kLooks) / sizeof(kLooks[0]));
}

}  // namespace hud
