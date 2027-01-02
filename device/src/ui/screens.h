// The app's screens for the round panel (spec 8.2): which of Pair, Confirm and
// the main screen (hud.h) is on show, and how BOOT, time and the link move
// between them; the dimming too. Loop task only. The link task's word comes in
// through cqlink::tcp::view().
#pragma once

#include <lvgl.h>

namespace screens {

// Build them. Needs ui::init(). Without it tick() still obeys a `forget`.
void init();

// Once a loop: pick what is on show and fill it.
void tick();

// Whether a command over the cable may show or touch the screen now: only while USB
// debugging is on, and never over Pair, whose code it could read, nor over a question
// that a finger is to answer (spec 7.2).
bool cableMay();

// BOOT on a lit screen: one step back.
void boot();

// BOOT went down. True: it is the talk key too (spec 9.5, "Listening"), so tick() sees
// what comes of it: let go at once it is boot(), and held it records.
bool listen();

// A serial command put a chart up: the app stays off the screen until BOOT.
void chart();

// Say so on the screen, and restart.
[[noreturn]] void restart();

// Erase the pairing and the WiFi, and restart (spec 7.3).
void forget();

}  // namespace screens
