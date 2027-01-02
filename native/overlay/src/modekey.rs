//! Character view's key at the work area's bottom right, as the game's photo
//! mode has its hint there: "Show/Mini/Hide UI" and a disc with a mouse, its
//! left button filled. A click goes to the next mode (App::mode_click).

use crate::art::{Shape, Xf};
use crate::hud::{self, SAY_FACE, alpha};
use crate::scene::{self, Draw, Font, Measure, Prim};

/// How much of Character view's HUD is up: all of it; a gauge and the chats'
/// clocks in small, each whole under the pointer; or the character alone.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum HudMode {
    #[default]
    Show,
    Mini,
    Hide,
}

impl HudMode {
    const ALL: [HudMode; 3] = [HudMode::Show, HudMode::Mini, HudMode::Hide];

    /// Its name, on the key and (in small letters) in overlay-state.json.
    pub fn name(self) -> &'static str {
        match self {
            HudMode::Show => "Show",
            HudMode::Mini => "Mini",
            HudMode::Hide => "Hide",
        }
    }

    pub fn parse(word: &str) -> Option<HudMode> {
        HudMode::ALL
            .into_iter()
            .find(|m| m.name().eq_ignore_ascii_case(word))
    }

    pub fn next(self) -> HudMode {
        match self {
            HudMode::Show => HudMode::Mini,
            HudMode::Mini => HudMode::Hide,
            HudMode::Hide => HudMode::Show,
        }
    }
}

/// In from the work area's right and bottom, units.
const RIGHT: f64 = 20.0;
const BOTTOM: f64 = 18.0;
const PAD: f64 = 4.0;
const DISC: f64 = 22.0;
/// the disc's own radius, a hair inside its box
const DISC_R: f64 = 10.4;
/// the words to the disc, a word to its slash, and "UI" further off
const GAP: f64 = 9.0;
const TIGHT: f64 = 1.0;
const UI_GAP: f64 = 6.0;
/// The key's height, units.
pub const H: f64 = DISC + 2.0 * PAD;

const FONT: Font = Font::new(20.0).weight(500).face(SAY_FACE);
/// How far down the text's box its capitals' middle lies, by the size.
const CAP_MID: f64 = 0.61;

const LIT: u32 = 0xFFFF_5D54;
const QUIET: u32 = 0xFFB0_443D;
const GLOW: u32 = 0xFFFF_2810;
const GLOW_RINGS: [(f64, f64); 3] = [(2.0, 0.07), (4.5, 0.045), (7.5, 0.02)];
const SHADE: u32 = 0x8000_000C;
/// A lit disc and its mark, and an unlit one's fill, line and mark: the
/// card's keys wear them too (card::keys).
pub(crate) const CYAN: u32 = 0xFF5E_F2F8;
pub(crate) const INK: u32 = 0xFF0A_1418;
pub(crate) const DIM_FILL: u32 = 0x990B_0A12;
pub(crate) const DIM_LINE: u32 = 0xFF3F_9AA3;
pub(crate) const DIM_INK: u32 = 0xFF5A_B9C2;
pub(crate) const DIM_SW: f64 = 1.2;

// the mouse, about the disc's middle: its outline, and its left button
const MOUSE: &str = "M-3.7,-1.2 V-2 A3.7,3.7 0 0 1 3.7,-2 V2.2 A3.7,3.7 0 0 1 -3.7,2.2 Z";
const BUTTON: &str = "M-3.7,-0.8 V-2 A3.7,3.7 0 0 1 0,-5.7 V-0.8 Z";

pub struct In {
    pub mode: HudMode,
    /// nothing of the HUD is up: the disc alone until the pointer is on it
    pub lone: bool,
    /// the pointer has rested on the disc, which takes clicks: it is lit, as
    /// the card's keys are under the pointer (card::keys)
    pub over: bool,
    /// its strength, under 1 in a click's blink (App::mode_click)
    pub lit: f64,
    pub opacity: f64,
}

pub struct ModeKey {
    pub prims: Vec<Prim>,
    pub w: f64,
    /// what of the window is drawn; the disc alone ever takes the pointer
    /// (on_disc)
    pub on: [f64; 4],
}

/// The key drawn, `H` tall. Its width is the same in every state: the disc
/// stands still as the words come and go.
pub fn build(inp: &In, m: &dyn Measure) -> ModeKey {
    let wide = |t: &str| m.size(t, FONT, None, 0).0;
    let mut words: Vec<(&str, f64, bool)> = Vec::new();
    let mut x = PAD;
    for (i, mode) in HudMode::ALL.into_iter().enumerate() {
        if i > 0 {
            words.push(("/", x, false));
            x += wide("/") + TIGHT;
        }
        words.push((mode.name(), x, mode == inp.mode));
        x += wide(mode.name()) + TIGHT;
    }
    x += UI_GAP - TIGHT;
    words.push(("UI", x, false));
    let disc = x + wide("UI") + GAP;
    let w = disc + DISC + PAD;
    let said = !inp.lone || inp.over;
    let left = disc - PAD;
    let on = if said {
        [0.0, 0.0, w, H]
    } else {
        [left, 0.0, H, H]
    };
    let mut d = Draw::new(inp.opacity * inp.lit);
    d.add(scene::hit("mode", left, 0.0, H, H, 0.0, scene::HAND, 0));
    let mid = H / 2.0;
    if said {
        for (word, x, current) in words {
            let w = wide(word) + 2.0;
            key_word(&mut d, (x, mid), w, word, current, FONT, (1.0, 1.0));
        }
    }
    let (cx, cy) = (disc + DISC / 2.0, mid);
    key_disc(&mut d, (cx, cy), DISC_R, inp.over, 1.0, 1.0);
    let ink = if inp.over { INK } else { DIM_INK };
    let at = Xf::at(cx, cy);
    let mouse = Shape::parse(MOUSE).xf(at);
    d.add_opt(scene::path(&mouse, 0, ink, 1.3, false, true));
    let button = Shape::parse(BUTTON).xf(at);
    d.add_opt(scene::path(&button, ink, 0, 0.0, false, false));
    ModeKey {
        prims: d.prims,
        w,
        on,
    }
}

/// A key's word in `w` from `x`, its capitals' middle at `mid`: the game's red
/// and its glow, or a quiet red with none. `s` scales what is round it, `a`
/// is its strength.
pub(crate) fn key_word(
    d: &mut Draw,
    (x, mid): (f64, f64),
    w: f64,
    word: &str,
    lit: bool,
    font: Font,
    (s, a): (f64, f64),
) {
    let haze = hud::Haze {
        tint: GLOW,
        glow: if lit { a } else { 0.0 },
        shade: alpha(SHADE, a),
        under: &hud::RING.map(|(x, y)| (x * s, y * s)),
        reach: &GLOW_RINGS.map(|(r, k)| (r * s, k)),
    };
    let ink = alpha(if lit { LIT } else { QUIET }, a);
    let y = mid - CAP_MID * font.size;
    hud::haze_text(d, x, y, w, 1.4 * font.size, word, ink, &haze, font, 1);
}

/// A key's disc about (cx, cy): cyan, or unlit a dark one with a line round
/// it. `s` scales the line, `a` is its strength.
pub(crate) fn key_disc(d: &mut Draw, (cx, cy): (f64, f64), r: f64, lit: bool, s: f64, a: f64) {
    let (fill, line, sw) = if lit {
        (CYAN, 0, 0.0)
    } else {
        (DIM_FILL, alpha(DIM_LINE, a), DIM_SW * s)
    };
    let side = 2.0 * r;
    d.add(scene::rect(
        cx - r,
        cy - r,
        side,
        side,
        r,
        alpha(fill, a),
        line,
        sw,
    ));
}

/// `at` is on the disc of a key whose window is `r`, or a hair round it
/// (PAD): the disc is at the window's right end.
pub fn on_disc(r: crate::model::Rect, at: (i32, i32)) -> bool {
    let half = f64::from(r.h) / 2.0;
    let dx = f64::from(at.0 - r.right()) + half;
    let dy = f64::from(at.1 - r.y) - half;
    dx.hypot(dy) <= half
}

/// The key's corner on a work area, screen pixels at `px` a unit, for a
/// window `w` by `h` pixels.
pub fn corner(work: crate::model::Rect, (w, h): (i32, i32), px: f64) -> (i32, i32) {
    (
        work.right() - w - (RIGHT * px).round() as i32,
        work.bottom() - h - (BOTTOM * px).round() as i32,
    )
}

/// How far up from the work area's bottom the key's top is, units, with room
/// over it: the quest list ends there.
pub const CLEAR: f64 = BOTTOM + H + 8.0;

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::Rect;
    use crate::scene::Measurer;
    use crate::scene::golden;

    fn key(mode: HudMode, lone: bool, over: bool) -> ModeKey {
        let (sc, _win) = golden::scene();
        let inp = In {
            mode,
            lone,
            over,
            lit: 1.0,
            opacity: 1.0,
        };
        build(&inp, &Measurer::new(&sc))
    }

    fn inks(k: &ModeKey, word: &str) -> Vec<slint::Color> {
        k.prims
            .iter()
            .filter(|p| p.kind == 1 && p.text == word)
            .map(|p| p.fill)
            .collect()
    }

    /// The modes go round in the order the key says them, and the state's
    /// word reads back as its mode.
    #[test]
    fn the_modes_go_round() {
        let mut mode = HudMode::default();
        for m in HudMode::ALL {
            assert_eq!(mode, m);
            assert_eq!(HudMode::parse(&m.name().to_lowercase()), Some(m));
            mode = mode.next();
        }
        assert_eq!(mode, HudMode::Show);
        assert_eq!(HudMode::parse("minimize"), None);
    }

    /// The mode it is in is lit, the other words quiet.
    #[test]
    fn the_mode_it_is_in_is_lit() {
        let k = key(HudMode::Mini, false, false);
        let last = |w: &str| *inks(&k, w).last().unwrap();
        assert_eq!(last("Mini"), scene::color(LIT));
        for w in ["Show", "Hide", "UI", "/"] {
            assert_eq!(last(w), scene::color(QUIET), "{w}");
        }
    }

    /// The disc alone takes the pointer, with the words up or not.
    #[test]
    fn its_disc_takes_the_pointer_and_its_words_do_not() {
        for (lone, over) in [(false, false), (false, true), (true, false), (true, true)] {
            let k = key(HudMode::Show, lone, over);
            let hits: Vec<_> = k.prims.iter().filter(|p| p.id == "mode").collect();
            assert_eq!(hits.len(), 1);
            assert_eq!((hits[0].x, hits[0].w), ((k.w - H) as f32, H as f32));
        }
        let r = Rect::new(100, 50, 200, 30);
        assert!(on_disc(r, (285, 65)) && on_disc(r, (273, 65)));
        assert!(!on_disc(r, (265, 65)), "the words");
        assert!(!on_disc(r, (299, 51)), "the corner");
    }

    /// The disc is lit only while it takes clicks, in any mode.
    #[test]
    fn the_disc_is_lit_under_the_pointer() {
        for mode in HudMode::ALL {
            for lone in [false, true] {
                let cyan = |over| {
                    let k = key(mode, lone, over);
                    k.prims.iter().any(|p| p.fill == scene::color(CYAN))
                };
                assert!(cyan(true) && !cyan(false), "{mode:?} {lone}");
            }
        }
    }

    /// With nothing of the HUD up it is the disc alone; the pointer on it
    /// brings the words, the disc and the window's width where they were.
    #[test]
    fn a_lone_key_is_its_disc_until_the_pointer_is_on_it() {
        let (full, lone, over) = (
            key(HudMode::Hide, false, false),
            key(HudMode::Hide, true, false),
            key(HudMode::Hide, true, true),
        );
        assert!(lone.prims.iter().all(|p| p.kind != 1));
        assert!(!inks(&over, "Hide").is_empty());
        assert!(full.w == lone.w && full.w == over.w);
        assert_eq!(over.on, [0.0, 0.0, over.w, H]);
        assert_eq!(lone.on, [lone.w - 30.0, 0.0, 30.0, H]);
    }

    /// It stands in from the bottom right corner of the work area.
    #[test]
    fn it_stands_at_the_bottom_right() {
        let work = Rect::new(100, 50, 1920, 1040);
        assert_eq!(corner(work, (200, 30), 1.0), (1800, 1042));
        assert_eq!(corner(work, (400, 60), 2.0), (1580, 994));
    }

    fn golden_key(name: &str, k: &ModeKey) {
        let (sc, win) = golden::scene();
        let (gw, gh) = (k.w.ceil() as u32 + 16, H.ceil() as u32 + 16);
        let (w, h) = (f64::from(gw), f64::from(gh));
        let mut prims = vec![scene::rect(0.0, 0.0, w, h, 0.0, 0xFF3A_4250, 0, 0.0)];
        prims.extend(crate::fade::layer(&k.prims, 1.0, (8.0, 8.0)));
        scene::show(&sc, prims);
        let rgb = golden::render(&sc, &win, gw, gh);
        golden::check(name, gw, gh, &rgb);
    }

    #[test]
    fn golden_mode_key() {
        golden_key("mode-key", &key(HudMode::Show, false, false));
    }

    #[test]
    fn golden_mode_key_over() {
        golden_key("mode-key-over", &key(HudMode::Show, false, true));
    }

    #[test]
    fn golden_mode_key_lone() {
        golden_key("mode-key-lone", &key(HudMode::Hide, true, false));
    }
}
