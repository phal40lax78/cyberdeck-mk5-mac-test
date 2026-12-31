#include "voice.h"

#include <esp_dsp.h>
#include <math.h>
#include <string.h>

#include <algorithm>

#include "voice_echo.h"

namespace voice {

namespace {

constexpr float kPi = 3.14159265f;

// ---- the recipe's numbers

struct Mood {
  const char* id;
  int count;
  int8_t step[5];  // semitones over the pitch
  int8_t end;
  double slow;
};
// the recipe's five, and what the skin's other moods take
constexpr Mood kMood[] = {
    {"ready", 4, {0, 5, 7, 12}, 7, 1.0},       {"pleased", 5, {0, 4, 7, 12, 14}, 16, .92},
    {"sad", 4, {0, 3, 5, 7}, -4, 1.17},        {"idle", 4, {0, 2, 5, 7}, 0, 1.15},
    {"smug", 5, {0, 4, 7, 12, 14}, 16, .92},   {"scared", 4, {0, 3, 5, 7}, -4, 1.17},
    {"angry", 4, {0, 5, 7, 12}, 7, 1.0},
};
constexpr Mood kAsk = {"ask", 4, {0, 5, 7, 12}, 17, 1.0};

constexpr char kVowel[] = "aeiouy";
constexpr float kBreath[6] = {1.0f, 1.5f, 2.2f, .7f, .5f, 1.9f};
constexpr float kMouth[6][3] = {{700, 1150, 2500}, {500, 1750, 2500}, {320, 2200, 3000},
                                {480, 850, 2400},  {340, 750, 2250},  {330, 1900, 2600}};
constexpr float kWide = 1.5f;
constexpr double kSyllableMs = 142, kLongestMs = 3400, kFull = 4 * kRate;
constexpr const char* kDigit[] = {"zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine"};

// ---- the syllables

// numpy's default_rng(seed).random(), its first draw: PCG64 behind a SeedSequence.
// The recipe takes a syllable's length from it, so this is what keeps the rhythm.
struct Wide {
  uint64_t hi, lo;
};
Wide sum(Wide a, Wide b) {
  const uint64_t lo = a.lo + b.lo;
  return {a.hi + b.hi + (lo < a.lo), lo};
}
Wide times(Wide a, Wide b) {
  const uint64_t a0 = a.lo & 0xFFFFFFFF, a1 = a.lo >> 32, b0 = b.lo & 0xFFFFFFFF, b1 = b.lo >> 32;
  const uint64_t low = a0 * b0, x = a1 * b0 + (low >> 32), y = a0 * b1 + (x & 0xFFFFFFFF);
  return {a1 * b1 + (x >> 32) + (y >> 32) + a.hi * b.lo + a.lo * b.hi, y << 32 | (low & 0xFFFFFFFF)};
}
double draw(uint32_t seed) {
  uint32_t h = 0x43B0D7E5, pool[4];
  const auto hash = [&h](uint32_t v) {
    v ^= h, h *= 0x931E8875, v *= h;
    return v ^ v >> 16;
  };
  for (int i = 0; i < 4; i++) pool[i] = hash(i ? 0 : seed);
  for (int from = 0; from < 4; from++) {
    for (int to = 0; to < 4; to++) {
      if (from == to) continue;
      const uint32_t v = 0xCA01F9DD * pool[to] - 0x4973F715 * hash(pool[from]);
      pool[to] = v ^ v >> 16;
    }
  }
  h = 0x8B51F9DD;
  uint64_t w[4];
  for (int i = 0; i < 8; i++) {
    uint32_t v = pool[i % 4] ^ h;
    h *= 0x58F38DED, v *= h, v ^= v >> 16;
    w[i / 2] = i % 2 ? w[i / 2] | static_cast<uint64_t>(v) << 32 : v;
  }
  constexpr Wide kTimes = {0x2360ED051FC65DA4, 0x4385DF649FCCF645};
  const Wide inc = {w[2] << 1 | w[3] >> 63, w[3] << 1 | 1};
  Wide s = sum(inc, {w[0], w[1]});
  for (int i = 0; i < 2; i++) s = sum(times(s, kTimes), inc);
  const uint64_t x = s.hi ^ s.lo;
  const int r = s.hi >> 58;
  return static_cast<double>((x >> r | x << (-r & 63)) >> 11) / 9007199254740992.0;
}

struct Syllable {
  uint32_t seed;
  uint8_t first, last;       // its vowels
  bool hard, soft, end;      // the consonant before them; the last of its phrase
};

int vowelOf(char c) {
  const char* at = strchr(kVowel, c);
  return at && c ? at - kVowel : -1;
}

struct Reader {
  Syllable* out;
  int count = 0;
  int inPhrase = 0;  // syllables of this phrase, the ones left out too
  char word[64];
  int letters = 0;

  void keep(const char* from, const char* vowels, const char* to) {
    if (inPhrase++ % 2 || count == kSyllables) return;
    Syllable& s = out[count++];
    s = {};
    for (const char* c = from; c < to; c++) s.seed = (s.seed * 31 + static_cast<uint8_t>(*c)) % 99991;
    s.first = vowelOf(*vowels), s.last = vowelOf(to[-1]);
    const char before = vowels > from ? vowels[-1] : 0;
    s.hard = before && strchr("ptkbdgqxc", before), s.soft = before && strchr("sfzhj", before);
  }
  void wordEnds() {
    if (letters > 3 && word[letters - 1] == 'e' && vowelOf(word[letters - 2]) < 0) letters--;
    const char *c = word, *const end = word + letters;
    bool any = false;
    while (c < end) {
      const char *from = c, *vowels;
      while (c < end && vowelOf(*c) < 0) c++;
      if (c == end) break;
      for (vowels = c; c < end && vowelOf(*c) >= 0;) c++;
      keep(from, vowels, c);
      any = true;
    }
    if (letters && !any && letters < static_cast<int>(sizeof(word))) {  // "hmm" is said with an e
      word[letters] = 'e';
      keep(word, end, end + 1);
    }
    letters = 0;
  }
  void phraseEnds() {
    wordEnds();
    // cut short by kSyllables, a phrase has no end
    if (inPhrase && (inPhrase + 1) / 2 <= count - began) out[count - 1].end = true;
    inPhrase = 0, began = count;
  }
  int began = 0;
};

}  // namespace

bool score(Score& s, const Shape& shape, const char* mood, bool asks, const char* text) {
  s.steps = s.notes = s.n = 0;
  Syllable said[kSyllables];
  Reader r{said};
  for (const char* p = text; *p; p++) {
    const char c = *p >= 'A' && *p <= 'Z' ? *p + 32 : *p;
    if (c == '.' || c == ':' || c == ',' || c == '\n') {
      r.phraseEnds();
    } else if (c >= '0' && c <= '9') {
      for (const char* d = kDigit[c - '0']; *d && r.letters < static_cast<int>(sizeof(r.word)); d++) r.word[r.letters++] = *d;
      r.wordEnds();
    } else if (c == ' ' || (c >= '\t' && c <= '\r')) {
      r.wordEnds();
    } else if (c >= 'a' && c <= 'z' && r.letters < static_cast<int>(sizeof(r.word))) {
      r.word[r.letters++] = c;
    }
  }
  r.phraseEnds();
  if (!r.count) return false;

  const Mood* m = &kMood[0];
  for (const Mood& k : kMood) {
    if (!strcmp(k.id, mood)) m = &k;
  }
  if (asks) m = &kAsk;
  const auto hzOf = [&](int semitones) { return shape.pitch * powf(2, semitones / 12.0f); };
  const auto add = [&s](float hz, int n, float loud, int vowel) {
    s.step[s.steps++] = {hz, n, loud, vowel, log2f(hz)};
    s.n += n;
  };
  const float end = hzOf(m->end);
  const int pause = kRate * 14 / 100;
  const double ms = std::min(kSyllableMs / static_cast<double>(shape.speed) * m->slow, kLongestMs / r.count);
  for (int i = 0; i < r.count && s.n <= kFull; i++) {
    const Syllable& y = said[i];
    const float hz = hzOf(m->step[y.seed % m->count]);
    const int n = static_cast<int>(kRate * ms / 1000 * (.75 + .5 * draw(y.seed)));
    s.note[s.notes++] = {s.n, hz, y.hard};
    add(hz, n, y.hard || y.soft ? .35f : .8f, y.first);
    add(hz, n / 2, 1, y.last);
    if (y.end) {
      add(end, static_cast<int>(n * .9), .8f, y.last);
      add(end, pause, 0, 0);
    }
  }
  if (s.step[s.steps - 1].loud) add(end, pause, 0, 0);
  return true;
}

// ---- the sound

namespace {

constexpr int kFft = 2048, kBlock = kFft / 2;
constexpr int kParts = (2 * kEcho - 1 + kBlock - 1) / kBlock;  // of the echo's spectrum
constexpr int kHalf = (kBlock + 1) * 2;                        // floats of one part: a real sound's other half mirrors it
constexpr int kKept = (kParts + 1) / 2;                        // pairs of the line one step of the echo looks back on
constexpr int kEvery = 32;                                     // samples between two looks at the score
constexpr int kSine = 4096;
static_assert(kFast >= kSine * sizeof(float) && kFast >= kFft * 3 * sizeof(float), "fast holds the sine, then a transform and its table");

int pairsOf(int n) { return (n + kFft - 1) / kFft; }
int longOf(int n) { return n + 2 * kEcho; }
constexpr size_t kOwn = static_cast<size_t>(kParts) * kHalf, kSpec = static_cast<size_t>(kKept) * kFft * 2;

// phases are fractions of a turn in 32 bits
uint32_t turns(float x) { return static_cast<uint32_t>(static_cast<int64_t>(x * 4294967296.0f)); }

void level(float* x, int n) {
  double e = 0;
  for (int i = 0; i < n; i++) e += x[i] * x[i];
  const float g = 1 / (sqrtf(e / n) + 1e-9f);
  for (int i = 0; i < n; i++) x[i] *= g;
}

struct Noise {
  uint32_t s = 11;
  uint32_t bits() { return s ^= s << 13, s ^= s >> 17, s ^= s << 5; }
  // the sum of four: near enough to a bell curve
  float next() {
    float x = 0;
    for (int i = 0; i < 4; i++) x += static_cast<int32_t>(bits()) * (1 / 2147483648.0f);
    return x * .866f;
  }
};

class Maker {
 public:
  Maker(const Score& s, const Shape& shape, float* room, uint8_t* fast, const std::atomic<bool>& stop)
      : s_(s), shape_(shape), stop_(stop), n_(s.n), sine_(reinterpret_cast<float*>(fast)), work_(sine_), one_(room),
        two_(one_ + n_), air_(two_ + n_), throat_(air_ + n_), glass_(throat_ + n_), room_(room) {
    for (int i = 0; i < kSine; i++) sine_[i] = sinf(2 * kPi * (i + .5f) / kSine);
  }
  const int16_t* run(int& n) {
    if (!tones()) return nullptr;
    strike();
    mix();
    if (!echo()) return nullptr;
    return finish(n);
  }

 private:
  const Score& s_;
  const Shape& shape_;
  const std::atomic<bool>& stop_;
  const int n_;
  float *sine_, *work_;  // one block: the sine first, a transform later
  float *one_, *two_, *air_, *throat_, *glass_, *room_;
  Noise noise_;

  float sine(uint32_t p) const { return sine_[p >> 20]; }

  // A stepped track smoothed by a Hann window: each step is a ramp in closed form.
  template <class Of>
  float track(int at, int width, Of of) const {
    float y = of(s_.step[0]);
    int start = 0;
    for (int i = 1; i < s_.steps; i++) {
      start += s_.step[i - 1].n;
      const float u = (at - start) / static_cast<float>(width) + .5f;
      if (u <= 0) break;
      const float d = of(s_.step[i]) - of(s_.step[i - 1]);
      if (d != 0) y += u >= 1 ? d : d * (u - sine(turns(u)) / (2 * kPi));
    }
    return y;
  }

  // The glow, the same an octave up for the echo, the air and the throat.
  bool tones() {
    static constexpr float kGlow[4] = {1, 1.004f, 2.003f, 3}, kGlowLoud[4] = {1, .7f, .35f, .12f};
    static constexpr float kVoice[3] = {1, 1.498f, 2.01f}, kVoiceLoud[3] = {1, .25f, .38f};
    static constexpr float kForm[3] = {1, .8f, .5f}, kFormWide[3] = {170, 230, 300};
    constexpr int kHigh = 24, kSoft = 19;  // partials of the throat; samples the air's noise is smoothed over
    uint32_t glow[8] = {}, throat[3] = {}, centre = 0, off[kHigh + 1];
    float amp[3][kHigh + 1], aim[3][kHigh + 1], hann[kSoft], left[kSoft], right[kSoft];
    for (int h = 0; h <= kHigh; h++) off[h] = turns(fmodf(h * h * .3f / (2 * kPi), 1));
    float all = 0;
    for (int i = 0; i < kSoft; i++) {
      all += hann[i] = .5f - .5f * cosf(2 * kPi * (i + 1) / (kSoft + 1));
      left[i] = noise_.next(), right[i] = noise_.next();
    }
    for (float& x : hann) x /= all;
    int turn = 0;
    float hz0 = 0, loud0 = 0, centre0 = 0;
    for (int b = 0; b <= n_; b += kEvery) {
      if (stop_) return false;
      const float t = b / static_cast<float>(kRate);
      const float hz = exp2f(track(b, 722, [](const Step& s) { return s.octave; })) * (1 + .009f * sinf(2 * kPi * 5.5f * t));
      const float loud = std::max(0.f, track(b, 802, [](const Step& s) { return s.loud; }));
      const float mid = std::min(4200.f, std::max(700.f, 1500 * track(b, 962, [](const Step& s) { return kBreath[s.vowel]; })));
      const float shake = 1 + .4f * sinf(2 * kPi * 9 * t);
      float form[3];
      for (int j = 0; j < 3; j++) form[j] = kWide * track(b, 482, [j](const Step& s) { return kMouth[s.vowel][j]; });
      for (int l = 0; l < 3; l++) {
        for (int h = 1; h <= kHigh; h++) {
          const float f = hz * kVoice[l] * h;
          float q = 0;
          if (f < 6500) {
            q = .03f;
            for (int j = 0; j < 3; j++) {
              const float d = (f - form[j]) / kFormWide[j];
              if (d * d < 12) q += kForm[j] * expf(-d * d);
            }
          }
          aim[l][h] = q * kVoiceLoud[l];
        }
      }
      if (b) {
        const int from = b - kEvery;
        const float turnsEach = (hz0 + hz) / 2 / kRate, rise = (loud - loud0) / kEvery;
        const uint32_t centreEach = turns((centre0 + mid) / 2 / kRate);
        uint32_t each[8];
        for (int i = 0; i < 8; i++) each[i] = turns(turnsEach * kGlow[i & 3] * (i < 4 ? 1 : 2));
        float a = loud0;
        for (int i = 0; i < kEvery; i++) {
          a += rise, centre += centreEach;
          float x = 0, y = 0;
          for (int j = 0; j < 4; j++) {
            x += kGlowLoud[j] * sine(glow[j] += each[j]);
            y += kGlowLoud[j] * sine(glow[j + 4] += each[j + 4]);
          }
          one_[from + i] = a * x, two_[from + i] = a * y;
          left[turn] = noise_.next(), right[turn] = noise_.next();
          turn = turn == kSoft - 1 ? 0 : turn + 1;
          float u = 0, v = 0;
          for (int j = 0, k = turn; j < kSoft; j++) {
            u += hann[j] * left[k], v += hann[j] * right[k];
            k = k == kSoft - 1 ? 0 : k + 1;
          }
          air_[from + i] = a * shake * (u * sine(centre + 0x40000000u) + v * sine(centre));
        }
        float x[kEvery] = {};
        for (int l = 0; l < 3; l++) {
          const uint32_t step = turns(turnsEach * kVoice[l]);
          for (int h = 1; h <= kHigh; h++) {
            float q = amp[l][h];
            const float dq = (aim[l][h] - q) / kEvery;
            if (q == 0 && dq == 0) continue;
            uint32_t p = throat[l] * h + off[h];
            const uint32_t by = step * h;
            for (float& to : x) to += (q += dq) * sine(p += by);
          }
          throat[l] += step * kEvery;
        }
        a = loud0;
        for (int i = 0; i < kEvery; i++) throat_[from + i] = x[i] * (a += rise);
      }
      memcpy(amp, aim, sizeof(amp));
      hz0 = hz, loud0 = loud, centre0 = mid;
    }
    // the end of the last pause, silent anyway
    for (int i = n_ / kEvery * kEvery; i < n_; i++) one_[i] = two_[i] = air_[i] = throat_[i] = 0;
    return true;
  }

  // a glass note on each syllable
  void strike() {
    static constexpr float kRing[3] = {1, 2.76f, 5.4f}, kLoud[3] = {1, .45f, .2f}, kFades[3] = {.16f, .08f, .04f};
    memset(glass_, 0, n_ * sizeof(float));
    for (int k = 0; k < s_.notes; k++) {
      const int n = std::min(kRate / 2, n_ - s_.note[k].at);
      for (int j = 0; j < 3; j++) {
        const float hz = s_.note[k].hz * 2 * kRing[j];
        if (hz >= 7000) continue;
        uint32_t p = 0;
        const uint32_t by = turns(hz / kRate);
        float e = kLoud[j];
        const float fall = expf(-1 / (kRate * kFades[j]));
        for (int i = 0; i < n; i++, p += by, e *= fall) glass_[s_.note[k].at + i] += e * sine(p) * (i < 64 ? i / 64.f : 1);
      }
    }
  }

  // 50 ms of clicks on each hard consonant: added to `to`, or only the loudest one found
  float crackle(float* to, float loud) {
    constexpr int kLong = kRate / 20;
    float most = 0;
    for (int k = 0; k < s_.notes; k++) {
      if (!s_.note[k].hard) continue;
      float before = 0;
      for (int i = 0; i < kLong; i++) {
        const float sound = noise_.next(), x = noise_.bits() < 3994319585u ? 0 : sound;  // .93 of them silent
        const float y = (x - before) * (1 - i / (kLong - 1.f));
        before = x;
        most = std::max(most, fabsf(y));
        if (to && s_.note[k].at + i < n_) to[s_.note[k].at + i] += loud * y;
      }
    }
    return most;
  }

  // one_: the line itself; two_: what the echo repeats
  void mix() {
    for (float* x : {one_, two_, air_, throat_, glass_}) level(x, n_);
    // the throat's metal: a ringing, and six short echoes
    uint32_t p = 0;
    for (int i = 0; i < n_; i++, p += turns(930.f / kRate)) throat_[i] *= .9f + .14f * sine(p);
    for (int i = n_ - 1; i >= 0; i--) {
      float x = 0;
      for (int j = 6; j >= 0; j--) x = x * .2f + (i >= j * 33 ? throat_[i - j * 33] : 0);
      throat_[i] = x;
    }
    level(throat_, n_);
    for (int i = 0; i < n_; i++) one_[i] = shape_.glow * one_[i] + shape_.air * air_[i] + shape_.glass * glass_[i];
    const Noise again = noise_;
    const float most = crackle(nullptr, 0);
    noise_ = again;
    crackle(one_, shape_.spark * 3 / (most + 1e-9f));
    level(one_, n_);
    for (int i = 0; i < n_; i++) one_[i] += shape_.throat * throat_[i];
    level(one_, n_);
    for (int i = 0; i < n_; i++) two_[i] = one_[i] * .6f + two_[i] * .5f * shape_.glow + glass_[i] * shape_.glass / 1.5f;
  }

  void transform() {
    dsps_fft2r_fc32(work_, kFft);
    dsps_bit_rev_fc32(work_, kFft);
  }

  // One echo that runs both ways: .26 of it ahead of the line, .42 behind. From
  // here on the parts are done with, so their memory is the echo's: after one_
  // the sum, at the end the last of the line's spectrum and then the echo's own.
  // The sum grows over what it is made from, which stands kFft further on: a
  // step writes only where the line was already read.
  bool echo() {
    constexpr size_t kBytes = kFft * 2 * sizeof(float);
    const int pairs = pairsOf(n_), lead = kEcho - 1, total = longOf(n_);
    float* const own = room_ + roomOf(s_) - kOwn;
    float* const spec = own - kSpec;
    float *const sum = two_, *const line = sum + kFft;
    if (dsps_fft2r_init_fc32(work_ + kFft * 2, kFft) != ESP_OK) return false;
    memmove(line, two_, n_ * sizeof(float));
    memset(sum, 0, kFft * sizeof(float));
    for (int q = 0; q < kParts; q++) {
      memset(work_, 0, kBytes);
      for (int i = 0; i < kBlock; i++) {
        const int d = q * kBlock + i - lead;
        if (d >= kEcho) break;
        float k = 0;
        if (d >= 0) k += .42f * kEchoes[d];
        if (d <= 0) k += .26f * kEchoes[-d];
        work_[i * 2] = k * kEchoScale / kFft;
      }
      transform();
      memcpy(own + q * kHalf, work_, kHalf * sizeof(float));
    }
    bool done = true;
    for (int s = 0; s <= 2 * (pairs - 1) + kParts - 1; s++) {
      if (stop_) {
        done = false;
        break;
      }
      // two blocks in one transform, since the sound and the echo are real
      if (const int p = s / 2; s % 2 == 0 && p < pairs) {
        for (int i = 0; i < kBlock; i++) {
          const int x = p * kFft + i;
          work_[i * 2] = x < n_ ? line[x] : 0, work_[i * 2 + 1] = x + kBlock < n_ ? line[x + kBlock] : 0;
        }
        memset(work_ + kFft, 0, kBytes / 2);
        transform();
        memcpy(spec + p % kKept * kFft * 2, work_, kBytes);
      }
      memset(work_, 0, kBytes);
      for (int p = std::max(0, (s - kParts + 2) / 2); p < pairs && 2 * p <= s; p++) {
        const float *x = spec + p % kKept * kFft * 2, *k = own + (s - 2 * p) * kHalf;
        // the real part into the odd places: swapped, so the forward transform goes back
        for (int i = 0; i < kHalf; i += 2) {
          work_[i + 1] += x[i] * k[i] - x[i + 1] * k[i + 1];
          work_[i] += x[i] * k[i + 1] + x[i + 1] * k[i];
        }
        k += kFft * 2;  // read backwards from here: the mirrored half
        for (int i = kHalf; i < kFft * 2; i += 2) {
          work_[i + 1] += x[i] * k[-i] + x[i + 1] * k[1 - i];
          work_[i] += x[i + 1] * k[-i] - x[i] * k[1 - i];
        }
      }
      transform();
      float *first = sum + s * kBlock, *second = first + kBlock;
      memset(first + kFft, 0, kBlock * sizeof(float));
      for (int i = 0; i < kFft; i++) first[i] += work_[i * 2 + 1], second[i] += work_[i * 2];
    }
    dsps_fft2r_deinit_fc32();
    for (int i = 0; i < n_; i++) sum[lead + i] += one_[i];
    return done;
  }

  const int16_t* finish(int& n) {
    float* const z = two_;
    const int total = longOf(n_);
    // 350 Hz low cut, forwards and backwards: the speaker has no lows to waste power on
    const float w = tanf(kPi * 350 / kRate), root = sqrtf(2) * w, n0 = 1 / (1 + root + w * w);
    const float b1 = 2 * (w * w - 1) * n0, b2 = (1 - root + w * w) * n0;
    for (const bool back : {false, true}) {
      float s1 = 0, s2 = 0;
      for (int i = 0; i < total; i++) {
        float& v = z[back ? total - 1 - i : i];
        const float x = v * n0, y = x + s1;
        s1 = -2 * x - b1 * y + s2, s2 = x - b2 * y, v = y;
      }
    }
    level(z, total);
    int from = -1, to = 0;
    for (int i = 0; i < total; i++) {
      z[i] = tanhf(z[i] * .25f) * .95f;
      if (fabsf(z[i]) <= .03f) continue;
      if (from < 0) from = i;
      to = i + 1;
    }
    n = from < 0 ? 0 : to - from;
    const float edge = std::min(400, n / 4) - 1;
    // in place: a sample is written where only ones already read stood
    int16_t* const out = reinterpret_cast<int16_t*>(z);
    for (int i = 0; i < n; i++) {
      const int16_t v = z[from + i] * std::min(1.f, std::min(i, n - 1 - i) / edge) * 32767;
      memcpy(out + i, &v, sizeof(v));
    }
    return out;
  }
};

}  // namespace

size_t roomOf(const Score& s) {
  const size_t n = s.n;
  // the five parts; then the line, the sum of the echo, and the two spectra
  return std::max(5 * n, n + longOf(n) + 3 * kFft + kSpec + kOwn);
}

const int16_t* make(const Score& s, const Shape& shape, float* room, uint8_t* fast, const std::atomic<bool>& stop, int& n) {
  return Maker(s, shape, room, fast, stop).run(n);
}

}  // namespace voice
