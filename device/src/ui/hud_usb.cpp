// The word at the foot of the main screen while USB debugging is on, so that it is
// not forgotten: any program on the PC can see and touch the screen then. DEMO in its
// place says that the chats are samples.
#include "../m0/ui.h"
#include "hud_in.h"

namespace hud {

namespace {
const lv_area_t kUsbArea = {173, 434, 293, 460};
}  // namespace

void usbTick() {
  static int was = 0;
  const int now = ui::debugging() ? 1 + demoing() : 0;
  if (now == was) return;
  was = now;
  glass::dirty(glass::Base, kUsbArea);
}

void usbDraw(lv_layer_t* l) {
  if (!ui::debugging() || !pen::touches(l, kUsbArea)) return;
  pen::fill(l, 203, 437, 60, 18, 0x000000, 170);
  pen::text(l, demoing() ? "DEMO" : "USB", &font_s, kC, 451, pen::kYellow, pen::Al::Mid);
}

}  // namespace hud
