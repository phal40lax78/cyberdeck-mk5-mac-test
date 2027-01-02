#include "sound.h"

#include <Arduino.h>
#include <driver/i2s_std.h>
#include <esp_heap_caps.h>
#include <math.h>

#include <atomic>
#include <new>

#include "../link/mem.h"
#include "../m0/hw.h"
#include "../m0/ui.h"

namespace sound {

namespace {

constexpr int kRate = voice::kRate;
constexpr int kFrames = 160;            // 10 ms a piece
// over the loop task, or a frame being drawn would tear the sound
constexpr UBaseType_t kPriority = 4;
constexpr float kFirst = 987.77f, kSecond = 1318.51f;  // B5, E6
constexpr int kSecondAt = 1760;         // samples: 110 ms after the first
constexpr int kLong = kRate * 6 / 10;
// Internal RAM left to the radios and the AES hardware while a line is made;
// with less free, its block is PSRAM too and it takes longer.
constexpr size_t kSpare = 28 * 1024;
// Speech that has not ended and does not come: the amplifier is not kept on for more.
constexpr int kDry = 5 * kRate / kFrames;  // pieces

// The vendor's order for playing (07_ES8311, es8311_init with MCLK 256 times
// the rate, 16 bits, the codec as slave), without the microphone's part.
constexpr uint8_t kStart[][2] = {
    {0x00, 0x1F}, {0x00, 0x00}, {0x00, 0x80},                              // reset, power on
    {0x01, 0x3F}, {0x02, 0x00}, {0x03, 0x10}, {0x04, 0x10}, {0x05, 0x00},  // clocks
    {0x06, 0x03}, {0x07, 0x00}, {0x08, 0xFF},
    {0x09, 0x0C}, {0x0A, 0x0C},                                            // I2S, 16 bits
    {0x0D, 0x01}, {0x0E, 0x02}, {0x12, 0x00}, {0x13, 0x10}, {0x37, 0x08},  // the DAC and its output
};
// The ES7210, in the vendor's order (06_ES7210, es7210.cpp) for a slave at 16 kHz with
// MCLK 256 times that, 16 bits, microphones 1 and 2. The last two are their gain, 30 dB.
constexpr uint8_t kMicStart[][2] = {
    {0x00, 0xFF}, {0x00, 0x41}, {0x01, 0x1F}, {0x09, 0x30}, {0x0A, 0x30},  // reset, its start
    {0x40, 0xC3}, {0x41, 0x70}, {0x42, 0x70}, {0x07, 0x20}, {0x02, 0xC1},  // analog, bias, clocks
    {0x04, 0x01}, {0x05, 0x00}, {0x11, 0x60}, {0x12, 0x00},                // I2S, 16 bits
    {0x4B, 0xFF}, {0x4C, 0xFF}, {0x01, 0x14}, {0x4B, 0x00},                // power
    {0x06, 0x00}, {0x47, 0x00}, {0x48, 0x00}, {0x49, 0xFF}, {0x4A, 0xFF},
    {0x43, 0x1A}, {0x44, 0x1A},
};
constexpr uint8_t kMicStop[][2] = {{0x47, 0xFF}, {0x48, 0xFF}, {0x49, 0xFF}, {0x4A, 0xFF},
                                   {0x4B, 0xFF}, {0x4C, 0xFF}, {0x01, 0x7F}, {0x06, 0x07}};
constexpr int kSettle = 30;  // pieces until what it gives is sound
constexpr int kAfter = 20;   // pieces taken once the key is up: a finger is quicker than a word's end
constexpr uint32_t kMicRoom = kRate * 8;  // samples that may wait for a slow network

// Its analog parts off again.
constexpr uint8_t kStop[][2] = {{0x32, 0x00}, {0x12, 0x02}, {0x0E, 0xFF}, {0x0D, 0xFA}, {0x00, 0x1F}};

float g_in[kFrames];           // the sound task's
int16_t g_piece[kFrames * 2];  // the same

struct Line {
  voice::Score score;
  voice::Shape shape;
  int percent, spare;
};

// One line's speech, from the link task to the sound task. A ring: `put` is the
// one's to move, `got` the other's, both only ever up.
struct Speech {
  int64_t id;
  int percent;
  int refs = 1;            // under g_mux
  bool begun = false;      // the link task's
  int16_t* pcm = nullptr;  // from the first sample on
  std::atomic<uint32_t> put{0}, got{0};
  std::atomic<bool> ended{false};
};

// One recording, from the sound task to the link task: a ring as Speech is.
struct Recording {
  int64_t id;
  int refs = 1;  // under g_mux
  int16_t* pcm = nullptr;  // from the sound task on
  std::atomic<uint32_t> put{0}, got{0};
  std::atomic<bool> up{false}, dropped{false};  // the key is up; called off
  std::atomic<bool> failed{false}, ended{false};  // `failed` before `ended`, and that after the last `put`
};

portMUX_TYPE g_mux = portMUX_INITIALIZER_UNLOCKED;
Speech* g_asked = nullptr;   // with the next, under g_mux: the line speech may come for
Speech* g_spoken = nullptr;  // speech to be said
Recording* g_take = nullptr;  // the last one, under g_mux
bool g_taking = false;       // under g_mux: it waits for the microphone, or has it
bool g_runs = false;         // these four under g_mux: the task is there
int g_ring = 0;              // a chime to play, 0 none
int g_ringing = 0;           // the one that sounds
Line* g_next = nullptr;      // a line to say
std::atomic<bool> g_stop{false};  // for the line being made or said

// a struck note, `n` samples after it began
float note(float hz, int n) {
  if (n < 0) return 0;
  const float t = n / static_cast<float>(kRate), w = 2 * static_cast<float>(M_PI) * hz * t;
  return min(1.0f, n / 48.0f) * expf(-9 * t) * (sinf(w) + 0.25f * sinf(2 * w));
}

void release(Speech* s) {
  if (!s) return;
  portENTER_CRITICAL(&g_mux);
  const bool last = !--s->refs;
  portEXIT_CRITICAL(&g_mux);
  if (!last) return;
  cqlink::psFree(s->pcm);
  delete s;
}

void release(Recording* r) {
  if (!r) return;
  portENTER_CRITICAL(&g_mux);
  const bool last = !--r->refs;
  portEXIT_CRITICAL(&g_mux);
  if (!last) return;
  if (r->pcm) memset(r->pcm, 0, kMicRoom * sizeof(int16_t));
  cqlink::psFree(r->pcm);
  delete r;
}

bool takes() {
  portENTER_CRITICAL(&g_mux);
  const bool now = g_taking;
  portEXIT_CRITICAL(&g_mux);
  return now;
}

// The pins of both chips, which share the clocks
i2s_std_config_t wires() {
  i2s_std_config_t std = {};
  std.clk_cfg = I2S_STD_CLK_DEFAULT_CONFIG(kRate);
  std.slot_cfg = I2S_STD_PHILIPS_SLOT_DEFAULT_CONFIG(I2S_DATA_BIT_WIDTH_16BIT, I2S_SLOT_MODE_STEREO);
  std.gpio_cfg.mclk = static_cast<gpio_num_t>(board::PIN_ES7210_MCLK);
  std.gpio_cfg.bclk = static_cast<gpio_num_t>(board::PIN_ES7210_BCLK);
  std.gpio_cfg.ws = static_cast<gpio_num_t>(board::PIN_ES7210_LRCK);
  std.gpio_cfg.dout = I2S_GPIO_UNUSED;
  std.gpio_cfg.din = I2S_GPIO_UNUSED;
  return std;
}

// Pieces of kFrames samples, -32768 to 32767, as `next(piece)` fills them, until
// it says that was the last or `stop` says so.
template <class Next, class Stop>
void play(int percent, Next next, Stop stop) {
  i2s_chan_handle_t out = nullptr;
  i2s_chan_config_t chan = I2S_CHANNEL_DEFAULT_CONFIG(I2S_NUM_AUTO, I2S_ROLE_MASTER);
  chan.dma_desc_num = 4;
  chan.dma_frame_num = kFrames;
  chan.auto_clear = true;
  if (i2s_new_channel(&chan, &out, nullptr) != ESP_OK) return;
  i2s_std_config_t std = wires();
  std.gpio_cfg.dout = static_cast<gpio_num_t>(board::PIN_ES8311_DOUT);
  // 0xBF is 0 dB and a step is half a dB: 100 % is that, 20 % is 24 dB below
  const uint8_t volume[][2] = {{0x32, static_cast<uint8_t>(0xBF - (100 - constrain(percent, 1, 100)) * 6 / 10)}};
  if (i2s_channel_init_std_mode(out, &std) == ESP_OK && i2s_channel_enable(out) == ESP_OK) {
    if (hw::codec(kStart, sizeof(kStart) / 2) && hw::codec(volume, 1)) {
      pinMode(board::PIN_PA, OUTPUT);
      digitalWrite(board::PIN_PA, HIGH);
      int lead = 5, tail = 5;  // pieces of silence: the amplifier wakes, and what is queued is played out
      bool last = false;
      while (tail) {
        memset(g_in, 0, sizeof(g_in));
        const bool cut = !last && stop();
        if (lead) lead--;
        else if (last) tail--;
        else last = !next(g_in);
        if (cut) last = true, lead = 0;
        for (int i = 0; i < kFrames; i++) {
          float v = g_in[i];
          if (cut) v *= 1 - i / static_cast<float>(kFrames);  // no click
          g_piece[i * 2] = g_piece[i * 2 + 1] = static_cast<int16_t>(constrain(v, -32000.0f, 32000.0f));
        }
        size_t put = 0;
        if (i2s_channel_write(out, g_piece, sizeof(g_piece), &put, 200) != ESP_OK) break;
      }
      digitalWrite(board::PIN_PA, LOW);
    }
    hw::codec(kStop, sizeof(kStop) / 2);
    i2s_channel_disable(out);
  }
  i2s_del_channel(out);
}

// `n` samples as `at(i)` gives them
template <class At>
auto known(int n, At at) {
  return [n, at, from = 0](float* piece) mutable {
    for (int i = 0; i < kFrames && from + i < n; i++) piece[i] = at(from + i);
    return (from += kFrames) < n;
  };
}

void ring(int percent) {
  play(percent, known(kLong, [](int i) { return 11000 * (note(kFirst, i) + note(kSecond, i - kSecondAt)); }), takes);
}

// The left microphone into `r`, until the key is up, it is called off or it is long
// enough. False: there is no memory, no microphone, or nobody reads it.
bool hear(Recording& r) {
  r.pcm = static_cast<int16_t*>(cqlink::psAlloc(kMicRoom * sizeof(int16_t)));
  if (!r.pcm) return false;
  i2s_chan_handle_t in = nullptr;
  i2s_chan_config_t chan = I2S_CHANNEL_DEFAULT_CONFIG(I2S_NUM_AUTO, I2S_ROLE_MASTER);
  chan.dma_desc_num = 8;
  chan.dma_frame_num = kFrames;
  if (i2s_new_channel(&chan, nullptr, &in) != ESP_OK) return false;
  i2s_std_config_t std = wires();
  std.gpio_cfg.din = static_cast<gpio_num_t>(board::PIN_ES7210_DIN);
  bool good = i2s_channel_init_std_mode(in, &std) == ESP_OK && i2s_channel_enable(in) == ESP_OK;
  if (good) {
    good = hw::microphones(kMicStart, sizeof(kMicStart) / 2);
    int settle = kSettle, after = kAfter;
    while (good && !r.dropped && after && r.put < static_cast<uint32_t>(kListenMost * kRate)) {
      size_t bytes = 0;
      good = i2s_channel_read(in, g_piece, sizeof(g_piece), &bytes, 200) == ESP_OK && bytes == sizeof(g_piece);
      if (!good) break;
      if (r.up) after--;
      if (settle) {
        settle--;
        continue;
      }
      const uint32_t put = r.put;
      good = put - r.got + kFrames <= kMicRoom;
      for (int i = 0; good && i < kFrames; i++) r.pcm[(put + i) % kMicRoom] = g_piece[i * 2];
      if (good) r.put = put + kFrames;
    }
    hw::microphones(kMicStop, sizeof(kMicStop) / 2);
    i2s_channel_disable(in);
  }
  i2s_del_channel(in);
  memset(g_piece, 0, sizeof(g_piece));
  return good;
}

void record(Recording& r) {
  if (!hear(r)) r.failed = true;
  r.ended = true;
  if (ui::debugging()) {
    Serial.printf("microphone: %.2f s taken%s, stack %u free\n", r.put.load() / static_cast<float>(kRate),
                  r.failed ? ", failed" : r.dropped ? ", called off" : "",
                  static_cast<unsigned>(uxTaskGetStackHighWaterMark(nullptr)));
  }
}

// Speech as it comes: silence where it is late.
void say(Speech& s) {
  int dry = 0;
  play(s.percent, [&s, &dry](float* piece) {
    const bool ended = s.ended;  // before `put`: nothing is put after it
    const uint32_t got = s.got, there = s.put - got, n = min<uint32_t>(there, kFrames);
    for (uint32_t i = 0; i < n; i++) piece[i] = s.pcm[(got + i) % kSpeechRoom];
    s.got = got + n;
    dry = n ? 0 : dry + 1;
    return ended ? there > n : dry < kDry;
  }, [] { return g_stop.load(); });
  s.ended = true;  // what comes after a dry end has nobody to say it
  if (ui::debugging()) {
    Serial.printf("speech: %.2f s said, stack %u free\n", s.got.load() / static_cast<float>(kRate),
                  static_cast<unsigned>(uxTaskGetStackHighWaterMark(nullptr)));
  }
}

void speak(const Line& line) {
  const uint32_t t0 = millis();
  float* room = static_cast<float*>(heap_caps_aligned_alloc(16, voice::roomOf(line.score) * sizeof(float), MALLOC_CAP_SPIRAM));
  uint8_t* fast = nullptr;
  if (heap_caps_get_free_size(MALLOC_CAP_DMA) >= voice::kFast + kSpare) {
    fast = static_cast<uint8_t*>(heap_caps_aligned_alloc(16, voice::kFast, MALLOC_CAP_INTERNAL | MALLOC_CAP_8BIT));
  }
  const bool quick = fast;
  if (!fast) fast = static_cast<uint8_t*>(heap_caps_aligned_alloc(16, voice::kFast, MALLOC_CAP_SPIRAM));
  if (room && fast) {
    // under the skin's decoder and the link: the picture goes first
    vTaskPrioritySet(nullptr, tskIDLE_PRIORITY);
    int n = 0;
    const int16_t* pcm = voice::make(line.score, line.shape, room, fast, g_stop, n);
    vTaskPrioritySet(nullptr, kPriority);
    heap_caps_free(fast);
    fast = nullptr;
    if (ui::debugging()) {
      Serial.printf("voice: %.2f s made in %lu ms, %s RAM, stack %u free\n", n / static_cast<float>(kRate),
                    static_cast<unsigned long>(millis() - t0), quick ? "internal" : "external",
                    static_cast<unsigned>(uxTaskGetStackHighWaterMark(nullptr)));
    }
    if (pcm) play(line.percent, known(n, [pcm](int i) { return static_cast<float>(pcm[i]); }), [] { return g_stop.load(); });
  } else {
    Serial.println("voice: no memory for a line");
    if (line.spare > 0 && !g_stop) ring(line.spare);
  }
  heap_caps_free(room);
  heap_caps_free(fast);
}

void task(void*) {
  for (;;) {
    portENTER_CRITICAL(&g_mux);
    Recording* const recording = g_taking ? g_take : nullptr;
    if (recording) recording->refs++;
    portEXIT_CRITICAL(&g_mux);
    if (recording) {
      record(*recording);
      portENTER_CRITICAL(&g_mux);
      if (g_take == recording) g_taking = false;  // else a newer one waits
      portEXIT_CRITICAL(&g_mux);
      release(recording);
      continue;
    }
    portENTER_CRITICAL(&g_mux);
    if (g_taking) {  // it has come since
      portEXIT_CRITICAL(&g_mux);
      continue;
    }
    const int percent = g_ringing = g_ring;
    g_ring = 0;
    Line* line = nullptr;
    Speech* spoken = nullptr;
    if (!percent) {
      line = g_next;
      g_next = nullptr;
      if (!line) spoken = g_spoken, g_spoken = nullptr;
      g_stop = false;
      if (!line && !spoken) g_runs = false;
    }
    portEXIT_CRITICAL(&g_mux);
    if (percent) {
      ring(percent);
    } else if (line) {
      speak(*line);
      cqlink::psFree(line);
    } else if (spoken) {
      say(*spoken);
      release(spoken);
    } else {
      break;
    }
  }
  vTaskDelete(nullptr);
}

void start() {
  portENTER_CRITICAL(&g_mux);
  const bool runs = g_runs;
  g_runs = true;
  portEXIT_CRITICAL(&g_mux);
  if (runs) return;
  if (xTaskCreatePinnedToCore(task, "sound", 6144, nullptr, kPriority, nullptr, 0) == pdPASS) return;
  hush();
  portENTER_CRITICAL(&g_mux);
  g_runs = false;
  g_ring = 0;
  if (g_taking) g_take->failed = true, g_take->ended = true;
  g_taking = false;
  portEXIT_CRITICAL(&g_mux);
}

// The line that waits its turn is `line` from now on, or the speech that will
// come is `asked`, and what sounds of either ends.
void put(Line* line, Speech* asked = nullptr) {
  portENTER_CRITICAL(&g_mux);
  Line* const old = g_next;
  Speech* const before = g_asked;
  Speech* const waits = g_spoken;
  g_next = line;
  g_asked = asked;
  g_spoken = nullptr;
  g_stop = true;
  portEXIT_CRITICAL(&g_mux);
  cqlink::psFree(old);
  release(before);
  release(waits);
}

// The speech asked for, held, if it is line `id`'s, or any's for -1.
Speech* hold(int64_t id) {
  portENTER_CRITICAL(&g_mux);
  Speech* const s = g_asked && (id == -1 || g_asked->id == id) ? g_asked : nullptr;
  if (s) s->refs++;
  portEXIT_CRITICAL(&g_mux);
  return s;
}

void begin(Speech* s) {
  s->begun = true;
  portENTER_CRITICAL(&g_mux);
  const bool still = g_asked == s;  // a hush may have come since
  if (still) g_spoken = s, s->refs++;
  portEXIT_CRITICAL(&g_mux);
  if (still) start();
}

}  // namespace

void chime(int percent) {
  portENTER_CRITICAL(&g_mux);
  const bool same = percent == g_ringing;
  g_ring = same ? 0 : max(percent, 0);
  portEXIT_CRITICAL(&g_mux);
  if (percent > 0 && !same) start();
}

bool say(const voice::Shape& shape, const char* mood, bool asks, const char* text, int percent, int spare) {
  if (takes()) return false;
  Line* line = static_cast<Line*>(cqlink::psAlloc(sizeof(Line)));
  if (!line) return false;
  if (!voice::score(line->score, shape, mood, asks, text)) {
    cqlink::psFree(line);
    return false;
  }
  line->shape = shape;
  line->percent = percent;
  line->spare = spare;
  put(line);
  start();
  return true;
}

void hush() { put(nullptr); }

bool busy() {
  portENTER_CRITICAL(&g_mux);
  const bool runs = g_runs;
  portEXIT_CRITICAL(&g_mux);
  return runs;
}

void speechAsked(int64_t id, int percent) {
  if (takes()) return;
  Speech* const s = new (std::nothrow) Speech;
  if (s) s->id = id, s->percent = percent;
  put(nullptr, s);
}

void speech(int64_t id, const int16_t* pcm, size_t n) {
  Speech* const s = hold(id);
  if (!s) return;
  if (!s->ended) {
    if (!s->pcm) s->pcm = static_cast<int16_t*>(cqlink::psAlloc(kSpeechRoom * sizeof(int16_t)));
    const uint32_t at = s->put % kSpeechRoom, waits = s->put - s->got;
    if (!s->pcm || waits + n > kSpeechRoom) {
      Serial.printf("speech: %s, the line ends here\n", s->pcm ? "too much at once" : "no memory");
      s->ended = true;
    } else {
      const size_t one = min<size_t>(n, kSpeechRoom - at);
      memcpy(s->pcm + at, pcm, one * sizeof(int16_t));
      memcpy(s->pcm, pcm + one, (n - one) * sizeof(int16_t));
      s->put = s->put + n;
      if (!s->begun && s->put >= kSpeechHead) begin(s);
    }
  }
  release(s);
}

void speechEnd(int64_t id) {
  Speech* const s = hold(id);
  if (!s) return;
  s->ended = true;
  if (!s->begun && s->put) begin(s);
  release(s);
}

void listen(int64_t id) {
  Recording* const r = new (std::nothrow) Recording;
  if (r) r->id = id;
  portENTER_CRITICAL(&g_mux);
  Recording* const before = g_take;
  if (before) before->dropped = true;
  g_take = r;
  g_taking = r;
  portEXIT_CRITICAL(&g_mux);
  release(before);
  hush();
  if (r) start();
}

void listenEnd() {
  portENTER_CRITICAL(&g_mux);
  if (g_take) g_take->up = true;
  portEXIT_CRITICAL(&g_mux);
}

void listenDrop() {
  portENTER_CRITICAL(&g_mux);
  if (g_take) g_take->dropped = true;
  portEXIT_CRITICAL(&g_mux);
}

Take take() {
  portENTER_CRITICAL(&g_mux);
  const Recording* const r = g_take;
  const Take t = !r ? Take::Failed : r->dropped ? Take::None : !r->ended ? Take::On : r->failed ? Take::Failed : Take::Over;
  portEXIT_CRITICAL(&g_mux);
  return t;
}

Got taken(int64_t id, int16_t* out, size_t& n) {
  portENTER_CRITICAL(&g_mux);
  Recording* const r = g_take && g_take->id == id ? g_take : nullptr;
  if (r) r->refs++;
  portEXIT_CRITICAL(&g_mux);
  if (!r) return Got::Lost;
  const bool ended = r->ended;  // before `put`: nothing is put after it
  const uint32_t got = r->got, there = r->put - got;
  Got what = Got::Piece;
  if (r->dropped || r->failed) what = Got::Lost;
  else if (ended && !there) what = Got::Over;
  else if (!ended && there < n) what = Got::None;
  if (what == Got::Piece) {
    n = min<size_t>(n, there);
    for (size_t i = 0; i < n; i++) out[i] = r->pcm[(got + i) % kMicRoom];
    r->got = got + n;
  }
  release(r);
  return what;
}

}  // namespace sound
