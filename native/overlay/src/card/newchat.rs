//! The new chat's card, by a divider's "+" in Panel view and by a project's
//! "(new chat)" row in Character view: a button for each AI installed here,
//! and where the one last pointed at opens, VS Code or a terminal. The app
//! picks (app/newchat.rs); this only draws.

use chatq_core::provider::Cli;
use chatq_overlay_collect::new_ai::NewAi;

use super::{INNER, In, elide, width};
use crate::art::Shape;
use crate::hud::alpha;
use crate::model::{DOT, s};
use crate::scene::{self, Draw, Font, Measure};

/// An AI's button: the hit's id is this and its `Cli::name`.
pub const AI: &str = "new:";
/// The two places' hits.
pub const IN_CODE: &str = "newin:code";
pub const IN_TERMINAL: &str = "newin:terminal";

/// What the card shows.
#[derive(Clone, Debug, PartialEq)]
pub struct View {
    pub ais: Vec<NewAi>,
    /// the AI a click on the "+" opens: its button is lit
    pub last: Cli,
    /// the AI whose place the foot says
    pub at: Cli,
    /// its place is a terminal
    pub terminal: bool,
}

const HEAD_H: f64 = 20.0;
const BTN_H: f64 = 24.0;
const BTN_GAP: f64 = 5.0;
const BTN_PAD: f64 = 11.0;
const PLACE_GAP: f64 = 8.0;
const PLACE_H: f64 = 20.0;
const MARK: f64 = 9.0;
const MARK_GAP: f64 = 5.0;
const PLACES_GAP: f64 = 12.0;

/// As its button says it.
pub fn name(cli: Cli) -> &'static str {
    match cli {
        Cli::Claude => "Claude",
        Cli::Codex => "Codex",
        Cli::Antigravity => "Antigravity",
        Cli::CopilotCli => "Copilot",
    }
}

/// A line of `words` with its middle at `mid`.
fn words(d: &mut Draw, m: &dyn Measure, (x, mid): (f64, f64), t: &str, ink: u32, f: Font) -> f64 {
    let (w, h) = m.size(t, f, None, 0);
    let w = w.ceil();
    d.add(scene::text(x, mid - h / 2.0, w, h, t, ink, f, false, 0, 0));
    w
}

/// The card's body, from the top. Its height.
pub(super) fn draw(d: &mut Draw, m: &dyn Measure, inp: &In, v: &View) -> f64 {
    let look = inp.look;
    let (text, dim) = (look.argb("text"), look.argb("dim"));
    // what is picked: in Character view its red, as the accent there is the
    // text's own colour; the light look's trim is too faint for it
    let lit_ink = look.argb(if inp.head.is_some() { "trim" } else { "accent" });
    let hf = Font::new(10.0).bold().tracking(1.0);
    let title = format!("NEW CHAT {DOT} {}", s(inp.row, "project").to_uppercase());
    let title = if width(m, &title, hf) > INNER {
        elide(m, &title, hf, INNER)
    } else {
        title
    };
    let h = m.size(&title, hf, None, 0).1;
    d.add(scene::text(
        0.0, 0.0, INNER, h, &title, dim, hf, false, 0, 0,
    ));
    let mut y = HEAD_H;

    // the buttons, their padding less where the four would not fit
    let bf = Font::new(11.5).weight(600);
    let ws: Vec<f64> = v
        .ais
        .iter()
        .map(|a| m.size(name(a.cli), bf, None, 0).0.ceil())
        .collect();
    let n = ws.len().max(1) as f64;
    let room = INNER - ws.iter().sum::<f64>() - BTN_GAP * (n - 1.0);
    let pad = (room / (2.0 * n)).floor().clamp(0.0, BTN_PAD);
    let mut x = 0.0;
    for (a, tw) in v.ais.iter().zip(ws) {
        let w = tw + 2.0 * pad;
        let lit = a.cli == v.last;
        d.add(scene::rect(
            x + 0.5,
            y + 0.5,
            w - 1.0,
            BTN_H - 1.0,
            3.0,
            if lit { alpha(lit_ink, 0.16) } else { 0 },
            if lit { lit_ink } else { alpha(dim, 0.6) },
            1.0,
        ));
        words(d, m, (x + pad, y + BTN_H / 2.0), name(a.cli), text, bf);
        let id = format!("{AI}{}", a.cli.name());
        let over = look.argb("hover");
        d.add(scene::hit(&id, x, y, w, BTN_H, 3.0, scene::HAND, over));
        x += w + BTN_GAP;
    }
    y += BTN_H + PLACE_GAP;

    // the places, at the right, so that they stand still as the name changes
    let f = Font::new(11.0);
    let mid = y + PLACE_H / 2.0;
    words(d, m, (0.0, mid), &format!("Open {} in", name(v.at)), dim, f);
    let at = v.ais.iter().find(|a| a.cli == v.at);
    let mut right = INNER;
    for (id, word, there, on) in [
        (
            IN_TERMINAL,
            "Terminal",
            at.is_some_and(|a| a.terminal),
            v.terminal,
        ),
        (IN_CODE, "VS Code", at.is_some_and(|a| a.code), !v.terminal),
    ] {
        let tw = m.size(word, f, None, 0).0.ceil();
        let x = right - tw - MARK_GAP - MARK;
        // a place this AI is not installed in is dim, and takes no click
        let ink = if there { text } else { alpha(dim, 0.45) };
        let c = x + MARK / 2.0;
        d.add_opt(scene::path(
            &Shape::circle(c, mid, MARK / 2.0 - 0.5),
            0,
            if on { lit_ink } else { ink },
            1.0,
            false,
            false,
        ));
        if on {
            let dot = Shape::circle(c, mid, 2.2);
            d.add_opt(scene::path(&dot, lit_ink, 0, 0.0, false, false));
        }
        words(d, m, (x + MARK + MARK_GAP, mid), word, ink, f);
        if there {
            let w = right - x;
            d.add(scene::hit(
                id,
                x - 4.0,
                y,
                w + 8.0,
                PLACE_H,
                3.0,
                scene::HAND,
                look.argb("hover"),
            ));
        }
        right = x - PLACES_GAP;
    }
    y + PLACE_H
}
