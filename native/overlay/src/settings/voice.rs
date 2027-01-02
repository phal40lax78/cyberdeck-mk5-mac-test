// What speech needs (docs/desk-device-spec.md 9.5): on the Desk device page the
// voice of the skin it wears ("Speech") and the words of what the user says to
// it ("Listening"), and on Skin the voice of the overlay's own. Each is offered as a download, one at a
// time, by the speech program beside this exe
// (native/speech/README.md, "Fetch what it needs"). Its stdin is held here, so
// it ends with the window; what came is carried on by the next one.

use std::io::{BufRead, BufReader};
use std::path::Path;
use std::process::{ChildStdin, Command, Stdio};

use chatq_core::time::Flavour;
use chatq_overlay_collect::paths::OverlayPaths;
use serde_json::Value;

use crate::device::{config, hearer, speaker};
use crate::maint::pages::{Kind, Row};
use crate::skin::{self, Speech};

/// About what `chatq-speech get` fetches (native/speech/src/get.rs, `parts`).
const SIZE: &str = "103 MB";

/// The same for `chatq-speech get <dir> hear` (`hear_parts`).
const HEAR_SIZE: &str = "35 MB";

/// What a download is for.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub(crate) enum Part {
    /// the worn skin's voice
    #[default]
    Voice,
    /// speech to text
    Hear,
}

/// What a press on one of the rows asks for.
#[derive(Debug, PartialEq)]
pub(crate) enum Press {
    Get(Part),
    Stop,
}

/// The worn skin's voice, where the skin speaks and this PC has the program.
#[derive(Clone, Debug, PartialEq)]
pub(crate) struct Voice {
    /// the skin's name
    pub name: String,
    /// what it needs is downloaded
    pub there: bool,
}

impl Voice {
    /// The offer, or how far the download is.
    pub fn rows(&self, getting: Option<&Getting>) -> Vec<Row> {
        let name = &self.name;
        if let Some(g) = getting.filter(|g| g.what == Part::Voice) {
            return g.rows(&format!("{name}'s voice"));
        }
        if self.there {
            return Vec::new();
        }
        let text = format!("Download {name}'s voice ({SIZE})");
        let tip = format!(
            "{name} can say its lines aloud, on this PC and on the desk device. The voice is made on this PC, and nothing it says leaves it. It comes from Hugging Face and the Python package index, into data\\speech; delete that folder to be rid of it. Then pick what it says here under Voice on the Skin page, or turn on Voice in the device's Settings. The device's own speaker needs WiFi."
        );
        vec![Row::button("dev-voice-get", &text, getting.is_none()).tip(&tip)]
    }
}

/// The same for speech to text, which hangs on no skin; `there`: it is
/// downloaded.
pub(crate) fn hear_rows(there: bool, getting: Option<&Getting>) -> Vec<Row> {
    if let Some(g) = getting.filter(|g| g.what == Part::Hear) {
        return g.rows("Speech to text");
    }
    if there {
        return Vec::new();
    }
    let text = format!("Download speech to text ({HEAR_SIZE})");
    let tip = "Hold the device's button and speak English, and it shows what you said. This PC makes the words: what you say stays on your network, and is not kept. It comes from Hugging Face, into data\\speech. Then turn on Listen in the device's Settings. It needs WiFi.";
    vec![Row::button("dev-voice-hear", &text, getting.is_none()).tip(tip)]
}

/// The download that runs: the bytes had, and of how many.
#[derive(Debug, Default)]
pub(crate) struct Getting {
    pub what: Part,
    pub got: u64,
    pub of: u64,
    /// the user stopped it, and its program has not ended yet
    pub stopping: bool,
}

impl Getting {
    fn rows(&self, name: &str) -> Vec<Row> {
        let percent = self.got.min(self.of) * 100 / self.of.max(1);
        let bar = Row {
            level: Some(percent as u8),
            ..Row::new(Kind::Progress, name)
        };
        vec![
            bar.tip(&format!("{name}: downloading, {percent} %")),
            Row::button("dev-voice-stop", "Stop the download", !self.stopping),
        ]
    }
}

/// What the download says.
#[derive(Debug, PartialEq)]
pub(crate) enum Got {
    Far(u64, u64),
    /// it is over: why, where it did not all come
    End(Result<(), String>),
}

/// The skin last looked at, and the download that runs.
#[derive(Default)]
pub(crate) struct Voices {
    skin: Option<(String, Option<(String, Speech)>)>,
    child: Option<ChildStdin>,
}

impl Voices {
    /// A visit to the page: the skin's files are read again.
    pub fn forget(&mut self) {
        self.skin = None;
    }

    /// The voice of the skin the device wears by its `setting`; the overlay's
    /// own is `follow`.
    pub fn look(&mut self, data: &Path, setting: &str) -> Option<Voice> {
        speaker::real()?;
        let paths = OverlayPaths::from_data(&data.to_string_lossy());
        let id = config::worn(setting, &paths, Flavour::Desktop)?;
        if self.skin.as_ref().is_none_or(|(had, _)| *had != id) {
            let speech = skin::load(data, &id)
                .ok()
                .and_then(|s| Some((s.manifest.name, s.manifest.device_speech?)));
            self.skin = Some((id, speech));
        }
        let (name, how) = self.skin.as_ref()?.1.as_ref()?;
        Some(Voice {
            name: name.clone(),
            there: speaker::there(&data.join("speech"), how),
        })
    }

    /// Whether speech to text is downloaded, where this PC has the program.
    pub fn hears(data: &Path) -> Option<bool> {
        speaker::real().map(|_| hearer::there(&data.join("speech")))
    }

    /// The download begun; `say` is called on a thread of its own.
    pub fn get(
        &mut self,
        data: &Path,
        what: Part,
        say: impl Fn(Got) + Send + 'static,
    ) -> Result<(), String> {
        use std::os::windows::process::CommandExt;
        let why = |e: std::io::Error| format!("The download did not start: {e}.");
        let exe = speaker::exe().ok_or("The download did not start.")?;
        let mut child = Command::new(exe)
            .arg("get")
            .arg(data.join("speech"))
            .args((what == Part::Hear).then_some("hear"))
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            // CREATE_NO_WINDOW
            .creation_flags(0x0800_0000)
            .spawn()
            .map_err(why)?;
        self.child = child.stdin.take();
        let out = child.stdout.take();
        std::thread::spawn(move || {
            say(Got::End(match out {
                Some(out) => follow(BufReader::new(out), &say),
                None => Err(CUT.into()),
            }));
            let _ = child.wait();
        });
        Ok(())
    }

    /// The download stopped, or over: its stdin closed.
    pub fn stop(&mut self) {
        self.child = None;
    }
}

const CUT: &str = "The download ended before it was done.";

/// The download's lines, until its last: Ok where everything came.
fn follow(out: impl BufRead, say: &impl Fn(Got)) -> Result<(), String> {
    for line in out.lines().map_while(Result::ok) {
        let v: Value = serde_json::from_str(&line).unwrap_or_default();
        if let (Some(got), Some(of)) = (v["got"].as_u64(), v["of"].as_u64()) {
            say(Got::Far(got, of));
        } else if v["done"] == true {
            return Ok(());
        } else if let Some(why) = v["err"].as_str() {
            return Err(why.into());
        }
    }
    Err(CUT.into())
}

#[cfg(test)]
mod tests {
    use std::cell::RefCell;

    use super::*;

    fn ids(rows: &[Row]) -> Vec<&str> {
        rows.iter().map(|r| r.id.as_str()).collect()
    }

    #[test]
    fn a_voice_is_offered_followed_and_then_said_no_more_about() {
        let mut v = Voice {
            name: "Fox".into(),
            there: false,
        };
        let offer = v.rows(None);
        assert_eq!(ids(&offer), ["dev-voice-get"]);
        assert_eq!(offer[0].text, "Download Fox's voice (103 MB)");
        let far = |got, of| Getting {
            got,
            of,
            ..Getting::default()
        };
        let on = v.rows(Some(&far(30, 120)));
        assert_eq!((on[0].kind, on[0].level), (Kind::Progress, Some(25)));
        assert_eq!(on[1].id, "dev-voice-stop");
        // before the first figure
        assert_eq!(v.rows(Some(&far(0, 0)))[0].level, Some(0));
        v.there = true;
        assert!(v.rows(None).is_empty());
    }

    #[test]
    fn speech_to_text_is_offered_beside_it_one_download_at_a_time() {
        let offer = hear_rows(false, None);
        assert_eq!(ids(&offer), ["dev-voice-hear"]);
        assert_eq!(offer[0].text, "Download speech to text (35 MB)");
        assert!(hear_rows(true, None).is_empty());
        let on = |what| Getting {
            what,
            got: 7,
            of: 10,
            stopping: false,
        };
        let v = Voice {
            name: "Fox".into(),
            there: false,
        };
        let (hear, voice) = (on(Part::Hear), on(Part::Voice));
        let bar = hear_rows(false, Some(&hear));
        assert_eq!(
            (bar[0].text.as_str(), bar[0].level),
            ("Speech to text", Some(70))
        );
        assert_eq!(bar[1].id, "dev-voice-stop");
        for other in [v.rows(Some(&hear)), hear_rows(false, Some(&voice))] {
            assert!(other.len() == 1 && !other[0].enabled, "waits its turn");
        }
    }

    #[test]
    fn the_downloads_lines_are_read_to_its_end() {
        let run = |text: &str| {
            let said = RefCell::new(Vec::new());
            let end = follow(text.as_bytes(), &|g| said.borrow_mut().push(g));
            (said.into_inner(), end)
        };
        let (said, end) = run("{\"got\":1,\"of\":3}\n{\"got\":3,\"of\":3}\n{\"done\":true}\n");
        assert_eq!(said, [Got::Far(1, 3), Got::Far(3, 3)]);
        assert_eq!(end, Ok(()));
        assert_eq!(run("{\"err\":\"No.\"}\n").1, Err("No.".into()));
        assert_eq!(run("{\"got\":1,\"of\":3}\n").1, Err(CUT.into()));
    }
}
