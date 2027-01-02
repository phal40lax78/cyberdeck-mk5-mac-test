// Written by native/overlay/src/card/loot/shape.rs, its test run with
// CHATQ_GOLDENS=write: change the shapes there, not here. Sizes are the PC
// card's units, colours 0xRRGGBB.
#pragma once

#include <stdint.h>

namespace loot {

constexpr float kCardW = 280.0f;
constexpr float kPad = 12.0f;
constexpr float kBandH = 30.0f;
constexpr float kCutTop = 9.0f;
constexpr float kCutFoot = 11.0f;
constexpr float kStrip = 6.0f;
constexpr float kGridX = 22.0f;
constexpr float kGridY = 13.0f;
constexpr float kStatIn = 18.0f;
constexpr float kTitleY = 21.0f;
constexpr float kTitleSize = 15.0f;
constexpr float kUsageY = 46.0f;
constexpr float kUsageSize = 12.0f;
constexpr float kAgeSize = 11.0f;
constexpr float kStatY = 66.0f;
constexpr float kStatPitch = 25.0f;
constexpr float kStatSize = 12.0f;
constexpr float kPctSize = 13.0f;
constexpr float kBarY = 5.0f;
constexpr float kBarH = 4.0f;
constexpr float kBarParts = 5.0f;
constexpr float kBarGap = 2.0f;
constexpr float kRuleY = 17.0f;
constexpr float kResetY = 18.0f;
constexpr float kResetSize = 13.0f;
constexpr float kStatFoot = 11.0f;
constexpr float kBarFoot = 19.0f;
constexpr float kTierSize = 13.5f;
constexpr float kTierH = 18.0f;
constexpr float kAmmoH = 32.0f;
constexpr float kAmmoBig = 27.0f;
constexpr float kAmmoSmall = 19.0f;
constexpr float kAmmoCap = 7.0f;
constexpr float kAmmoY = 28.0f;
constexpr float kAmmoGap = 7.0f;
constexpr float kAmmoCells = 40.0f;
constexpr float kHeadH = 21.0f;
constexpr float kHeadSize = 12.0f;
constexpr float kRowH = 23.0f;
constexpr float kRowGap = 4.0f;
constexpr float kRowCut = 8.0f;
constexpr float kRowSize = 13.0f;
constexpr float kEndSize = 12.0f;
constexpr float kTab = 5.0f;
constexpr float kSlotW = 25.0f;
constexpr float kCountW = 12.0f;
constexpr float kCountH = 14.0f;

constexpr uint32_t kPlainRgb = 0xD8D2C8;
constexpr uint32_t kLabelRgb = 0xC9C1B8;
constexpr uint32_t kBarOffRgb = 0x2C2A30;
constexpr uint32_t kGroundRgb = 0x0B0B14;
constexpr uint32_t kTabFileRgb = 0xF2C14E;
constexpr uint32_t kCyanRgb = 0x5EF2F8;
constexpr uint32_t kOnCyanRgb = 0x0A1418;
constexpr uint32_t kRedRgb = 0xFF5D54;
constexpr uint32_t kFrameRgb = 0x0E0E17;
constexpr uint32_t kTrimRgb = 0xF75049;
constexpr uint32_t kEdgeRgb = 0x682525;
constexpr uint32_t kAmberRgb = 0xF0B537;
constexpr uint32_t kBadRgb = 0xF75049;
constexpr uint32_t kTextRgb = 0x5EF6FF;
constexpr uint32_t kDimRgb = 0x4CB4BD;
constexpr uint32_t kFaintRgb = 0x8A5C61;

constexpr char kUsageWord[] = "USAGE";
constexpr char kContextWord[] = "CONTEXT: MAIN";
constexpr char kContextFullWord[] = "CONTEXT: NEARLY FULL";
constexpr char kFilesWord[] = "FILES";
constexpr char kQueuedWord[] = "QUEUED";
constexpr char kResetsWord[] = "Resets";

}  // namespace loot
