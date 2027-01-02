// Character view's card parts in the shapes of the game's item screens: a
// weapon's stats for a gauge (stats), its tier line and ammo counter for a
// chat's model, mode and context (tier), a container's CONTENTS rows for the
// files and the messages that wait (contents), its key prompts (keys), and
// the scanner's frame while a file is held over the card (scanner). Redrawn
// from the screen, no art of the game's. Panel view has none of them.

pub mod shape;

use serde_json::Value;

use self::shape::*;
use super::{
    INNER, In, KEY_CYAN, KEY_INK, META_MARK, PAD_BOTTOM, PAD_TOP, UsageRow, context_cells_of,
    elide, key_text, usage_rows, width,
};
use crate::art::{self, Shape};
use crate::hud::{self, SAY_FACE, alpha};
use crate::look::Look;
use crate::model::{self, get, s};
use crate::scene::{self, Draw, Font, Measure};

// a capital's middle over its baseline, of its size, in the HUD's face
const CAP: f64 = 0.355;

/// `text` on the baseline `base` from `x`, `w` wide, by `align` in it.
#[allow(clippy::too_many_arguments)]
fn say(d: &mut Draw, x: f64, base: f64, w: f64, text: &str, ink: u32, f: Font, align: i32) {
    key_text(d, x, base - CAP * f.size, w, text, ink, f, align);
}

/// `text` whole, or cut to `w`.
fn fit(m: &dyn Measure, text: &str, f: Font, w: f64) -> String {
    if width(m, text, f) > w {
        elide(m, text, f, w)
    } else {
        text.to_string()
    }
}

// ---- a gauge's card: a weapon's stats ----

/// The stats stand in from the strip as far as from the right.
const STAT_X: f64 = STAT_IN - PAD;
const STAT_R: f64 = CARD_W - PAD - STAT_IN;

/// A gauge's card under its frame (stats_frame): the provider in the title
/// band, when its figures are from, a row a window - its name, when it runs
/// out, the share used over a line in five parts - and the next reset. Its
/// height, in the body's units.
pub(super) fn stats(d: &mut Draw, m: &dyn Measure, inp: &In, u: &Value) -> f64 {
    let look = inp.look;
    let face = hud::face(m);
    let f = |size: f64| Font::new(size).face(face);
    // from the card's top to the body's
    let at = |y: f64| y - PAD_TOP;
    let stale = model::t(u, "stale");
    let name = fit(
        m,
        &s(u, "provider").to_uppercase(),
        f(TITLE_SIZE),
        INNER - 24.0,
    );
    let title = if stale {
        look.argb("faint")
    } else {
        look.argb("trim")
    };
    say(d, 0.0, at(TITLE_Y), INNER, &name, title, f(TITLE_SIZE), 1);
    let amber = look.argb("warning");
    say(d, STAT_X, at(USAGE_Y), 80.0, USAGE, amber, f(USAGE_SIZE), 0);
    let left = STAT_X + width(m, USAGE, f(USAGE_SIZE)) + 10.0;
    let status = fit(m, &s(u, "status"), f(AGE_SIZE), STAT_R - left);
    let faint = look.argb("faint");
    say(
        d,
        left,
        at(USAGE_Y),
        STAT_R - left,
        &status,
        faint,
        f(AGE_SIZE),
        2,
    );
    let rows = usage_rows(inp, u);
    let mut base = at(STAT_Y - STAT_PITCH);
    for r in &rows {
        base += STAT_PITCH;
        stat(d, m, look, r, base, face);
    }
    let Some((name, when, limited)) = rows
        .iter()
        .find_map(|r| r.reset.as_ref().map(|(at, l)| (&r.name, at, *l)))
    else {
        return base + BAR_FOOT - PAD_BOTTOM;
    };
    let rule = base + RULE_Y;
    let edge = look.argb("edge");
    d.add(scene::rect(
        STAT_X,
        rule,
        STAT_R - STAT_X,
        1.0,
        0.0,
        edge,
        0,
        0.0,
    ));
    let text = fit(m, &resets(name, when), f(RESET_SIZE), STAT_R - STAT_X);
    let ink = look.argb(if limited { "critical" } else { "text" });
    let foot = rule + RESET_Y;
    say(
        d,
        STAT_X,
        foot,
        STAT_R - STAT_X,
        &text,
        ink,
        f(RESET_SIZE),
        0,
    );
    foot + STAT_FOOT - PAD_BOTTOM
}

/// One window's row, its words on `base`.
fn stat(d: &mut Draw, m: &dyn Measure, look: &Look, r: &UsageRow, base: f64, face: &'static str) {
    let f = |size: f64| Font::new(size).face(face);
    let ink = if r.tone == "text" {
        PLAIN
    } else {
        look.argb(&r.tone)
    };
    let pw = width(m, &r.pct, f(PCT_SIZE)).ceil();
    say(d, STAT_R - pw, base, pw, &r.pct, ink, f(PCT_SIZE), 2);
    let mut right = STAT_R - pw - 8.0;
    if !r.out.is_empty() {
        let w = width(m, &r.out, f(AGE_SIZE)).ceil();
        let red = look.argb("critical");
        say(d, right - w, base, w, &r.out, red, f(AGE_SIZE), 2);
        right -= w + 8.0;
    }
    let room = right - STAT_X;
    let name = fit(m, &r.name.to_uppercase(), f(STAT_SIZE), room);
    say(d, STAT_X, base, room, &name, LABEL, f(STAT_SIZE), 0);
    let part = (STAT_R - STAT_X + BAR_GAP) / BAR_PARTS - BAR_GAP;
    for i in 0..BAR_PARTS as usize {
        let x = STAT_X + i as f64 * (part + BAR_GAP);
        let on = (r.used * BAR_PARTS - i as f64).clamp(0.0, 1.0) * part;
        for (w, c) in [(part, BAR_OFF), (on, ink)] {
            if w >= 0.5 {
                d.add(scene::rect(x, base + BAR_Y, w, BAR_H, 0.0, c, 0, 0.0));
            }
        }
    }
}

/// The frame of a gauge's card, `w` of its `h` tall: cut at its right's two
/// corners, the title band with its faint grid, and the strip under it.
pub(super) fn stats_frame(d: &mut Draw, look: &Look, w: f64, h: f64) {
    let trim = look.argb("trim");
    let (l, t, r, b) = (0.5, 0.5, w - 0.5, h - 0.5);
    let whole = art::chamfer(l, t, r - l, b - t, 0.0, CUT_TOP, CUT_FOOT, 0.0);
    d.add_opt(scene::path(
        &whole,
        look.argb("frame"),
        trim,
        1.0,
        false,
        false,
    ));
    let mut grid = Vec::new();
    let mut x = l + GRID_X;
    while x < r {
        // the corner's cut is the band's too
        let top = t + (x - (r - CUT_TOP)).max(0.0);
        grid.push((vec![(x, top), (x, BAND_H)], false));
        x += GRID_X;
    }
    for y in [t + GRID_Y, t + 2.0 * GRID_Y] {
        grid.push((vec![(l, y), (r, y)], false));
    }
    let grid = Shape::from_figures(&grid);
    d.add_opt(scene::path(&grid, 0, alpha(trim, 0.2), 0.6, false, false));
    d.add(scene::rect(l, BAND_H, r - l, 1.0, 0.0, trim, 0, 0.0));
    let strip = h - BAND_H - 2.0;
    let dull = alpha(trim, 0.35);
    d.add(scene::rect(
        1.5,
        BAND_H + 1.0,
        STRIP.min((w - 3.0).max(0.0)),
        strip,
        0.0,
        dull,
        0,
        0.0,
    ));
}

// ---- a chat's model, mode, branch and context ----

/// The lines under a chat's head: the model that answers and the mode it is
/// in as a weapon's tier ("OPUS 5.6 / ACCEPT EDITS"), the mode red where
/// nothing is asked; the branch behind a hex sign; and the context as the
/// ammo counter, what is used over where it ends, a bar of cells under both.
/// Its height; 0 for a row that says none of them.
pub(super) fn tier(d: &mut Draw, m: &dyn Measure, inp: &In, y: f64) -> f64 {
    let look = inp.look;
    let row = inp.row;
    let face = hud::face(m);
    let f = |size: f64| Font::new(size).face(face);
    let amber = look.argb("warning");
    let mut at = y + 3.0;
    let model = s(row, "modelSaid").to_uppercase();
    let (mode, loose) = match get(row, "modeSaid") {
        Some(v) => (s(v, "word").to_uppercase(), v["loose"] == true),
        None => (String::new(), false),
    };
    let branch = model::branch_parts(row);
    let ctx = model::context_figures(row);
    if model.is_empty() && mode.is_empty() && branch.is_none() && ctx.is_none() {
        return 0.0;
    }
    if !model.is_empty() || !mode.is_empty() {
        // the mode is never cut: a long model's name is
        let tf = f(TIER_SIZE);
        let gap = if model.is_empty() || mode.is_empty() {
            ""
        } else {
            " / "
        };
        let rest = width(m, &format!("{gap}{mode}"), tf);
        let model = fit(m, &model, tf, INNER - rest);
        let lead = format!("{model}{gap}");
        let base = at + 13.0;
        let mx = width(m, &lead, tf);
        say(d, 0.0, base, mx + 2.0, &lead, amber, tf, 0);
        let ink = if loose { look.argb("critical") } else { amber };
        if !mode.is_empty() {
            say(d, mx, base, INNER - mx, &mode, ink, tf, 0);
        }
        at += TIER_H;
    }
    let count = ctx.as_ref().map(|c| {
        let (used, of) = c.figures.split_once(" / ").unwrap_or((&c.figures, ""));
        (used.to_uppercase(), of.to_uppercase())
    });
    let (uf, of) = (
        Font::new(AMMO_BIG).weight(600).face(SAY_FACE),
        Font::new(AMMO_SMALL).weight(500).face(SAY_FACE),
    );
    let count_w = count.as_ref().map_or(0.0, |(used, limit)| {
        let limit_w = if limit.is_empty() {
            0.0
        } else {
            AMMO_GAP + width(m, limit, of)
        };
        (width(m, used, uf) + limit_w).ceil()
    });
    if let Some((name, detached)) = &branch {
        let bf = f(13.0);
        let lead = 16.0;
        let word = if *detached { " detached" } else { "" };
        let word_w = width(m, word, f(11.0));
        let whole = lead + width(m, name, bf) + word_w;
        // beside the counter where it fits, else a line of its own: cut to
        // what the counter leaves, a branch's name would say nothing
        let beside = count.is_some() && whole + 12.0 <= INNER - count_w;
        let base = at + if beside { 24.0 } else { 13.0 };
        sign(d, 5.5, base - 4.5, RED);
        let name = fit(m, name, bf, INNER - lead - word_w);
        let nw = width(m, &name, bf);
        say(d, lead, base, nw + 2.0, &name, RED, bf, 0);
        if *detached {
            let (x, c) = (lead + nw, look.argb("faint"));
            say(d, x, base, word_w + 2.0, word, c, f(11.0), 0);
        }
        if !beside {
            at += TIER_H;
        }
    }
    if let (Some(c), Some((used, limit))) = (&ctx, &count) {
        let tone = model::context_left(row).and_then(|(_, t)| t);
        let ink = if tone.is_some() {
            amber
        } else {
            look.argb("text")
        };
        let x = INNER - count_w;
        let full = tone == Some("critical");
        let caption = if full { CONTEXT_FULL } else { CONTEXT };
        let cf = f(AMMO_CAP).tracking(0.8);
        let cw = width(m, caption, cf).ceil();
        // over the counter's left end, or the card's right where it is longer
        say(
            d,
            x.min(INNER - cw),
            at + 7.0,
            cw + 2.0,
            caption,
            ink,
            cf,
            0,
        );
        let base = at + AMMO_Y;
        say(d, x, base, count_w, used, ink, uf, 0);
        let lx = x + width(m, used, uf) + AMMO_GAP;
        say(d, lx, base - 2.0, INNER - lx + 2.0, limit, RED, of, 0);
        at += AMMO_H;
        if let Some(share) = c.used {
            let tone = look.argb(tone.unwrap_or("dim"));
            // the mark for a limit where the chat compacts, at the bar's end
            let end = if c.compacts { META_MARK + 4.0 } else { 0.0 };
            context_cells_of(
                d,
                inp,
                (0.0, at),
                INNER - end,
                share,
                tone,
                AMMO_CELLS as usize,
            );
            if c.compacts {
                let top = at + (super::META_CELL_H - META_MARK) / 2.0;
                let x = INNER - META_MARK;
                d.add_opt(scene::canon("compact", x, top, META_MARK, tone));
            }
            at += super::META_CELL_H + 1.0;
        }
    }
    at - y
}

/// The hex sign before a branch, its middle at (x, y), a tick through it.
fn sign(d: &mut Draw, x: f64, y: f64, ink: u32) {
    let hex = [
        (0.0, -6.0),
        (5.0, -3.0),
        (5.0, 3.0),
        (0.0, 6.0),
        (-5.0, 3.0),
        (-5.0, -3.0),
    ];
    let pts: Vec<_> = hex.iter().map(|(a, b)| (x + a, y + b)).collect();
    d.add_opt(scene::path(&Shape::poly(&pts), 0, ink, 1.0, false, false));
    let tick = Shape::from_figures(&[
        (vec![(x - 2.5, y + 2.5), (x + 2.5, y - 2.5)], false),
        (vec![(x, y - 0.5), (x, y + 2.5)], false),
    ]);
    d.add_opt(scene::path(&tick, 0, ink, 1.0, false, false));
}

// ---- files and waiting messages: a container's contents ----

/// The hatch's bands, each stronger than the one before.
const HATCH: usize = 6;
const HATCH_X: f64 = 118.0;
const CODE: [&str; 3] = ["DCDD 8410", "8540 5423", "0152"];

/// One row: its name, what stands at its right, and its hit.
pub(super) struct Row {
    pub name: String,
    pub end: String,
    pub id: String,
}

/// How tall [contents] is for `n` rows.
pub(super) fn contents_h(n: usize) -> f64 {
    HEAD_H + n as f64 * (ROW_H + ROW_GAP)
}

/// A heading with a rule and a few digits of code, and its rows under it,
/// each with a tab of `tab`'s colour at its left and hatched toward its cut
/// end. The height it takes.
pub(super) fn contents(
    d: &mut Draw,
    m: &dyn Measure,
    look: &Look,
    y: f64,
    head: &str,
    tab: u32,
    rows: &[Row],
) -> f64 {
    let face = hud::face(m);
    let f = |size: f64| Font::new(size).face(face);
    say(d, 0.0, y + 12.0, INNER, head, RED, f(HEAD_SIZE), 0);
    for (i, t) in CODE.iter().enumerate() {
        let c = alpha(RED, 0.7);
        let base = y + 5.0 + 4.0 * i as f64;
        say(d, INNER - 22.0, base, 22.0, t, c, f(3.6), 0);
    }
    d.add(scene::rect(0.0, y + 16.0, INNER, 1.0, 0.0, RED, 0, 0.0));
    let amber = look.argb("warning");
    for (i, r) in rows.iter().enumerate() {
        let top = y + HEAD_H + i as f64 * (ROW_H + ROW_GAP);
        let (w, h) = (INNER - 1.0, ROW_H - 1.0);
        let shape = art::chamfer(0.5, top + 0.5, w, h, 0.0, 0.0, ROW_CUT, 0.0);
        d.add_opt(scene::path(&shape, GROUND, 0, 0.0, false, false));
        hatch(d, (HATCH_X, top + 1.0), (INNER - 1.0, top + h), amber);
        d.add_opt(scene::path(&shape, 0, RED, 1.0, false, false));
        d.add(scene::rect(0.0, top, TAB, ROW_H, 0.0, tab, 0, 0.0));
        let base = top + 16.0;
        let ef = f(END_SIZE);
        let end = fit(m, &r.end, ef, INNER * 0.45);
        let ew = width(m, &end, ef).ceil();
        let ex = INNER - 14.0 - ew;
        // a dark ground under what ends the row, or the hatch would cross it
        let ground = alpha(GROUND, 0.8);
        d.add(scene::rect(
            ex - 4.0,
            top + 3.0,
            ew + 8.0,
            ROW_H - 6.0,
            0.0,
            ground,
            0,
            0.0,
        ));
        say(d, ex, base, ew + 2.0, &end, KEY_CYAN, ef, 0);
        let room = ex - 8.0 - 14.0;
        let name = fit(m, &r.name, f(ROW_SIZE), room);
        say(d, 14.0, base, room, &name, RED, f(ROW_SIZE), 0);
        let hover = alpha(RED, 0.2);
        d.add(scene::hit(
            &r.id,
            0.0,
            top,
            INNER,
            ROW_H,
            0.0,
            scene::HAND,
            hover,
        ));
    }
    contents_h(rows.len())
}

/// Lines down to the right from `from` to `to`, fading in, none past the
/// row's cut corner.
fn hatch(d: &mut Draw, from: (f64, f64), to: (f64, f64), ink: u32) {
    let (x0, top) = from;
    let (right, foot) = to;
    let step = 5.66;
    let wide = right - x0;
    for band in 0..HATCH {
        let mut lines = Vec::new();
        let mut i = 0;
        loop {
            let x = x0 + step * i as f64;
            if x >= right {
                break;
            }
            i += 1;
            let of = ((x - x0) / wide * HATCH as f64) as usize;
            if of != band {
                continue;
            }
            // to the foot, the right side, or the cut between them
            let run = (foot - top)
                .min(right - x)
                .min((right + foot - ROW_CUT - x - top) / 2.0);
            if run > 1.0 {
                lines.push((vec![(x, top), (x + run, top + run)], false));
            }
        }
        if !lines.is_empty() {
            let c = alpha(ink, 0.55 * (band + 1) as f64 / HATCH as f64);
            let shape = Shape::from_figures(&lines);
            d.add_opt(scene::path(&shape, 0, c, 1.3, false, false));
        }
    }
}

// ---- the message box's keys ----

/// The prompts under the message box, and the gap over them.
pub(super) const KEYS_H: f64 = 22.0;

/// What the keys do while the box has them, ending at the card's right:
/// `Close [Esc]  Send [Enter]`.
pub(super) fn keys(d: &mut Draw, m: &dyn Measure, y: f64) {
    let face = hud::face(m);
    let f = |size: f64| Font::new(size).face(face);
    let (top, mut right) = (y + KEYS_H - 16.0, INNER);
    for (word, key, ink) in [("Send", "Enter", KEY_CYAN), ("Close", "Esc", RED)] {
        let kw = (width(m, key, f(10.5)) + 11.0).ceil();
        let x = right - kw;
        let plate = art::chamfer(x, top, kw, 16.0, 0.0, 4.0, 0.0, 0.0);
        d.add_opt(scene::path(&plate, KEY_CYAN, 0, 0.0, false, false));
        say(d, x, top + 12.0, kw, key, KEY_INK, f(10.5), 1);
        let ww = width(m, word, f(13.0)).ceil();
        say(d, x - 5.0 - ww, top + 12.5, ww + 2.0, word, ink, f(13.0), 0);
        right = x - 5.0 - ww - 16.0;
    }
}

// ---- a file held over the card ----

/// What is held over a card: its name, and how many more with it.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Held {
    pub name: String,
    pub more: usize,
}

/// The scanner's frame over a card's box, from `top` to the card's foot: the
/// card dimmed under it, cyan corners and ticks, and in its middle the file's
/// shape with its ending, what a drop does, and its name. In Panel view's
/// `look` the same in its own colours.
pub fn scanner(
    m: &dyn Measure,
    (w, h): (f64, f64),
    top: f64,
    held: &Held,
    look: Option<&Look>,
    opacity: f64,
) -> Vec<scene::Prim> {
    let mut d = Draw::new(opacity);
    let face = look.map_or_else(|| hud::face(m), |_| "");
    let f = |size: f64| Font::new(size).face(face);
    let of = |c: &str, hud: u32| look.map_or(hud, |l| l.argb(c));
    let (ink, ground) = (of("project", KEY_CYAN), of("frame", 0xFF08_080D));
    let (l, t, r, b) = (6.0, top + 6.0, w - 6.0, h - 6.0);
    d.add(scene::rect(
        1.0,
        top + 1.0,
        w - 2.0,
        h - top - 2.0,
        0.0,
        alpha(ground, 0.8),
        0,
        0.0,
    ));
    let cut = 8.0;
    let frame = art::chamfer(l, t, r - l, b - t, cut, cut, cut, cut);
    let (fill, line) = (alpha(ink, 0.1), alpha(ink, 0.7));
    d.add_opt(scene::path(&frame, fill, line, 0.9, false, false));
    let corner = |x: f64, y: f64, a: f64, c: f64| {
        let pts = vec![
            (x, y + c * 9.0),
            (x, y + c * 3.0),
            (x + a * 3.0, y),
            (x + a * 9.0, y),
        ];
        (pts, false)
    };
    let corners = Shape::from_figures(&[
        corner(l, t, 1.0, 1.0),
        corner(r, t, -1.0, 1.0),
        corner(l, b, 1.0, -1.0),
        corner(r, b, -1.0, -1.0),
    ]);
    d.add_opt(scene::path(&corners, 0, ink, 2.0, false, false));
    let cx = w / 2.0;
    let mut dash = |x: f64, y: f64, w: f64, h: f64| {
        d.add(scene::rect(x, y, w, h, 0.0, ink, 0, 0.0));
    };
    for i in 0..9 {
        let tall = if i == 4 { 5.0 } else { 3.0 };
        dash(cx - 48.0 + 12.0 * f64::from(i), t + 5.0, 0.8, tall);
    }
    for x in [cx - 78.0, cx + 72.0] {
        dash(x, t + 3.0, 6.0, 1.0);
        dash(x, t + 5.5, 6.0, 1.0);
    }
    let foot = Shape::poly(&[(cx - 3.0, b - 4.0), (cx, b - 8.0), (cx + 3.0, b - 4.0)]);
    d.add_opt(scene::path(&foot, ink, 0, 0.0, false, false));
    // the shape and the two lines, about the frame's middle, in a card too
    // low for all of them the lines alone
    let mid = (t + b) / 2.0;
    let room = b - t;
    let mut base = mid + 4.0;
    if room >= 120.0 {
        let (x, y) = (cx - 18.0, mid - 46.0);
        let page = Shape::poly(&[
            (x, y),
            (x + 26.0, y),
            (x + 36.0, y + 10.0),
            (x + 36.0, y + 50.0),
            (x, y + 50.0),
        ]);
        d.add_opt(scene::path(
            &page,
            alpha(ground, 0.8),
            ink,
            1.4,
            false,
            false,
        ));
        let fold = Shape::from_figures(&[(
            vec![(x + 26.0, y), (x + 26.0, y + 10.0), (x + 36.0, y + 10.0)],
            false,
        )]);
        d.add_opt(scene::path(&fold, 0, ink, 1.0, false, false));
        let ending = ending_of(&held.name);
        say(&mut d, x, y + 31.0, 36.0, &ending, ink, f(11.0), 1);
        base = y + 70.0;
    }
    let wide = r - l - 20.0;
    say(
        &mut d,
        l + 10.0,
        base,
        wide,
        "Drop to attach",
        ink,
        f(14.0),
        1,
    );
    let more = match held.more {
        0 => String::new(),
        n => format!("  +{n}"),
    };
    let name = super::elide_mid(m, "", &held.name, &more, f(11.0), wide);
    say(
        &mut d,
        l + 10.0,
        base + 15.0,
        wide,
        &name,
        of("text", RED),
        f(11.0),
        1,
    );
    d.prims
}

/// A file's ending in capitals, for its shape; "FILE" where it has none that
/// would fit.
fn ending_of(name: &str) -> String {
    match name.rsplit_once('.') {
        Some((stem, e)) if !stem.is_empty() && (1..=4).contains(&e.chars().count()) => {
            e.to_uppercase()
        }
        _ => "FILE".into(),
    }
}
