// What happens to the PC itself, for the skin's lines: it was restarted, it
// slept, it is shutting down, Windows Update wants a restart, the overlay is a
// new version. The rules are here, on times handed in; win32.rs hears Windows,
// and App::clock_lines and App::closing have the lines said. The desk device
// is told of them by a file (device/ev.rs, tell_sys).
//
// A restart is told two ways, since neither is enough alone. The time the PC
// started is another than the last one kept: that misses "Shut down" and on
// again with Windows' Fast Startup, which brings the old kernel back with its
// clock running on. So WM_ENDSESSION leaves a mark of its own, and one found
// at the start is a restart too.
//
// Sleep is a gap between two of the panel's one-second ticks, not a power
// message: a PC with Modern Standby only sends none of use, and the gap is the
// same on a Mac.

use std::sync::atomic::{AtomicBool, Ordering::Relaxed};
#[cfg(windows)]
use std::time::Duration;

use serde_json::{Value, json};

use crate::events::{self, Ev, MIN};
#[cfg(windows)]
use crate::selflog;

/// Two start times this near each other are one start: the PC's clock is set
/// right now and then, and the two are read apart.
const SAME_BOOT: i64 = 5 * MIN;
/// Ticks this far apart: the PC slept. Less is a busy PC, or a short nap.
const SLEPT: i64 = 5 * MIN;
/// How often Windows Update is asked, and how long after the start first.
#[cfg(windows)]
const ASK_EVERY: Duration = Duration::from_secs(10 * 60);
#[cfg(windows)]
const ASK_FIRST: Duration = Duration::from_secs(60);

/// What the next start needs to know, in skin-state.json.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Marks {
    /// when the PC was started, epoch ms; 0 for never looked
    pub boot: i64,
    /// the overlay that ran last; empty for none
    pub version: String,
    /// when Windows ended the session for a shutdown, until the next start
    pub down: i64,
    /// the day the restart Windows Update wants was last said
    pub asked: String,
    /// the link's: the overlay's last event it took (device/talk.rs)
    pub heard: i64,
}

impl Marks {
    pub fn to_json(&self) -> Value {
        json!({ "boot": self.boot, "version": self.version, "down": self.down,
                "asked": self.asked, "heard": self.heard })
    }

    pub fn of(v: Option<&Value>) -> Marks {
        let int = |k: &str| {
            let n = v.and_then(|v| v.get(k)).and_then(Value::as_i64);
            n.unwrap_or(0).max(0)
        };
        let text = |k: &str| {
            let t = v.and_then(|v| v.get(k)).and_then(Value::as_str);
            t.unwrap_or("").to_string()
        };
        Marks {
            boot: int("boot"),
            version: text("version"),
            down: int("down"),
            asked: text("asked"),
            heard: int("heard"),
        }
    }

    /// The overlay's start at `now`, the PC's at `boot`: a restart since the
    /// last one, else a new version. Nothing the first time, when there is no
    /// last one. The restart's {span} is how long the PC was off, known only
    /// from the shutdown's own mark: until it was on again, not until the user
    /// signed in. A Fast Startup has no boot of its own, so there it is until now.
    pub fn started(&mut self, now: i64, boot: Option<i64>, version: &str) -> Option<Ev> {
        let was = self.clone();
        self.boot = boot.unwrap_or(was.boot);
        self.version = version.to_string();
        self.down = 0;
        if was.version.is_empty() {
            return None;
        }
        let anew = boot.is_some_and(|b| was.boot > 0 && (b - was.boot).abs() > SAME_BOOT);
        if was.down > 0 || anew {
            let on = boot.filter(|b| *b > was.down).unwrap_or(now);
            let off = (was.down > 0).then(|| events::span(on - was.down));
            return Some(events::system("reboot", off));
        }
        (was.version != version).then(|| {
            let mut e = events::system("updated", None);
            e.slots = [("version", version.to_string())].into();
            e
        })
    }
}

/// The panel's ticks, for the sleep between two of them.
#[derive(Debug, Default)]
pub struct Naps {
    last: i64,
    /// when it went to sleep and when it woke, until told
    slept: Option<(i64, i64)>,
}

impl Naps {
    pub fn tick(&mut self, now: i64) {
        if self.last > 0 && now - self.last >= SLEPT {
            let from = self.slept.map_or(self.last, |(from, _)| from);
            self.slept = Some((from, now));
        }
        self.last = now;
    }

    /// The sleep to tell, once: several with nobody there are one. The user may
    /// come long after the PC woke, which is no part of it.
    pub fn take(&mut self) -> Option<Ev> {
        let (from, to) = self.slept.take()?;
        Some(events::system("wake", Some(events::span(to - from))))
    }
}

/// A shutdown as it goes: asked for, when the line can still be read; the
/// session ending now; or called off, another program having said no.
#[cfg(windows)]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Closing {
    Asked,
    Now,
    Off,
}

/// Windows is going down, as WM_QUERYENDSESSION and WM_ENDSESSION say with
/// their lParam: 0, or ENDSESSION_CRITICAL alone. Not a user logging off
/// (ENDSESSION_LOGOFF), and not an installer that wants this exe's file
/// (ENDSESSION_CLOSEAPP).
#[cfg(any(windows, test))]
pub fn going_down(lparam: isize) -> bool {
    lparam as u32 & 0x8000_0001 == 0
}

/// Windows Update waits for a restart, by the last look.
static WANTED: AtomicBool = AtomicBool::new(false);

pub fn restart_wanted() -> bool {
    WANTED.load(Relaxed)
}

/// Asks Windows Update now and then, on a thread of its own: the answer can
/// take seconds.
#[cfg(windows)]
pub fn watch_updates() {
    let run = || {
        std::thread::sleep(ASK_FIRST);
        let mut failed = false;
        loop {
            match crate::win32::update_wants_restart() {
                Ok(wanted) => WANTED.store(wanted, Relaxed),
                Err(e) if !failed => {
                    failed = true;
                    selflog::line(&format!("ui: Windows Update does not say: {e}"));
                }
                Err(_) => {}
            }
            std::thread::sleep(ASK_EVERY);
        }
    };
    if let Err(e) = std::thread::Builder::new()
        .name("updates".into())
        .spawn(run)
    {
        selflog::line(&format!("ui: no look at Windows Update: {e}"));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const NOW: i64 = 1_800_014_400_000;
    const H: i64 = 60 * MIN;

    fn kept(boot: i64, version: &str, down: i64) -> Marks {
        Marks {
            boot,
            version: version.into(),
            down,
            ..Marks::default()
        }
    }

    fn span(e: &Ev) -> Option<&str> {
        e.slots.get("span").map(String::as_str)
    }

    fn id(e: Option<Ev>) -> &'static str {
        e.map_or("", |e| e.id)
    }

    #[test]
    fn a_restart_is_another_boot_or_the_shutdowns_mark() {
        let mut m = Marks::default();
        assert_eq!(id(m.started(NOW, Some(NOW - H), "1.0")), "", "the first");
        assert_eq!(m, kept(NOW - H, "1.0", 0));
        // the overlay alone started again, the clock set right meanwhile
        let same = m.started(NOW + H, Some(NOW - H + 2 * MIN), "1.0");
        assert_eq!(id(same), "");
        // another boot, its time off unknown
        let e = m.started(NOW + 5 * H, Some(NOW + 4 * H), "1.0").unwrap();
        assert_eq!((e.id, span(&e)), ("reboot", None));
        // Fast Startup: the same boot, and the shutdown's mark
        m.down = NOW + 6 * H;
        let e = m.started(NOW + 8 * H, Some(NOW + 4 * H), "1.0").unwrap();
        assert_eq!((e.id, span(&e)), ("reboot", Some("2 hours")));
        assert_eq!(m.down, 0, "told once");
        // off for 2 hours, and 3 more at the sign-in
        let mut late = kept(NOW, "1.0", NOW + H);
        let e = late.started(NOW + 6 * H, Some(NOW + 3 * H), "1.0").unwrap();
        assert_eq!((e.id, span(&e)), ("reboot", Some("2 hours")));
        assert_eq!(id(m.started(NOW + 8 * H, Some(NOW + 4 * H), "1.0")), "");
    }

    #[test]
    fn a_new_version_is_told_unless_the_pc_was_restarted_too() {
        let mut m = kept(NOW, "1.0", 0);
        let e = m.started(NOW + H, Some(NOW), "1.1").unwrap();
        assert_eq!(e.id, "updated");
        assert_eq!(e.slots.get("version").map(String::as_str), Some("1.1"));
        m.down = NOW + H;
        assert_eq!(id(m.started(NOW + 2 * H, Some(NOW), "1.2")), "reboot");
        assert_eq!(id(m.started(NOW + 2 * H, Some(NOW), "1.2")), "");
        // a PC that does not say when it started
        assert_eq!(id(m.started(NOW + 2 * H, None, "1.2")), "");
        assert_eq!(m.boot, NOW);
    }

    #[test]
    fn a_gap_between_ticks_is_a_sleep() {
        let mut n = Naps::default();
        n.tick(NOW);
        n.tick(NOW + 1000);
        n.tick(NOW + 1000 + SLEPT - 1);
        assert_eq!(n.take(), None, "a busy PC");
        let slept = NOW + 1000 + SLEPT - 1;
        n.tick(slept + 3 * H);
        // on again for a while with nobody there, and asleep once more
        n.tick(slept + 3 * H + 1000);
        n.tick(slept + 7 * H);
        // awake for a while before the user is there
        n.tick(slept + 7 * H + 1000);
        let e = n.take().unwrap();
        assert_eq!((e.id, span(&e)), ("wake", Some("7 hours")));
        assert_eq!(n.take(), None, "once");
    }

    #[test]
    fn a_log_off_and_an_installer_are_no_shutdown() {
        assert!(going_down(0));
        assert!(going_down(0x4000_0000), "ENDSESSION_CRITICAL");
        assert!(!going_down(0x8000_0000_u32 as i32 as isize), "LOGOFF");
        assert!(!going_down(1), "CLOSEAPP");
    }

    #[test]
    fn a_span_is_in_words() {
        let said = [0, 1, 25, 59, 60, 89, 90, 47 * 60, 48 * 60, 84 * 60];
        assert_eq!(
            said.map(|m| events::span(m * MIN)),
            [
                "1 minute",
                "1 minute",
                "25 minutes",
                "59 minutes",
                "1 hour",
                "1 hour",
                "2 hours",
                "47 hours",
                "2 days",
                "4 days"
            ]
        );
    }

    #[test]
    fn the_marks_last() {
        let m = Marks {
            asked: "2027-01-15".into(),
            heard: 7,
            ..kept(NOW, "1.0", 5)
        };
        assert_eq!(Marks::of(Some(&m.to_json())), m);
        assert_eq!(Marks::of(None), Marks::default());
        assert_eq!(
            Marks::of(Some(&json!({"boot": "x", "down": -4}))),
            Marks::default()
        );
    }

    /// The real query answers on this PC, whichever way.
    #[cfg(windows)]
    #[test]
    fn windows_update_answers() {
        let said = std::thread::spawn(crate::win32::update_wants_restart);
        let said = said.join().unwrap();
        println!("Windows Update wants a restart: {said:?}");
    }
}
