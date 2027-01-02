// A chat that finished, as the game's phone tells of a new message: the
// banners' red header, the sender's contact card in from the left, an
// envelope and the chat's name wiped in by a block of light, the name's one
// flicker, then an empty bubble that fills with the reply's first line. Read
// off a 30 fps clip of the phone, in frames from the first that moves; the
// clip opens the message and so has no exit, which is the banners' order run
// back: the words, the bubble, the name, the header, the card. The clip's
// phone (it flies up from the game's quick slots) and its key prompt are left
// out: there are no slots here, and a rest on the toast is all it needs.

use chatq_core::time::Flavour;
use chatq_overlay_collect::card::secrets::hide_secrets_in_talk;
use serde_json::Value;

use super::{Banner, DARK, FLAT, Frame, Quad, flat_rect, header, path, text, width};
use crate::art::Shape;
use crate::card;
use crate::hud::{self, alpha};
use crate::model::{self, eq, s};
use crate::scene::{self, Draw, Font, Measure};

/// The clip's cyan: the envelope, the name, the block, the words; the
/// bubble's inside.
const CYAN: u32 = 0xFF5EF6FF;
const WORDS: u32 = 0xFF8FE3DC;
const GLASS: u32 = 0xB0101A20;
/// The contact card's body, its head strip, its picture, its rim, the pale
/// of its face and its print, and its hood's line.
const CARD: u32 = 0xFF8E202F;
const STRIP: u32 = 0xFFDC3E4E;
const PICTURE: u32 = 0xFF551923;
const CARD_LINE: u32 = 0xFFE05A6A;
const CARD_PALE: u32 = 0xFFCDBDBD;
const HOOD_LINE: u32 = 0xFFD98A94;

/// The contact card's corners, as Quad has them, and its parts, units of
/// FLAT: all read off 40 frames of the clip laid over each other.
const CONTACT: [(f64, f64); 4] = [(67.5, 39.0), (99.2, 60.1), (99.2, 124.3), (67.5, 103.2)];
const HEAD: [(f64, f64); 6] = [
    (1.7, 0.0),
    (28.0, 0.0),
    (28.0, 8.4),
    (26.1, 10.0),
    (0.0, 10.0),
    (0.0, 3.2),
];
/// Its right side is a hair in along its middle.
const BODY: [(f64, f64); 10] = [
    (1.5, 12.0),
    (28.0, 12.0),
    (28.0, 20.5),
    (27.5, 21.3),
    (27.5, 47.6),
    (28.0, 48.4),
    (28.0, 58.8),
    (25.1, 64.0),
    (0.0, 64.0),
    (0.0, 14.6),
];
/// The hooded head and its shoulders, down to the picture's foot; HOOD is
/// the part of it that is drawn as a line.
const FIGURE: [(f64, f64); 17] = [
    (3.4, 59.0),
    (3.4, 48.0),
    (5.4, 46.0),
    (10.0, 43.5),
    (10.9, 39.4),
    (10.0, 33.6),
    (9.8, 29.4),
    (10.4, 25.0),
    (11.9, 21.7),
    (14.2, 20.9),
    (16.1, 22.0),
    (17.6, 25.2),
    (18.4, 29.0),
    (19.0, 32.5),
    (18.0, 37.5),
    (24.0, 48.0),
    (24.0, 59.0),
];
const HOOD: std::ops::Range<usize> = 4..15;
const FACE: [(f64, f64); 7] = [
    (11.5, 31.0),
    (12.5, 27.8),
    (15.3, 27.8),
    (16.8, 31.5),
    (16.2, 37.0),
    (14.6, 42.0),
    (12.8, 38.0),
];
const STROKES: [&[(f64, f64)]; 3] = [
    &[(11.5, 31.6), (12.5, 28.2), (15.3, 28.2), (16.5, 30.8)],
    &[(11.7, 32.5), (14.2, 33.6), (14.2, 31.3)],
    &[
        (16.3, 33.6),
        (13.2, 37.6),
        (15.0, 38.0),
        (14.6, 41.8),
        (13.2, 41.5),
    ],
];
/// The print's blocks: each one's left and width.
const PRINT: [(f64, f64); 7] = [
    (5.8, 2.2),
    (9.2, 1.4),
    (11.1, 2.2),
    (13.8, 1.6),
    (15.9, 1.4),
    (17.8, 1.6),
    (20.2, 2.1),
];

/// Where the parts stand, the banners' units: the envelope's left, middle and
/// size; the name's left and its letters' top; the bubble's left, top and
/// height, and its widest; its words' left in it.
const MAIL: [f64; 4] = [111.0, 71.0, 18.0, 14.0];
const NAME_X: f64 = 132.0;
const NAME_Y: f64 = 65.0;
const BUBBLE_X: f64 = 111.0;
const BUBBLE_Y: f64 = 88.0;
const BUBBLE_H: f64 = 46.0;
const BUBBLE_W: f64 = 560.0;
const WORDS_X: f64 = 12.0;
/// The bubble's corner cuts, and its tail's drop at the bottom left and how
/// wide its tip is.
const CUT: f64 = 9.0;
const TAIL: f64 = 7.0;
const TIP: f64 = 4.0;
const HEIGHT: f64 = 160.0;

/// The first frame at rest, the exit's first, and the one it is gone at: up
/// for as long as the new quest's banner.
pub const HELD: i64 = 46;
pub const OUT: i64 = 200;
pub const END: i64 = OUT + 12;
/// The envelope's one dip after the words are in, frame by frame.
const DIP: i64 = 48;
const DIPS: [f64; 8] = [0.8, 0.6, 0.45, 0.45, 0.5, 0.6, 0.75, 0.9];

/// The window's size, units.
pub const SIZE: (f64, f64) = (BUBBLE_X + BUBBLE_W + 16.0, HEIGHT);

/// The toast's parts at one frame.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
struct Look {
    head: Frame,
    /// the contact card's strength and how far left of its place it is
    card: f64,
    dx: f64,
    mail: f64,
    name: f64,
    /// the block over the name: from and to, in the name's widths
    wipe: Option<(f64, f64)>,
    bubble: f64,
    words: f64,
}

/// `at[k - from]`: 0 before it, its last after it.
fn table(at: &[f64], from: i64, k: i64) -> f64 {
    if k < from {
        0.0
    } else {
        at[((k - from) as usize).min(at.len() - 1)]
    }
}

fn look(k: i64, still: bool) -> Look {
    let head = Frame {
        nums: 4,
        nums_a: 1.0,
        typed: 1.0,
        ..Frame::default()
    };
    let held = Look {
        head,
        card: 1.0,
        dx: 0.0,
        mail: 1.0,
        name: 1.0,
        wipe: None,
        bubble: 1.0,
        words: 1.0,
    };
    if still {
        return held;
    }
    if !(0..END).contains(&k) {
        return Look::default();
    }
    if k >= OUT {
        let i = (k - OUT) as usize;
        let gone = |from: usize| if i < from { 1.0 } else { 0.0 };
        return Look {
            head: Frame {
                typed: [1.0, 1.0, 1.0, 1.0, 1.0, 0.8, 0.6, 0.45, 0.3, 0.2, 0.1, 0.0][i],
                bar: if (5..11).contains(&i) { 0.25 } else { 0.0 },
                nums_a: gone(8),
                ..head
            },
            card: [1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 0.9, 0.7, 0.5, 0.3, 0.15][i],
            dx: 0.0,
            mail: gone(6),
            // out, back for a frame, and gone
            name: [1.0, 1.0, 1.0, 1.0, 0.15, 0.7][i.min(5)] * gone(6),
            wipe: None,
            bubble: [1.0, 1.0, 0.7, 0.35][i.min(3)] * gone(4),
            words: [0.6, 0.25][i.min(1)] * gone(2),
        };
    }
    Look {
        head: Frame {
            nums: (k as usize + 1).min(4),
            nums_a: 1.0,
            typed: ((k - 1) as f64 / 7.0).clamp(0.0, 1.0),
            bar: if k < 9 { 0.25 } else { 0.0 },
            ..head
        },
        card: table(&[0.15, 0.3, 0.55, 0.7, 0.85, 0.95, 1.0], 1, k),
        dx: -table(
            &[
                34.0, 34.0, 34.0, 31.0, 26.0, 20.0, 14.0, 9.0, 5.0, 3.0, 1.0, 0.0,
            ],
            1,
            k,
        ),
        mail: if (DIP..DIP + DIPS.len() as i64).contains(&k) {
            DIPS[(k - DIP) as usize]
        } else {
            table(&[0.35, 0.35, 0.5, 0.8, 1.0], 24, k)
        },
        // in whole behind the block, dimmed once as if the line dropped
        name: table(&[1.0, 0.15, 0.4, 1.0], 30, k),
        wipe: match k {
            24 => Some((0.0, 0.05)),
            25 => Some((0.0, 0.2)),
            26 => Some((0.12, 0.5)),
            27 => Some((0.3, 0.75)),
            28 => Some((0.55, 1.0)),
            29 => Some((0.8, 1.03)),
            _ => None,
        },
        bubble: table(&[0.7, 1.0], 36, k),
        words: table(&[0.35, 0.5, 0.6, 0.7, 0.8, 0.9, 1.0], 39, k),
    }
}

/// When the toast next changes, ms since it began: every frame of its
/// entrance, its envelope's dip and its exit; held still, its end.
pub fn wake(t: i64, still: bool) -> Option<i64> {
    let k = hud::step(t);
    if k >= END {
        return None;
    }
    let next = if still {
        END
    } else if (HELD..DIP).contains(&k) {
        DIP
    } else if (DIP + DIPS.len() as i64..OUT).contains(&k) {
        OUT
    } else {
        k + 1
    };
    Some(hud::step_at(next))
}

/// What a toast's banner holds as its title: the chat's, and the reply's
/// words on a line of their own.
pub fn title(chat: &str, said: &str) -> String {
    format!("{}\n{said}", chat.replace('\n', " "))
}

/// The reply that ended a chat's turn, from its card's model: the first line
/// with words in it, its marks of markdown off, "(…)" after it when there is
/// more, as the game cuts a message. None where the chat's last words are
/// yours, or it has none.
pub fn first_line(md: &Value) -> Option<String> {
    let last = model::list(md, "Turns")
        .into_iter()
        .rfind(|t| eq(&s(t, "Who"), "YOU") || eq(&s(t, "Who"), "CLAUDE"))
        .filter(|t| eq(&s(t, "Who"), "CLAUDE"))?;
    let said = hide_secrets_in_talk(&s(last, "Text"), Flavour::Desktop);
    let mut lines = said.lines().map(bare).filter(|l| !l.is_empty());
    let line = lines.next()?;
    Some(if lines.next().is_some() {
        format!("{line} (\u{2026})")
    } else {
        line
    })
}

/// A line without its heading, quote or list mark, its bold and its code
/// ticks.
fn bare(line: &str) -> String {
    let l = line.trim().trim_start_matches(['#', '>']).trim_start();
    let l = ["- ", "* "]
        .iter()
        .find_map(|m| l.strip_prefix(m))
        .unwrap_or(l);
    l.replace("**", "").replace('`', "").trim().to_string()
}

fn font_name(face: &'static str) -> Font {
    Font::new(16.0).weight(500).face(face).tracking(0.6)
}

fn font_words(face: &'static str) -> Font {
    Font::new(19.0).weight(350).face(face)
}

/// The words as the bubble shows them, cut to its widest.
fn words_of(m: &dyn Measure, face: &'static str, said: &str) -> String {
    let (f, w) = (font_words(face), BUBBLE_W - 2.0 * WORDS_X);
    if width(m, said, f) <= w {
        return said.to_string();
    }
    let more = " (\u{2026})";
    let said = said.strip_suffix(more).unwrap_or(said);
    let cut = card::elide(m, said, f, w - width(m, more, f));
    format!("{}{more}", cut.trim_end_matches('\u{2026}').trim_end())
}

/// The toast's box, units: where a rest brings the chat's card.
pub fn rect(m: &dyn Measure, face: &'static str, title: &str) -> [f64; 4] {
    let (name, said) = title.split_once('\n').unwrap_or((title, ""));
    let right = (NAME_X + width(m, &name_of(m, face, name), font_name(face)))
        .max(BUBBLE_X + bubble_w(m, face, said));
    let (x, y) = CONTACT[0];
    [x, y, right - x, BUBBLE_Y + BUBBLE_H + TAIL - y]
}

fn name_of(m: &dyn Measure, face: &'static str, name: &str) -> String {
    let (f, w) = (font_name(face), BUBBLE_X + BUBBLE_W - NAME_X);
    let name = name.to_uppercase();
    if width(m, &name, f) <= w {
        return name;
    }
    card::elide(m, &name, f, w)
}

fn bubble_w(m: &dyn Measure, face: &'static str, said: &str) -> f64 {
    width(m, &words_of(m, face, said), font_words(face)) + 2.0 * WORDS_X
}

/// The contact card at `dx` of its place, as the clip's: a head strip; under
/// it a rimmed body with a frame, in it a dark picture of a hooded head and
/// shoulders, its face a few pale strokes, and a line of print.
fn contact(d: &mut Draw, dx: f64, a: f64) {
    let q = Quad(CONTACT.map(|(x, y)| (x + dx, y)));
    let on = |pts: &[(f64, f64)]| -> Vec<(f64, f64)> {
        pts.iter()
            .map(|&(x, y)| q.at(x / FLAT.0, y / FLAT.1))
            .collect()
    };
    let rim = |o: f64| alpha(CARD_LINE, o * a);
    let pale = |o: f64| alpha(CARD_PALE, o * a);
    // the strip, a brighter plate in it
    path(d, &q.poly(&HEAD), alpha(CARD, a), rim(1.0), 1.0);
    path(
        d,
        &q.poly(&flat_rect(2.4, 2.2, 25.8, 7.8)),
        alpha(STRIP, a),
        0,
        0.0,
    );
    // the body, its picture and the frame round it
    path(d, &q.poly(&BODY), alpha(CARD, 0.95 * a), rim(1.0), 1.0);
    path(
        d,
        &q.poly(&flat_rect(3.4, 16.6, 24.0, 59.0)),
        alpha(PICTURE, 0.9 * a),
        0,
        0.0,
    );
    path(d, &q.poly(&FIGURE), alpha(CARD, 0.95 * a), 0, 0.0);
    path(
        d,
        &q.poly(&flat_rect(2.4, 15.6, 24.4, 60.2)),
        0,
        rim(0.6),
        0.8,
    );
    path(d, &q.poly(&FACE), alpha(DARK, 0.55 * a), 0, 0.0);
    // open lines: the hood, then the face's strokes
    let mut open = |pts: &[(f64, f64)], ink: u32, w: f64| {
        let s = Shape::from_figures(&[(on(pts), false)]);
        d.add_opt(scene::path(&s, 0, ink, w, true, true));
    };
    open(&FIGURE[HOOD], alpha(HOOD_LINE, 0.9 * a), 1.0);
    for stroke in STROKES {
        open(stroke, pale(0.9), 0.9);
    }
    // the print: a mark, a word's letters, a mark
    for (x, w) in PRINT {
        path(
            d,
            &q.poly(&flat_rect(x, 52.2, x + w, 55.6)),
            pale(0.85),
            0,
            0.0,
        );
    }
}

fn envelope(d: &mut Draw, a: f64) {
    let [x, mid, w, h] = MAIL;
    let y = mid - h / 2.0;
    d.add(scene::rect(x, y, w, h, 0.0, alpha(CYAN, a), 0, 0.0));
    // its flap, and the two folds under it
    let ink = alpha(DARK, 0.9 * a);
    for fold in [
        vec![(x, y), (x + w / 2.0, y + 0.62 * h), (x + w, y)],
        vec![(x, y + h), (x + 0.36 * w, y + 0.45 * h)],
        vec![(x + w, y + h), (x + 0.64 * w, y + 0.45 * h)],
    ] {
        let fold = Shape::from_figures(&[(fold, false)]);
        d.add_opt(scene::path(&fold, 0, ink, 1.2, false, false));
    }
}

/// The bubble `w` wide: its top left and bottom right corners cut, its tail at
/// the bottom left.
fn bubble(w: f64) -> Shape {
    let (x, y, h) = (BUBBLE_X, BUBBLE_Y, BUBBLE_H);
    Shape::poly(&[
        (x + CUT, y),
        (x + w, y),
        (x + w, y + h - CUT),
        (x + w - CUT, y + h),
        (x + CUT + TIP, y + h),
        (x + TIP, y + h + TAIL),
        (x, y + h + TAIL),
        (x, y + CUT),
    ])
}

/// The toast of `bg` in a window of `SIZE`.
pub fn draw(d: &mut Draw, m: &dyn Measure, face: &'static str, bg: &Banner, scale: f64) {
    let l = look(hud::step(bg.t), bg.still);
    let dev = |v: f64| hud::dev(v, scale);
    let (name, said) = bg.title.split_once('\n').unwrap_or((&bg.title, ""));
    header(d, m, face, &bg.key, &l.head, scale);
    if l.card > 0.0 {
        contact(d, l.dx, l.card);
    }
    if l.mail > 0.0 {
        envelope(d, l.mail);
    }
    let nf = font_name(face);
    let shown = name_of(m, face, name);
    let long = width(m, &shown, nf);
    if l.name > 0.0 {
        let h = m.size("AG", nf, None, 0).1;
        text(
            d,
            NAME_X,
            dev(NAME_Y - m.cap_drop(nf)),
            BUBBLE_W,
            h,
            &shown,
            alpha(CYAN, l.name),
            CYAN,
            0.25 * l.name,
            nf,
        );
    }
    if let Some((a, b)) = l.wipe {
        d.add(scene::rect(
            NAME_X + a * long,
            NAME_Y - 4.0,
            (b - a) * long,
            20.0,
            0.0,
            alpha(CYAN, 0.8),
            0,
            0.0,
        ));
    }
    if l.bubble > 0.0 {
        path(
            d,
            &bubble(bubble_w(m, face, said)),
            alpha(GLASS, 0.7 * l.bubble),
            alpha(CYAN, 0.55 * l.bubble),
            1.2,
        );
    }
    if l.words > 0.0 {
        let wf = font_words(face);
        let (_, h) = m.size("AG", wf, None, 0);
        d.add(scene::text(
            BUBBLE_X + WORDS_X,
            dev(BUBBLE_Y + (BUBBLE_H - h) / 2.0),
            BUBBLE_W,
            h,
            &words_of(m, face, said),
            alpha(WORDS, l.words),
            wf,
            false,
            0,
            0,
        ));
    }
}

#[cfg(test)]
mod tests {
    use super::super::{Kind, over, prims, size};
    use super::*;
    use crate::scene::Fixed;
    use serde_json::json;

    fn toast(k: i64, still: bool) -> Banner {
        Banner {
            kind: Kind::Message,
            key: "s:1".into(),
            title: title("Fix the login", "All 14 tests pass now. (\u{2026})"),
            t: hud::step_at(k),
            still,
        }
    }

    /// The clip's order: the card, the envelope and the block, the name, the
    /// empty bubble, the words; then all of it at rest until the exit.
    #[test]
    fn the_parts_come_in_the_clips_order() {
        let at = |k| look(k, false);
        assert_eq!((at(0).card, at(3).mail), (0.0, 0.0));
        assert!(at(4).card > 0.5 && at(4).dx < -20.0);
        assert_eq!((at(12).card, at(12).dx), (1.0, 0.0));
        assert!(at(24).wipe.is_some() && at(24).name == 0.0);
        assert!(at(30).name == 1.0 && at(31).name < 0.2 && at(33).name == 1.0);
        assert!(at(36).bubble > 0.0 && at(36).words == 0.0);
        assert!(at(39).words > 0.0);
        assert_eq!(at(HELD), look(0, true));
        assert_eq!(at(OUT - 1), look(0, true));
        assert_eq!(at(END), Look::default());
    }

    /// It is drawn anew only while something of it moves.
    #[test]
    fn the_hold_sleeps_but_for_the_envelopes_dip() {
        let next = |k| wake(hud::step_at(k), false);
        assert_eq!(next(0), Some(hud::step_at(1)));
        assert_eq!(next(HELD), Some(hud::step_at(DIP)));
        assert_eq!(next(DIP), Some(hud::step_at(DIP + 1)));
        assert_eq!(next(DIP + 8), Some(hud::step_at(OUT)));
        assert_eq!(next(END - 1), Some(hud::step_at(END)));
        assert_eq!(next(END), None);
        assert!(over(Kind::Message, hud::step_at(END)));
        assert_eq!(wake(0, true), Some(hud::step_at(END)));
    }

    #[test]
    fn the_first_line_is_the_replys_last_message_without_its_marks() {
        let md = |turns: &[(&str, &str)]| {
            let t: Vec<_> = turns
                .iter()
                .map(|(w, t)| json!({ "Who": w, "Text": t }))
                .collect();
            json!({ "Turns": t })
        };
        let line = |turns: &[(&str, &str)]| first_line(&md(turns));
        assert_eq!(
            line(&[("CLAUDE", "First."), ("CLAUDE", "\n## **Done**: `a.rs`\n")]).as_deref(),
            Some("Done: a.rs")
        );
        assert_eq!(
            line(&[("CLAUDE", "- One\n- Two"), ("CALL", "")]).as_deref(),
            Some("One (\u{2026})")
        );
        assert_eq!(line(&[("CLAUDE", "Hello."), ("YOU", "Stop.")]), None);
        assert_eq!(line(&[]), None);
    }

    /// A long line is cut to the bubble and says so, as a long title is; one
    /// that fits is whole. The box a rest is felt on ends with the drawing.
    #[test]
    fn a_long_line_is_cut_to_the_bubble() {
        let m = Fixed;
        let long = "word ".repeat(80);
        let cut = words_of(&m, "Segoe UI", &long);
        assert!(cut.ends_with(" (\u{2026})") && cut.len() < long.len());
        assert_eq!(words_of(&m, "Segoe UI", "Done."), "Done.");
        let name = name_of(&m, "Segoe UI", &long);
        assert!(name.ends_with('\u{2026}') && name.len() < long.len());
        assert_eq!(name_of(&m, "Segoe UI", "Fix it"), "FIX IT");
        let r = rect(&m, "Segoe UI", &title("a", &long));
        assert!(r[0] + r[2] <= size(Kind::Message).0 && r[1] + r[3] <= HEIGHT);
        assert!(rect(&m, "Segoe UI", &title("a", "b"))[2] < r[2]);
        assert!(prims(&m, "Segoe UI", &toast(0, false), 1.0, 1.0).len() < 8);
    }

    #[test]
    fn golden_toast_card() {
        super::super::tests::golden_of("hud-toast-card", &toast(7, false));
    }

    #[test]
    fn golden_toast_wipe() {
        super::super::tests::golden_of("hud-toast-wipe", &toast(27, false));
    }

    #[test]
    fn golden_toast_held() {
        super::super::tests::golden_of("hud-toast", &toast(100, false));
    }

    #[test]
    fn golden_toast_out() {
        super::super::tests::golden_of("hud-toast-out", &toast(OUT + 3, false));
    }
}
