// The device's lines and question menu (docs/desk-device-spec.md 9.5, 9.6):
// the link's own events::Watch and pick::Engine over each second's snapshot,
// the line on show on the device, and the talk::Talk its tap on the character
// opens, over the worn skin's words. `Lines` lives across sessions (link.rs's
// Ctx). It touches no socket and no clock: the time and the snapshot come in,
// the bodies to send go out. The panel picks and talks apart (app.rs
// lines_tick, app/dialog.rs).
//
// The bodies are pinned by native/vectors/device-talk.json, which the
// firmware reads too.

use std::path::PathBuf;

use serde_json::{Value, json};

use super::demo;
use crate::pick::{self, Chatter, Pri};
use crate::talk::{self, Facts, Step, Talk};
use crate::{clock, events, mood, selflog, skin, speech};

/// The hub waiting on a pick closes by itself after this.
const HUB_MS: i64 = 60_000;

/// Not fed for longer than this - no session, a stale file - what happened
/// meanwhile is old news: a short drop of the WiFi is not.
const GAP_MS: i64 = 60_000;

/// A scene's box stays until its next: as long as a P1 is held.
const SCENE_MS: i64 = 12 * 60 * 60 * 1000;

/// The link's own picker state, beside the panel's skin-state.json.
const STATE: &str = "device-skin-state.json";

/// The pack the lines and the talk are worded by.
struct Worn {
    id: String,
    skin: skin::Skin,
    phrases: mood::Phrases,
    dialog: talk::Dialog,
}

impl Worn {
    fn load(data: &std::path::Path, id: &str) -> Worn {
        let skin = skin::load_or_default(data, id);
        Worn {
            id: id.to_string(),
            phrases: mood::Phrases::of(&skin),
            dialog: talk::dialog(&skin),
            skin,
        }
    }
}

/// The line on show on the device; `line` None for a scene's, which the
/// engine knows nothing of.
struct Live {
    id: i64,
    line: Option<pick::Line>,
    end: i64,
    /// its words, for the speech
    text: String,
}

/// A box of the talk to be said aloud: its id, of the lines' own count, and its
/// words.
type Aloud = (i64, String);

/// The talk under way.
struct Open {
    talk: Talk,
    /// the box on show, if the skin says it, until a row is picked
    say: Option<Aloud>,
    /// the one after it, or after the user's own words, so that its sound can be
    /// made in time
    ahead: Option<Aloud>,
    /// the device asked for a box's sound: its Voice setting is on
    aloud: bool,
    /// when the hub waiting on a pick gives up
    give_up: Option<i64>,
}

pub struct Lines {
    data: PathBuf,
    engine: pick::Engine,
    watch: events::Watch,
    /// the last tick
    fed: i64,
    worn: Option<Worn>,
    live: Option<Live>,
    said_id: i64,
    /// the last line this side ended
    pub gone: i64,
    open: Option<Open>,
    /// the last `talk`'s `n`: a pick or a next for any other is stale
    n: u64,
    /// the mood of the last `snap`, for a talk with none of its own
    pub snap_mood: String,
    /// Demo mode's scene, while one is on
    pub scene: Option<demo::Scene>,
    /// the scene and the box of it last said
    shown: Option<(i64, u64)>,
    /// the scene and the fire of it last taken
    fired: (i64, u64),
    /// the device's banners play until then: it shows no line under one, so
    /// only a P1 is sent
    hush: i64,
}

impl Lines {
    /// The state read back, `chatter` over what it holds.
    pub fn new(data: PathBuf, chatter: Option<Chatter>, seed: u64, now: i64) -> Lines {
        let mut st = pick::State::read(&data.join(STATE));
        st.chatter = chatter.unwrap_or_else(|| own_chatter(&data));
        Lines {
            engine: pick::Engine::new(st, seed, now),
            data,
            watch: events::Watch::default(),
            fed: now,
            worn: None,
            live: None,
            said_id: 0,
            gone: 0,
            open: None,
            n: 0,
            snap_mood: mood_word(skin::Mood::Idle),
            scene: None,
            shown: None,
            fired: (0, 0),
            hush: 0,
        }
    }

    /// `device.chatter` as set, else the overlay's own level.
    pub fn set_chatter(&mut self, chatter: Option<Chatter>) {
        self.engine.st.chatter = chatter.unwrap_or_else(|| own_chatter(&self.data));
        self.engine.dirty = true;
    }

    /// The skin the device wears: loaded anew when it changed, which ends a
    /// talk and a line in the old voice.
    pub fn wear(&mut self, id: &str, now: i64) -> Vec<String> {
        if self.worn.as_ref().is_some_and(|w| w.id == id) {
            return Vec::new();
        }
        self.worn = Some(Worn::load(&self.data, id));
        let mut out: Vec<String> = self.close().into_iter().collect();
        if let Some(l) = self.live.take() {
            self.gone = l.id;
            out.push(say_end_body(l.id));
            self.ended(&l, now);
        }
        // a scene's box is said again in the new skin
        self.shown = None;
        out
    }

    /// How the worn skin has its lines said aloud, if it does.
    pub fn speech(&self) -> Option<&skin::Speech> {
        self.worn.as_ref()?.skin.manifest.device_speech.as_ref()
    }

    /// The words of line `id`, or of the talk's box `id`, and when it is over,
    /// while it is on show.
    pub fn words(&self, id: i64) -> Option<(&str, i64)> {
        if let Some((_, text)) = self.say().filter(|s| s.0 == id) {
            return Some((text, i64::MAX));
        }
        let l = self.live.as_ref().filter(|l| l.id == id)?;
        Some((&l.text, l.end))
    }

    /// Whether line `id`, on show, is one that cannot wait.
    pub fn urgent(&self, id: i64) -> bool {
        let line = self.live.as_ref().filter(|l| l.id == id);
        line.and_then(|l| l.line.as_ref())
            .is_some_and(|l| l.pri == Pri::P1)
    }

    fn say(&self) -> Option<&Aloud> {
        self.open.as_ref()?.say.as_ref()
    }

    /// The id of the talk's box on show, if it is one to be said.
    pub fn box_id(&self) -> Option<i64> {
        self.say().map(|s| s.0)
    }

    /// The box that comes after the talk's box `id`, if it is one to be said.
    pub fn ahead(&self, id: i64) -> Option<&str> {
        self.say().filter(|s| s.0 == id)?;
        Some(&self.open.as_ref()?.ahead.as_ref()?.1)
    }

    /// The first box of the menu, should it be opened.
    pub fn greeting(&self) -> Option<String> {
        let worn = self.worn.as_ref()?;
        Some(Talk::open(&worn.dialog, 0).turn().to_string())
    }

    /// The device asked for the sound of line or box `id`.
    pub fn asked(&mut self, id: i64) {
        if let Some(o) = &mut self.open {
            o.aloud |= o.say.as_ref().is_some_and(|s| s.0 == id);
        }
    }

    /// The box to come while the user's own words are on show, which the device
    /// asks no sound for: [Lines::ahead] is for after one it asks for.
    pub fn after_you(&self) -> Option<&str> {
        let o = self.open.as_ref().filter(|o| o.aloud && o.say.is_none())?;
        Some(&o.ahead.as_ref()?.1)
    }

    /// The talk's box is still being said: it stays until `t` at least.
    pub fn stay(&mut self, t: i64) {
        if let Some(o) = &mut self.open {
            o.talk.stay(t);
        }
    }

    /// `l` gone from the device: the engine told, if the line was its own.
    fn ended(&mut self, l: &Live, now: i64) {
        if l.line.is_some() {
            self.engine.ended(&at(now));
            self.save(now);
        }
    }

    /// The real data back from under a demo's patches: taken as said.
    pub fn quiet(&mut self, snap: &Value, now: i64) {
        let _ = self.watch.diff(&events::Look::of(snap), now);
    }

    /// The scene's box, if it is another than the last said: over the talk
    /// and the line on show, and gone when the scene lets it go.
    fn scene_say(&mut self, now: i64) -> Vec<String> {
        let want = self
            .scene
            .as_ref()
            .and_then(|s| Some((s.began, s.say.clone()?, s.mood.clone())));
        let key = want.as_ref().map(|(began, say, _)| (*began, say.n));
        if key == self.shown {
            return Vec::new();
        }
        self.shown = key;
        let mut out = Vec::new();
        if want.is_some() {
            out.extend(self.close());
        }
        if let Some(l) = self.live.take_if(|l| want.is_some() || l.line.is_none()) {
            self.gone = l.id;
            out.push(say_end_body(l.id));
            self.ended(&l, now);
        }
        if let (Some((_, say, mood)), Some(worn)) = (want, &self.worn) {
            let max = pick::Words::of(&worn.skin, &worn.phrases).max;
            if let Some(sp) = speech::Speech::new(&say.text, now, SCENE_MS) {
                let sp = sp.boxed(max);
                self.said_id += 1;
                out.push(say_body(
                    self.said_id,
                    mood.as_deref().unwrap_or(&self.snap_mood),
                    &say.name,
                    Pri::Sys,
                    0,
                    SCENE_MS,
                    sp.boxes(),
                ));
                self.live = Some(Live {
                    id: self.said_id,
                    line: None,
                    end: now + SCENE_MS,
                    text: sp.boxes().join(" "),
                });
            }
        }
        out
    }

    /// The worn pack's files changed (transfer.rs): its words read again.
    pub fn reload(&mut self) {
        if let Some(w) = &self.worn {
            self.worn = Some(Worn::load(&self.data, &w.id));
        }
    }

    /// The second's look at a snapshot that is not stale: its events offered
    /// to the engine, a line that moved on ended, the next one picked.
    pub fn tick(&mut self, snap: &Value, mood: &mut mood::State, now: i64) -> Vec<String> {
        let mut out = self.scene_say(now);
        let Some(worn) = &self.worn else {
            return out;
        };
        let at = at(now);
        // as in the overlay: a scene speaks alone, or has each of the skin's
        // lines said, not diced (App::scene_mutes, App::lines_taken)
        let muted = self.scene.as_ref().is_some_and(|s| !s.lines);
        let force = self.scene.as_ref().is_some_and(|s| s.lines);
        if now - self.fed > GAP_MS {
            self.watch = events::Watch::default();
            self.engine.forget();
        }
        self.fed = now;
        let mut look = events::Look::of(snap);
        self.watch.mark_old(&mut look, snap);
        let evs = self.watch.diff(&look, now);
        look.last_work = self.watch.last_work();
        let words = pick::Words::of(&worn.skin, &worn.phrases);
        // the weekly talk is the panel's
        for mut e in evs.into_iter().filter(|e| e.id != "weekly") {
            e.force |= force;
            self.engine.emit(e, &words, &at);
        }
        // the PC's own news, the overlay's to tell; kept in the state, so a
        // link started again says none of it twice
        let heard = self.engine.st.sys.heard;
        let (news, last) = super::ev::hear_system(&self.data, heard, now);
        if last != heard {
            self.engine.st.sys.heard = last;
            self.engine.dirty = true;
        }
        for e in news.into_iter().filter(|_| !muted) {
            if e.id == "reboot" {
                self.engine.greeted(&at);
            }
            self.engine.emit(e, &words, &at);
        }
        // the link cannot tell whether the user is there, so it says so
        let clock = if muted {
            Vec::new()
        } else {
            self.engine.clock_events(&at, true)
        };
        for mut e in clock {
            if e.id == "morning" {
                e.n = Some(look.idle() as i64);
            }
            self.engine.emit(e, &words, &at);
        }
        for f in self.scene.iter().flat_map(|s| &s.fires) {
            let began = self.scene.as_ref().map_or(0, |s| s.began);
            if (began, f.n) <= self.fired {
                continue;
            }
            self.fired = (began, f.n);
            // the weekly talk is the panel's here too
            let id = crate::app::demo::FIRE.iter().find(|i| **i == f.id);
            if let Some(id) = id.filter(|i| **i != "weekly" && now - f.at <= demo::FIRE_MS) {
                let ev = crate::app::demo::fired(id, &f.words, &look, now);
                self.engine.emit(ev, &words, &at);
            }
        }
        let moved = |l: &mut Live| l.line.as_ref().is_some_and(|l| l.moved_on(&look));
        if let Some(l) = self.live.take_if(moved) {
            self.gone = l.id;
            out.push(say_end_body(l.id));
            if let Some((key, _)) = l.line.as_ref().and_then(|l| l.chat.as_ref()) {
                self.engine.moved_on(key);
            }
            self.engine.ended(&at);
        }
        if self.open.is_none() && !muted && (now >= self.hush || self.engine.urgent()) {
            self.put(&look, mood, now, &mut out);
        }
        self.save(now);
        out
    }

    /// A banner's `ev` went to the device: the skin's line for it, if it has
    /// one, and all but a P1 wait for the banner to go.
    pub fn told(&mut self, ev: &super::ev::Ev, now: i64) {
        self.hush = self.hush.max(now) + ev.banner_ms();
        let muted = self.scene.as_ref().is_some_and(|s| !s.lines);
        if let (Some(line), Some(worn), false) = (ev.line(), &self.worn, muted) {
            let words = pick::Words::of(&worn.skin, &worn.phrases);
            self.engine.emit(line, &words, &at(now));
        }
    }

    /// The device's `poke` and `swipe`: its character tapped, or pulled at to
    /// no end, `n` times in a row; `reboot` and `off`, its keys held, for the
    /// last words; `up`, its first session since it started. Said at once or
    /// not at all; with nothing said the device has words of its own.
    pub fn hand(
        &mut self,
        body: &Value,
        snap: &Value,
        mood: &mut mood::State,
        now: i64,
    ) -> Vec<String> {
        let mut out = Vec::new();
        let n = body["n"].as_i64().unwrap_or(1);
        let id = match (body["do"].as_str(), n) {
            (Some("reboot"), _) => "devreboot",
            (Some("off"), _) => "devoff",
            (Some("up"), _) => "devup",
            (Some("swipe"), ..3) => "swipe",
            (Some("swipe"), _) => "swipe3",
            (_, ..5) => "click3",
            (_, ..10) => "click5",
            _ => "click10",
        };
        let pri = |l: &Live| l.line.as_ref().map_or(Pri::Sys, |l| l.pri);
        // the last words wait for nothing: the line on show goes with the device,
        // and so did they, by the time it asks for anything more
        let last = ["devreboot", "devoff"].contains(&id);
        let went = |l: &Live| {
            l.line
                .as_ref()
                .is_some_and(|l| ["devreboot", "devoff"].contains(&l.id))
        };
        let taken = !last
            && self
                .live
                .as_ref()
                .is_some_and(|l| !pri(l).small() && !went(l));
        let muted = self.scene.as_ref().is_some_and(|s| !s.lines);
        let Some(worn) = self.worn.as_ref().filter(|_| !taken && !muted) else {
            return out;
        };
        let words = pick::Words::of(&worn.skin, &worn.phrases);
        if let Some(l) = self.live.take_if(|l| went(l) || last && words.has(id)) {
            self.gone = l.id;
            out.push(say_end_body(l.id));
            self.engine.ended(&at(now));
        }
        self.engine.emit(events::handled(id, n), &words, &at(now));
        out.extend(self.close());
        let mut look = events::Look::of(snap);
        look.last_work = self.watch.last_work();
        // the tap that counts took the banner away
        self.hush = 0;
        self.put(&look, mood, now, &mut out);
        self.save(now);
        out
    }

    /// The engine's next line, if there is one, said in place of the one on
    /// show.
    fn put(
        &mut self,
        look: &events::Look,
        mood: &mut mood::State,
        now: i64,
        out: &mut Vec<String>,
    ) {
        let Some(worn) = &self.worn else {
            return;
        };
        let at = at(now);
        let words = pick::Words::of(&worn.skin, &worn.phrases);
        let pri = |l: &Live| l.line.as_ref().map_or(Pri::Sys, |l| l.pri);
        let live = self.live.as_ref().map(pri);
        if let Some(line) = self.engine.pump(look, &words, live, &at) {
            if let Some(old) = self.live.take() {
                self.gone = old.id;
                out.push(say_end_body(old.id));
                self.engine.ended(&at);
            }
            if let Some(sp) =
                speech::Speech::new(&line.text, now, line.show_ms).map(|s| s.boxed(words.max))
            {
                let end = sp.end();
                self.said_id += 1;
                out.push(say_body(
                    self.said_id,
                    line.mood.as_str(),
                    worn.skin.voice(),
                    line.pri,
                    line.hold_ms,
                    end - now,
                    sp.boxes(),
                ));
                mood.say(line.mood, now + line.hold_ms);
                selflog::line(&format!("device: line {} {}", line.id, line.pri.as_str()));
                self.live = Some(Live {
                    id: self.said_id,
                    line: Some(line),
                    end,
                    text: sp.boxes().join(" "),
                });
            }
        }
    }

    /// Each wake: a line whose time is up, the talk's own clock.
    pub fn clock(&mut self, snap: &Value, now: i64) -> Vec<String> {
        let mut out = Vec::new();
        if let Some(l) = self.live.take_if(|l| now >= l.end) {
            self.gone = l.id;
            out.push(say_end_body(l.id));
            self.ended(&l, now);
        }
        if let Some(o) = &self.open {
            if o.give_up.is_some_and(|t| now >= t) {
                out.extend(self.close());
            } else if o.talk.wake().is_some_and(|t| now >= t) {
                out.extend(self.run(snap, now, |t, d, f| t.tick(d, f)));
            }
        }
        out
    }

    /// When [Lines::clock] next has something to do.
    pub fn wake(&self) -> Option<i64> {
        let line = self.live.as_ref().map(|l| l.end);
        let talk = self.open.as_ref().and_then(|o| o.talk.wake().or(o.give_up));
        line.into_iter().chain(talk).min()
    }

    /// The device's `said`: the line on show over, by time or by a tap.
    pub fn said(&mut self, body: &Value, now: i64) {
        let id = body["id"].as_i64();
        let Some(l) = self.live.take_if(|l| Some(l.id) == id) else {
            return;
        };
        if body["how"] == "dismissed" && l.line.is_some() {
            self.engine.dismiss(&at(now));
            self.save(now);
        } else {
            self.ended(&l, now);
        }
    }

    /// The device's `talk`: the menu opened, picked from, hurried or closed.
    pub fn talk(&mut self, body: &Value, snap: &Value, now: i64) -> Vec<String> {
        // a box that moved on under the finger
        let fresh = body["n"].as_u64() == Some(self.n);
        match body["do"].as_str().unwrap_or_default() {
            "open" => {
                let Some(worn) = &self.worn else {
                    return Vec::new();
                };
                // the device has let its line go, with no `said`
                let talk = Talk::open(&worn.dialog, now);
                if let Some(l) = self.live.take() {
                    self.gone = l.id;
                    self.ended(&l, now);
                }
                selflog::line("device: talk opened");
                self.open = Some(Open {
                    talk,
                    say: None,
                    ahead: None,
                    aloud: false,
                    give_up: None,
                });
                self.show(now).into_iter().collect()
            }
            "pick" if fresh => {
                let row = body["row"].as_u64().map(|r| r as usize);
                let Some(row) = row else {
                    return Vec::new();
                };
                self.run(snap, now, |t, _, f| t.pick(row, f))
            }
            "next" if fresh => self.run(snap, now, |t, d, f| t.click(d, f)),
            // not answered: the device has shut it already
            "close" => {
                self.close();
                Vec::new()
            }
            _ => Vec::new(),
        }
    }

    /// The session over: the line and the talk with it.
    pub fn end(&mut self, now: i64) {
        self.close();
        if let Some(l) = self.live.take() {
            self.ended(&l, now);
        }
        self.shown = None;
    }

    /// The talk shut: the `talk-end` for it, if one was open.
    fn close(&mut self) -> Option<String> {
        self.open.take()?;
        selflog::line("device: talk closed");
        Some(json!({"t": "talk-end"}).to_string())
    }

    /// One input given to the open talk, and what it changed.
    fn run(
        &mut self,
        snap: &Value,
        now: i64,
        input: impl FnOnce(&mut Talk, &talk::Dialog, &Facts<'_>) -> Step,
    ) -> Vec<String> {
        let (Some(worn), Some(open)) = (&self.worn, &mut self.open) else {
            return Vec::new();
        };
        let f = Facts {
            snap,
            now_ms: now,
            wall: &clock::local_wall,
        };
        match input(&mut open.talk, &worn.dialog, &f) {
            Step::Stay => Vec::new(),
            Step::Moved => self.show(now).into_iter().collect(),
            Step::Close => self.close().into_iter().collect(),
        }
    }

    /// The box as it is now, under a new `n`.
    fn show(&mut self, now: i64) -> Option<String> {
        let (worn, open) = (self.worn.as_ref()?, self.open.as_mut()?);
        let t = &open.talk;
        open.give_up = t.wake().is_none().then_some(now + HUB_MS);
        self.n += 1;
        let blank = t.blank();
        // what the user answers is not said, nor a box sent anew for its lit row
        let ahead = open.ahead.take();
        open.say = None;
        if blank {
            open.ahead = ahead;
        } else if t.picked().is_none() {
            let mut give = |text: String| {
                self.said_id += 1;
                (self.said_id, text)
            };
            if t.speaker().is_none() {
                let told = ahead.filter(|a| a.1 == t.turn());
                open.say = Some(told.unwrap_or_else(|| give(t.turn().to_string())));
            }
            open.ahead = t.next_turn(&worn.dialog).map(give);
        }
        let name = t.speaker().unwrap_or(worn.skin.voice());
        let rows: Vec<(&str, bool)> = if t.rows_up() {
            t.replies
                .iter()
                .map(|r| (r.label.as_str(), r.primary))
                .collect()
        } else {
            Vec::new()
        };
        Some(talk_body(
            self.n,
            t.mood.as_deref().unwrap_or(&self.snap_mood),
            if blank { "" } else { name },
            if blank { "" } else { t.turn() },
            &rows,
            t.picked().map_or(-1, |r| r as i64),
            open.say.as_ref().map(|s| s.0),
        ))
    }

    fn save(&mut self, now: i64) {
        pick::save(&mut self.engine, &self.data.join(STATE), &at(now));
    }
}

fn at(ms: i64) -> pick::At<'static> {
    pick::At {
        ms,
        wall: &clock::local_wall,
    }
}

/// The overlay's own chatter level (skin-state.json).
fn own_chatter(data: &std::path::Path) -> Chatter {
    pick::State::read(&data.join("skin-state.json")).chatter
}

fn mood_word(m: skin::Mood) -> String {
    m.as_str().to_string()
}

fn say_body(
    id: i64,
    mood: &str,
    name: &str,
    pri: Pri,
    hold_ms: i64,
    end_ms: i64,
    boxes: &[String],
) -> String {
    json!({"t": "say", "id": id, "mood": mood, "name": name, "pri": pri.as_str(),
           "holdMs": hold_ms, "endMs": end_ms, "boxes": boxes})
    .to_string()
}

fn say_end_body(id: i64) -> String {
    json!({"t": "say-end", "id": id}).to_string()
}

/// `rows` as `(text, gold)`; `say` is the id to ask for the words' sound by.
fn talk_body(
    n: u64,
    mood: &str,
    name: &str,
    text: &str,
    rows: &[(&str, bool)],
    lit: i64,
    say: Option<i64>,
) -> String {
    let rows: Vec<Value> = rows
        .iter()
        .map(|(t, main)| json!({"t": t, "main": main}))
        .collect();
    let mut b = json!({"t": "talk", "n": n, "mood": mood, "name": name, "text": text,
           "rows": rows, "lit": lit});
    if let Some(id) = say {
        b["say"] = id.into();
    }
    b.to_string()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::device::testkit;

    /// Now, so the states' days agree with the calls'.
    fn t0() -> i64 {
        chrono::Utc::now().timestamp_millis()
    }

    /// The link's lines over the built-in skin, the day's clock lines said.
    fn lines(test: &str, now: i64) -> Lines {
        let data = testkit::data_dir(test);
        testkit::quiet_clock(&data, now);
        let mut l = Lines::new(data, None, 7, now);
        l.wear("default", now);
        l
    }

    /// The built-in words worn with one line of small talk in place of
    /// theirs.
    fn chatty(l: &mut Lines) {
        crate::device::fake::small_skin(&l.data, "chatty");
        let words = include_str!("../../../../skins/default/lines.json");
        let mut words: Value = serde_json::from_str(words.trim_start_matches('\u{feff}')).unwrap();
        words["talk"] = json!([{"mode": "both", "when": "any", "topic": "a", "text": "Hm."}]);
        std::fs::write(l.data.join("skins/chatty/lines.json"), words.to_string()).unwrap();
        l.wear("chatty", t0());
    }

    fn snap(status: &str, since: i64) -> Value {
        testkit::overlay(
            since,
            vec![
                json!({"key": "s:a", "kind": "session", "status": status, "title": "Fix it",
                        "project": "web", "since": since, "sessionId": "a"}),
            ],
        )
    }

    fn parsed(bodies: &[String]) -> Vec<Value> {
        bodies
            .iter()
            .map(|b| serde_json::from_str(b).unwrap())
            .collect()
    }

    /// The bodies of a tick `ms` after `now`.
    fn step(l: &mut Lines, s: &Value, now: i64) -> Vec<Value> {
        parsed(&l.tick(s, &mut mood::State::default(), now))
    }

    /// A chat that works and then waits: the P1 line's `say`.
    fn waiting(l: &mut Lines, now: i64) -> Value {
        step(l, &snap("busy", now), now);
        let got = step(l, &snap("waiting", now + 1000), now + 1000);
        let say = got.into_iter().find(|b| b["t"] == "say").expect("a say");
        assert_eq!(say["pri"], "P1");
        say
    }

    fn talk(l: &mut Lines, body: Value, now: i64) -> Vec<Value> {
        parsed(&l.talk(&body, &snap("idle", now), now))
    }

    #[test]
    fn a_picked_line_is_the_say_and_the_mood_is_worn() {
        let now = t0();
        let mut l = lines("talk-say", now);
        let mut m = mood::State::default();
        assert!(l.tick(&snap("busy", now), &mut m, now).is_empty());
        let file = snap("waiting", now + 1000);
        let got = parsed(&l.tick(&file, &mut m, now + 1000));
        assert_eq!(got.len(), 1, "{got:?}");
        let say = &got[0];
        assert_eq!(say["t"], "say");
        assert_eq!(say["id"], 1);
        assert_eq!(say["name"], skin::Skin::default().voice());
        // a P1 about a chat stays while the chat waits
        assert_eq!(say["endMs"], 12 * 60 * 60 * 1000);
        assert!(say["holdMs"].as_i64().unwrap() > 0);
        assert!(!say["boxes"].as_array().unwrap().is_empty());
        assert_eq!(say["mood"], m.now(&file, now + 1100).mood.as_str());
        assert_eq!(l.wake(), Some(now + 1000 + 12 * 60 * 60 * 1000));
        // the chat moved on
        let got = step(&mut l, &snap("busy", now + 2000), now + 2000);
        assert_eq!(got, [json!({"t": "say-end", "id": 1})]);
        assert_eq!(l.wake(), None);
    }

    fn scene(n: u64, text: &str, lines: bool) -> demo::Scene {
        demo::Scene {
            began: 1,
            lines,
            mood: Some("smug".into()),
            say: (n > 0).then(|| demo::Say {
                n,
                name: "Ada".into(),
                text: text.into(),
            }),
            fires: Vec::new(),
        }
    }

    #[test]
    fn a_scenes_box_is_said_once_over_the_talk_and_hushes_the_skin() {
        let now = t0();
        let mut l = lines("talk-scene", now);
        step(&mut l, &snap("busy", now), now);
        talk(&mut l, json!({"t": "talk", "do": "open"}), now);
        l.scene = Some(scene(1, "One.\nTwo.", false));
        // the chat waits now, a P1 with no scene on
        let got = step(&mut l, &snap("waiting", now + 1000), now + 1000);
        assert_eq!(got.len(), 2, "{got:?}");
        assert_eq!(got[0]["t"], "talk-end");
        assert_eq!(got[1]["boxes"], json!(["One.", "Two."]));
        assert_eq!(
            (got[1]["name"].clone(), got[1]["mood"].clone()),
            (json!("Ada"), json!("smug"))
        );
        assert!(step(&mut l, &snap("waiting", now + 1000), now + 2000).is_empty());
        // tapped away on the device: not said again, nor counted
        let said = json!({"t": "said", "id": got[1]["id"], "how": "dismissed"});
        l.said(&said, now + 2500);
        assert!(l.engine.st.dismissals.is_empty());
        assert!(step(&mut l, &snap("waiting", now + 1000), now + 3000).is_empty());
        // the next box, then none
        l.scene = Some(scene(2, "Three.", false));
        let got = step(&mut l, &snap("waiting", now + 1000), now + 4000);
        assert_eq!(got.len(), 1, "{got:?}");
        l.scene = Some(scene(0, "", false));
        let end = step(&mut l, &snap("waiting", now + 1000), now + 5000);
        assert_eq!(end, [json!({"t": "say-end", "id": got[0]["id"]})]);
    }

    #[test]
    fn a_fire_is_said_once_and_an_old_one_never() {
        let now = t0();
        let mut l = lines("talk-fire", now);
        let file = snap("idle", now);
        step(&mut l, &file, now);
        let fire = |n, at| demo::Fire {
            n,
            at,
            id: "done".into(),
            words: "fix".into(),
        };
        let mut s = scene(0, "", true);
        s.fires = vec![fire(1, now - demo::FIRE_MS - 1)];
        l.scene = Some(s.clone());
        assert!(step(&mut l, &file, now).is_empty(), "old");
        s.fires.push(fire(2, now));
        l.scene = Some(s);
        let got = step(&mut l, &file, now + 1000);
        assert_eq!(got.len(), 1, "{got:?}");
        assert_eq!(got[0]["t"], "say");
        l.said(
            &json!({"t": "said", "id": got[0]["id"], "how": "done"}),
            now + 1500,
        );
        assert!(step(&mut l, &file, now + 2000).is_empty(), "once");
    }

    #[test]
    fn said_reaches_the_engine_and_a_dismissal_is_counted() {
        let now = t0();
        let mut l = lines("talk-said", now);
        let id = waiting(&mut l, now)["id"].clone();
        l.said(&json!({"t": "said", "id": 99, "how": "dismissed"}), now);
        assert!(l.live.is_some() && l.engine.st.dismissals.is_empty());
        l.said(
            &json!({"t": "said", "id": id, "how": "dismissed"}),
            now + 3000,
        );
        assert!(l.live.is_none());
        assert_eq!(l.engine.st.dismissals, [now + 3000]);
        assert_eq!(l.engine.st.last_end, now + 3000);
        let saved = pick::State::read(&l.data.join(STATE));
        assert_eq!(saved.last_end, now + 3000);

        let id = {
            step(&mut l, &snap("busy", now + 600_000), now + 600_000);
            let got = step(&mut l, &snap("waiting", now + 601_000), now + 601_000);
            got.iter().find(|b| b["t"] == "say").expect("a say")["id"].clone()
        };
        l.said(
            &json!({"t": "said", "id": id, "how": "done"}),
            now + 602_000,
        );
        assert!(l.live.is_none());
        assert_eq!(l.engine.st.dismissals.len(), 1);
        assert_eq!(l.engine.st.last_end, now + 602_000);
    }

    #[test]
    fn a_p1_over_small_talk_ends_it_first() {
        let now = t0();
        let mut l = lines("talk-over", now);
        chatty(&mut l);
        step(&mut l, &snap("busy", now), now);
        l.engine.st.next_talk = now;
        let got = step(&mut l, &snap("busy", now), now + 1000);
        let small = got.iter().find(|b| b["t"] == "say").expect("small talk");
        assert_eq!(small["pri"], "P4");
        let got = step(&mut l, &snap("waiting", now + 2000), now + 2000);
        assert_eq!(got[0], json!({"t": "say-end", "id": small["id"]}));
        assert_eq!(
            (got[1]["t"].clone(), got[1]["pri"].clone()),
            (json!("say"), json!("P1"))
        );
    }

    #[test]
    fn a_line_ends_by_its_own_time() {
        let now = t0();
        let mut l = lines("talk-end-ms", now);
        chatty(&mut l);
        step(&mut l, &snap("busy", now), now);
        l.engine.st.next_talk = now;
        let say = step(&mut l, &snap("busy", now), now + 1000).remove(0);
        let end = now + 1000 + say["endMs"].as_i64().unwrap();
        assert_eq!(l.wake(), Some(end));
        assert!(l.clock(&Value::Null, end - 1).is_empty());
        let got = parsed(&l.clock(&Value::Null, end));
        assert_eq!(got, [json!({"t": "say-end", "id": say["id"]})]);
        assert_eq!(l.engine.st.last_end, end);
    }

    #[test]
    fn the_menu_opens_takes_a_pick_and_a_next_and_closes() {
        let now = t0();
        let mut l = lines("talk-menu", now);
        l.engine.mute(now + 3_600_000);
        l.engine.st.chatter = Chatter::Off;
        let got = talk(&mut l, json!({"t": "talk", "do": "open"}), now);
        let mut hub = got[0].clone();
        let mut at = now;
        while hub["rows"].as_array().unwrap().is_empty() {
            at = l.wake().expect("the hub's next box");
            if let Some(b) = parsed(&l.clock(&Value::Null, at)).pop() {
                hub = b;
            }
        }
        assert_eq!(hub["lit"], -1);
        assert!(!hub["name"].as_str().unwrap().is_empty());
        assert_eq!(l.wake(), Some(at + HUB_MS));
        let n = hub["n"].as_u64().unwrap();
        // a stale pick, and the hub's box takes no next
        let stale = json!({"t": "talk", "do": "pick", "n": n - 1, "row": 0});
        assert!(talk(&mut l, stale, at).is_empty());
        assert!(talk(&mut l, json!({"t": "talk", "do": "next", "n": n}), at).is_empty());
        let got = talk(
            &mut l,
            json!({"t": "talk", "do": "pick", "n": n, "row": 0}),
            at,
        );
        assert_eq!(
            (got[0]["n"].clone(), got[0]["lit"].clone()),
            (json!(n + 1), json!(0))
        );
        // the row cut, then the node's first box, which a next hurries
        let mut last = got[0].clone();
        while last["lit"] != -1 || last["text"] == "" {
            at = l.wake().expect("the next stage");
            last = parsed(&l.clock(&Value::Null, at)).pop().expect("a box");
        }
        let next = json!({"t": "talk", "do": "next", "n": last["n"]});
        assert_eq!(talk(&mut l, next.clone(), at).len(), 1);
        assert!(talk(&mut l, next, at).is_empty(), "stale by now");
        assert!(talk(&mut l, json!({"t": "talk", "do": "close"}), at).is_empty());
        assert!(l.open.is_none() && l.wake().is_none());
        // the count goes on, over an open one too
        let a = talk(&mut l, json!({"t": "talk", "do": "open"}), at);
        let b = talk(&mut l, json!({"t": "talk", "do": "open"}), at);
        assert_eq!(b[0]["n"].as_u64().unwrap(), a[0]["n"].as_u64().unwrap() + 1);
    }

    /// Each box of the skin's has an id to be said by, the one the box before it
    /// told of; a blank box, a lit row and the user's own words have none.
    #[test]
    fn the_menus_boxes_can_be_said() {
        let now = t0();
        let mut l = lines("talk-aloud", now);
        let d = json!({"you": "V", "say": "One.\nTwo.",
            "rows": [{"t": "Go on.", "kind": "main", "go": "a"}],
            "nodes": {"a": {"say": ["Three.", "Four."], "go": "b"}, "b": {"say": "Five."}}});
        l.worn.as_mut().unwrap().dialog = talk::load(&d, "test").unwrap();
        assert_eq!(l.greeting().as_deref(), Some("One."));
        let mut all = talk(&mut l, json!({"t": "talk", "do": "open"}), now);
        assert_eq!(l.words(1), Some(("One.", i64::MAX)));
        assert_eq!(l.ahead(1), Some("Two."));
        assert_eq!((l.words(2), l.ahead(2)), (None, None), "not on show yet");
        // it is still being said
        let due = l.wake().unwrap();
        l.stay(due + 5_000);
        assert!(l.clock(&Value::Null, due).is_empty());
        let mut at = now;
        while l.open.is_some() {
            if let Some(t) = l.wake().filter(|t| *t < at + HUB_MS) {
                at = t;
                all.extend(parsed(&l.clock(&Value::Null, at)));
            } else {
                let pick = json!({"t": "talk", "do": "pick", "n": l.n, "row": 0});
                all.extend(talk(&mut l, pick, at));
                assert_eq!((l.box_id(), l.words(2)), (None, None), "cut off");
            }
            let you = all.last().is_some_and(|b| b["text"] == "Go on.");
            if you {
                assert_eq!(l.after_you(), None, "the device asked for none");
                l.open.as_mut().unwrap().aloud = true;
                assert_eq!(l.after_you(), Some("Three."));
            }
            if l.box_id() == Some(4) {
                assert_eq!(l.ahead(4), Some("Five."), "the next node's");
            }
        }
        let got: Vec<_> = all
            .iter()
            .map(|b| (b["text"].as_str().unwrap_or("end"), b["say"].as_i64()))
            .filter(|(t, _)| !t.is_empty())
            .collect();
        let want = [
            ("One.", Some(1)),
            ("Two.", Some(2)),
            ("Two.", None),
            ("Go on.", None),
            ("Three.", Some(3)),
            ("Four.", Some(4)),
            ("Five.", Some(5)),
            ("end", None),
        ];
        assert_eq!(got, want);
    }

    #[test]
    fn the_hub_gives_up_after_a_minute_and_a_skin_change_ends_it() {
        let now = t0();
        let mut l = lines("talk-hub", now);
        talk(&mut l, json!({"t": "talk", "do": "open"}), now);
        let mut at = now;
        while let Some(t) = l.wake().filter(|&t| t < at + HUB_MS) {
            at = t;
            l.clock(&Value::Null, at);
        }
        let end = l.wake().expect("the hub's end");
        assert_eq!(end - at, HUB_MS);
        assert_eq!(
            parsed(&l.clock(&Value::Null, end)),
            [json!({"t": "talk-end"})]
        );

        talk(&mut l, json!({"t": "talk", "do": "open"}), now);
        assert!(l.wear("default", now).is_empty());
        assert_eq!(parsed(&l.wear("other", now)), [json!({"t": "talk-end"})]);

        let id = waiting(&mut l, now)["id"].clone();
        assert_eq!(
            parsed(&l.wear("default", now + 2000)),
            [json!({"t": "say-end", "id": id})]
        );
        assert_eq!(l.engine.st.last_end, now + 2000);
    }

    #[test]
    fn what_happened_while_the_device_was_away_is_not_said() {
        let now = t0();
        let mut l = lines("talk-away", now);
        step(&mut l, &snap("busy", now), now);
        l.end(now);
        let back = now + 3 * 3_600_000;
        // small talk may come, the chat's wait not
        for at in [back, back + 1000] {
            let got = step(&mut l, &snap("waiting", now + 1000), at);
            assert!(got.iter().all(|b| b["pri"] != "P1"), "{got:?}");
        }
        // a short drop carries on
        let mut l = lines("talk-blip", now);
        step(&mut l, &snap("busy", now), now);
        l.end(now);
        let got = step(&mut l, &snap("waiting", now + 20_000), now + 20_000);
        assert_eq!(got[0]["t"], "say");
    }

    #[test]
    fn a_talk_ends_the_line_and_holds_the_next_back() {
        let now = t0();
        let mut l = lines("talk-held", now);
        waiting(&mut l, now);
        let got = talk(&mut l, json!({"t": "talk", "do": "open"}), now + 2000);
        assert_eq!(got.len(), 1, "no say-end: {got:?}");
        assert!(l.live.is_none());
        step(&mut l, &snap("busy", now + 600_000), now + 600_000);
        let file = snap("waiting", now + 601_000);
        assert!(step(&mut l, &file, now + 601_000).is_empty());
        // shut, what waited is said
        talk(&mut l, json!({"t": "talk", "do": "close"}), now + 602_000);
        assert_eq!(step(&mut l, &file, now + 602_000)[0]["t"], "say");
    }

    /// Taps and slides on the device's character are answered at once by how
    /// many there were, but never over a line that asks for the user.
    #[test]
    fn a_tap_too_many_and_a_slide_are_answered_at_once() {
        let now = t0();
        let mut l = lines("talk-hand", now);
        let idle = snap("idle", now - 60_000);
        step(&mut l, &idle, now);
        let mut at = now;
        for (what, n, mood) in [
            ("poke", 3, "sad"),
            ("poke", 5, "angry"),
            ("poke", 10, "angry"),
            ("swipe", 1, "ready"),
            ("swipe", 4, "sad"),
            ("off", 1, "sad"),
            ("reboot", 1, "ready"),
            ("up", 1, "pleased"),
        ] {
            at += 1000;
            let body = json!({"t": "talk", "do": what, "n": n});
            let got = parsed(&l.hand(&body, &idle, &mut mood::State::default(), at));
            let say = got.last().expect("a line");
            assert_eq!((&say["t"], &say["mood"]), (&json!("say"), &json!(mood)));
        }
        waiting(&mut l, at + 60_000);
        let body = json!({"t": "talk", "do": "poke", "n": 3});
        let got = l.hand(&body, &idle, &mut mood::State::default(), at + 62_000);
        assert!(got.is_empty(), "{got:?}");
        // its last words are said over that
        let body = json!({"t": "talk", "do": "off", "n": 1});
        let got = parsed(&l.hand(&body, &idle, &mut mood::State::default(), at + 62_000));
        let kinds: Vec<&Value> = got.iter().map(|b| &b["t"]).collect();
        assert_eq!(kinds, ["say-end", "say"]);
    }

    /// The PC's restart, told by the overlay, is said on the device too, once,
    /// and not anew by a link started again.
    #[test]
    fn the_pcs_restart_is_said_on_the_device() {
        let now = t0();
        let mut l = lines("talk-system", now);
        std::fs::write(l.data.join("device.json"), "{}").unwrap();
        let idle = snap("idle", now - 60_000);
        step(&mut l, &idle, now);
        let news = [events::system("reboot", Some("2 hours".into()))];
        crate::device::ev::tell_system(&l.data, &news, now);
        let got = step(&mut l, &idle, now + 1000);
        assert_eq!(got[0]["t"], "say", "{got:?}");
        assert!(step(&mut l, &idle, now + 2000).is_empty());
        let mut again = Lines::new(l.data.clone(), None, 7, now + 3000);
        again.wear("default", now + 3000);
        step(&mut again, &idle, now + 3000);
        assert!(step(&mut again, &idle, now + 60_000).is_empty());
    }

    /// A banner hides what is said under it: a line waits for its end, and
    /// one that asks for the user does not. A deleted chat's comes after it.
    #[test]
    fn a_line_waits_for_the_banner_to_go() {
        use crate::device::ev;
        let now = t0();
        let gone = || {
            let mut e = ev::Events::default();
            e.step(&snap("idle", now), now);
            e.tapped(true, "s:a", "Fix it", now);
            e.step(&testkit::overlay(now, vec![]), now + 1000).remove(0)
        };
        let mut l = lines("talk-hush", now);
        step(&mut l, &snap("idle", now - 60_000), now);
        let ev = gone();
        let over = now + 1000 + ev.banner_ms();
        l.told(&ev, now + 1000);
        let none = testkit::overlay(now, vec![]);
        assert!(step(&mut l, &none, over - 1).is_empty());
        let got = step(&mut l, &none, over);
        assert_eq!(got[0]["t"], "say", "{got:?}");
        assert!(got[0]["boxes"][0].as_str().unwrap().contains("Fix it"));

        let mut l = lines("talk-hush-p1", now);
        step(&mut l, &snap("busy", now), now);
        l.told(&gone(), now + 1000);
        let got = step(&mut l, &snap("waiting", now + 1100), now + 1100);
        assert_eq!(got[0]["pri"], "P1", "{got:?}");
    }

    #[test]
    fn the_chatter_is_the_devices_else_the_overlays() {
        let now = t0();
        let data = testkit::data_dir("talk-chatter");
        std::fs::write(data.join("skin-state.json"), r#"{"chatter":"low"}"#).unwrap();
        let mut l = Lines::new(data, None, 7, now);
        assert_eq!(l.engine.st.chatter, Chatter::Low);
        l.set_chatter(Some(Chatter::Off));
        assert_eq!(l.engine.st.chatter, Chatter::Off);
        l.set_chatter(None);
        assert_eq!(l.engine.st.chatter, Chatter::Low);
    }

    #[test]
    fn the_device_talk_vectors_hold() {
        let path = concat!(env!("CARGO_MANIFEST_DIR"), "/../vectors/device-talk.json");
        let v: Value = serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap();
        let cases = |k: &str| v[k].as_array().unwrap().clone();
        let s = |v: &Value| v.as_str().unwrap().to_string();
        for c in cases("say") {
            let w = &c["want"];
            let boxes: Vec<String> = w["boxes"].as_array().unwrap().iter().map(s).collect();
            let got = say_body(
                w["id"].as_i64().unwrap(),
                &s(&w["mood"]),
                &s(&w["name"]),
                Pri::parse(&s(&w["pri"])),
                w["holdMs"].as_i64().unwrap(),
                w["endMs"].as_i64().unwrap(),
                &boxes,
            );
            assert_eq!(got, s(&c["body"]));
        }
        for c in cases("sayEnd") {
            assert_eq!(say_end_body(c["id"].as_i64().unwrap()), s(&c["body"]));
        }
        for c in cases("talk") {
            let w = &c["want"];
            let rows: Vec<(String, bool)> = w["rows"]
                .as_array()
                .unwrap()
                .iter()
                .map(|r| (s(&r["t"]), r["main"].as_bool().unwrap()))
                .collect();
            let rows: Vec<(&str, bool)> = rows.iter().map(|(t, m)| (t.as_str(), *m)).collect();
            let got = talk_body(
                w["n"].as_u64().unwrap(),
                &s(&w["mood"]),
                &s(&w["name"]),
                &s(&w["text"]),
                &rows,
                w["lit"].as_i64().unwrap(),
                w["say"].as_i64(),
            );
            assert_eq!(got, s(&c["body"]));
        }
        for c in cases("talkEnd") {
            let now = t0();
            let mut l = lines("talk-vectors", now);
            talk(&mut l, json!({"t": "talk", "do": "open"}), now);
            assert_eq!(l.close(), Some(s(&c["body"])));
        }
        // the device's bodies: what this side reads of them
        for c in [cases("said"), cases("talkOut"), cases("speak")].concat() {
            let b: Value = serde_json::from_str(&s(&c["body"])).unwrap();
            for k in ["id", "how", "do", "n", "row", "text"] {
                assert_eq!(b.get(k), c.get(k), "{b}");
            }
        }
    }
}
