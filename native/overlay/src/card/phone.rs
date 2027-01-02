// The motion of a chat card's messages, as the game's phone has it: a message
// new to the talk slides up from under its place, passes it and settles, and
// while the chat works "Claude is typing" stands under the talk in a bubble of
// its own with three dots that rise one after the other, its call after them. Timed off a 30 fps clip of the phone:
// all five messages that came in it, sent and received, moved alike.

use serde_json::Value;

use super::{
    Bubbles, INNER, MSG_PAD_X, MSG_PAD_Y, MSG_TAIL_H, MsgBox, Run, bubble_frame, line, sink, width,
};
use crate::hud;
use crate::model::{self, eq, s};
use crate::scene::{self, Draw, Font, Measure};

/// A message's slide per step (`hud::step`): how far under its place it is,
/// in the heights of a one-line message (44 px in the clip), and its opacity.
const SLIDE: [(f64, f64); SLIDE_REST as usize] = [
    (49.0 / 44.0, 0.61),
    (15.0 / 44.0, 0.82),
    (-3.0 / 44.0, 0.92),
    (-10.0 / 44.0, 0.95),
    (-9.0 / 44.0, 0.98),
    (-5.0 / 44.0, 0.99),
    (-1.0 / 44.0, 1.0),
];
/// A slide at rest, 0.23 s on.
pub const SLIDE_REST: i64 = 7;
/// A one-line message's height here: the words' line and its padding. A
/// taller one slides as far, not as far as it is tall.
const ONE_LINE: f64 = 24.0;

/// A message as it is told apart: whose, when, its words.
#[derive(Clone, Debug, PartialEq)]
struct Msg {
    who: String,
    at: String,
    text: String,
}

/// The messages that came to the talk while its card was open, and when.
#[derive(Default)]
pub struct Arrivals {
    /// None until a model is seen; then its newest message, if it has one
    last: Option<Option<Msg>>,
    going: Vec<(Msg, i64)>,
}

/// Your messages and the chat's, oldest first; not its calls.
fn messages(md: &Value) -> Vec<Msg> {
    model::list(md, "Turns")
        .into_iter()
        .filter(|t| eq(&s(t, "Who"), "YOU") || eq(&s(t, "Who"), "CLAUDE"))
        .map(|t| Msg {
            who: s(t, "Who"),
            at: s(t, "At"),
            text: s(t, "Text"),
        })
        .collect()
}

/// A reply clicked, as a message of its own.
fn reply(id: &str) -> Msg {
    Msg {
        who: "REPLY".into(),
        at: String::new(),
        text: id.into(),
    }
}

impl Arrivals {
    /// Take in `md`, the card's new model, at `now` (epoch ms): what stands
    /// after the newest message known slides in. Nothing does of the first
    /// model, nor of one that does not hold that message (another stretch of
    /// the talk), nor earlier messages asked for. With `animate` off nothing
    /// moves.
    pub fn update(&mut self, md: &Value, now: i64, animate: bool) {
        let list = messages(md);
        let from = match &self.last {
            None => None,
            Some(None) => Some(0),
            // its words may have grown since
            Some(Some(l)) => list
                .iter()
                .rposition(|m| m.who == l.who && m.at == l.at && m.text.starts_with(&l.text))
                .map(|i| i + 1),
        };
        self.going
            .retain(|(_, at)| hud::step(now - at) < SLIDE_REST);
        if let Some(from) = from.filter(|_| animate) {
            self.going
                .extend(list[from..].iter().map(|m| (m.clone(), now)));
        }
        self.last = Some(list.last().cloned());
    }

    /// The reply `id` clicked at `now`: it slides in as sent.
    pub fn sent(&mut self, id: &str, now: i64) {
        self.going.push((reply(id), now));
    }

    fn slide(&self, m: &Msg, now: i64) -> Option<(f64, f64)> {
        let at = self.going.iter().rfind(|g| g.0 == *m)?.1;
        let (up, opacity) = *SLIDE.get(hud::step(now - at) as usize)?;
        Some((up * ONE_LINE, opacity))
    }

    /// How far under its place the turn `t` is at `now`, units, and its
    /// opacity; None at rest.
    pub fn turn(&self, t: &Value, now: i64) -> Option<(f64, f64)> {
        self.slide(
            &Msg {
                who: s(t, "Who"),
                at: s(t, "At"),
                text: s(t, "Text"),
            },
            now,
        )
    }

    /// The same of the reply `id`.
    pub fn reply(&self, id: &str, now: i64) -> Option<(f64, f64)> {
        self.slide(&reply(id), now)
    }

    /// When a message next moves, epoch ms; None with all at rest.
    pub fn wake(&self, now: i64) -> Option<i64> {
        self.going
            .iter()
            .filter_map(|(_, at)| hud::next_step(*at, SLIDE_REST, now))
            .min()
    }
}

/// The dots' round, ms, and how much later than the one before it each
/// begins. The clip's: up in 100 ms, held, down by 360, then still until the
/// next round.
const DOTS_MS: i64 = 1000;
const DOT_LAG: i64 = 100;
const DOT_UP: f64 = 100.0;
const DOT_HELD: f64 = 230.0;
const DOT_DOWN: f64 = 360.0;
/// How high a dot rises, units: the clip's share of its words' height.
const DOT_LIFT: f64 = 3.5;
const DOT_D: f64 = 1.8;
const DOT_PITCH: f64 = 3.6;

/// How far above its place dot `n` (1 to 3) is at `now`, units.
pub fn dot_lift(now: i64, n: i32) -> f64 {
    let t = (now.rem_euclid(DOTS_MS) - i64::from(n - 1) * DOT_LAG) as f64;
    let ease = |k: f64| (1.0 - (k * std::f64::consts::PI).cos()) / 2.0;
    DOT_LIFT
        * if !(0.0..DOT_DOWN).contains(&t) {
            0.0
        } else if t < DOT_UP {
            ease(t / DOT_UP)
        } else if t < DOT_HELD {
            1.0
        } else {
            1.0 - ease((t - DOT_HELD) / (DOT_DOWN - DOT_HELD))
        }
}

/// Who the chat of `row` is with.
pub fn name(row: &Value) -> &'static str {
    let p = s(row, "provider").to_lowercase();
    match p.as_str() {
        "codex" => "Codex",
        "antigravity" => "Antigravity",
        _ if p.starts_with("copilot") => "Copilot",
        _ => "Claude",
    }
}

/// Between the dots and what comes after them.
const AFTER_DOTS: f64 = 6.0;

/// "Claude is typing" with its dots, a received message's bubble at `y`:
/// then, on the same line, `doing` - the call it makes, or the row's own
/// words - cut to the room, and `clock`, never cut. `moving`: the dots rise;
/// between redraws they are stepped in place (App::marks_step). The height
/// it takes, its tail too.
pub(super) fn typing(
    d: &mut Draw,
    m: &dyn Measure,
    bub: &Bubbles,
    row: &Value,
    (doing, clock): (&[Run], &Run),
    (now, moving): (i64, bool),
    y: f64,
) -> f64 {
    let f12 = Font::new(12.0);
    let who = super::run(format!("{} is typing", name(row)), bub.ink, f12);
    let dots = width(m, &who.text, f12) + 2.0;
    let after = dots + 3.0 * DOT_PITCH + AFTER_DOTS;
    let clock_w = width(m, &clock.text, clock.font);
    let most = INNER - 2.0 * MSG_PAD_X - after - clock_w;
    let want: f64 = doing.iter().map(|r| width(m, &r.text, r.font)).sum();
    let doing_w = want.min(most).max(0.0);
    let h = m.size(&who.text, f12, None, 0).1;
    let mb = MsgBox {
        x: 0.0,
        y,
        w: (after + doing_w + clock_w).ceil() + 2.0 * MSG_PAD_X,
        h: h + 2.0 * MSG_PAD_Y,
    };
    bubble_frame(d, mb, false, bub.fill, bub.edge);
    let (x, top) = (MSG_PAD_X, y + MSG_PAD_Y);
    line(d, m, &[who], f12, x, top, INNER - 2.0 * MSG_PAD_X);
    let foot = top + sink(h, 0.0) - DOT_D;
    for n in 1..=3 {
        let dx = x + dots + f64::from(n - 1) * DOT_PITCH;
        let mut dot = scene::rect(dx, foot, DOT_D, DOT_D, DOT_D / 2.0, bub.ink, 0, 0.0);
        if moving {
            (dot.dot, dot.lift) = (n, dot_lift(now, n) as f32);
        }
        d.add(dot);
    }
    let sh = m.size("Ag", clock.font, None, 0).1;
    let (x, top) = (x + after, top + sink(h, sh));
    if !doing.is_empty() {
        line(d, m, doing, clock.font, x, top, doing_w);
    }
    if !clock.text.is_empty() {
        d.add(scene::text(
            x + doing_w,
            top,
            clock_w,
            sh,
            &clock.text,
            clock.color,
            clock.font,
            false,
            0,
            0,
        ));
    }
    mb.h + MSG_TAIL_H
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn talk(said: &[(&str, &str)]) -> Value {
        let turns: Vec<Value> = said
            .iter()
            .map(|(who, text)| json!({ "Who": who, "At": "13:00", "Text": text }))
            .collect();
        json!({ "Turns": turns })
    }

    fn moves(a: &Arrivals, md: &Value, now: i64) -> Vec<bool> {
        model::list(md, "Turns")
            .iter()
            .map(|t| a.turn(t, now).is_some())
            .collect()
    }

    /// The talk a card opens with stands still; what comes to it after that
    /// moves, and what was there does not.
    #[test]
    fn only_a_message_that_came_since_slides() {
        let mut a = Arrivals::default();
        let first = talk(&[("YOU", "Go on."), ("CLAUDE", "On it.")]);
        a.update(&first, 0, true);
        assert_eq!(moves(&a, &first, 0), [false, false]);
        assert_eq!(a.wake(0), None);
        let more = talk(&[
            ("YOU", "Go on."),
            ("CLAUDE", "On it."),
            ("CALL", ""),
            ("CLAUDE", "Done."),
        ]);
        a.update(&more, 1000, true);
        assert_eq!(moves(&a, &more, 1000), [false, false, false, true]);
        // the same model again: it goes on from where it was
        a.update(&more, 1100, true);
        assert_eq!(a.turn(&more["Turns"][3], 1100).unwrap().1, 0.95);
        let end = 1000 + hud::step_at(SLIDE_REST);
        assert_eq!(moves(&a, &more, end), [false; 4]);
        assert_eq!(a.wake(end), None);
    }

    /// Earlier messages asked for, another stretch of the talk and words that
    /// grew are no arrival.
    #[test]
    fn a_talk_read_further_back_stands_still() {
        let mut a = Arrivals::default();
        a.update(&talk(&[("CLAUDE", "On it.")]), 0, true);
        for md in [
            talk(&[("YOU", "Go on."), ("CLAUDE", "On it.")]),
            talk(&[("CLAUDE", "On it. It is done.")]),
            talk(&[("YOU", "Another."), ("CLAUDE", "Talk.")]),
        ] {
            a.update(&md, 0, true);
            assert!(!moves(&a, &md, 0).contains(&true), "{md}");
        }
    }

    /// The first message of a chat with none yet slides; nothing does with
    /// Windows' animations off.
    #[test]
    fn the_first_words_slide_and_none_do_with_animations_off() {
        for on in [true, false] {
            let mut a = Arrivals::default();
            a.update(&talk(&[]), 0, on);
            let md = talk(&[("YOU", "Hello.")]);
            a.update(&md, 0, on);
            assert_eq!(moves(&a, &md, 0), [on]);
        }
    }

    /// It comes from under its place, passes it and settles: the clip's.
    #[test]
    fn a_slide_passes_its_place_and_settles() {
        let mut a = Arrivals::default();
        a.sent("go", 0);
        let at: Vec<(f64, f64)> = (0..SLIDE_REST)
            .map(|k| a.reply("go", hud::step_at(k)).unwrap())
            .collect();
        assert!(at[0].0 > ONE_LINE && at[1].0 > 0.0);
        assert!(at[2..].iter().all(|p| p.0 < 0.0));
        let top = at.iter().map(|p| p.0).fold(f64::MAX, f64::min);
        assert!((top + ONE_LINE * 10.0 / 44.0).abs() < 1e-9);
        assert!(at.windows(2).all(|w| w[0].1 <= w[1].1), "it only brightens");
        assert_eq!(a.reply("go", hud::step_at(SLIDE_REST)), None);
        assert_eq!(a.wake(0), Some(hud::step_at(1)));
    }

    /// The dots rise one after the other and are all home for the rest of the
    /// round.
    #[test]
    fn the_dots_rise_one_after_the_other() {
        let at = |ms| [1, 2, 3].map(|n| dot_lift(ms, n));
        assert_eq!(at(0), [0.0; 3]);
        assert_eq!(at(100), [DOT_LIFT, 0.0, 0.0]);
        assert_eq!(at(200), [DOT_LIFT, DOT_LIFT, 0.0]);
        let late = at(300);
        assert!(late[0] < DOT_LIFT && late[0] > 0.0);
        assert_eq!((late[1], late[2]), (DOT_LIFT, DOT_LIFT));
        for ms in [560, 700, 999] {
            assert_eq!(at(ms), [0.0; 3], "{ms}");
        }
        assert_eq!(at(1100), at(100));
    }

    #[test]
    fn each_agent_types_under_its_own_name() {
        for (p, who) in [
            ("claude", "Claude"),
            ("codex", "Codex"),
            ("antigravity", "Antigravity"),
            ("copilotcli", "Copilot"),
            ("copilot", "Copilot"),
        ] {
            assert_eq!(name(&json!({ "provider": p })), who);
        }
    }
}
