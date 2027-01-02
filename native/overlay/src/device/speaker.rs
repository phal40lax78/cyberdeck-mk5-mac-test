// The skin's lines said aloud on the device (docs/desk-device-spec.md 9.5,
// "Speech"). The sound is made here, by a program of its own (native/speech,
// whose README has the talk with it), and goes to the device as it is made, a
// sentence at a time. Only for a line the device asks for: one that is silent,
// or whose firmware knows nothing of this, costs nothing. What was made is kept
// (said.rs), and a line said again comes from there.
//
// With a [Player] the sound is played on this PC and none of it goes to the
// device, which still does the asking (spec 9.5, "On the PC"). The overlay has
// one of its own for its boxes (app/voice.rs). The two programs take turns
// (native/speech/src/turn.rs): one that is idle is let go as the other waits.
//
// The program is started at the first line, or as the menu opens, and let go
// when idle; one that is gone is started again at the next. One that cannot work is not
// tried again until the link starts anew.

use std::io::{self, BufRead, BufReader, Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Child, ChildStdout, Command, Stdio};
use std::sync::mpsc::{Receiver, Sender, TryRecvError, channel};
use std::time::{Duration, Instant};

use chatq_core::wire::b64url_encode;
use serde_json::{Value, json};

use super::pcsound::Player;
use super::said::Said;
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
/// A line that has made no sound for this long is not waited for: the program
/// takes four seconds to start and say something.
const SLOW: Duration = Duration::from_secs(8);
/// What the device plays is behind what this side can tell: the way there, and the
/// amplifier's start.
const LATE: Duration = Duration::from_millis(150);
/// The PC's output is let go this long after a line: Bluetooth earbuds are
/// behind what was played.
const TAIL: Duration = Duration::from_secs(1);
/// A sentence longer than this is not one.
const SENTENCE_MAX: usize = 120 * PER_SECOND;
/// With nothing to make for this long the program is let go, and its memory with
/// it. Before it ends by itself (native/speech/src/serve.rs, `IDLE`): a line
/// told to it as it does is lost.
const REST: Duration = Duration::from_secs(240);
/// A line this late, or silent for this long in its middle, is logged.
const LAG: Duration = Duration::from_millis(1000);
/// Ended this often in a row with nothing said, the program is given up on.
const FAILS: u32 = 2;

/// The runtime and the model as the program names them
/// (native/speech/src/get.rs, `RUNTIME` and `MODEL`).
const RUNTIME: &str = if cfg!(windows) {
    "onnxruntime-1.32.0.dll"
} else {
    "libonnxruntime-1.32.0.dylib"
};
const MODEL: &str = "kokoro-q8f16.onnx";

/// There as long as the other side's program waits for this one to end
/// (native/speech/src/turn.rs, `WANT`).
const WANT: &str = "run.want";

/// The file in `parts` the overlay holds as long as it says its own boxes.
pub(crate) fn screen_lock(parts: &Path) -> PathBuf {
    parts.join("screen.lock")
}

/// Whether the overlay says its own boxes now.
pub(super) fn screen_speaks(parts: &Path) -> bool {
    chatq_core::fsx::lock_held(&screen_lock(parts))
}

/// Whether everything to say lines `how` is in the folder `parts`.
pub fn there(parts: &Path, how: &Speech) -> bool {
    [RUNTIME, MODEL, &format!("voice-{}.bin", how.voice)]
        .iter()
        .all(|name| parts.join(name).is_file())
}

/// What the program was started with: where to write and what to read.
pub type Pipes = (Box<dyn Write + Send>, Box<dyn Read + Send>);
/// Starts the program over a folder of its parts.
pub type Start = fn(&Path) -> io::Result<Pipes>;

/// The program beside this one, if it is there.
pub fn real() -> Option<Start> {
    exe().is_some_and(|p| p.is_file()).then_some(spawn)
}

pub(crate) fn exe() -> Option<PathBuf> {
    let name = if cfg!(windows) {
        "chatq-speech.exe"
    } else {
        "chatq-speech"
    };
    Some(std::env::current_exe().ok()?.with_file_name(name))
}

fn spawn(parts: &Path) -> io::Result<Pipes> {
    spawn_to("run", parts)
}

/// The program started to do `what`: `run`, or `hear` (hearer.rs).
pub(super) fn spawn_to(what: &str, parts: &Path) -> io::Result<Pipes> {
    let mut cmd = Command::new(exe().ok_or(io::ErrorKind::NotFound)?);
    cmd.arg(what).arg(parts);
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
fn listen(from: Box<dyn Read + Send>, to: &Sender<Out>) {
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

/// The program at work, and its answers as `listen` reads them.
pub(super) struct Program<T> {
    pub to: Box<dyn Write + Send>,
    pub from: Receiver<T>,
}

impl<T: Send + 'static> Program<T> {
    pub fn start(
        start: Start,
        parts: &Path,
        listen: fn(Box<dyn Read + Send>, &Sender<T>),
    ) -> io::Result<Program<T>> {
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
    /// the program's number for it, 0 for one it has no part in
    n: i64,
    /// what its sound is kept as
    name: String,
    /// not begun by then, it is too late
    until: i64,
    /// made, and sent up to `at`
    sound: Vec<u8>,
    at: usize,
    ended: bool,
    sent: usize,
    asked: Instant,
    /// when the device began to play, as far as this side can tell
    began: Option<Instant>,
    /// how long it had nothing to play since
    dry: Duration,
}

impl Job {
    fn new(n: i64, name: String) -> Job {
        Job {
            id: 0,
            n,
            name,
            until: i64::MAX,
            sound: Vec::new(),
            at: 0,
            ended: false,
            sent: 0,
            asked: Instant::now(),
            began: None,
            dry: Duration::ZERO,
        }
    }

    /// Bytes that may go now for the device to be [LEAD] ahead.
    fn room(&mut self, now: Instant) -> usize {
        let sent = Duration::from_secs_f64(self.sent as f64 / PER_SECOND as f64);
        let began = self.began.get_or_insert(now);
        // it ran dry and waited: it cannot have played what it had not got
        if now.duration_since(*began) > sent {
            self.dry += now.duration_since(*began) - sent;
            *began = now - sent;
        }
        let due = now.duration_since(*began) + LEAD;
        ((due.as_secs_f64() * PER_SECOND as f64) as usize).saturating_sub(self.sent)
    }

    /// Back to what has been heard by now: the rest is to go again.
    fn back(&mut self, now: Instant) {
        let Some(began) = self.began else { return };
        let heard = (now.duration_since(began).as_secs_f64() * PER_SECOND as f64) as usize;
        let heard = (heard - heard % 2).min(self.sent);
        self.at -= self.sent - heard;
        self.sent = heard;
        self.began = Some(now - Duration::from_secs_f64(heard as f64 / PER_SECOND as f64));
    }
}

pub struct Speaker {
    /// whose it is, for the log: `device`, or the overlay's own `voice`
    pub who: &'static str,
    start: Option<Start>,
    /// the program's parts, `data/speech`
    parts: PathBuf,
    said: Said,
    program: Option<Program<Out>>,
    /// the last number given to the program, and when
    n: i64,
    used: Instant,
    fails: u32,
    broken: bool,
    job: Option<Job>,
    /// the line to be asked for after it, made meanwhile
    next: Option<Job>,
    /// the last line all of which went, and when it has been heard to its end
    played: Option<(Job, Instant)>,
    /// plays the lines on this PC; None: they go to the device
    pc: Option<Box<dyn Player>>,
}

impl Speaker {
    pub fn new(start: Option<Start>, parts: PathBuf) -> Speaker {
        let exe = start.and_then(|_| exe());
        Speaker {
            who: "device",
            start,
            said: Said::new(parts.join("said"), exe.as_deref()),
            parts,
            program: None,
            n: 0,
            used: Instant::now(),
            fails: 0,
            broken: false,
            job: None,
            next: None,
            played: None,
            pc: None,
        }
    }

    /// From now on the lines are heard from `pc`, or from the device with None.
    /// The one being said goes on there from where it is.
    pub fn route(&mut self, pc: Option<Box<dyn Player>>) {
        if let Some(old) = &mut self.pc {
            old.stop();
        }
        self.pc = pc;
        let now = Instant::now();
        if let Some((j, _)) = self.played.take_if(|(_, t)| now < *t) {
            self.job.get_or_insert(j);
        }
        if let Some(j) = &mut self.job {
            j.back(now);
        }
    }

    /// Whether a line is being made, sent or heard.
    pub fn busy(&self) -> bool {
        self.job.is_some()
            || self
                .played
                .as_ref()
                .is_some_and(|(_, t)| Instant::now() < *t)
    }

    /// Whether lines can be said in this voice: the program and its parts are
    /// there. It fetches none itself: the user does, on the Skin or the Desk
    /// device page (settings/voice.rs).
    pub fn can(&self, how: Option<&Speech>) -> bool {
        self.start.is_some() && !self.broken && how.is_some_and(|h| there(&self.parts, h))
    }

    /// The device asks for line `id`; the one before it goes.
    pub fn ask(&mut self, id: i64, until: i64, how: &Speech, text: &str) {
        self.hear(); // one that ended by itself meanwhile is let go here
        let name = self.said.name(how, text);
        let made = self.next.take_if(|n| n.name == name);
        self.stop();
        self.job = made.or_else(|| self.make(name, how, text)).map(|j| Job {
            id,
            until,
            asked: Instant::now(),
            ..j
        });
    }

    /// `text` is asked for next, as far as anyone can tell: its sound is made
    /// while what is before it is said or read.
    pub fn ready(&mut self, how: &Speech, text: &str) {
        let name = self.said.name(how, text);
        let has = |j: &Option<Job>| j.as_ref().is_some_and(|j| j.name == name);
        if has(&self.job) || has(&self.next) {
            return;
        }
        if let Some(old) = self.next.take() {
            self.forget(&old);
        }
        self.next = self.make(name, how, text);
    }

    /// The program need make no more of `j`.
    fn forget(&mut self, j: &Job) {
        if !j.ended
            && let Some(p) = &mut self.program
        {
            // one that is gone has nothing to drop
            let _ = p.tell(&json!({"drop": j.n}));
        }
    }

    /// Whether line `id`, asked for, is on its way or being said. Not one that has
    /// made no sound in all this time.
    pub fn says(&self, id: i64) -> bool {
        let now = Instant::now();
        if let Some(j) = self.job.as_ref().filter(|j| j.id == id) {
            return j.sent > 0 || now.duration_since(j.asked) < SLOW;
        }
        self.played
            .as_ref()
            .is_some_and(|(j, t)| j.id == id && now < *t)
    }

    /// The sound of `text`: the one kept, or the program is told to make it, and
    /// started for it if need be.
    fn make(&mut self, name: String, how: &Speech, text: &str) -> Option<Job> {
        if let Some(sound) = self.said.get(&name) {
            return Some(Job {
                sound,
                ended: true,
                ..Job::new(0, name)
            });
        }
        Some(Job::new(self.tell(how, text)?, name))
    }

    /// The menu is open, and what was said of it was kept: the program is started
    /// all the same, so that the answer to a pick does not wait for that.
    pub fn warm(&mut self, how: &Speech) {
        if !self.makes() {
            // no words: nothing is made, and it is no longer idle
            self.tell(how, "");
        }
    }

    /// Whether the program has a line to make.
    fn makes(&self) -> bool {
        let mut jobs = self.job.iter().chain(&self.next);
        jobs.any(|j| !j.ended)
    }

    /// The program let go, if it has had nothing to do for long, or the other
    /// side's waits for it.
    fn rest(&mut self, now: Instant) {
        if self.program.is_some()
            && !self.makes()
            && (now.duration_since(self.used) >= REST || self.parts.join(WANT).exists())
        {
            self.program = None;
        }
    }

    /// The program told to make `text`, and started for it if need be: its number
    /// for it.
    fn tell(&mut self, how: &Speech, text: &str) -> Option<i64> {
        if self.program.is_none() {
            match Program::start(self.start?, &self.parts, listen) {
                Ok(p) => self.program = Some(p),
                Err(e) => {
                    self.give_up(&e.to_string());
                    return None;
                }
            }
        }
        self.n += 1;
        self.used = Instant::now();
        let say = json!({"say": self.n, "voice": how.voice, "filter": how.filter, "text": text});
        if let Some(p) = &mut self.program
            && p.tell(&say).is_err()
        {
            self.program = None;
            self.failed();
            return None;
        }
        Some(self.n)
    }

    /// Line `id` was sent away on the device: no more of it.
    pub fn drop_line(&mut self, id: i64) {
        if self.job.as_ref().is_some_and(|j| j.id == id) {
            self.stop();
        } else if self.played.as_ref().is_some_and(|(j, _)| j.id == id) {
            self.hush();
        }
    }

    /// The device has gone silent: no more of the line on this PC either. What
    /// was made ready stays. A device that plays it itself has stopped already.
    pub fn hush(&mut self) {
        if let Some(pc) = &mut self.pc {
            pc.stop();
            self.played = None;
            if let Some(j) = self.job.take() {
                self.forget(&j);
            }
        }
    }

    /// No more of the line that is being said, nor of the one made ready.
    pub fn stop(&mut self) {
        if let Some(pc) = &mut self.pc {
            pc.stop();
        }
        self.played = None;
        for j in self.job.take().into_iter().chain(self.next.take()) {
            self.forget(&j);
        }
    }

    /// Each wake: the bodies to send now, none for a line this PC plays. `gone`
    /// is the last line that is over for the PC: one whose sound has not begun by
    /// then is not said at all, one that has is said to its end.
    pub fn step(&mut self, ms: i64, gone: i64) -> Vec<String> {
        self.hear();
        self.rest(Instant::now());
        let mut out = Vec::new();
        let Some(j) = &mut self.job else {
            let heard = |(_, t): &(Job, Instant)| Instant::now() > *t + TAIL;
            if let Some(pc) = &mut self.pc
                && self.played.as_ref().is_some_and(heard)
            {
                pc.stop();
                self.played = None;
            }
            return out;
        };
        // the device's own words have ids below 0, and are no line of the PC's
        let over = (1..=gone).contains(&j.id) || ms >= j.until;
        if j.sent == 0 && over {
            self.stop();
            return out;
        }
        let waits = j.sound.len() - j.at;
        if waits > 0 {
            let took = j.asked.elapsed();
            if j.sent == 0 && took >= LAG {
                let took = took.as_secs_f64();
                let who = self.who;
                selflog::line(&format!("{who}: line {} spoke after {took:.1} s", j.id));
            }
            let mut go = j.room(Instant::now()).min(waits).min(BURST * PIECE);
            // whole pieces, but for a sentence's last
            if go < waits {
                go -= go % PIECE;
            }
            let now = &j.sound[j.at..j.at + go];
            match &mut self.pc {
                Some(pc) if go > 0 => pc.play(now),
                Some(_) => {}
                None => out.extend(now.chunks(PIECE).map(|p| sound_body(j.id, p))),
            }
            (j.at, j.sent) = (j.at + go, j.sent + go);
        }
        if j.at == j.sound.len()
            && j.ended
            && let Some(j) = self.job.take()
            && let Some(began) = j.began.filter(|_| j.sent > 0)
        {
            if self.pc.is_none() {
                out.push(sound_end_body(j.id));
            }
            if j.dry >= LAG {
                let dry = j.dry.as_secs_f64();
                let who = self.who;
                selflog::line(&format!("{who}: line {} waited {dry:.1} s within", j.id));
            }
            let long = Duration::from_secs_f64(j.sent as f64 / PER_SECOND as f64);
            self.played = Some((j, began + long + LATE));
        }
        out
    }

    /// What the program has said since.
    fn hear(&mut self) {
        while let Some(p) = &self.program {
            let mut jobs = self.job.iter_mut().chain(&mut self.next);
            match p.from.try_recv() {
                Ok(Out::Sound(n, sound)) => {
                    self.fails = 0;
                    if let Some(j) = jobs.find(|j| j.n == n) {
                        j.sound.extend(sound);
                    }
                }
                Ok(Out::End(n, why)) => {
                    if let Some(j) = jobs.find(|j| j.n == n) {
                        j.ended = true;
                        if why.is_none() {
                            self.said.keep(&j.name, &j.sound);
                        }
                    }
                    if let Some(why) = why {
                        selflog::line(&format!("{}: a line is not said: {why}", self.who));
                        // tried again when it is asked for
                        self.next.take_if(|j| j.n == n);
                    }
                }
                Ok(Out::Broken(why)) => self.give_up(&why),
                Err(TryRecvError::Empty) => return,
                Err(TryRecvError::Disconnected) => {
                    self.program = None;
                    // half of a line made ahead is no use when it is asked for
                    let mut cut = self.next.take_if(|j| !j.ended).is_some();
                    if let Some(j) = &mut self.job {
                        cut |= !j.ended;
                        j.ended = true;
                    }
                    if cut {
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
            selflog::line(&format!("{}: the speech program ended by itself", self.who));
        }
    }

    fn give_up(&mut self, why: &str) {
        let who = self.who;
        selflog::line(&format!("{who}: no speech until the next start: {why}"));
        self.broken = true;
        self.program = None;
        for j in self.job.iter_mut().chain(&mut self.next) {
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
    for f in [RUNTIME, MODEL, "voice-am_echo.bin"] {
        std::fs::write(dir.join(f), b"").expect("a part");
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::device::pcsound::Output;
    use crate::device::pcsound::fake::FakePc;
    use crate::device::testkit;

    const FAR: i64 = i64::MAX;

    fn how(voice: &str) -> Speech {
        Speech {
            voice: voice.into(),
            filter: "metal".into(),
        }
    }

    /// The names here are the program's.
    #[test]
    fn the_parts_are_named_as_the_program_names_them() {
        let get = include_str!("../../../speech/src/get.rs");
        for name in [RUNTIME, MODEL] {
            assert!(get.contains(&format!("\"{name}\"")), "{name}");
        }
        let turn = include_str!("../../../speech/src/turn.rs");
        assert!(turn.contains(&format!("WANT: &str = \"{WANT}\"")));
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
            sent: PER_SECOND,
            began: Some(now - Duration::from_secs(9)),
            ..Job::new(1, String::new())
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

    /// The menu's next box is made while the one before it is said, and is there at
    /// once when it is asked for.
    #[test]
    fn the_next_line_is_made_ahead() {
        let mut s = speaker("speaker-ahead");
        // after the user's own words: nothing is being said
        s.ready(&how("am_echo"), "Hi.");
        assert!(s.step(0, 0).is_empty() && !s.says(1), "not asked for yet");
        s.ask(1, FAR, &how("am_echo"), "Hi.");
        assert!(s.job.is_some() && s.next.is_none());
        s.ready(&how("am_echo"), "slow. Hi.");
        assert!(s.says(1) && !s.says(2));
        let all = steps(&mut s, 0, 0, over);
        assert!(all.iter().all(|v| v["id"] == 1));
        assert!(s.job.is_none() && s.says(1), "all sent, not all played");
        let until = Instant::now() + Duration::from_secs(5);
        while s.next.as_ref().is_some_and(|n| !n.ended) {
            assert!(Instant::now() < until, "not made in 5 s");
            assert!(s.step(0, 0).is_empty());
            std::thread::sleep(Duration::from_millis(10));
        }
        assert!(!s.says(1), "played by now");
        s.ask(2, FAR, &how("am_echo"), "slow. Hi.");
        let now = step(&mut s, 0, 0);
        assert!(!now.is_empty() && now.iter().all(|v| v["id"] == 2));
        // another asked for in its place
        s.ready(&how("am_echo"), "slow. Ho.");
        s.ask(4, FAR, &how("am_echo"), "Hi.");
        assert!(s.next.is_none());
        assert!(steps(&mut s, 0, 0, over).iter().all(|v| v["id"] == 4));
        // the device's own words: no line of the PC's ends them
        s.ask(-2, FAR, &how("am_echo"), "Hi.");
        assert!(steps(&mut s, 0, 9, over).iter().all(|v| v["id"] == -2));
    }

    /// A line said once is said again with no program, by a link that starts
    /// anew as well; one cut short or broken off is not kept.
    #[test]
    fn a_line_is_made_once() {
        fn none(_: &Path) -> io::Result<Pipes> {
            Err(io::ErrorKind::NotFound.into())
        }
        let mut s = speaker("speaker-once");
        s.ask(1, FAR, &how("am_echo"), "Hi. Hi.");
        let once = bytes(&steps(&mut s, 0, 0, over));
        s.ask(2, FAR, &how("am_echo"), "Ho. slow.");
        steps(&mut s, 0, 0, |all| !all.is_empty());
        s.drop_line(2);
        s.ask(3, FAR, &how("am_echo"), "Hm. die.");
        steps(&mut s, 0, 0, over);

        let mut s = Speaker::new(Some(none), s.parts.clone());
        s.ask(4, FAR, &how("am_echo"), "Hi. Hi.");
        let now = step(&mut s, 0, 0);
        assert!(now.iter().all(|v| v["id"] == 4));
        assert!(over(&now) && bytes(&now) == once, "all of it at once");
        assert!(s.says(4) && s.can(Some(&how("am_echo"))));
        for text in ["Ho. slow.", "Hm. die."] {
            assert!(s.said.get(&s.said.name(&how("am_echo"), text)).is_none());
        }
    }

    /// A kept line needs no program, but the menu's next one may: it is started
    /// then. Left alone it is let go, and a line after that starts another.
    #[test]
    fn the_program_is_there_before_it_is_needed_and_let_go_after() {
        let mut s = speaker("speaker-warm");
        s.ask(1, FAR, &how("am_echo"), "Hi.");
        steps(&mut s, 0, 0, over);
        s.rest(Instant::now());
        assert!(s.program.is_some(), "not idle for long");
        s.rest(Instant::now() + REST);
        assert!(s.program.is_none());

        s.ask(2, FAR, &how("am_echo"), "Hi.");
        assert!(s.program.is_none(), "kept");
        s.warm(&how("am_echo"));
        assert!(s.program.is_some() && !s.broken);
        assert!(steps(&mut s, 0, 0, over).iter().all(|v| v["id"] == 2));

        s.ask(3, FAR, &how("am_echo"), "slow. Ho.");
        let n = s.n;
        s.warm(&how("am_echo"));
        assert_eq!(s.n, n, "busy already");
        s.rest(Instant::now() + REST);
        assert_eq!(bytes(&steps(&mut s, 0, 0, over)), 6 * PER_SECOND / 4);
    }

    /// The other side's program waits for its turn: this one is let go at once,
    /// but not under a line it makes.
    #[test]
    fn the_program_is_let_go_as_another_waits() {
        let mut s = speaker("speaker-want");
        s.ask(1, FAR, &how("am_echo"), "slow. Hi.");
        std::fs::write(s.parts.join(WANT), "").unwrap();
        s.step(0, 0);
        assert!(s.program.is_some(), "it has a line to make");
        steps(&mut s, 0, 0, over);
        s.step(0, 0);
        assert!(s.program.is_none());
    }

    /// This side lets the program go before it ends by itself.
    #[test]
    fn the_program_waits_longer_than_this_side_does() {
        let serve = include_str!("../../../speech/src/serve.rs");
        let idle = serve.split("IDLE: Duration = Duration::from_secs(").nth(1);
        let idle = idle.and_then(|s| s.split(')').next()?.parse().ok());
        assert!(idle.is_some_and(|s| Duration::from_secs(s) > REST + Duration::from_secs(30)));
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

    /// Steps the speaker for `ms`, and what it sent meanwhile.
    fn run(s: &mut Speaker, ms: u64) -> Vec<Value> {
        let until = Instant::now() + Duration::from_millis(ms);
        let mut all = Vec::new();
        while Instant::now() < until {
            all.extend(step(s, 0, 0));
            std::thread::sleep(Duration::from_millis(10));
        }
        all
    }

    /// A line this PC plays: all of it, paced as for the device, which gets
    /// none of it; the output is let go after the line.
    #[test]
    fn a_line_is_played_on_the_pc_and_not_sent() {
        let pc = FakePc::new(Output::Worn);
        let mut s = speaker("speaker-pc");
        s.route(Some(pc.player()));
        s.ask(1, FAR, &how("am_echo"), "Hi. You.");
        assert!(run(&mut s, 600).is_empty());
        assert_eq!(pc.bytes(), 5 * PER_SECOND / 4);
        assert!(s.says(1) && s.busy() && pc.stops() == 0, "being heard");
        assert!(run(&mut s, 2200).is_empty());
        assert!(!s.says(1) && !s.busy());
        assert_eq!(pc.stops(), 1);
    }

    /// Put away while the last of it is heard: on the PC that is cut off. A hush
    /// leaves what was made for the next box.
    #[test]
    fn a_line_on_the_pc_is_cut_off() {
        let pc = FakePc::new(Output::Worn);
        let mut s = speaker("speaker-pc-cut");
        s.route(Some(pc.player()));
        s.ask(1, FAR, &how("am_echo"), "Hi. You.");
        run(&mut s, 400);
        assert!(s.job.is_none() && s.says(1));
        s.drop_line(1);
        assert!(!s.says(1) && pc.stops() == 1);
        s.ask(2, FAR, &how("am_echo"), "Hello there, you.");
        s.ready(&how("am_echo"), "Next.");
        run(&mut s, 300);
        s.hush();
        assert!(s.job.is_none() && s.next.is_some() && pc.stops() == 2);
        // the device's own sound is its own to stop
        s.route(None);
        s.ask(3, FAR, &how("am_echo"), "Hello there, you.");
        s.hush();
        assert!(s.job.is_some());
    }

    /// Earbuds taken out, or put in, while a line is said: it goes on at the
    /// other end from about where it was, also when all of it had gone.
    #[test]
    fn a_line_goes_on_where_it_was_heard() {
        let pc = FakePc::new(Output::Worn);
        let near = |got: usize, want: usize| got.abs_diff(want) < PER_SECOND / 4;
        for (text, letters) in [("abcdef.", 6), ("abcdefghijkl.", 12)] {
            let all = letters * PER_SECOND / 4;
            let mut s = speaker("speaker-pc-moves");
            s.route(Some(pc.player()));
            s.ask(1, FAR, &how("am_echo"), text);
            while pc.bytes() == 0 {
                assert!(step(&mut s, 0, 0).is_empty());
                std::thread::sleep(Duration::from_millis(5));
            }
            assert!(run(&mut s, 500).is_empty());
            s.route(None);
            assert_eq!(pc.stops(), 1);
            let sent = bytes(&steps(&mut s, 0, 0, over));
            assert!(near(sent, all - PER_SECOND / 2), "{sent} of {all}");
            pc.0.lock().unwrap().bytes = 0;
            pc.0.lock().unwrap().stops = 0;
        }
        // the other way
        let mut s = speaker("speaker-pc-moves-back");
        s.ask(1, FAR, &how("am_echo"), "abcdef.");
        steps(&mut s, 0, 0, over);
        run(&mut s, 500);
        s.route(Some(pc.player()));
        assert!(run(&mut s, 200).is_empty());
        assert!(near(pc.bytes(), PER_SECOND), "{}", pc.bytes());
        // one that has been heard is not said again
        let mut s = speaker("speaker-pc-heard");
        s.ask(1, FAR, &how("am_echo"), "Hi.");
        steps(&mut s, 0, 0, over);
        run(&mut s, 900);
        s.route(Some(pc.player()));
        assert!(!s.busy());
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
