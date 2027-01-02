// Whether to keep the sounds (docs/sound-spec.md, section 3): asked by the
// character once the first sound has played, in Character view in its box
// (App::say_content), in Panel view as a line of the strip (notes.rs), whose
// card has the two replies. The answer goes to config.json through the host.

use serde_json::Value;

use super::App;
use super::stage::Content;
use crate::hud::Reply;
use crate::model::{self, get, s};
use crate::sound::Slot;
use crate::ui;

/// The box's key, and the strip's line's (model::sounds_notice).
pub(super) const KEY: &str = "sounds";
/// Its words in a pack's lines.json (docs/skin-pack.md).
const PACK: &str = "conversations.sounds";
/// How long it is asked.
const ASKED_MS: i64 = 60_000;

/// Where the question is, this start of the overlay.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub(super) enum Keep {
    /// no sound has played yet
    #[default]
    Quiet,
    /// one has: to be asked at its turn
    Due,
    /// asked until then, epoch ms; past it, not again in this start
    Up(i64),
    /// answered, `sounds`' new value: the config has it a moment later
    Said(&'static str),
}

/// The question and its two replies: the pack's `conversations.sounds`
/// (`own`), else the engine's. A line with a slot is passed over: there is
/// nothing to fill one with.
fn words(own: Option<&Value>) -> (String, [String; 2]) {
    let good = |v: Option<&Value>| {
        v.and_then(Value::as_str)
            .map(str::trim)
            .filter(|t| !t.is_empty() && !t.contains('{'))
            .map(String::from)
    };
    let say = own.and_then(|o| good(o.get("say")));
    let opts = own
        .and_then(|o| o.get("opts")?.as_array())
        .filter(|a| a.len() == 2)
        .and_then(|a| Some([good(a.first())?, good(a.get(1))?]));
    (
        say.unwrap_or_else(|| "I make noise now. Keep it?".into()),
        opts.unwrap_or_else(|| ["Keep them".into(), "Turn them off".into()]),
    )
}

impl App {
    /// The slot's sound (sound::Player::play), the worn pack's where it has
    /// one. None while the overlay is
    /// hidden or the question is up, and it is not made up for later. The
    /// first one heard has the question asked. One of an event is not made
    /// over the character's voice (voice.rs).
    pub(super) fn sound(&mut self, slot: Slot) {
        if !self.shown || self.sounds_until(ui::epoch_ms()).is_some() {
            return;
        }
        let event = matches!(
            slot,
            Slot::Ask
                | Slot::Sent
                | Slot::Reset
                | Slot::Complete
                | Slot::QuestNew
                | Slot::QuestFailed
                | Slot::Flatlined
                | Slot::LevelUp
        );
        if event && self.voice.says() {
            return;
        }
        self.sounds.wear(self.anim.skin().dir.as_deref());
        if self.sounds.play(slot) && self.keep == Keep::Quiet {
            self.keep = Keep::Due;
        }
    }

    /// The player told the config's `sounds` and `soundVolume`, an answer
    /// the config does not have yet over it.
    pub(super) fn sounds_set(&mut self) {
        let volume = get(self.cfg(), "soundVolume").and_then(Value::as_i64);
        let mut sounds = s(self.cfg(), "sounds");
        if let Keep::Said(v) = self.keep
            && sounds == "ask"
        {
            sounds = v.into();
        }
        self.sounds.set(&sounds, volume.unwrap_or(50) as i32);
        // whatever is worn, Panel view's too
        let pack = s(self.cfg(), "soundPack");
        self.sounds
            .choose(crate::sidepacks::sound_dir(&self.data, &pack));
    }

    /// The question's end while it is up, epoch ms. A value picked in
    /// Settings answers it.
    fn sounds_until(&self, now: i64) -> Option<i64> {
        match self.keep {
            Keep::Up(until) if now < until && s(self.cfg(), "sounds") == "ask" => Some(until),
            _ => None,
        }
    }

    /// The question put up at its turn, where it can be seen: a permission
    /// request and the usage limit's ask go first.
    pub(super) fn sounds_ask(&mut self, now: i64) -> Option<i64> {
        let asked = || {
            !model::permits(&self.snap).is_empty()
                || get(&self.snap, "header")
                    .and_then(|h| get(h, "ask"))
                    .is_some_and(|a| model::n(a, "count") > 0)
        };
        if self.keep == Keep::Due && self.shown && s(self.cfg(), "sounds") == "ask" && !asked() {
            self.keep = Keep::Up(now + ASKED_MS);
        }
        self.sounds_until(now)
    }

    /// Its box in Character view, in the worn pack's voice.
    pub(super) fn sounds_content(&mut self, now: i64) -> Option<Content> {
        let until = self.sounds_ask(now)?;
        let skin = self.anim.skin();
        let (text, [keep, off]) = words(skin.bank.get(PACK));
        Some(Content {
            key: KEY.into(),
            label: skin.voice().to_string(),
            aloud: text.clone(),
            text,
            replies: vec![
                Reply {
                    id: "sounds-keep".into(),
                    label: keep,
                    primary: true,
                },
                Reply {
                    id: "sounds-off".into(),
                    label: off,
                    primary: false,
                },
            ],
            deadline: Some(until),
            ..Content::default()
        })
    }

    /// Its line in Panel view's strip while it is up, the character named;
    /// a panel-only build has none.
    pub(super) fn sounds_row(&self, now: i64) -> Option<Value> {
        self.sounds_until(now)?;
        let text = if super::PANEL_ONLY {
            "The overlay makes sounds now. Keep them?".to_string()
        } else {
            let skin = self.anim.skin();
            format!("{}: {}", skin.voice(), words(skin.bank.get(PACK)).0)
        };
        Some(model::sounds_notice(&text))
    }

    /// Kept, or turned off: at once here, and in the config for good.
    pub(super) fn sounds_answer(&mut self, keep: bool) {
        let v = if keep { "on" } else { "off" };
        self.cmd(&format!("config sounds {v}"));
        self.keep = Keep::Said(v);
        self.sounds_set();
    }
}

#[cfg(test)]
mod tests {
    use std::rc::Rc;

    use serde_json::json;

    use super::*;
    use crate::app::{heard, test_app};

    const T: i64 = 1_000_000;

    /// A panel on show whose config asks, its first sound just played.
    fn asked(name: &str) -> App {
        let mut a = test_app(name);
        a.shown = true;
        a.snap = json!({ "config": { "sounds": "ask" } }).into();
        assert!(a.sounds_content(T).is_none(), "no sound yet");
        a.sound(Slot::Ask);
        assert_eq!(heard(&mut a), ["ask"]);
        a
    }

    fn sent(a: &App) -> Vec<String> {
        std::fs::read_to_string(a.data.join("overlay-cmd"))
            .unwrap_or_default()
            .lines()
            .map(|l| l.split_once(' ').unwrap().1.to_string())
            .collect()
    }

    /// The box comes after the first sound; both answers are sent, end it
    /// and hold until the config has them. No sound plays while it is up,
    /// the pick's own neither.
    #[test]
    fn the_box_asks_after_the_first_sound_and_takes_both_answers() {
        for (i, want) in [(0, "on"), (1, "off")] {
            let mut a = asked("sounds-box");
            let now = ui::epoch_ms();
            let c = a.say_content(now).unwrap();
            assert_eq!(c.text, "I make noise now. Keep it?");
            assert_eq!(c.label, a.anim.skin().voice());
            assert_eq!(c.deadline, Some(now + ASKED_MS));
            let labels: Vec<_> = c.replies.iter().map(|r| r.label.as_str()).collect();
            assert_eq!(labels, ["Keep them", "Turn them off"]);
            a.set_say(Some(c));
            a.sound(Slot::Sent);
            a.say_pick(i);
            assert!(heard(&mut a).is_empty(), "silent while it is up");
            assert_eq!(sent(&a), [format!("config sounds {want}")]);
            assert!(a.say_content(now).is_none());
            // a snapshot from before the host took it
            a.sounds_set();
            a.sound(Slot::Sent);
            assert_eq!(heard(&mut a).len(), usize::from(want == "on"));
            assert!(a.say_content(now).is_none(), "never again");
        }
    }

    /// Unanswered it goes after a minute, sounds on, and is not asked again
    /// in this start.
    #[test]
    fn unanswered_it_goes_and_the_sounds_stay() {
        let mut a = asked("sounds-late");
        // up since long ago by the clock App::sound reads
        assert_eq!(a.sounds_ask(T), Some(T + ASKED_MS));
        assert!(a.sounds_content(T + ASKED_MS - 1).is_some());
        assert!(a.sounds_content(T + ASKED_MS).is_none());
        a.sound(Slot::Sent);
        assert_eq!(heard(&mut a), ["sent"]);
        assert!(a.sounds_content(T + ASKED_MS).is_none());
        assert!(sent(&a).is_empty());
    }

    /// A permission request and the usage limit's ask go first, its minute
    /// not begun; hidden it is not asked at all; a value picked in Settings
    /// is the answer.
    #[test]
    fn it_waits_its_turn_and_settings_answer_it() {
        let mut a = asked("sounds-turn");
        for header in [
            json!({ "permit": [{ "job": "j1", "rid": "r1", "until": T }] }),
            json!({ "ask": { "count": 1, "keys": ["c:1"], "at": T } }),
        ] {
            Rc::make_mut(&mut a.snap)["header"] = header;
            assert_ne!(a.say_content(T).unwrap().key, KEY);
            assert!(a.sounds_ask(T).is_none());
        }
        Rc::make_mut(&mut a.snap)["header"] = json!({});
        a.shown = false;
        assert!(a.sounds_ask(T).is_none(), "hidden");
        a.shown = true;
        assert_eq!(a.say_content(T).unwrap().key, KEY);
        Rc::make_mut(&mut a.snap)["config"]["sounds"] = "on".into();
        assert!(a.say_content(T).is_none() && a.sounds_row(T).is_none());
    }

    /// Panel view: its line has the two replies on its card, which goes
    /// with the answer.
    #[test]
    fn the_strips_line_takes_both_answers() {
        for (id, want) in [("sounds-keep", "on"), ("sounds-off", "off")] {
            let mut a = asked("sounds-strip");
            a.sounds_ask(ui::epoch_ms());
            let row = a.sounds_row(ui::epoch_ms()).unwrap();
            let text = s(&row, "text");
            if crate::app::PANEL_ONLY {
                assert_eq!(text, "The overlay makes sounds now. Keep them?");
            } else {
                let voice = a.anim.skin().voice();
                assert_eq!(text, format!("{voice}: I make noise now. Keep it?"));
            }
            assert!(model::card_row(&row) && model::notice_model(&row).is_some());
            let replies = model::card_replies(&row);
            let labels: Vec<_> = replies.iter().map(|r| r.text.as_str()).collect();
            assert_eq!(labels, ["Keep them", "Turn them off"]);
            a.chip.st.key = KEY.into();
            a.chip.entry = Some(crate::chip::Entry {
                key: KEY.into(),
                row,
                rect: model::Rect::new(0, 0, 90, 16),
                tile: None,
                quest: false,
            });
            a.chip_follow();
            assert_eq!(a.chip.key(), KEY, "the card stays with its line");
            a.drive_line(&format!("click {id}"));
            assert_eq!(sent(&a), [format!("config sounds {want}")]);
            assert!(a.chip.key().is_empty() && a.sounds_row(ui::epoch_ms()).is_none());
        }
    }

    /// A pack's own words, and the engine's for one that has none, or whose
    /// line has a slot or not two replies.
    #[test]
    fn the_words_are_the_packs() {
        let engine = words(None);
        assert_eq!(engine.0, "I make noise now. Keep it?");
        let own = json!({ "say": "Noise. Yes?", "opts": ["Yes", "No"] });
        let want = ("Noise. Yes?".into(), ["Yes".into(), "No".into()]);
        assert_eq!(words(Some(&own)), want);
        let bad = json!({ "say": "{chat}?", "opts": ["Yes"] });
        assert_eq!(words(Some(&bad)), engine);
        assert_eq!(words(Some(&json!("Noise?"))), engine);
    }

    /// The chosen sound pack is heard whatever is worn, in Panel view too;
    /// one that is gone leaves the built-in sounds.
    #[test]
    fn a_chosen_sound_pack_is_heard_and_a_gone_one_is_not() {
        let mut a = test_app("sounds-pack");
        a.shown = true;
        a.disguise("on");
        assert!(a.st.disguise.is_some(), "Panel view");
        heard(&mut a);
        a.snap = json!({ "config": { "sounds": "on", "soundPack": "mine" } }).into();
        a.sounds_set();
        // slots with none built in: heard only where the pack has them
        a.sound(Slot::Hover);
        assert!(heard(&mut a).is_empty(), "no pack is there");
        a.sounds_set();
        crate::sidepacks::tests::write_sound(&a.data, "mine", "Mine", &["tick", "hold"]);
        a.sound(Slot::Tick);
        assert_eq!(heard(&mut a), ["tick"]);
        // heard() starts a player anew
        a.sounds_set();
        std::fs::remove_dir_all(a.data.join("sound-packs/mine")).unwrap();
        a.sound(Slot::Hold);
        assert!(heard(&mut a).is_empty());
    }
}
