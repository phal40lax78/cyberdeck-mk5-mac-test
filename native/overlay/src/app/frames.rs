// The chat's card of the README's pictures (readme_frames.rs), drawn by the
// app itself (App::card_target): what the real card has at its foot, or gains
// later, is in the picture without anyone adding it there.

use chatq_core::askhook::questions::Question;
use serde_json::Value;

use super::{App, PANEL, RECT, test_app};
use crate::ask::Choice;
use crate::model::Rect;
use crate::scene::Prim;
use crate::{chip, ui, vstheme};

/// The open card of `row`, which waits on `questions`, left of a panel of
/// `panel` units whose tile is `tile`: its prims, its corner from the panel's
/// and its size.
pub(crate) fn card(
    snap: &Value,
    row: &Value,
    model: &Value,
    questions: Vec<Question>,
    theme: &'static vstheme::VsTheme,
    panel: (f64, f64),
    tile: [f64; 4],
) -> (Vec<Prim>, (f64, f64), (f64, f64)) {
    const X: i32 = 1000;
    const Y: i32 = 1000;
    let mut a: App = test_app("readme-frames");
    a.snap = snap.clone().into();
    a.vs = theme;
    let (w, h) = (panel.0.ceil() as i32, panel.1.ceil() as i32);
    a.rect = Rect::new(X, Y, w, h);
    a.pos[PANEL] = (X, Y);
    // no room on the panel's right, as at a screen's edge
    a.work = RECT {
        left: 0,
        top: 0,
        right: X + w,
        bottom: 4000,
    };
    let key = row["key"].as_str().unwrap().to_string();
    let t = tile.map(|v| v.round() as i32);
    a.chip.st.key = key.clone();
    a.chip.entry = Some(chip::Entry {
        key: key.clone(),
        row: row.clone(),
        rect: Rect::new(X + t[0], Y + t[1], t[2], t[3]),
        tile: None,
        quest: false,
    });
    a.card.key = key.clone();
    a.card.open = true;
    a.card.model = Some(model.clone());
    let now = ui::epoch_ms();
    let session = row["sessionId"].as_str().unwrap().to_string();
    let chat = super::compose::chat_of(row).unwrap();
    let asked = Choice {
        key,
        session,
        rid: "r1".into(),
        qh: "qh".into(),
        until: now + 600_000,
        tool_use_id: "toolu_1".into(),
        questions,
        why: String::new(),
        bad: String::new(),
        at: None,
    };
    a.choice_took(&chat, Some(asked), now);
    let opens = a.card_target().unwrap().talk_opens;
    a.choice_opens(opens);
    let c = a.card_target().unwrap();
    let at = (f64::from(c.at.0 - X), f64::from(c.at.1 - Y));
    (c.prims, at, (f64::from(c.size.0), f64::from(c.size.1)))
}
