// Character view's Mini mode (modekey::HudMode): the gauge and the chats'
// clocks as the desk device's mini HUD has them, small and with no words.
// Each is whole again under the pointer (App::gauges_check, quests_check).
// Nothing in the mini gauge plays: it is drawn at rest.

use serde_json::Value;

use super::loot::shape::{COUNT_H, COUNT_W, CYAN, ON_CYAN, SLOT_W};
use super::{
    LIST_PAD_BOTTOM, LIST_PAD_TOP, LIST_PAD_X, LIST_Q, PIPS, Part, QUEST_RED, Qm, Quests, QuestsIn,
    attention, blink_since, exp_line, exp_reset, figure_tone, key_text, level, need_sign,
    other_windows, pip, quest_text, row_badge, share_left, sign_ink, sign_pose, tone, window_part,
};
use crate::art::{self, Shape, Xf};
use crate::hud::{self, SAY_FACE, alpha};
use crate::look::Look;
use crate::model::{self, s, t};
use crate::panel::Item;
use crate::scene::{self, Draw, Font, Measure};

// the gauge: its window's padding, then in it the level box, the bars at its
// right, the two figures after them and the memory and reload boxes
const PAD_X: f64 = 14.0;
const PAD_Y: f64 = 10.0;
const BADGE_X: f64 = 7.0;
/// The level box, four fifths of the bars beside it, as the whole gauge's.
const BADGE: f64 = 19.0;
const BADGE_SW: f64 = 1.1;
const BAR_X: f64 = 28.0;
const BAR_W: f64 = 143.0;
const EXP_H: f64 = 2.0;
const HP_Y: f64 = 4.0;
const HP_H: f64 = 8.0;
const HP_CUT: f64 = 3.0;
const PIP_Y: f64 = 14.5;
const PIP_W: f64 = 2.6;
const PIP_H: f64 = 9.0;
const PIP_PITCH: f64 = 4.0;
const FIGURE_X: f64 = 177.0;
const FIGURE: Font = Font::new(12.5).weight(600);
const BOX_X: f64 = 204.0;
const BOX: f64 = 23.0;
const BOX_CUT: f64 = 6.0;
const BOX_PITCH: f64 = 30.0;
/// How tall it all is, the line that says whose it is under the bars.
const GAUGE_H: f64 = 50.0;
const NAME: Font = Font::new(17.0).weight(600).tracking(0.4).face(SAY_FACE);
/// The middle of that line's capitals.
const NAME_MID: f64 = 39.5;

/// Character view's gauge window in Mini mode: the gauge that stands in the
/// whole one, small, its item all of the window, so the pointer anywhere on
/// it brings the gauges whole. With no usage, the boxes alone, each with its
/// own card. After them, while chats wait for the user, the quick slot with
/// their count.
pub fn gauge(inp: &hud::GaugesIn, m: &dyn Measure) -> hud::Gauges {
    let look = crate::look::hud_card();
    let boxes = hud::status_boxes(inp.snap, inp.now_ms);
    let mut out = hud::Gauges {
        prims: Vec::new(),
        w: 0.0,
        h: 0.0,
        items: Vec::new(),
        region: Vec::new(),
        wake: None,
    };
    let usage = model::usage_order(inp.snap);
    let waits = model::list(inp.snap, "rows")
        .into_iter()
        .filter(|r| model::need(r) == Some(model::Need::Waiting))
        .count();
    let mut d = Draw::new(inp.opacity);
    let mut x = PAD_X;
    if let Some(u) = usage.first() {
        bars(&mut d, look, u, inp.now_ms, m);
        call(&mut d, inp.c, look, u, m);
        // the line's next step comes with the snapshot; its end does not
        out.wake = exp_reset(u, inp.now_ms);
        x += BOX_X;
    } else if boxes.is_empty() && waits == 0 {
        return out;
    }
    for b in &boxes {
        status_box(&mut d, inp.c, x, b);
        if usage.is_empty()
            && let Some(row) = &b.row
        {
            out.items.push(item(row.clone(), [x, PAD_Y, BOX, BOX]));
        }
        x += BOX_PITCH;
    }
    if waits > 0 {
        slot(&mut d, x, waits);
        x += SLOT_W + COUNT_W;
    }
    // a reload's box goes when its time is up
    if boxes.iter().any(|b| b.kind == hud::BoxKind::Reload) {
        out.wake = out.wake.into_iter().chain([inp.now_ms + 1000]).min();
    }
    // two boxes' room always, so one coming moves nothing
    out.w = x.max(PAD_X + BOX_X + 2.0 * BOX_PITCH) + PAD_X;
    out.h = PAD_Y + GAUGE_H + PAD_Y;
    let all = [0.0, 0.0, out.w, out.h];
    if let Some(u) = usage.first() {
        let row = crate::panel::usage_row(u);
        d.add(scene::hit(
            &s(&row, "key"),
            all[0],
            all[1],
            all[2],
            all[3],
            0.0,
            scene::HAND,
            0,
        ));
        out.items.push(item(row, all));
    }
    out.region.push(all);
    out.prims = d.prims;
    out
}

/// The game's quick slot at `x`, a phone in it, and over its corner how many
/// chats wait for the user.
fn slot(d: &mut Draw, x: f64, waits: usize) {
    let at = Xf::at(x, PAD_Y);
    let frame = Shape::parse("M1,3 H9 L11,1 H24 V18 L18,24 H1 Z");
    let (ground, ink) = (hud::BOX_GROUND, CYAN);
    d.add_opt(scene::path(&frame.xf(at), ground, ink, 1.3, false, false));
    let phone = "M8.5,7 H16.5 V20 H8.5 Z M10.5,9.5 H14.5 M10.5,12 H14.5 M11.5,17.5 H13.5";
    let phone = Shape::parse(phone).xf(at);
    d.add_opt(scene::path(&phone, 0, ink, 1.1, false, false));
    let (cx, top) = (x + SLOT_W - COUNT_W / 2.0, PAD_Y - 5.0);
    d.add(scene::rect(cx, top, COUNT_W, COUNT_H, 2.5, CYAN, 0, 0.0));
    let n = if waits > 9 {
        "9+".to_string()
    } else {
        waits.to_string()
    };
    let size = if waits > 9 { 9.5 } else { 12.0 };
    let f = Font::new(size).weight(700).face(SAY_FACE);
    key_text(d, cx, top + COUNT_H / 2.0, COUNT_W, &n, ON_CYAN, f, 1);
}

fn item(row: Value, rect: [f64; 4]) -> Item {
    Item {
        key: s(&row, "key"),
        row,
        rect,
        tile: None,
        tip: String::new(),
    }
}

/// The level box and the bars of `u`: the grey line to its next reset, the
/// 5h's share left (or the first quota's of a gauge with neither a 5h nor a
/// week), and the week's in pips, the bare percents of both after them.
fn bars(d: &mut Draw, look: &Look, u: &Value, now: i64, m: &dyn Measure) {
    let wins = model::list(u, "windows");
    let week = window_part(&wins, Part::Ram);
    let main = window_part(&wins, Part::Health).or_else(|| other_windows(&wins).first().copied());
    let (x, y) = (PAD_X + BAR_X, PAD_Y);
    let ram = look.argb("ram");
    // the level box, and its number or the provider's letter
    let half = BADGE_SW / 2.0;
    let side = BADGE - BADGE_SW;
    let bx = PAD_X + BADGE_X;
    let shape = art::chamfer(bx + half, y + half, side, side, 0.0, 0.0, 0.0, 0.32 * BADGE);
    let fill = alpha(ram, super::BADGE_FILL);
    d.add_opt(scene::path(&shape, fill, ram, BADGE_SW, false, false));
    let word = level(u).map_or_else(
        || model::gauge_letter(&s(u, "provider")).to_uppercase(),
        |n| n.to_string(),
    );
    let f = Font::new(0.6 * BADGE).weight(600).face(SAY_FACE);
    key_text(d, bx, y + BADGE / 2.0, BADGE, &word, ram, f, 1);
    // the grey line, lit by how much of the window is gone
    let mut line = |w: f64, c: &str| {
        d.add(scene::rect(x, y, w, EXP_H, 0.0, look.argb(c), 0, 0.0));
    };
    line(BAR_W, "health-max");
    if let Some((_, gone)) = exp_line(u, now).filter(|&(_, gone)| gone > 0.0) {
        line(BAR_W * gone, "exp");
    }
    let mut hp = |w: f64, c: &str| {
        let at = art::chamfer(x, y + HP_Y, w, HP_H, 0.0, 0.0, HP_CUT, 0.0);
        d.add_opt(scene::path(&at, look.argb(c), 0, 0.0, false, false));
    };
    hp(BAR_W, "track");
    let left = share_left(main);
    if BAR_W * left >= 1.0 {
        hp(BAR_W * left, "health");
    }
    if let Some(w) = week {
        let lit = (share_left(Some(w)) * PIPS as f64).ceil() as usize;
        for i in 0..PIPS {
            let at = (x + i as f64 * PIP_PITCH, y + PIP_Y);
            let c = look.argb(if i < lit { "ram" } else { "health" });
            let shape = pip(at, PIP_W, PIP_H, 1.0);
            d.add_opt(scene::path(&shape, c, 0, 0.0, false, false));
        }
    }
    let f = FIGURE.face(hud::face(m));
    let hp_mid = HP_Y + HP_H / 2.0;
    let pip_mid = PIP_Y + PIP_H / 2.0;
    for (w, mid) in [(main, hp_mid), (week, pip_mid)] {
        if let Some(w) = w {
            let share = (share_left(Some(w)) * 100.0).round().to_string();
            let ink = figure_tone(look, u, w, now);
            let room = BOX_X - FIGURE_X;
            key_text(d, PAD_X + FIGURE_X, y + mid, room, &share, ink, f, 0);
        }
    }
}

/// Whose gauge it is, as the whole one's call has it (hud::call): the red
/// phone, the provider's name and its voice, faint for old figures.
fn call(d: &mut Draw, c: &hud::Colours, look: &Look, u: &Value, m: &dyn Measure) {
    let (ink, red) = if t(u, "stale") {
        (look.argb("faint"), look.argb("faint"))
    } else {
        (c.text, alpha(look.argb("health"), 0.8))
    };
    let at = Xf::at(PAD_X, PAD_Y);
    let stroke = |d: &mut Draw, path: &str, at: Xf, ink: u32, sw: f64| {
        d.add_opt(scene::path(
            &Shape::parse(path).xf(at),
            0,
            ink,
            sw,
            false,
            false,
        ));
    };
    stroke(d, "M8,33 H15 V47 H8 Z", at, red, 1.1);
    stroke(
        d,
        "M13,31.5 A3,3 0 0 1 17,34 M13,29 A6,6 0 0 1 20,34",
        at,
        red,
        1.1,
    );
    d.add(scene::rect(
        PAD_X + 9.5,
        PAD_Y + 42.0,
        4.0,
        3.4,
        0.0,
        red,
        0,
        0.0,
    ));
    let name = s(u, "provider").to_uppercase();
    let x = PAD_X + BAR_X;
    let w = m.size(&name, NAME, None, 0).0;
    key_text(d, x, PAD_Y + NAME_MID, w + 2.0, &name, ink, NAME, 0);
    let voice = Xf::at(x + w + 5.0, PAD_Y + NAME_MID);
    d.add_opt(scene::path(
        &Shape::circle(0.0, 0.0, 1.3).xf(voice),
        ink,
        0,
        0.0,
        false,
        false,
    ));
    stroke(
        d,
        "M3,-3 A4.5,4.5 0 0 1 3,3 M6,-5 A7.5,7.5 0 0 1 6,5",
        voice,
        ink,
        1.3,
    );
}

/// A status box of the gauge window, its icon alone: what it says is on its
/// card, with the gauges whole.
fn status_box(d: &mut Draw, c: &hud::Colours, x: f64, b: &hud::StatusBox) {
    let ink = if b.red { c.cut } else { c.text };
    let tile = art::chamfer(x, PAD_Y, BOX, BOX, 0.0, BOX_CUT, 0.0, BOX_CUT);
    d.add_opt(scene::path(&tile, hud::BOX_GROUND, ink, 1.3, false, false));
    let ink = if b.icon_red { c.cut } else { ink };
    let (cx, cy) = (x + BOX / 2.0, PAD_Y + BOX / 2.0);
    match hud::box_icon(b.kind) {
        Some(icon) => {
            let at = Xf::scale(1.4, cx - 8.4, cy - 8.4);
            d.add_opt(scene::path(&icon.xf(at), 0, ink, 1.5, true, true));
        }
        None => attention(d, cx - 7.5, cy - 7.5, 15.0, ink),
    }
}

// the clocks: a chat's badge and its clock after it, a row a chat
const CLOCK_Q: Qm = Qm {
    font: 16.0,
    badge: 16.0,
    badge_leg: 6.3,
    badge_in: [0.5, 1.5, 2.2],
    box_sw: 1.2,
    ..LIST_Q
};
const ROW: f64 = 25.0;
const PROJECT_GAP: f64 = 9.0;
const CLOCK_GAP: f64 = 7.0;
const CLOCK_MIN: f64 = 48.0;

/// A row of the clocks: a chat, or a folded project by the mark and count of
/// what its chats need of the user.
enum Row<'a> {
    Chat(&'a Value),
    Folded(model::Need, usize),
}

/// Character view's quest window in Mini mode: every chat of the list by its
/// state's badge and its clock, in the list's order, a gap between projects;
/// a folded project one row, none where it needs nothing. Its right edge and
/// its top are the list's, which stands in its place while the pointer is on
/// it. Past `cap_h` it is cut as the list is.
pub fn clocks(inp: &QuestsIn, m: &dyn Measure) -> Quests {
    let mut out = Quests::default();
    let mut groups = hud::folder_groups(inp.snap);
    let mut rows: Vec<Vec<Row>> = Vec::new();
    groups.retain_mut(|g| {
        g.rows.sort_by_key(|r| hud::place(r));
        let of: Vec<Row> = if inp.folded.contains(&hud::new_key(&g.key)) {
            let need = model::most_urgent(&g.rows);
            // its first chat stands for it where the clocks are cut
            g.rows.truncate(1);
            need.map(|(kind, n)| Row::Folded(kind, n))
                .into_iter()
                .collect()
        } else {
            g.rows.iter().map(|r| Row::Chat(r)).collect()
        };
        let some = !of.is_empty();
        if some {
            rows.push(of);
        }
        some
    });
    if rows.is_empty() {
        return out;
    }
    // the rows that fit, by hud::keep_order
    let order = hud::keep_order(inp.snap, &groups);
    let all: usize = rows.iter().map(Vec::len).sum();
    let first = |n: usize| -> Vec<Vec<&Row>> {
        groups
            .iter()
            .zip(&rows)
            .map(|(g, of)| {
                let kept = |k: usize| hud::kept(&order[..n], g.rows[k]);
                let on = of.iter().enumerate().filter(|&(k, _)| kept(k));
                on.map(|(_, row)| row).collect::<Vec<_>>()
            })
            .filter(|on| !on.is_empty())
            .collect()
    };
    let height = |shown: &[Vec<&Row>]| {
        let n: usize = shown.iter().map(Vec::len).sum();
        let lines = n + usize::from(n < all);
        let gaps = shown.len().saturating_sub(1);
        LIST_PAD_TOP + lines as f64 * ROW + gaps as f64 * PROJECT_GAP + LIST_PAD_BOTTOM
    };
    let shown = (0..=order.len())
        .rev()
        .map(first)
        .find(|shown| height(shown) <= inp.cap_h)
        .unwrap_or_default();
    let left = all - shown.iter().map(Vec::len).sum::<usize>();
    let more = (left > 0).then(|| format!("+{left} more"));
    let dev = |v: f64| hud::dev(v, inp.scale);
    let q = &CLOCK_Q;
    let f = Font::new(q.font).weight(600).face(hud::face(m));
    let words = |row: &Row| match row {
        Row::Chat(r) => {
            let clock = model::format_row_clock(&model::row_clock(r), inp.now_ms);
            clock.trim().to_string()
        }
        Row::Folded(_, n) => n.to_string(),
    };
    let wide = |t: &str| m.size(t, f, None, 0).0;
    let column = shown
        .iter()
        .flatten()
        .map(|r| wide(&words(r)))
        .fold(CLOCK_MIN, f64::max);
    let inner = (q.badge + CLOCK_GAP + column).max(more.as_deref().map_or(0.0, wide));
    out.w = (LIST_PAD_X + inner + LIST_PAD_X).ceil();
    let right = out.w - LIST_PAD_X;
    let badge_x = dev(right - column - CLOCK_GAP - q.badge);
    let mut d = Draw::new(inp.opacity);
    let mut y = LIST_PAD_TOP;
    // a text that ends at the right, its middle the row's
    let say = |d: &mut Draw, y: f64, text: &str, ink: u32, glow: f64| {
        let (w, h) = m.size(text, f, None, 0);
        let top = dev(y + (ROW - h) / 2.0);
        quest_text(d, right - w, top, w, h, text, ink, glow, f, q);
    };
    for (i, project) in shown.iter().enumerate() {
        if i > 0 {
            y += PROJECT_GAP;
        }
        for row in project {
            let by = dev(y + (ROW - q.badge) / 2.0);
            let (ink, glow) = match row {
                Row::Chat(r) => {
                    let since = blink_since(inp, r, &mut out.wake);
                    let p = sign_pose(hud::row_sign(r), since);
                    row_badge(&mut d, q, r, badge_x, by, p);
                    (QUEST_RED, 0.6)
                }
                Row::Folded(kind, _) => {
                    let (ink, glow) = sign_ink(need_sign(*kind), 1.0);
                    d.add_opt(scene::canon(kind.mark(), badge_x, by, q.badge, ink));
                    (ink, glow)
                }
            };
            say(&mut d, y, &words(row), ink, glow);
            y += ROW;
        }
    }
    if let Some(more) = more {
        say(&mut d, y, &more, tone(QUEST_RED, 0.0, 0.75), 0.0);
        y += ROW;
    }
    out.h = y + LIST_PAD_BOTTOM;
    out.region.push([0.0, 0.0, out.w, out.h]);
    out.prims = d.prims;
    out
}
