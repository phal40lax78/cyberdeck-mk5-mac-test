// The skin's lines said aloud on the device (docs/desk-device-spec.md 9.5,
// "Speech"). The sound is made here, by a program of its own (native/speech,
// whose README has the talk with it), and goes to the device as it is made, a
// sentence at a time. Only for a line the device asks for: one that is silent,
// or whose firmware knows nothing of this, costs nothing.
//
// The program is started at the first line and ends by itself when idle, so
// one that is gone is started again at the next. One that cannot work is not
// tried again until the link starts anew.

use std::io::{self, BufRead, BufReader, Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Child, ChildStdout, Command, Stdio};
use std::sync::mpsc::{Receiver, Sender, TryRecvError, channel};
use std::time::{Duration, Instant};

use chatq_core::wire::b64url_encode;
use serde_json::{Value, json};

use crate::selflog;
use crate::skin::Speech;

/// Bytes of a second of sound: 16 kHz, 16 bits, one channel.
const PER_SECOND: usize = 32_000;
/// The most in one `sound` (the firmware's kSoundMax).
const PIECE: usize = 4096;
/// `sound`s in a row before the loop looks at anything else.
const BURST: usize = 8;
/// The device is kept this far ahead of what it plays: enough for a WiFi that
/// pauses, well within the room it has (the firmware's kSpeechRoom).
const LEAD: Duration = Duration::from_secs(2);
/// A sentence longer than this is not one.
const SENTENCE_MAX: usize = 120 * PER_SECOND;
/// Ended this often in a row with nothing said, the program is given up on.
const FAILS: u32 = 2;

/// What the program was started with: where to write and what to read.
pub type Pipes = (Box<dyn Write + Send>, Box<dyn Read + Send>);
/// Starts the program over a folder of its parts.
pub type Start = fn(&Path) -> io::Result<Pipes>;

/// The program beside this one, if it is there.
pub fn real() -> Option<Start> {
    exe().is_some_and(|p| p.is_file()).then_some(spawn)
}

fn exe() -> Option<PathBuf> {
    let name = if cfg!(windows) {
        "chatq-speech.exe"
    } else {
        "chatq-speech"
    };
    Some(std::env::current_exe().ok()?.with_file_name(name))
}

fn spawn(parts: &Path) -> io::Result<Pipes> {
    let mut cmd = Command::new(exe().ok_or(io::ErrorKind::NotFound)?);
    cmd.arg("run").arg(parts);
    cmd.stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null());
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        cmd.creation_flags(0x0800_0000); // CREATE_NO_WINDOW
    }
    let mut child = cmd.spawn()?;
    let (Some(to), Some(from)) = (child.stdin.take(), child.stdout.take()) else {
        return Err(io::ErrorKind::BrokenPipe.into());
    };
    Ok((Box::new(to), Box::new(Output { from, child })))
}

/// The program's output, and the program with it: it ends once its input is
/// closed, and is waited for so that a Mac keeps no trace of it.
struct Output {
    from: ChildStdout,
    child: Child,
}

impl Read for Output {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        self.from.read(buf)
    }
}

impl Drop for Output {
    fn drop(&mut self) {
        let _ = self.child.wait();
    }
}

enum Out {
    Sound(i64, Vec<u8>),
    /// the line is over, or could not be said: why
    End(i64, Option<String>),
    /// the program cannot work
    Broken(String),
}

/// The program's answers, until it ends.
fn listen(from: impl Read, to: &Sender<Out>) {
    let mut from = BufReader::new(from);
    loop {
        let mut line = String::new();
        if !matches!(from.read_line(&mut line), Ok(n) if n > 0) {
            return;
        }
        let Ok(v) = serde_json::from_str::<Value>(&line) else {
            continue;
        };
        let err = v["err"].as_str().map(str::to_string);
        let out = match (v["id"].as_i64(), v["bytes"].as_u64()) {
            (Some(id), Some(n)) => {
                let n = usize::try_from(n).unwrap_or(usize::MAX);
                if n > SENTENCE_MAX {
                    return;
                }
                let mut sound = vec![0; n];
                if from.read_exact(&mut sound).is_err() {
                    return;
                }
                Out::Sound(id, sound)
            }
            (Some(id), None) => Out::End(id, err),
            (None, _) => match err {
                Some(e) => Out::Broken(e),
                None => continue,
            },
        };
        if to.send(out).is_err() {
            return;
        }
    }
}

struct Program {
    to: Box<dyn Write + Send>,
    from: Receiver<Out>,
}

impl Program {
    fn start(start: Start, parts: &Path) -> io::Result<Program> {
        let (to, from) = start(parts)?;
        let (tx, rx) = channel();
        std::thread::Builder::new()
            .name("device-speech".into())
            .spawn(move || listen(from, &tx))?;
        Ok(Program { to, from: rx })
    }

    fn tell(&mut self, v: &Value) -> io::Result<()> {
        writeln!(self.to, "{v}").and_then(|()| self.to.flush())
    }
}

/// The line that is being said.
struct Job {
    id: i64,
    /// not begun by then, it is too late
    until: i64,
    /// made and not sent, from `at` on
    sound: Vec<u8>,
    at: usize,
    ended: bool,
    sent: usize,
    /// when the device began to play, as far as this side can tell
    began: Option<Instant>,
}

impl Job {
    /// Bytes that may go now for the device to be [LEAD] ahead.
    fn room(&mut self, now: Instant) -> usize {
        let sent = Duration::from_secs_f64(self.sent as f64 / PER_SECOND as f64);
        let began = self.began.get_or_insert(now);
        // it ran dry and waited: it cannot have played what it had not got
        if now.duration_since(*began) > sent {
            *began = now - sent;
        }
        let due = now.duration_since(*began) + LEAD;
        ((due.as_secs_f64() * PER_SECOND as f64) as usize).saturating_sub(self.sent)
    }
}

pub struct Speaker {
    start: Option<Start>,
    /// the program's parts, `data/speech`
    parts: PathBuf,
    program: Option<Program>,
    fails: u32,
    broken: bool,
    job: Option<Job>,
}

impl Speaker {
    pub fn new(start: Option<Start>, parts: PathBuf) -> Speaker {
        Speaker {
            start,
            parts,
            program: None,
            fails: 0,
            broken: false,
            job: None,
        }
    }

    /// Whether lines can be said in this voice: the program and its parts are
    /// there. It fetches none itself: that is 100 MB the user is asked about.
    pub fn can(&self, how: Option<&Speech>) -> bool {
        let there = |name: &str| self.parts.join(name).is_file();
        self.start.is_some()
            && !self.broken
            && how.is_some_and(|h| {
                there("kokoro-q8f16.onnx") && there(&format!("voice-{}.bin", h.voice))
            })
    }

    /// The device asks for line `id`; the one before it goes.
    pub fn ask(&mut self, id: i64, until: i64, how: &Speech, text: &str) {
        self.stop();
        self.hear(); // one that ended by itself meanwhile is let go here
        if self.program.is_none() {
            let Some(start) = self.start else { return };
            match Program::start(start, &self.parts) {
                Ok(p) => self.program = Some(p),
                Err(e) => return self.give_up(&e.to_string()),
            }
        }
        let say = json!({"say": id, "voice": how.voice, "filter": how.filter, "text": text});
        if let Some(p) = &mut self.program
            && p.tell(&say).is_err()
        {
            self.program = None;
            return self.failed();
        }
        self.job = Some(Job {
            id,
            until,
            sound: Vec::new(),
            at: 0,
            ended: false,
            sent: 0,
            began: None,
        });
    }

    /// Line `id` was sent away on the device: no more of it.
    pub fn drop_line(&mut self, id: i64) {
        if self.job.as_ref().is_some_and(|j| j.id == id) {
            self.stop();
        }
    }

    /// No more of the line that is being said.
    pub fn stop(&mut self) {
        if let Some(j) = self.job.take()
            && !j.ended
            && let Some(p) = &mut self.program
        {
            // one that is gone has nothing to drop
            let _ = p.tell(&json!({"drop": j.id}));
        }
    }

    /// Each wake: the bodies to send now. `gone` is the last line that is over
    /// for the PC: one whose sound has not begun by then is not said at all, one
    /// that has is said to its end.
    pub fn step(&mut self, ms: i64, gone: i64) -> Vec<String> {
        self.hear();
        let mut out = Vec::new();
        let Some(j) = &mut self.job else { return out };
        if j.sent == 0 && (j.id <= gone || ms >= j.until) {
            self.stop();
            return out;
        }
        let waits = j.sound.len() - j.at;
        if waits > 0 {
            let mut go = j.room(Instant::now()).min(waits).min(BURST * PIECE);
            // whole pieces, but for a sentence's last
            if go < waits {
                go -= go % PIECE;
            }
            for piece in j.sound[j.at..j.at + go].chunks(PIECE) {
                out.push(sound_body(j.id, piece));
            }
            (j.at, j.sent) = (j.at + go, j.sent + go);
        }
        if j.at == j.sound.len() {
            j.sound.clear();
            j.at = 0;
            if j.ended {
                if j.sent > 0 {
                    out.push(sound_end_body(j.id));
                }
                self.job = None;
            }
        }
        out
    }

    /// What the program has said since.
    fn hear(&mut self) {
        while let Some(p) = &self.program {
            let job = self.job.as_mut();
            match p.from.try_recv() {
                Ok(Out::Sound(id, sound)) => {
                    self.fails = 0;
                    if let Some(j) = job.filter(|j| j.id == id) {
                        j.sound.extend(sound);
                    }
                }
                Ok(Out::End(id, why)) => {
                    if let Some(why) = why {
                        selflog::line(&format!("device: line {id} is not said: {why}"));
                    }
                    if let Some(j) = job.filter(|j| j.id == id) {
                        j.ended = true;
                    }
                }
                Ok(Out::Broken(why)) => self.give_up(&why),
                Err(TryRecvError::Empty) => return,
                Err(TryRecvError::Disconnected) => {
                    self.program = None;
                    if let Some(j) = job.filter(|j| !j.ended) {
                        j.ended = true;
                        self.failed();
                    }
                }
            }
        }
    }

    /// The program ended under a line.
    fn failed(&mut self) {
        self.fails += 1;
        if self.fails >= FAILS {
            self.give_up("the speech program ended by itself");
        } else {
            selflog::line("device: the speech program ended by itself");
        }
    }

    fn give_up(&mut self, why: &str) {
        selflog::line(&format!("device: no speech until the next start: {why}"));
        self.broken = true;
        self.program = None;
        if let Some(j) = &mut self.job {
            j.ended = true;
        }
    }
}

fn sound_body(id: i64, pcm: &[u8]) -> String {
    json!({"t": "sound", "id": id, "pcm": b64url_encode(pcm)}).to_string()
}

fn sound_end_body(id: i64) -> String {
    json!({"t": "sound-end", "id": id}).to_string()
}

/// The program's stand-in, for the tests here and the link's: each sentence is
/// as many quarters of a second as it has letters. "die" ends it, "sick" is one
/// that cannot work, "slow" takes a while.
#[cfg(test)]
pub fn stand_in(_: &Path) -> io::Result<Pipes> {
    let (hear, to) = io::pipe()?;
    let (from, mut say) = io::pipe()?;
    std::thread::spawn(move || -> io::Result<()> {
        for line in BufReader::new(hear).lines() {
            let v: Value = serde_json::from_str(&line?)?;
            let Some(id) = v["say"].as_i64() else {
                continue;
            };
            let text = v["text"].as_str().unwrap_or_default();
            for s in text.split_inclusive('.') {
                match s.trim() {
                    "die." => return Ok(()),
                    "sick." => {
                        writeln!(say, "{}", json!({"err": "No model."}))?;
                        return Ok(());
                    }
                    "slow." => std::thread::sleep(Duration::from_millis(700)),
                    _ => {}
                }
                let n = s.chars().filter(|c| c.is_alphabetic()).count() * PER_SECOND / 4;
                writeln!(say, "{}", json!({"id": id, "bytes": n}))?;
                say.write_all(&vec![7; n])?;
            }
            writeln!(say, "{}", json!({"id": id, "end": true}))?;
        }
        Ok(())
    });
    Ok((Box::new(to), Box::new(from)))
}

/// Empty files where the program's parts would be.
#[cfg(test)]
pub fn stand_in_parts(data: &Path) {
    let dir = data.join("speech");
    std::fs::create_dir_all(&dir).expect("the parts' folder");
    for f in ["kokoro-q8f16.onnx", "voice-am_echo.bin"] {
        std::fs::write(dir.join(f), b"").expect("a part");
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::device::testkit;

    const FAR: i64 = i64::MAX;

    fn how(voice: &str) -> Speech {
        Speech {
            voice: voice.into(),
            filter: "metal".into(),
        }
    }

    fn speaker(test: &str) -> Speaker {
        let data = testkit::data_dir(test);
        stand_in_parts(&data);
        Speaker::new(Some(stand_in), data.join("speech"))
    }

    fn step(s: &mut Speaker, ms: i64, gone: i64) -> Vec<Value> {
        let new = s.step(ms, gone);
        new.iter()
            .map(|b| serde_json::from_str(b).unwrap())
            .collect()
    }

    /// Steps until `ok` of all that came so far, 5 s at most.
    fn steps(s: &mut Speaker, ms: i64, gone: i64, ok: impl Fn(&[Value]) -> bool) -> Vec<Value> {
        let until = Instant::now() + Duration::from_secs(5);
        let mut all: Vec<Value> = Vec::new();
        while !ok(&all) {
            assert!(Instant::now() < until, "not in 5 s: {} bodies", all.len());
            all.extend(step(s, ms, gone));
            std::thread::sleep(Duration::from_millis(10));
        }
        all
    }

    fn over(all: &[Value]) -> bool {
        all.last().is_some_and(|v| v["t"] == "sound-end")
    }

    fn bytes(all: &[Value]) -> usize {
        let of = |v: &Value| Some(v["pcm"].as_str()?.len() * 3 / 4);
        all.iter().filter_map(of).sum()
    }

    #[test]
    fn it_can_only_with_the_program_and_its_parts() {
        let mut s = speaker("speaker-can");
        assert!(s.can(Some(&how("am_echo"))));
        assert!(!s.can(Some(&how("am_other"))), "a voice not there");
        assert!(!s.can(None), "a skin with no speech");
        s.start = None;
        assert!(!s.can(Some(&how("am_echo"))), "no program");
        let s = Speaker::new(Some(stand_in), "nowhere".into());
        assert!(!s.can(Some(&how("am_echo"))), "no parts");
    }

    #[test]
    fn a_line_goes_in_pieces_and_ends() {
        let mut s = speaker("speaker-line");
        s.ask(7, FAR, &how("am_echo"), "Hi. You.");
        let all = steps(&mut s, 0, 0, over);
        assert!(all.iter().all(|v| v["id"] == 7));
        assert_eq!(bytes(&all), 5 * PER_SECOND / 4);
        for v in &all[..all.len() - 1] {
            let n = v["pcm"].as_str().unwrap().len() * 3 / 4;
            assert!((2..=PIECE).contains(&n) && n % 2 == 0, "{n}");
        }
        assert!(s.job.is_none());
    }

    /// 5 s of sound: 2 s of it go at once, the rest as it is played.
    #[test]
    fn the_device_is_kept_two_seconds_ahead_and_no_more() {
        let mut s = speaker("speaker-pace");
        s.ask(1, FAR, &how("am_echo"), "abcdefghijklmnopqrst.");
        let t0 = Instant::now();
        let ahead = 2 * PER_SECOND - PIECE;
        let mut sent = bytes(&steps(&mut s, 0, 0, |all| bytes(all) >= ahead));
        let most = |t: Duration| ((t + LEAD).as_secs_f64() * PER_SECOND as f64) as usize;
        assert!(sent <= most(t0.elapsed()), "{sent}");
        for _ in 0..40 {
            sent += bytes(&step(&mut s, 0, 0));
            assert!(sent <= most(t0.elapsed()), "{sent}");
            std::thread::sleep(Duration::from_millis(20));
        }
        assert!(sent > 2 * PER_SECOND, "{sent}");
    }

    /// After a wait for the next sentence the device has nothing left, so it
    /// is not sent the time it waited.
    #[test]
    fn a_wait_between_sentences_is_not_made_up_for() {
        let now = Instant::now() + Duration::from_secs(9);
        let mut j = Job {
            id: 1,
            until: FAR,
            sound: Vec::new(),
            at: 0,
            ended: false,
            sent: PER_SECOND,
            began: Some(now - Duration::from_secs(9)),
        };
        assert_eq!(j.room(now), 2 * PER_SECOND);
        assert_eq!(j.room(now + Duration::from_secs(1)), 2 * PER_SECOND);
        j.sent += 2 * PER_SECOND;
        assert_eq!(j.room(now + Duration::from_secs(1)), 0);
        assert_eq!(j.room(now + Duration::from_secs(2)), PER_SECOND);
    }

    #[test]
    fn a_line_that_is_over_before_its_sound_is_not_said() {
        let mut s = speaker("speaker-late");
        for (ms, gone) in [(0, 3), (50, 0)] {
            s.ask(3, 50, &how("am_echo"), "slow. Hi.");
            assert!(s.step(ms, gone).is_empty());
            assert!(s.job.is_none(), "{ms} {gone}");
        }
        // one begun is said to its end
        s.ask(4, 50, &how("am_echo"), "Hi. slow.");
        let begun = steps(&mut s, 0, 0, |all| !all.is_empty());
        let rest = steps(&mut s, 99, 4, over);
        assert_eq!(bytes(&begun) + bytes(&rest), 6 * PER_SECOND / 4);
    }

    #[test]
    fn a_line_sent_away_and_one_taken_over_say_no_more() {
        let mut s = speaker("speaker-drop");
        s.ask(1, FAR, &how("am_echo"), "Hi. slow. Hi.");
        steps(&mut s, 0, 0, |all| !all.is_empty());
        s.drop_line(9);
        assert!(s.job.is_some(), "another line's");
        s.drop_line(1);
        assert!(s.job.is_none());
        s.ask(2, FAR, &how("am_echo"), "slow.");
        s.ask(3, FAR, &how("am_echo"), "Hi.");
        let all = steps(&mut s, 0, 0, over);
        assert!(all.iter().all(|v| v["id"] == 3));
    }

    #[test]
    fn a_program_that_ends_is_started_again_and_given_up_on_in_time() {
        /// One line that ends the program: nothing is sent, and it is over.
        fn ends(s: &mut Speaker, id: i64, text: &str) {
            s.ask(id, FAR, &how("am_echo"), text);
            let until = Instant::now() + Duration::from_secs(5);
            while s.job.is_some() {
                assert!(Instant::now() < until, "still there after 5 s");
                assert!(s.step(0, 0).is_empty());
                std::thread::sleep(Duration::from_millis(5));
            }
        }
        let mut s = speaker("speaker-ends");
        ends(&mut s, 1, "die.");
        assert!(s.can(Some(&how("am_echo"))), "once is chance");
        s.ask(2, FAR, &how("am_echo"), "Hi.");
        steps(&mut s, 0, 0, over);
        ends(&mut s, 3, "die.");
        assert!(s.can(Some(&how("am_echo"))), "it had spoken since");
        ends(&mut s, 4, "die.");
        assert!(!s.can(Some(&how("am_echo"))));

        let mut s = speaker("speaker-sick");
        ends(&mut s, 1, "sick.");
        assert!(!s.can(Some(&how("am_echo"))), "it said it cannot work");
    }

    #[test]
    #[ignore = "needs chatq-speech beside this test's exe, and its parts: CHATQ_SPEECH_PARTS"]
    fn the_real_program_says_a_line() {
        let parts = std::env::var_os("CHATQ_SPEECH_PARTS").expect("CHATQ_SPEECH_PARTS");
        let mut s = Speaker::new(real(), parts.into());
        assert!(s.can(Some(&how("am_echo"))));
        for (id, text) in [(1, "Hello there. All done."), (2, "One more.")] {
            let t0 = Instant::now();
            s.ask(id, FAR, &how("am_echo"), text);
            let (mut all, mut first) = (Vec::new(), None);
            while !over(&all) {
                assert!(t0.elapsed().as_secs() < 60, "not in a minute");
                all.extend(step(&mut s, 0, 0));
                if !all.is_empty() {
                    first.get_or_insert(t0.elapsed());
                }
                std::thread::sleep(Duration::from_millis(10));
            }
            let long = bytes(&all) as f64 / PER_SECOND as f64;
            println!("{long:.2} s of sound, the first after {first:?}");
            assert!((0.3..10.0).contains(&long));
        }
    }

    /// The bodies the firmware reads too.
    #[test]
    fn the_bodies_are_the_vectors() {
        let path = concat!(env!("CARGO_MANIFEST_DIR"), "/../vectors/device-talk.json");
        let v: Value = serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap();
        for c in v["sound"].as_array().unwrap() {
            let pcm = c["pcm"].as_array().unwrap().iter();
            let pcm: Vec<u8> = pcm
                .flat_map(|n| (n.as_i64().unwrap() as i16).to_le_bytes())
                .collect();
            assert_eq!(c["body"], sound_body(c["id"].as_i64().unwrap(), &pcm));
        }
        for c in v["soundEnd"].as_array().unwrap() {
            assert_eq!(c["body"], sound_end_body(c["id"].as_i64().unwrap()));
        }
        for c in v["speak"].as_array().unwrap() {
            let b: Value = serde_json::from_str(c["body"].as_str().unwrap()).unwrap();
            assert_eq!((&b["t"], &b["id"]), (&json!("speak"), &c["id"]));
        }
    }
}
