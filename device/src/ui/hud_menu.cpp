// The usage as a weapon's stats, a card for each provider in a column that slides, and
// the alerts as the game's buffs, in a row that does. Those pages are Character view's: of
// this file Panel view has only what an alert says (describe()), its own pages in
// panel/pages.cpp.
#include "alert.h"
#include "loot_shape.h"
#include "pace.h"

namespace hud {

#if !CHATQ_PANEL
namespace {

using pen::Al;

uint32_t mixIn(uint32_t h, uint32_t v) { return (h ^ v) * 16777619u; }

constexpr uint32_t kInkDim = 0x6CC9BE;

// ---- the usage: the PC's card (stats() in native/overlay/src/card/loot.rs), its sizes,
// colours and words out of loot_shape.h, which the PC's own test writes

constexpr float kK = 1.3f;  // the glass's pixels to one of the PC's units
constexpr float kCardWide = loot::kCardW * kK, kCardX = kC - kCardWide / 2, kCardEnd = kCardX + kCardWide;
constexpr float kApart = 232;  // from one card's middle to the next one's: its top shows at the foot
constexpr float kIn = kCardX + loot::kStatIn * kK, kOut = kCardEnd - loot::kStatIn * kK;  // its words lie between

float g_card = 0;      // which card stands in the middle, on its way there too
int g_cardTo = 0;      // the one it goes to
float g_cardHold = 0;  // g_card when a finger took it

// the PC's words for the next reset, while it is ahead; "" for none
const char* resetSaid(const cqlink::Usage& u) {
  const cqlink::UsageWindow* w = resetOf(u);
  return w && w->reset > g.m.utcMs ? u.say : "";
}

float highOf(const cqlink::Usage& u) {
  const float last = loot::kStatY + (u.windowCount - 1) * loot::kStatPitch;
  return (last + (*resetSaid(u) ? loot::kRuleY + loot::kResetY + loot::kStatFoot : loot::kBarFoot)) * kK;
}

// a model's week goes by the model's name, as on the PC
void windowName(const cqlink::UsageWindow& w, char* out, size_t cap) {
  strlcpy(out, w.label, cap);
  const size_t n = strlen(out);
  if (n > 5 && !strcasecmp(out + n - 5, " week")) out[n - 5] = 0;
  for (char* p = out; *p; p++) *p = toupper(*p);
}

void ageSaid(const cqlink::Usage& u, char* out, size_t cap) {
  out[0] = 0;
  if (!u.asof || !g.m.utcMs) return;
  char t[12];
  kit::ageText(t, sizeof(t), u.asof, g.m.utcMs);
  if (!strcmp(t, "now")) strlcpy(out, u.old ? "stale" : t, cap);
  else if (*t) snprintf(out, cap, "%s ago", t);
}

uint32_t toneOf(const cqlink::Usage& u, const cqlink::UsageWindow& w) {
  if (u.old) return loot::kFaintRgb;
  switch (pace::tone(u, w, g.m.utcMs)) {
    case pace::Level::Critical: return loot::kBadRgb;
    case pace::Level::Warning: return loot::kAmberRgb;
    default: return loot::kPlainRgb;
  }
}

// "out ~10:06", for a window that will not last
void outSaid(const cqlink::Usage& u, const cqlink::UsageWindow& w, char* out, size_t cap) {
  out[0] = 0;
  const int64_t at = pace::of(u, w, g.m.utcMs).out;
  if (!at) return;
  char t[24];
  kit::whenText(t, sizeof(t), at, g.m.utcMs, g.m.tz);
  snprintf(out, cap, "out ~%s", t);
}

// One window's row, its words on `base`.
void stat(lv_layer_t* l, const cqlink::Usage& u, const cqlink::UsageWindow& w, float base) {
  const uint32_t ink = toneOf(u, w);
  char t[40];
  snprintf(t, sizeof(t), "%ld%%", static_cast<long>(w.pct));
  pen::text(l, t, &font_m, kOut, base, ink, Al::Right);
  const float end = kOut - pen::width(&font_m, t) - 10;
  outSaid(u, w, t, sizeof(t));
  if (*t) pen::text(l, t, &font_s, end, base, loot::kBadRgb, Al::Right);
  windowName(w, t, sizeof(t));
  pen::text(l, t, &font_s, kIn, base, loot::kLabelRgb);
  constexpr float gap = loot::kBarGap * kK, part = (kOut - kIn + gap) / loot::kBarParts - gap;
  const float used = constrain(w.pct / 100.0f, 0.0f, 1.0f) * loot::kBarParts, y = roundf(base + loot::kBarY * kK);
  for (int i = 0; i < static_cast<int>(loot::kBarParts); i++) {
    const float x = kIn + i * (part + gap), on = constrain(used - i, 0.0f, 1.0f) * part;
    pen::fill(l, x, y, part, loot::kBarH * kK, loot::kBarOffRgb);
    if (on >= 0.5f) pen::fill(l, x, y, on, loot::kBarH * kK, ink);
  }
}

// A provider's card about the height `mid`.
void stats(lv_layer_t* l, const cqlink::Usage& u, float mid) {
  const float high = roundf(highOf(u)), top = roundf(mid - high / 2), band = top + roundf(loot::kBandH * kK);
  if (!pen::touches(l, pen::area(kCardX, top, kCardWide, high))) return;
  auto down = [&](float y) { return top + y * kK; };
  pen::Pt p[8];
  const int n = pen::cut(p, kCardX, top, kCardWide, high, 0, loot::kCutTop * kK, loot::kCutFoot * kK, 0);
  pen::poly(l, p, n, loot::kFrameRgb);
  for (float x = kCardX + loot::kGridX * kK; x < kCardEnd; x += loot::kGridX * kK) {
    const float cut = max(0.0f, x - (kCardEnd - loot::kCutTop * kK));  // the corner's cut is the band's too
    pen::line(l, {x, top + cut}, {x, band}, 1, loot::kTrimRgb, 51);
  }
  for (int i = 1; i <= 2; i++) pen::fill(l, kCardX, down(loot::kGridY * i), kCardWide, 1, loot::kTrimRgb, 51);
  pen::fill(l, kCardX, band, kCardWide, 1, loot::kTrimRgb);
  pen::fill(l, kCardX + 2, band + 1, loot::kStrip * kK, top + high - band - 3, loot::kTrimRgb, 89);
  pen::loop(l, p, n, 1.4f, loot::kTrimRgb);

  char t[sizeof(u.say) + 8];
  providerName(u, t, sizeof(t));
  pen::text(l, t, &font_row, kC, down(loot::kTitleY), u.old ? loot::kFaintRgb : loot::kTrimRgb, Al::Mid);
  pen::text(l, loot::kUsageWord, &font_s, kIn, down(loot::kUsageY), loot::kAmberRgb);
  ageSaid(u, t, sizeof(t));
  pen::text(l, t, &font_s, kOut, down(loot::kUsageY), loot::kFaintRgb, Al::Right);
  float y = loot::kStatY;
  for (int i = 0; i < u.windowCount; i++, y += loot::kStatPitch) stat(l, u, u.windows[i], down(y));
  const char* said = resetSaid(u);
  if (!*said) return;
  y += loot::kRuleY - loot::kStatPitch;
  pen::fill(l, kIn, down(y), kOut - kIn, 1, loot::kEdgeRgb);
  pen::text(l, said, &font_m, kIn, down(y + loot::kResetY), resetOf(u)->limited ? loot::kBadRgb : loot::kTextRgb);
}

// ---- the alerts

constexpr uint32_t kBuff = 0x143F44, kBuffOut = 0x0D100E, kBuffEdge = 0x3A6656, kBuffTime = 0x9FF3F0, kWords = 0x9FC4C4;
constexpr float kStep = 118, kHalf = 44, kRowY = 178, kHeadY = 270, kWordsY = 304, kLineHigh = 27;
constexpr int kWordsWide = 330, kLines = 3;
const lv_area_t kIconsArea = {0, 94, 465, 230}, kWordsArea = {0, 240, 465, 374};
constexpr int kRunMs = 250;  // a reload's 30 s go once round its box, about 350 pixels

float g_at = 0;       // which alert stands in the middle, on its way there too
int g_to = 0;         // the one it goes to
uint32_t g_id = 0;    // and that one's id: it stays in the middle when others come and go
float g_hold = 0;     // g_at when a finger took it
uint32_t g_ids[kit::kAlertMost] = {};  // the row as it was last looked at
int g_count = 0;
// One is gone: from `g_gapAt` on, or before it, the others are yet to close up, 1 to 0.
float g_gap = 0;
int g_gapAt = 0;
bool g_gapLeft = false;
uint32_t g_look = 0, g_place = 0;
int g_said = -1;  // whose words are drawn

float alertX(int i) {
  const float off = g_gapLeft ? (i < g_gapAt ? -g_gap : 0) : (i >= g_gapAt ? g_gap : 0);
  return kC + (i - g_at + off) * kStep;
}
int middle() { return constrain(static_cast<int>(lroundf(g_at)), 0, max(0, g_count - 1)); }

// the row as it is by now
int rowNow(kit::Alert all[kit::kAlertMost]) {
  const int n = kit::alerts(snap(), cards(), all);
  bool same = n == g_count;
  for (int i = 0; same && i < n; i++) same = all[i].id == g_ids[i];
  if (same) return n;
  int now = -1;
  for (int i = 0; i < n; i++) {
    if (all[i].id == g_id) now = i;
  }
  if (g.anim && n == g_count - 1) {
    int k = 0;
    while (k < n && all[k].id == g_ids[k]) k++;
    g_gap = 1;
    g_gapAt = k;
    g_gapLeft = now >= 0 && k <= now;
  } else {
    g_gap = 0;
  }
  if (now >= 0) {
    g_at += now - g_to;
    g_hold += now - g_to;
    g_to = now;
  } else {
    g_to = constrain(g_to, 0, max(0, n - 1));
  }
  g_count = n;
  for (int i = 0; i < n; i++) g_ids[i] = all[i].id;
  g_id = n ? all[g_to].id : 0;
  return n;
}

bool timed(const kit::Alert& a) { return a.kind == kit::AlertKind::Reload && snap().reloads[a.index].seen; }

// One of the game's buffs: `lit` of it left, up to the top clockwise, the rest gone dark.
void buff(lv_layer_t* l, const Shown& s, float x, float lit, const char* time, long stack) {
  constexpr float z = kHalf, k = z * 0.33f;
  static const pen::Pt box[6] = {{-z, -z}, {z - k, -z}, {z, -z + k}, {z, z}, {-z + k, z}, {-z, z - k}};
  auto on = [&](float dx, float dy) { return pen::Pt{x + dx, kRowY + dy}; };
  pen::Pt p[6], e[8];
  for (int i = 0; i < 6; i++) p[i] = on(box[i].x, box[i].y);
  pen::poly(l, p, 6, kBuff);
  icon(l, s.icon, [&](float dx, float dy) { return on(dx * z / 22, dy * z / 22); }, 4.5f, pen::kCyan);
  if (lit < 1) {
    const int n = edgeOf(box, 0, 1 - lit, e);
    for (int i = 1; i < n; i++) {
      const pen::Pt part[3] = {on(0, 0), on(e[i - 1].x, e[i - 1].y), on(e[i].x, e[i].y)};
      pen::poly(l, part, 3, kBuffOut, 175);
    }
    pen::loop(l, p, 6, 1.6f, kBuffEdge);
  }
  if (lit >= 1) {
    pen::loop(l, p, 6, 4, pen::kCyan);
  } else if (lit > 0) {
    const int n = edgeOf(box, 1 - lit, 1, e);
    for (int i = 1; i < n; i++) pen::line(l, on(e[i - 1].x, e[i - 1].y), on(e[i].x, e[i].y), 4, pen::kCyan);
  }
  if (*time) pen::text(l, time, &font_big, x, kRowY - z - 10, kBuffTime, Al::Mid);
  if (stack > 1) {
    char t[12];
    snprintf(t, sizeof(t), "x%ld", stack);
    pen::text(l, t, &font_s, x + z - 5, kRowY + z - 6, pen::kCyan, Al::Right);
  }
}

}  // namespace
#endif

// ---- alert.h

void describe(const kit::Alert& a, Shown& s) {
  const cqlink::Snapshot& n = snap();
  s.icon = '!';
  s.rgb = a.rgb;
  s.mark = 0;
  s.lit = 1;
  s.head[0] = s.text[0] = s.fig[0] = 0;
  switch (a.kind) {
    case kit::AlertKind::Permit: {
      const cqlink::PermitCard& c = cards().permit[a.index];
      s.icon = 'p';
      s.rgb = pen::kYellow;
      // no number: the call is one of a chat the user runs
      if (c.n > 0) snprintf(s.head, sizeof(s.head), "PERMIT  #%ld", static_cast<long>(c.n));
      else snprintf(s.head, sizeof(s.head), "PERMIT");
      snprintf(s.text, sizeof(s.text), "%s: %s", c.tool, c.chat);
      break;
    }
    case kit::AlertKind::Question: {
      const cqlink::AskCard& c = cards().ask[a.index];
      s.icon = '?';
      s.rgb = pen::kYellow;
      strlcpy(s.head, "QUESTION", sizeof(s.head));
      strlcpy(s.text, *c.chat ? c.chat : c.q[0].text, sizeof(s.text));
      break;
    }
    case kit::AlertKind::Ask: {
      s.icon = 'r';
      s.rgb = pen::kRed;
      strlcpy(s.head, "CONTINUE?", sizeof(s.head));
      snprintf(s.text, sizeof(s.text), "%ld can continue", static_cast<long>(n.ask.count));
      break;
    }
    case kit::AlertKind::Reload: {
      const cqlink::Reload& r = n.reloads[a.index];
      s.icon = 'r';
      s.rgb = pen::kCyan;
      strlcpy(s.head, "RELOAD", sizeof(s.head));
      strlcpy(s.text, *r.window ? r.window : "a VS Code window", sizeof(s.text));
      if (r.seen && g.m.utcMs) {
        const int left = constrain(static_cast<int>(cqlink::kReloadMs - (g.m.utcMs - r.seen)), 0, static_cast<int>(cqlink::kReloadMs));
        s.lit = static_cast<float>(left) / cqlink::kReloadMs;
        snprintf(s.fig, sizeof(s.fig), "%d", (left + 999) / 1000);
      }
      break;
    }
    case kit::AlertKind::Note: {
      const cqlink::Note& t = n.notes[a.index];
      s.rgb = t.red ? pen::kRed : pen::kCyan;
      s.mark = strcmp(t.tone, "error") ? 0 : pen::kRed;
      s.lit = t.lit / 100.0f;
      strlcpy(s.fig, t.fig, sizeof(s.fig));
      strlcpy(s.head, t.word, sizeof(s.head));
      if (!strcmp(s.head, "MEMORY") || !strcmp(s.head, "LEAK")) s.icon = 'm';
      if (!strcmp(s.head, "STATUS")) s.icon = 's';
      strlcpy(s.text, t.text, sizeof(s.text));
      break;
    }
  }
  if (!s.mark) s.mark = s.lit > 0 ? s.rgb : kBoxTrack;
}

#if !CHATQ_PANEL
// Where a ray from the middle at turn `u` leaves the box.
static pen::Pt rayHit(const pen::Pt p[6], float u) {
  const float a = 2 * static_cast<float>(M_PI) * u, dx = sinf(a), dy = -cosf(a);
  float best = 99;
  for (int i = 0; i < 6; i++) {
    const pen::Pt &a0 = p[i], &b0 = p[(i + 1) % 6];
    const float ex = b0.x - a0.x, ey = b0.y - a0.y, den = dx * ey - dy * ex;
    if (fabsf(den) < 1e-6f) continue;
    const float t = (a0.x * ey - a0.y * ex) / den, s = (a0.x * dy - a0.y * dx) / den;
    if (t > 0 && s >= -1e-4f && s <= 1.0001f) best = min(best, t);
  }
  return {dx * best, dy * best};
}

int edgeOf(const pen::Pt box[6], float u0, float u1, pen::Pt out[8]) {
  int n = 0;
  out[n++] = rayHit(box, u0);
  for (int i = 1; i <= 6; i++) {  // the corners from the top right on, the top left last
    const pen::Pt& c = box[i % 6];
    const float u = fmodf(atan2f(c.x, -c.y) / (2 * static_cast<float>(M_PI)) + 1, 1);
    if (u > u0 && u < u1) out[n++] = c;
  }
  out[n++] = rayHit(box, u1);
  return n;
}

// ---- the usage's page

void drawStats(lv_layer_t* l) {
  for (int i = 0; i < snap().usageCount; i++) stats(l, snap().usage[usageOrder(i)], kC + (i - g_card) * kApart);
}

void statsOpen() {
  g_card = g_cardHold = 0;
  g_cardTo = 0;
}

void statsHold() { g_cardHold = g_card; }

// past an end it gives a little
void statsPull(float dy) {
  const float to = g_cardHold - dy / kApart, in = constrain(to, 0.0f, static_cast<float>(max(0, snap().usageCount - 1)));
  g_card = in + constrain((to - in) * 0.3f, -0.1f, 0.1f);
}

// a short quick one goes one on, a long one as far as it went
void statsLet(float dy) {
  const int last = max(0, snap().usageCount - 1), near = constrain(static_cast<int>(lroundf(g_card)), 0, last);
  if (fabsf(dy) < 8) g_cardTo = near;
  else g_cardTo = constrain(dy < 0 ? max(g_cardTo + 1, near) : min(g_cardTo - 1, near), 0, last);
}

void statsEase(float eased, bool held) {
  g_cardTo = constrain(g_cardTo, 0, max(0, snap().usageCount - 1));
  if (held || g_card == g_cardTo) return;
  g_card += (g_cardTo - g_card) * eased;
  if (!g.anim || fabsf(g_cardTo - g_card) < 0.003f) g_card = g_cardTo;
}

void statsTick() {
  static uint32_t drawn = 0, place = 0;
  uint32_t h = snap().usageCount + 1;
  char t[40];
  for (int i = 0; i < snap().usageCount; i++) {
    const cqlink::Usage& u = snap().usage[usageOrder(i)];
    ageSaid(u, t, sizeof(t));
    h = mixIn(mixIn(mixIn(mixIn(h, kit::idOf(u.provider)), kit::idOf(t)), kit::idOf(resetSaid(u))), u.old);
    for (int k = 0; k < u.windowCount; k++) {
      const cqlink::UsageWindow& w = u.windows[k];
      outSaid(u, w, t, sizeof(t));
      h = mixIn(mixIn(mixIn(mixIn(h, kit::idOf(w.label)), w.pct), toneOf(u, w)), kit::idOf(t));
    }
  }
  if (h != drawn) {
    drawn = h;
    glass::dirty(glass::Over);
  }
  if (const uint32_t now = lroundf(g_card * kApart); now != place) {
    place = now;
    glass::dirty(glass::Over);
    glass::still();
  }
}

// ---- the alerts' page

void alertsOpen() {
  g_at = g_gap = g_hold = 0;
  g_to = 0;
  g_id = 0;
  g_count = 0;
  kit::Alert all[kit::kAlertMost];
  rowNow(all);
}

void alertsHold() { g_hold = g_at; }

// past an end it gives a little
void alertsPull(float dx) {
  const float to = g_hold - dx / kStep, in = constrain(to, 0.0f, static_cast<float>(max(0, g_count - 1)));
  g_at = in + constrain((to - in) * 0.3f, -0.14f, 0.14f);
}

// a short quick one goes one on, a long one as far as it went
void alertsLet(float dx) {
  const int near = middle();
  if (fabsf(dx) < 8) g_to = near;
  else g_to = constrain(dx < 0 ? max(g_to + 1, near) : min(g_to - 1, near), 0, max(0, g_count - 1));
  g_id = g_count ? g_ids[g_to] : 0;
}

void alertsEase(float eased, bool held) {
  g_gap = g.anim && g_gap > 0.01f ? g_gap * (1 - eased) : 0;
  if (held || g_at == g_to) return;
  g_at += (g_to - g_at) * eased;
  if (!g.anim || fabsf(g_to - g_at) < 0.005f) g_at = g_to;
}

int alertAt(float x, float y) {
  if (y >= kWordsArea.y1 && y < kWordsArea.y2) return g_count && fabsf(x - kC) < kWordsWide / 2 ? middle() : -1;
  if (y < kIconsArea.y1 || y >= kWordsArea.y1) return -1;
  for (int i = 0; i < g_count; i++) {
    if (fabsf(x - alertX(i)) < kStep / 2) return i;
  }
  return -1;
}

bool alertsGo(int i) {
  if (i == g_to) return true;
  g_to = constrain(i, 0, max(0, g_count - 1));
  g_id = g_count ? g_ids[g_to] : 0;
  return false;
}

void alertsTick() {
  usbTick();
  kit::Alert all[kit::kAlertMost];
  const int n = rowNow(all);
  static Shown s;
  uint32_t h = n + 1;
  for (int i = 0; i < n; i++) {
    describe(all[i], s);
    h = mixIn(mixIn(mixIn(h, all[i].id), kit::idOf(s.head)), kit::idOf(s.text));
  }
  if (h != g_look) {
    g_look = h;
    glass::dirty(glass::Over);
  }
  const uint32_t place = mixIn(lroundf(g_at * kStep * 2), lroundf(g_gap * kStep * 2));
  if (place != g_place) {
    g_place = place;
    glass::dirty(glass::Over, kIconsArea);
    glass::still();
  }
  if (const int now = middle(); now != g_said) {
    g_said = now;
    glass::dirty(glass::Over, kWordsArea);
  }
  static uint32_t ran = 0;
  if (const uint32_t t = static_cast<uint32_t>(g.m.utcMs / kRunMs); t != ran) {
    ran = t;
    for (int i = 0; i < n; i++) {
      if (timed(all[i])) glass::dirty(glass::Over, pen::area(alertX(i) - 50, kIconsArea.y1, 100, kIconsArea.y2 - kIconsArea.y1));
    }
  }
}

void drawAlerts(lv_layer_t* l) {
  usbDraw(l);
  kit::Alert all[kit::kAlertMost];
  const int n = rowNow(all);
  if (!n) return pen::text(l, "NO ALERTS", &font_m, kC, kC + 6, kInkDim, Al::Mid);
  static Shown s;
  for (int i = 0; i < n; i++) {
    const float x = alertX(i);
    if (!pen::touches(l, pen::area(x - 50, kIconsArea.y1, 100, kIconsArea.y2 - kIconsArea.y1))) continue;
    describe(all[i], s);
    const bool runs = timed(all[i]);
    buff(l, s, x, runs ? s.lit : 1, runs ? s.fig : "", all[i].kind == kit::AlertKind::Ask ? snap().ask.count : 0);
  }
  if (!pen::touches(l, kWordsArea)) return;
  describe(all[middle()], s);
  static char line[sizeof(s.text) + 16];
  uint16_t at[kLines];
  pen::text(l, s.head, &font_big, kC, kHeadY, pen::kCyan, Al::Mid);
  const int lines = pen::wrap(&font_l, s.text, kWordsWide, kLines, line, sizeof(line), at);
  for (int i = 0; i < lines; i++) pen::text(l, line + at[i], &font_l, kC, kWordsY + i * kLineHigh, kWords, Al::Mid);
}

#endif

void alertsDemo(cqlink::Snapshot& s, cqlink::Cards& c) {
  if (c.permitCount) c.permitCount--;
  else if (c.askCount) c.askCount--;
  else if (s.hasAsk) s.hasAsk = false;
  else if (s.reloadCount) s.reloadCount--;
  else if (s.noteCount) s.noteCount--;
}

}  // namespace hud
