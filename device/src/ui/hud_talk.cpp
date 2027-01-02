// The PC's lines (spec 9.5) and the question menu (9.6): the device draws the box
// it was last sent. Its own words here are only for a tap or a slide that the
// character minds, and for its last words before a restart or Power off, when
// no PC has a line for it.
#include "../link/mem.h"
#include "../m0/ui.h"
#include "../skin/player.h"
#include "../sys/nvs.h"
#include "../sys/sound.h"
#include "hud_in.h"

namespace hud {

namespace {

constexpr uint32_t kDarkKeepMs = 2000;  // a line that comes in the dark, in case what it is about wakes the screen
constexpr uint32_t kAnswerMs = 1200;    // an overlay with no menu says nothing: the firmware's own words then
constexpr uint32_t kHandMs = 400;       // the same for a tap or a slide: later, and the next tap takes the words away unread
constexpr float kBlankTop = 308;        // a blank box: a tap above this closes

// ---- the line

enum class Line : uint8_t { None, New, Shown };  // New: not yet shown or refused
Line g_state = Line::None;
cqlink::Say* g_line = nullptr;
Box* g_lineBox = nullptr;
uint32_t g_says = 0, g_sayMs = 0, g_boxAt = 0;
int g_box = 0;

void lineDirty() { glass::dirty(glass::Base, boxArea(*g_lineBox)); }

void boxTurn(bool first) {
  if (!first) lineDirty();
  g_boxAt = g.ms;
  boxLay(*g_lineBox, {g_line->name, g_line->box[g_box], "", nullptr, 0, -1, false, kLineL, kLineR, kLineFoot}, true);
  lineDirty();
}

// how long a box before the last stays; n in characters
uint32_t boxMs(const char* s) {
  uint32_t n = 0;
  for (; *s; s++) n += (*s & 0xC0) != 0x80;
  return 18 * n + min<uint32_t>(1200 + 40 * n, 4000);
}

// ---- the voice

uint32_t g_spokeAt = 0;

bool urgent() { return !strcmp(g_line->pri, "P1"); }

bool g_ownSaid = false;  // the last asked to sound are the firmware's own words
bool g_pcSaid = false;   // the PC was asked to say something, and not to stop

// Silence, on the PC as well where it is heard there.
void hush() {
  sound::hush();
  if (g_pcSaid && g.v->pc) cqlink::tcp::speak(0);
  g_pcSaid = false;
}

// Words other than a line of the PC's: `id` is what the PC knows them by, 0 for
// the firmware's own, which it is sent.
void utter(const char* text, const char* mood, int64_t id) {
  if (listening()) return;
  const int volume = store::num(store::Num::VoiceVolume);
  const voice::Shape shape = skin::player::voice();
  g_ownSaid = !id;
  if (shape.on) {
    sound::say(shape, mood, false, text, volume, 0);
  } else if (g.v->speech && !demoing()) {
    if (!id) id = cqlink::tcp::speakWords(text);
    else if (!cqlink::tcp::speak(id)) id = 0;
    if (id) sound::speechAsked(id, volume), g_pcSaid = true;
  }
}

bool sayAll() { return !g.v->mute && !ui::dark() && store::num(store::Num::Voice) == store::kEvery; }

// The whole line at once, though its boxes turn one by one.
void speak() {
  const int which = store::num(store::Num::Voice);
  if (g.v->mute || listening() || which == store::kSilent || (which == store::kUrgent && !urgent())) return;
  const voice::Shape shape = skin::player::voice();
  g_ownSaid = false;
  if (!shape.on) {
    // The PC says it, and the sound comes a little later: no spokeAt(), so the
    // chime does not wait for it.
    if (g.v->speech && !demoing()) {
      sound::speechAsked(g_line->id, store::num(store::Num::VoiceVolume));
      g_pcSaid = cqlink::tcp::speak(g_line->id);
    }
    return;
  }
  char* text = static_cast<char*>(cqlink::psAlloc(sizeof(g_line->box)));
  if (!text) return;
  size_t n = 0;
  for (int i = 0; i < g_line->boxCount; i++) {
    n += snprintf(text + n, sizeof(g_line->box) - n, i ? " %s" : "%s", g_line->box[i]);
  }
  // an urgent line asks for something, but for bad news, which goes down
  const bool asks = urgent() && strcmp(g_line->mood, "sad");
  if (sound::say(shape, g_line->mood, asks, text, store::num(store::Num::VoiceVolume), store::num(store::Num::Chime)) &&
      strcmp(g_line->pri, "P3") && strcmp(g_line->pri, "P4")) {
    g_spokeAt = max<uint32_t>(g.ms, 1);
  }
  cqlink::psFree(text);
}

// the screen turned off and Mute are silence too
void quieten() {
  static bool was = false;
  const bool now = ui::dark() || g.v->mute;
  if (now && !was) hush();
  was = now;
}

void drop() {
  if (g_state == Line::Shown) lineDirty();
  g_state = Line::None;
}

// ---- the menu

cqlink::Talk* g_menu = nullptr;
Box* g_menuBox = nullptr;
bool g_waiting = false;  // `open` went, no `talk` yet
bool g_open = false;     // the PC's box is on the page
uint32_t g_talks = 0, g_askedAt = 0, g_laidAt = 0;
int64_t g_n = -1;
char g_menuText[sizeof(cqlink::Talk::text)] = "";
bool g_menuNew = false, g_menuRows = false;  // the box is another one; it had replies
int64_t g_menuSaid = 0;  // the box's `say`
float g_held = 0;

void layMenu() {
  const cqlink::Talk& t = *g_menu;
  // a pick comes back as the same box with its row lit
  const bool fresh = g_menuNew || strcmp(t.text, g_menuText) || (t.rowCount && !g_menuRows);
  if (t.n != g_n) {
    g_n = t.n;
    g_laidAt = g.ms;  // a finger already down was for the box before
  }
  g_menuNew = false;
  g_menuRows = t.rowCount;
  strlcpy(g_menuText, t.text, sizeof(g_menuText));
  BoxRow rows[cqlink::kTalkRows];
  const int sel = max(0, static_cast<int>(t.lit));  // none picked: the first, as the PC's picker stands
  for (int i = 0; i < t.rowCount; i++) rows[i] = {t.rows[i].text, t.rows[i].main, i == sel};
  const bool list = t.rowCount;
  boxLay(*g_menuBox, {t.name, t.text, t.name, rows, t.rowCount, list ? sel : -1, false, list ? kBoxL : kLineL,
                      list ? kBoxR : kLineR, list ? kBoxFoot : kLineFoot}, fresh);
  glass::dirty(glass::Over);
  if (t.say && t.say != g_menuSaid && sayAll()) utter(t.text, t.mood, t.say);
  g_menuSaid = t.say;
}

// a demo's samples send nothing
void tell(const char* what, int64_t n = -1, int row = -1) {
  if (demoing()) return;
  cqlink::tcp::talk(what, n, row);
}

bool sample() {
  return demoing();
}

void forgetAsk() {
  if (!g_waiting) return;
  g_waiting = false;
  tell("close");
}

// ---- what it minds

const char* g_hand = "";  // as the PC was told: "poke", "swipe", "reboot" or "off"
int g_handN = 0;
uint32_t g_handAt = 0;    // when the PC was told; 0: no line of it is awaited
uint32_t g_handSays = 0;

void handSay() {
  if (!strcmp(g_hand, "reboot")) {
    say("Restarting. Back in a moment.");
  } else if (!strcmp(g_hand, "off")) {
    say("Switching off.");
  } else if (!strcmp(g_hand, "swipe")) {
    if (g_handN < 3) say("I cannot be moved here. There is nowhere to go.");
    else say("Still here. I cannot be moved.", "sad");
  } else if (g_handN < 5) {
    say("That is a lot of taps. The first one worked.", "sad");
  } else {
    say(g_handN < 10 ? "Please stop. That is my face." : "Enough. I take no taps for half a minute.", "angry");
  }
}

}  // namespace

void talkHand(const char* what, int n) {
  forgetAsk();
  sayStop();
  g_hand = what;
  g_handN = n;
  g_handAt = 0;
  if (!g.m.linked || sample() || !cqlink::tcp::talk(what, n)) return handSay();
  g_handAt = max<uint32_t>(g.ms, 1);
  g_handSays = g.v->says;
}

bool talkBegin() {
  g_line = static_cast<cqlink::Say*>(cqlink::psAlloc(sizeof(cqlink::Say)));
  g_lineBox = boxNew();
  g_menu = static_cast<cqlink::Talk*>(cqlink::psAlloc(sizeof(cqlink::Talk)));
  g_menuBox = boxNew();
  if (g_line) memset(g_line, 0, sizeof(*g_line));
  return g_line && g_lineBox && g_menu && g_menuBox;
}

void sayAloud(const char* text, const char* mood) {
  if (sayAll()) utter(text, mood, 0);
}

void sayHush() {
  if (g_ownSaid) hush();
  g_ownSaid = false;
}

bool sayHeard() { return g_ownSaid && sound::busy(); }

void voiceSample(const char* text) {
  if (!g.v->mute) utter(text, "ready", 0);
}

bool speaks() {
  return !g.v->mute && store::num(store::Num::Voice) != store::kSilent && skin::player::voice().on;
}
uint32_t spokeAt() { return g_spokeAt; }
bool pcSpeaks() { return g.v->pc && !demoing() && store::num(store::Num::Voice) != store::kSilent; }
void voiceOff() { hush(); }

bool lineOn() { return g_state == Line::Shown; }
bool lineComes() { return g_state != Line::None; }
bool lineAt(float y) { return lineOn() && y >= g_lineBox->top; }

void drawLine(lv_layer_t* l) {
  if (lineOn()) boxDraw(l, *g_lineBox);
}

void lineStop(const char* how) {
  if (g_state == Line::None) return;
  if (!sample()) cqlink::tcp::said(g_line->id, how);
  if (!strcmp(how, "dismissed")) hush();
  drop();
}

void lineTap(uint32_t downAt) {
  if (static_cast<int32_t>(downAt - g_boxAt) < 0) return;  // it was for the box before
  if (boxTypes(*g_lineBox)) return boxHurry(*g_lineBox);  // talkTick() draws it
  if (g_box + 1 >= g_line->boxCount) return lineStop("dismissed");
  g_box++;
  boxTurn(false);
}

void talkCover() {
  lineStop("done");
  forgetAsk();
}

// Back up: told once a start, for a line of the PC's. With none the device says nothing.
void tellUp() {
  static bool told = false;
  if (told || !g.m.linked || !g.v->haveSnap || g.v->mute || sample() || ui::dark()) return;
  if (g.page != Page::Main || bannerOn() || taking()) return;
  told = cqlink::tcp::talk("up");
}

void talkTick() {
  quieten();
  tellUp();
  if (!sample() && g.v->says != g_says) {
    g_says = g.v->says;
    drop();  // the PC has ended the one before
    if (cqlink::tcp::line(*g_line)) {
      g_state = Line::New;
      g_sayMs = g.v->sayMs;
    }
  }
  if (g_waiting) {
    if (!g.m.linked || ui::dark()) {
      forgetAsk();
    } else if (g.ms - g_askedAt >= kAnswerMs && g.v->talks == g_talks) {
      forgetAsk();
      if (!bannerOn()) sayNow();
    }
  }
  if (g_handAt) {
    if (g.v->says != g_handSays) {
      g_handAt = 0;
    } else if (g.ms - g_handAt >= kHandMs) {
      g_handAt = 0;
      if (g.page == Page::Main && !bannerOn() && !lineOn()) handSay();
    }
  }

  if (g_state == Line::None) return;
  if (g_waiting || g_open) return drop();  // `open` ended it at the PC: no `said`
  const int32_t age = static_cast<int32_t>(g.ms - g_sayMs);
  if (!g.m.linked || age >= g_line->endMs) return lineStop("done");
  if (g_state == Line::New) {
    if (ui::dark()) {
      if (age >= static_cast<int32_t>(kDarkKeepMs)) lineStop("done");
    } else if (g.page != Page::Main || bannerOn() || taking()) {
      // the card it is about may stand there already: said, though not shown
      if (urgent() && !taking()) speak();
      lineStop("done");
    } else {
      sayStop();
      g_state = Line::Shown;
      g_box = 0;
      boxTurn(true);
      speak();
    }
  } else if (ui::dark() || taking()) {
    lineStop("done");
  } else if (g_box + 1 < g_line->boxCount && g.ms - g_boxAt >= boxMs(g_line->box[g_box])) {
    g_box++;
    boxTurn(false);
  } else if (boxMoves(*g_lineBox)) {
    lineDirty();
  }
}

const char* talkMood() {
  const char* m = g_open ? g_menu->mood : lineOn() ? g_line->mood : "";
  return *m ? m : nullptr;
}

const char* talkVoice() { return g_line->name; }

void menuAsk() {
  if (!g.m.linked || sample()) return sayNow();
  if (g_waiting) return;
  if (!cqlink::tcp::talk("open")) return sayNow();
  sayStop();
  g_waiting = true;
  g_askedAt = g.ms;
  g_talks = g.v->talks;
}

bool menuAsked() { return g_waiting; }

bool menuCame() {
  if (!g_waiting || g.v->talks == g_talks) return false;
  g_talks = g.v->talks;
  if (!cqlink::tcp::menu(*g_menu)) return false;  // the end of an older one
  g_waiting = false;
  g_open = true;
  g_menuNew = true;
  layMenu();
  return true;
}

bool menuTick() {
  if (ui::dark()) return false;
  if (boxMoves(*g_menuBox)) glass::dirty(glass::Over, boxArea(*g_menuBox));
  if (sample()) return true;
  if (!g.m.linked) return false;
  if (g.v->talks != g_talks) {
    g_talks = g.v->talks;
    if (!cqlink::tcp::menu(*g_menu)) {
      g_open = false;  // the PC closed it: no `close` back
      return false;
    }
    layMenu();
  }
  return true;
}

void menuLeft() {
  if (!g_open) return;
  g_open = false;
  hush();
  tell("close");
}

bool menuTap(float x, float y, uint32_t downAt) {
  const cqlink::Talk& t = *g_menu;
  if (static_cast<int32_t>(downAt - g_laidAt) < 0) return false;  // it was for the box before
  const int i = boxRowAt(*g_menuBox, x, y);
  if (i >= 0) {
    g_menu->lit = i;
    hush();
    tell("pick", t.n, i);
    layMenu();
    return false;
  }
  const bool words = *t.text;
  if (y < (words || t.rowCount ? g_menuBox->top : kBlankTop)) return true;  // the character
  if (t.rowCount ? !boxRowsUp(*g_menuBox) : boxTypes(*g_menuBox)) boxHurry(*g_menuBox);  // as a click on the PC's box
  else if (words && y < g_menuBox->top + g_menuBox->plateH - g_menuBox->scroll) {
    // the hub waiting on a pick has no next, and says its words to the end
    if (!t.rowCount) hush();
    tell("next", t.n);
  }
  return false;
}

bool menuScrolls(float y) { return boxScrolls(*g_menuBox, y); }
void menuHold() { g_held = g_menuBox->scroll; }

void menuScroll(float dy) { boxPull(*g_menuBox, g_held - dy); }

void drawTalk(lv_layer_t* l) { boxDraw(l, *g_menuBox); }

bool talkDemo(int step) {
  if (step == 15) {
    memset(g_line, 0, sizeof(*g_line));
    g_line->endMs = 14000;
    strlcpy(g_line->mood, "pleased", sizeof(g_line->mood));
    strlcpy(g_line->name, "SKIPPY", sizeof(g_line->name));
    strlcpy(g_line->box[0], "web-app is done. Not that you were watching it, you magnificent monkey.",
            sizeof(g_line->box[0]));
    strlcpy(g_line->box[1], "Go and take the credit.", sizeof(g_line->box[1]));
    g_line->boxCount = 2;
    drop();
    g_state = Line::New;
    g_sayMs = millis();
    return false;
  }
  static const char* const kHub[] = {"How is the usage looking?", "Anything waiting on me?", "What finished today?",
                                     "Tell me something smart.",  "How are you, beer can?",  "Nothing. Go away."};
  static const char* const kLong[] = {"How much of the five hour window is left for Claude today?",
                                      "Which chats are still waiting for an answer from me now?",
                                      "Read me the titles of everything that finished this week",
                                      "How is the usage?",
                                      "Is the watcher running, and when did it last look around?",
                                      "What is queued to run after the limit resets tonight?",
                                      "Tell me something smart, if there is anything like that.",
                                      "Anything about the memory on the PC that I should know?",
                                      "Nothing."};
  cqlink::Talk& t = *g_menu;
  memset(&t, 0, sizeof(t));
  t.n = ++g_n + 1;
  t.lit = -1;
  strlcpy(t.name, "SKIPPY", sizeof(t.name));
  strlcpy(t.mood, step == 17 ? "smug" : "idle", sizeof(t.mood));
  strlcpy(t.text,
          step == 17 ? "Your usage is fine. Your code is another matter, but you did not ask about that, did you?"
                     : "What now?",
          sizeof(t.text));
  t.rowCount = step == 16 ? 6 : step == 18 ? 9 : 0;
  for (int i = 0; i < t.rowCount; i++) {
    strlcpy(t.rows[i].text, step == 16 ? kHub[i] : kLong[i], sizeof(t.rows[i].text));
    t.rows[i].main = i < 3;
  }
  g_open = true;
  g_menuNew = true;
  layMenu();
  return true;
}

}  // namespace hud
