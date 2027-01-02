// The character's box in Character view said aloud on this PC (Settings'
// Voice; docs/desk-device-spec.md 9.5, "On the PC"), with the same speaker the
// desk device's link has (device/speaker.rs). It works on a thread of its own,
// there only while the overlay is on show in Character view, in a skin that
// speaks, with Voice on: with the thread go the speech program and its memory.
//
// While it can speak it holds `screen.lock`, and the device is silent
// (link::Ctx::respeak). With nothing to play on, or no headphones where only
// those will do, it lets go of it, and the device speaks again.
//
// A box is said once, as it comes, and stays up until it is said
// (App::speech_step, App::tick). One put away, hidden or replaced is cut. Not
// said: a scene's box, the turns of the user's own character, Panel view's
// side card.

use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, AtomicI64, Ordering::SeqCst};
use std::sync::mpsc::{Receiver, RecvTimeoutError, Sender, channel};
use std::time::Duration;

use chatq_core::time::Flavour;
use chatq_overlay_collect::paths::OverlayPaths;

use super::{App, dialog};
use crate::device::pcsound::{self, Output, Pc};
use crate::device::speaker::{self, Speaker, Start};
use crate::prefs::Key;
use crate::selflog;
use crate::skin::Speech;
use crate::talk::Talk;

/// How often the thread looks at the sound while something is said, and at
/// what it is to play on all the same.
const BUSY: Duration = Duration::from_millis(100);
const IDLE: Duration = Duration::from_secs(1);
/// A talk's turn that is still being said stays this much longer, and again.
pub(super) const STAY_MS: i64 = 100;

/// What the thread is made for; another one, another thread.
#[derive(Clone, Debug, PartialEq)]
struct Set {
    how: Speech,
    /// only in headphones
    worn: bool,
    /// what the character says as it is clicked, made ahead; empty for nothing
    greet: String,
}

enum Tell {
    Say {
        id: i64,
        text: String,
        /// said after it, as far as anyone can tell
        next: Option<String>,
        /// of a talk, whose next words come at a pick
        talk: bool,
    },
    Ready(String),
    Hush,
}

#[derive(Default)]
struct Shared {
    /// it can speak now
    fits: AtomicBool,
    /// the last box that is over
    done: AtomicI64,
}

/// The thread, which ends with this.
struct Link {
    set: Set,
    to: Sender<Tell>,
    shared: Arc<Shared>,
}

pub(super) struct Voice {
    start: Option<Start>,
    parts: PathBuf,
    pc: Box<dyn Fn() -> Pc>,
    link: Option<Link>,
    /// the box that is up, said or not
    up: Option<String>,
    /// the last box given to the thread
    n: i64,
}

impl Voice {
    /// `start` starts the speech program over `parts`; None, nothing is said.
    pub fn new(start: Option<Start>, parts: PathBuf, pc: Box<dyn Fn() -> Pc>) -> Voice {
        Voice {
            start,
            parts,
            pc,
            link: None,
            up: None,
            n: 0,
        }
    }

    /// This PC's own, for the data folder `data`; `quiet`, nothing is said.
    pub fn real(data: &Path, quiet: bool) -> Voice {
        let paths = OverlayPaths::from_data(&data.to_string_lossy());
        Voice::new(
            speaker::real().filter(|_| !quiet),
            data.join("speech"),
            Box::new(move || pcsound::real(&paths, Flavour::Desktop)),
        )
    }

    /// The thread there for `want`, or none.
    fn set(&mut self, want: Option<Set>) {
        let want = want.filter(|_| self.start.is_some());
        if self.link.as_ref().map(|l| &l.set) == want.as_ref() {
            return;
        }
        // the old one ends, and its program with it
        self.link = None;
        let Some(set) = want else { return };
        let (to, from) = channel();
        let shared = Arc::new(Shared {
            done: AtomicI64::new(self.n),
            ..Shared::default()
        });
        let work = Work {
            set: set.clone(),
            start: self.start,
            parts: self.parts.clone(),
            pc: (self.pc)(),
            shared: Arc::clone(&shared),
        };
        let thread = std::thread::Builder::new().name("voice".into());
        match thread.spawn(move || work.run(&from)) {
            Ok(_) => self.link = Some(Link { set, to, shared }),
            Err(e) => selflog::line(&format!("voice: no thread: {e}")),
        }
    }

    /// The thread, if it can speak now.
    fn able(&self) -> Option<&Link> {
        self.link.as_ref().filter(|l| l.shared.fits.load(SeqCst))
    }

    /// A box is being said, or is about to be.
    pub fn says(&self) -> bool {
        self.able()
            .is_some_and(|l| self.n > l.shared.done.load(SeqCst))
    }

    fn say(&mut self, text: String, next: Option<String>, talk: bool) {
        let id = self.n + 1;
        if let Some(l) = self.able() {
            let say = Tell::Say {
                id,
                text,
                next,
                talk,
            };
            // one that ended says nothing
            let _ = l.to.send(say);
            self.n = id;
        }
    }

    fn hush(&self, next: Option<String>) {
        if let Some(l) = self.able() {
            l.shared.done.fetch_max(self.n, SeqCst);
            let _ = l.to.send(Tell::Hush);
            if let Some(next) = next {
                let _ = l.to.send(Tell::Ready(next));
            }
        }
    }
}

/// What the thread has to work with.
struct Work {
    set: Set,
    start: Option<Start>,
    parts: PathBuf,
    pc: Pc,
    shared: Arc<Shared>,
}

impl Work {
    fn run(self, from: &Receiver<Tell>) {
        let how = &self.set.how;
        let mut speaker = Speaker::new(self.start, self.parts.clone());
        speaker.who = "voice";
        speaker.route(Some((self.pc.player)()));
        // held as long as it can speak
        let mut lock = None;
        let (mut fits, mut id) = (false, self.shared.done.load(SeqCst));
        let mut wait = Duration::ZERO;
        loop {
            let told = match from.recv_timeout(wait) {
                Ok(t) => Some(t),
                Err(RecvTimeoutError::Timeout) => None,
                Err(RecvTimeoutError::Disconnected) => return,
            };
            // looked at before a word is said: headphones may have gone since
            let was = fits;
            fits = speaker.can(Some(how))
                && match (self.pc.output)() {
                    Output::None => false,
                    Output::Worn => true,
                    Output::Other => !self.set.worn,
                };
            if !fits && was {
                speaker.stop();
                lock = None;
            }
            if fits && lock.is_none() {
                // the link looks at it by opening it, which can be just now:
                // then at the next turn
                lock = chatq_core::fsx::try_lock(&speaker::screen_lock(&self.parts)).ok();
            }
            if fits && !was && !self.set.greet.is_empty() {
                speaker.ready(how, &self.set.greet);
            }
            self.shared.fits.store(fits, SeqCst);
            match told {
                Some(Tell::Say {
                    id: new,
                    text,
                    next,
                    talk,
                }) => {
                    id = new;
                    if fits {
                        speaker.ask(id, i64::MAX, how, &text);
                        if let Some(next) = next {
                            speaker.ready(how, &next);
                        }
                        if talk {
                            speaker.warm(how);
                        }
                    }
                }
                Some(Tell::Ready(text)) if fits => speaker.ready(how, &text),
                Some(Tell::Hush) => speaker.hush(),
                Some(Tell::Ready(_)) | None => {}
            }
            speaker.step(0, 0);
            if !speaker.says(id) {
                self.shared.done.fetch_max(id, SeqCst);
            }
            wait = if speaker.busy() { BUSY } else { IDLE };
        }
    }
}

impl App {
    /// The voice there or not, as the overlay, the skin and the settings are
    /// now: each tick, and at once as one of them goes.
    pub(super) fn voice_sync(&mut self) {
        let what = self.pref(Key::Voice);
        let how = self.anim.skin().manifest.device_speech.as_ref();
        let want = how
            .filter(|_| self.shown && self.hud_on() && what.text() != "off")
            .map(|how| Set {
                how: how.clone(),
                worn: self.pref(Key::VoiceHeadphones).flag(),
                greet: if what.text() == "all" {
                    Talk::open(&self.dialog, 0).turn().to_string()
                } else {
                    String::new()
                },
            });
        self.voice.set(want);
    }

    /// The box looked at as it changes: a new one is said, the one before it
    /// cut. A line is one box however many it pages on; of a talk each turn is
    /// one.
    pub(super) fn voice_box(&mut self) {
        let c = self.say.up();
        let talk = c.is_some_and(|c| c.key.starts_with(dialog::KEY));
        // an ask's words count the time down: its key alone tells it
        let up = c.map(|c| match talk || c.key.starts_with("line:") {
            true => format!("{} {}", c.key, c.aloud),
            false => c.key.clone(),
        });
        if up == self.voice.up {
            return;
        }
        let all = self.pref(Key::Voice).text() == "all";
        let text = c
            .filter(|c| all || urgent(c))
            .map_or(String::new(), |c| c.aloud.clone());
        let next = self
            .talk
            .as_ref()
            .filter(|t| all && talk && !t.blank())
            .and_then(|t| t.next_turn(&self.dialog));
        self.voice.up = up;
        if text.is_empty() {
            self.voice.hush(next);
        } else {
            self.voice.say(text, next, talk);
        }
    }
}

/// What does not wait: a chat that does, a limit, an error, a question to be
/// answered.
fn urgent(c: &super::stage::Content) -> bool {
    c.warn || c.key.starts_with("permit:") || c.key.starts_with("ask:")
}

#[cfg(test)]
mod tests {
    use std::time::Instant;

    use serde_json::json;

    use super::super::stage::Content;
    use super::super::test_app;
    use super::*;
    use crate::device::pcsound::fake::FakePc;
    use crate::sound::Slot;
    use crate::{talk, ui};

    /// A second of sound has this many bytes; the stand-in's letter, a quarter.
    const LETTER: usize = 8000;

    /// An app in Character view on a PC of its own, its skin one that speaks.
    fn voice_app(name: &str, voice: &str, output: Output) -> (App, FakePc) {
        let mut a = test_app(name);
        speaker::stand_in_parts(&a.data);
        crate::device::fake::small_skin(&a.data, "talker");
        let file = a.data.join("skins/talker/skin.json");
        let mut skin: serde_json::Value =
            serde_json::from_slice(&std::fs::read(&file).unwrap()).unwrap();
        skin["device"] =
            json!({"voice": {"kind": "speech", "voice": "am_echo", "filter": "metal"}});
        std::fs::write(&file, skin.to_string()).unwrap();
        let pc = FakePc::new(output);
        let of = pc.clone();
        a.voice = Voice::new(
            Some(speaker::stand_in),
            a.data.join("speech"),
            Box::new(move || of.pc()),
        );
        a.snap = json!({"config": {"voice": voice}}).into();
        a.shown = true;
        a.hud_shown = true;
        a.st.disguise = None;
        a.st.skin = "talker".into();
        a.wear_skin();
        (a, pc)
    }

    fn until(what: &str, ok: impl Fn() -> bool) {
        let end = Instant::now() + Duration::from_secs(5);
        while !ok() {
            assert!(Instant::now() < end, "not in 5 s: {what}");
            std::thread::sleep(Duration::from_millis(10));
        }
    }

    fn able(a: &App) {
        until("it can speak", || a.voice.able().is_some());
    }

    /// The device's side of it: whether the overlay speaks.
    fn held(a: &App) -> bool {
        chatq_core::fsx::lock_held(&speaker::screen_lock(&a.data.join("speech")))
    }

    fn said(key: &str, text: &str, warn: bool) -> Option<Content> {
        Some(Content {
            key: key.into(),
            text: text.into(),
            aloud: text.into(),
            warn,
            ..Content::default()
        })
    }

    /// A box is said once, and is over once it was heard; one put away is cut.
    #[test]
    fn a_box_is_said_as_it_comes_and_cut_as_it_goes() {
        let (mut a, pc) = voice_app("voice-box", "all", Output::Other);
        able(&a);
        until("the device is told", || held(&a));
        a.set_say(said("said:1", "Hi.", false));
        assert!(a.voice.says());
        until("it is heard", || pc.bytes() == 2 * LETTER);
        until("it is over", || !a.voice.says());
        // drawn again, it is the same box
        a.set_say(said("said:1", "Hi.", false));
        assert!(!a.voice.says());

        let long = "a".repeat(80);
        a.set_say(said("said:2", &long, false));
        until("the next is heard", || pc.bytes() > 2 * LETTER);
        let stops = pc.stops();
        a.set_say(None);
        assert!(!a.voice.says(), "at once");
        until("it is cut", || pc.stops() > stops);

        // another in its place, and the overlay hidden under that
        a.set_say(said("said:3", &long, false));
        let was = pc.bytes();
        until("the third is heard", || pc.bytes() > was);
        a.shown = false;
        a.voice_sync();
        assert!(!a.voice.says());
        until("the device has the voice", || !held(&a));
        let was = pc.bytes();
        // as it shows again the box is no new one
        a.shown = true;
        a.voice_sync();
        able(&a);
        a.set_say(said("said:3", &long, false));
        assert!(!a.voice.says());
        assert_eq!(pc.bytes(), was);
    }

    /// Off says nothing and has no thread; Urgent only what cannot wait.
    #[test]
    fn what_is_said_is_as_set() {
        let (mut a, _) = voice_app("voice-off", "off", Output::Worn);
        assert!(a.voice.link.is_none());
        a.set_say(said("said:1", "Hi.", true));
        assert!(!a.voice.says() && !held(&a));
        a.snap = json!({"config": {"voice": "urgent"}}).into();
        a.voice_sync();
        able(&a);
        for (key, warn, want) in [
            ("said:2", false, false),
            ("said:3", true, true),
            ("line:", false, false),
            ("line:", true, true),
            ("permit:j:r", false, true),
            ("ask:c:1", false, true),
            ("sounds", false, false),
            ("talk:1", false, false),
        ] {
            a.set_say(None);
            a.set_say(said(key, "Hi.", warn));
            assert_eq!(a.voice.says(), want, "{key} {warn}");
        }
    }

    /// Only in headphones: with none the device has the voice, and headphones
    /// taken off under a line end it.
    #[test]
    fn only_in_headphones_says_nothing_without_them() {
        let (mut a, pc) = voice_app("voice-worn", "all", Output::Other);
        a.snap = json!({"config": {"voice": "all", "voiceHeadphones": "on"}}).into();
        a.voice_sync();
        until("the speakers' voice is over", || !held(&a));
        a.set_say(said("said:1", "Hi.", false));
        assert!(!a.voice.says());
        pc.set(Output::Worn);
        able(&a);
        assert_eq!(pc.bytes(), 0, "not said late");
        until("the device is told", || held(&a));
        a.set_say(said("said:2", &"a".repeat(80), false));
        until("it is heard", || pc.bytes() > 0);
        pc.set(Output::Other);
        until("it is cut", || pc.stops() == 1);
        until("the device has the voice", || !held(&a));
        assert!(!a.voice.says());
    }

    /// A line that pages on more boxes is one, said whole; the same one said
    /// again later is new. What the events sound waits behind it.
    #[test]
    fn a_line_is_said_whole_and_the_events_are_silent_under_it() {
        let (mut a, pc) = voice_app("voice-line", "all", Output::Other);
        able(&a);
        let page = |a: &mut App, text: &str| {
            a.set_say(Some(Content {
                key: "line:".into(),
                text: text.into(),
                aloud: "Aaaa. Bb.".into(),
                ..Content::default()
            }));
        };
        super::super::heard(&mut a);
        page(&mut a, "Aaaa.");
        let n = a.voice.n;
        a.sound(Slot::QuestNew);
        a.sound(Slot::Press);
        assert_eq!(super::super::heard(&mut a), ["press"]);
        page(&mut a, "Bb.");
        assert_eq!(a.voice.n, n, "its second page is the same line");
        until("all of it is heard", || pc.bytes() == 6 * LETTER);
        until("it is over", || !a.voice.says());
        a.sound(Slot::QuestNew);
        assert_eq!(super::super::heard(&mut a), ["quest-new"]);
        a.set_say(None);
        page(&mut a, "Aaaa.");
        assert!(a.voice.says(), "said again");
    }

    /// A talk: each turn is said as it comes and stays until it was, the
    /// user's own character is not spoken for, and the talk shut is silent.
    #[test]
    fn a_talks_turn_stays_until_it_is_said() {
        let (mut a, pc) = voice_app("voice-talk", "all", Output::Other);
        a.dialog = talk::load(
            &json!({
                "say": "Hi.",
                "you": "V",
                "rows": [{"t": "Go", "kind": "main", "go": "go"}],
                "nodes": {"go": {"say": ["Aaaaaaaaaaaa.", {"you": "Oh."}, "Bb."]}}
            }),
            "test",
        )
        .unwrap();
        a.voice_sync();
        able(&a);
        let show = |a: &mut App| {
            let c = a.say_content(ui::epoch_ms());
            a.set_say(c);
        };
        // the stage it is at run out
        let past = |a: &mut App, ms: i64| {
            a.talk.as_mut().unwrap().age(ms);
            a.talk_tick();
            show(a);
        };
        assert!(a.talk_open());
        show(&mut a);
        assert!(a.voice.says(), "the hub's words");
        until("they are heard", || pc.bytes() == 2 * LETTER);
        a.talk_pick(Some(0));
        past(&mut a, talk::PICK_HELD_MS);
        past(&mut a, talk::PICK_BEAT_MS);
        assert_eq!(a.talk.as_ref().unwrap().turn(), "Go");
        assert!(!a.voice.says(), "V's own");
        past(&mut a, talk::hold_ms(2));
        past(&mut a, talk::TALK_GAP_MS);
        assert_eq!(a.talk.as_ref().unwrap().turn(), "Aaaaaaaaaaaa.");
        // its time to read is over, its three seconds of sound are not
        a.talk.as_mut().unwrap().age(talk::hold_ms(13));
        a.speech_step();
        assert!(!a.talk.as_ref().unwrap().blank());
        assert!(a.voice.says());
        // the box's timer as it runs: each stay is a short one
        let end = Instant::now() + Duration::from_secs(10);
        while a.talk.as_ref().unwrap().turn() != "Oh." {
            assert!(Instant::now() < end, "it never went on");
            std::thread::sleep(Duration::from_millis(10));
            a.speech_step();
        }
        assert_eq!(pc.bytes(), 14 * LETTER, "all of it was heard");
        show(&mut a);
        assert!(!a.voice.says(), "V's own");
        past(&mut a, talk::hold_ms(3));
        past(&mut a, talk::TALK_GAP_MS);
        assert_eq!(a.talk.as_ref().unwrap().turn(), "Bb.");
        assert!(a.voice.says());
        a.talk_close();
        assert!(!a.voice.says(), "shut");
    }
}
