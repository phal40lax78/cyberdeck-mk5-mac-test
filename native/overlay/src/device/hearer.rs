// The user's voice made words of (docs/desk-device-spec.md 9.5, "Listening"). The
// device sends the recording as it is made; it goes straight on to the speech
// program (native/speech, whose README has the talk with it), which is started
// at the first piece, while the user still speaks. Its words go back to the
// device. The recording is never whole here, and neither it nor its words are
// written anywhere or logged.
//
// One recording at a time: a newer one takes the older one's place. The program
// is one of its own, beside the one that says lines (speaker.rs), and as there
// it ends by itself when idle and is given up on once it cannot work.

use std::io::{self, BufRead, BufReader, Read, Write};
use std::path::{Path, PathBuf};
use std::sync::mpsc::{Sender, TryRecvError};
use std::time::{Duration, Instant};

use serde_json::{Value, json};

use super::snap;
use super::speaker::{self, Pipes, Program, Start};
use crate::selflog;

/// The most of one recording that is heard, in bytes: 60 s of 16 kHz, 16 bits,
/// one channel.
const MOST: usize = 60 * 32_000;
/// The most in one `mic`.
const PIECE: usize = 4096;
/// The most words in one `heard`, in characters: more than 60 s of speech.
const TEXT_MAX: usize = 2000;
/// A program that has not done by then, once the recording is over, will not.
const SLOW: Duration = Duration::from_secs(15);
/// Ended this often in a row under a recording, the program is given up on.
const FAILS: u32 = 2;
/// Said on the device of a recording that was lost here.
const CANNOT: &str = "This PC could not make words of it.";

/// The two models as the program names them (native/speech/src/get.rs,
/// `HEAR_MODEL` and `HEAR_VAD`).
const PARTS: [&str; 2] = ["en-ru-uk-e536ec4.tzf", "silero-vad-e536ec4.onnx"];

/// Whether everything to hear with is in the folder `parts`.
pub fn there(parts: &Path) -> bool {
    PARTS.iter().all(|name| parts.join(name).is_file())
}

/// The program beside this one, if it is there.
pub fn real() -> Option<Start> {
    speaker::real().map(|_| spawn as Start)
}

fn spawn(parts: &Path) -> io::Result<Pipes> {
    speaker::spawn_to("hear", parts)
}

enum Out {
    Words(i64, String),
    End(i64),
    /// the program cannot work
    Broken(String),
}

/// The program's answers, until it ends.
fn listen(from: Box<dyn Read + Send>, to: &Sender<Out>) {
    for line in BufReader::new(from).lines() {
        let Ok(line) = line else { return };
        let Ok(v) = serde_json::from_str::<Value>(&line) else {
            continue;
        };
        let out = match (v["id"].as_i64(), v["words"].as_str(), v["err"].as_str()) {
            (Some(id), Some(words), _) => Out::Words(id, words.into()),
            (Some(id), None, _) => Out::End(id),
            (None, _, Some(e)) => Out::Broken(e.into()),
            _ => continue,
        };
        if to.send(out).is_err() {
            return;
        }
    }
}

/// The recording that is being heard.
struct Job {
    /// the device's number for it, and the program's
    id: i64,
    n: i64,
    bytes: usize,
    text: String,
    /// when it was over, its words still to come
    ended: Option<Instant>,
}

pub struct Hearer {
    start: Option<Start>,
    /// the program's parts, `data/speech`
    parts: PathBuf,
    program: Option<Program<Out>>,
    /// the last number given to the program
    n: i64,
    fails: u32,
    broken: bool,
    job: Option<Job>,
    /// the last recording done with: what still comes of it is let go by
    over: Option<i64>,
    /// bodies for the next [Hearer::step]
    out: Vec<String>,
}

impl Hearer {
    pub fn new(start: Option<Start>, parts: PathBuf) -> Hearer {
        Hearer {
            start,
            parts,
            program: None,
            n: 0,
            fails: 0,
            broken: false,
            job: None,
            over: None,
            out: Vec::new(),
        }
    }

    /// Whether a recording can be heard: the program and its parts are there.
    pub fn can(&self) -> bool {
        self.start.is_some() && !self.broken && there(&self.parts)
    }

    /// A piece of recording `id`, the first one of it included.
    pub fn mic(&mut self, id: i64, pcm: &[u8]) {
        let whole = !pcm.is_empty() && pcm.len() <= PIECE && pcm.len().is_multiple_of(2);
        if self.over == Some(id) || !whole {
            return;
        }
        if self.job.as_ref().is_none_or(|j| j.id != id) {
            self.begin(id);
        }
        let Some(j) = self.job.as_mut().filter(|j| j.ended.is_none()) else {
            return;
        };
        let pcm = &pcm[..pcm.len().min(MOST - j.bytes)];
        j.bytes += pcm.len();
        let (n, full) = (j.n, j.bytes == MOST);
        self.tell(&json!({"sound": n, "bytes": pcm.len()}), pcm);
        if full {
            self.mic_end(id, false);
        }
    }

    /// The device's recording `id` is over, or called off: then nobody wants its
    /// words.
    pub fn mic_end(&mut self, id: i64, dropped: bool) {
        match self.job.as_mut().filter(|j| j.id == id) {
            Some(_) if dropped => self.forget(),
            Some(j) => {
                if j.ended.is_none() {
                    j.ended = Some(Instant::now());
                    let n = j.n;
                    self.tell(&json!({"end": n}), &[]);
                }
            }
            // over before a piece of it came: the device waits for a word
            None if self.over != Some(id) && !dropped => self.done(id, "", None),
            None => {}
        }
    }

    /// The session is over: nothing of it goes on, and the next one counts its
    /// recordings anew.
    pub fn stop(&mut self) {
        self.forget();
        self.over = None;
        self.out.clear();
    }

    /// Each wake: the bodies to send now.
    pub fn step(&mut self) -> Vec<String> {
        self.listen();
        let late = |j: &Job| j.ended.is_some_and(|t| t.elapsed() > SLOW);
        if self.job.as_ref().is_some_and(late) {
            self.failed("the speech program took too long over a recording");
        }
        std::mem::take(&mut self.out)
    }

    fn begin(&mut self, id: i64) {
        self.forget();
        self.listen(); // one that ended by itself meanwhile is let go here
        if self.program.is_none() {
            let started = match self.start.filter(|_| !self.broken) {
                Some(s) => Program::start(s, &self.parts, listen),
                None => Err(io::ErrorKind::NotFound.into()),
            };
            match started {
                Ok(p) => self.program = Some(p),
                Err(e) => {
                    self.give_up(&e.to_string());
                    return self.done(id, "", Some(CANNOT));
                }
            }
        }
        self.n += 1;
        self.job = Some(Job {
            id,
            n: self.n,
            bytes: 0,
            text: String::new(),
            ended: None,
        });
        self.tell(&json!({"hear": self.n}), &[]);
    }

    /// A line to the program, and the sound that belongs to it.
    fn tell(&mut self, v: &Value, pcm: &[u8]) {
        let Some(p) = &mut self.program else { return };
        let told = writeln!(p.to, "{v}")
            .and_then(|()| p.to.write_all(pcm))
            .and_then(|()| p.to.flush());
        if told.is_err() {
            // it may have said why
            self.listen();
            if self.program.is_some() {
                self.failed("the speech program ended by itself");
            }
        }
    }

    /// The recording under way is let go, with no word of it.
    fn forget(&mut self) {
        if let Some(j) = self.job.take() {
            self.over = Some(j.id);
            self.tell(&json!({"drop": j.n}), &[]);
        }
    }

    fn done(&mut self, id: i64, text: &str, why: Option<&str>) {
        self.out.push(heard_body(id, text, true, why));
        self.over = Some(id);
    }

    /// What the program has said since.
    fn listen(&mut self) {
        while let Some(p) = &self.program {
            match p.from.try_recv() {
                Ok(Out::Words(n, words)) => {
                    if let Some(j) = self.job.as_mut().filter(|j| j.n == n) {
                        if !j.text.is_empty() {
                            j.text.push(' ');
                        }
                        j.text += words.trim();
                        self.out.push(heard_body(j.id, &j.text, false, None));
                    }
                }
                Ok(Out::End(n)) => {
                    self.fails = 0;
                    if let Some(j) = self.job.take_if(|j| j.n == n) {
                        self.done(j.id, &j.text, None);
                    }
                }
                Ok(Out::Broken(why)) => self.give_up(&why),
                Err(TryRecvError::Empty) => return,
                Err(TryRecvError::Disconnected) if self.job.is_some() => {
                    self.failed("the speech program ended by itself");
                }
                Err(TryRecvError::Disconnected) => self.program = None,
            }
        }
    }

    /// The program is no use any more, and what it was hearing is lost.
    fn failed(&mut self, why: &str) {
        self.fails += 1;
        if self.fails >= FAILS {
            return self.give_up(why);
        }
        selflog::line(&format!("device: {why}"));
        self.lost();
    }

    fn give_up(&mut self, why: &str) {
        selflog::line(&format!("device: no listening until the next start: {why}"));
        self.broken = true;
        self.lost();
    }

    fn lost(&mut self) {
        self.program = None;
        if let Some(j) = self.job.take() {
            self.done(j.id, &j.text, Some(CANNOT));
        }
    }
}

/// `text` is all of it so far.
fn heard_body(id: i64, text: &str, end: bool, why: Option<&str>) -> String {
    let mut v = json!({"t": "heard", "id": id, "text": snap::cut(text, TEXT_MAX), "end": end});
    if let Some(why) = why {
        v["why"] = why.into();
    }
    v.to_string()
}

/// The program's stand-in, for the tests here and the link's. Each piece of
/// sound does something by its first byte: 1 is the sentence "One.", 2 ends the
/// program, 3 is one that cannot work, 4 takes a while, 6 longer than a busy PC
/// takes to end a session, and with a 5 in it the recording ends with its number
/// of bytes. Others are silence. Like the program it reads on a thread of its
/// own, so sound never waits in the pipe for what it is at.
#[cfg(test)]
pub fn stand_in(_: &Path) -> io::Result<Pipes> {
    let (hear, to) = io::pipe()?;
    let (from, mut say) = io::pipe()?;
    let (pass, lines) = std::sync::mpsc::channel::<(Value, Vec<u8>)>();
    std::thread::spawn(move || -> io::Result<()> {
        let mut hear = BufReader::new(hear);
        loop {
            let mut line = String::new();
            if hear.read_line(&mut line)? == 0 {
                return Ok(());
            }
            let v: Value = serde_json::from_str(&line)?;
            let mut pcm = vec![0; v["bytes"].as_u64().unwrap_or(0) as usize];
            hear.read_exact(&mut pcm)?;
            if pass.send((v, pcm)).is_err() {
                return Ok(());
            }
        }
    });
    std::thread::spawn(move || -> io::Result<()> {
        let (mut now, mut bytes, mut count) = (0, 0, false);
        for (v, pcm) in lines {
            if let Some(n) = v["hear"].as_i64() {
                (now, bytes, count) = (n, 0, false);
            } else if let Some(n) = v["sound"].as_i64() {
                bytes += pcm.len();
                match pcm[0] {
                    1 => writeln!(say, "{}", json!({"id": n, "words": "One."}))?,
                    2 => return Ok(()),
                    3 => return writeln!(say, "{}", json!({"err": "No model."})),
                    4 => std::thread::sleep(Duration::from_millis(700)),
                    5 => count = true,
                    6 => std::thread::sleep(Duration::from_secs(10)),
                    _ => {}
                }
            } else if let Some(n) = v["end"].as_i64().or(v["drop"].as_i64())
                && n == now
            {
                if count && v["end"].is_i64() {
                    writeln!(say, "{}", json!({"id": n, "words": format!("{bytes}.")}))?;
                }
                writeln!(say, "{}", json!({"id": n, "end": true}))?;
                now = 0;
            }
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
    for f in PARTS {
        std::fs::write(dir.join(f), b"").expect("a part");
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::device::testkit;

    /// The names here are the program's.
    #[test]
    fn the_parts_are_named_as_the_program_names_them() {
        let get = include_str!("../../../speech/src/get.rs");
        for name in PARTS {
            assert!(get.contains(&format!("\"{name}\"")), "{name}");
        }
    }

    fn hearer(test: &str) -> Hearer {
        let data = testkit::data_dir(test);
        stand_in_parts(&data);
        Hearer::new(Some(stand_in), data.join("speech"))
    }

    /// A piece whose first byte is `kind`.
    fn piece(kind: u8) -> [u8; PIECE] {
        let mut p = [0; PIECE];
        p[0] = kind;
        p
    }

    /// Steps until `ok` of all that came so far, 5 s at most.
    fn steps(h: &mut Hearer, ok: impl Fn(&[Value]) -> bool) -> Vec<Value> {
        let until = Instant::now() + Duration::from_secs(5);
        let mut all: Vec<Value> = Vec::new();
        while !ok(&all) {
            assert!(Instant::now() < until, "not in 5 s: {all:?}");
            all.extend(h.step().iter().map(|b| serde_json::from_str(b).unwrap()));
            std::thread::sleep(Duration::from_millis(5));
        }
        all
    }

    fn over(all: &[Value]) -> bool {
        all.last().is_some_and(|v| v["end"] == true)
    }

    #[test]
    fn it_can_only_with_the_program_and_its_parts() {
        let mut h = hearer("hearer-can");
        assert!(h.can());
        h.start = None;
        assert!(!h.can(), "no program");
        assert!(!Hearer::new(Some(stand_in), "nowhere".into()).can());
    }

    #[test]
    fn words_come_back_as_they_are_made() {
        let mut h = hearer("hearer-words");
        h.mic(7, &piece(1));
        let first = steps(&mut h, |all| !all.is_empty());
        let one = json!({"t": "heard", "id": 7, "text": "One.", "end": false});
        assert_eq!(first, [one], "before the end");
        h.mic(7, &piece(5)[..100]);
        h.mic_end(7, false);
        let end = steps(&mut h, over);
        assert_eq!(end.last().unwrap()["text"], "One. 4196.");
        // a piece and an end that come late, and ones that are no sound
        h.mic(7, &piece(1));
        h.mic_end(7, false);
        h.mic(8, &[]);
        h.mic(8, &[1, 0, 1]);
        h.mic(8, &[1; PIECE + 2]);
        assert!(h.job.is_none() && h.out.is_empty());
        // ended before any of it came
        h.mic_end(8, false);
        assert_eq!(h.step(), [heard_body(8, "", true, None)]);
    }

    #[test]
    fn a_newer_recording_and_one_called_off_leave_no_words_behind() {
        let mut h = hearer("hearer-newer");
        h.mic(1, &piece(4));
        h.mic(1, &piece(1));
        h.mic(2, &piece(5));
        h.mic_end(2, false);
        let all = steps(&mut h, over);
        assert_eq!(all.len(), 2, "{all:?}");
        assert!(all.iter().all(|v| v["id"] == 2 && v["text"] == "4096."));

        h.mic(3, &piece(1));
        h.mic_end(3, true);
        h.mic(3, &piece(1));
        h.mic(4, &piece(5));
        h.mic_end(4, false);
        assert!(steps(&mut h, over).iter().all(|v| v["id"] == 4));
        // a new session counts from the start again
        h.mic(5, &piece(1));
        h.stop();
        assert!(h.step().is_empty());
        h.mic(5, &piece(5));
        h.mic_end(5, false);
        assert_eq!(steps(&mut h, over)[0]["text"], "4096.");
    }

    #[test]
    fn a_minute_is_all_of_it() {
        let mut h = hearer("hearer-minute");
        h.mic(1, &piece(5));
        for _ in 0..MOST / PIECE + 8 {
            h.mic(1, &piece(0));
        }
        // no `mic-end`: the minute ends it
        let all = steps(&mut h, over);
        assert_eq!(all.last().unwrap()["text"], format!("{MOST}."));
        h.mic_end(1, false);
        assert!(h.step().is_empty());
    }

    #[test]
    fn a_program_that_ends_is_started_again_and_given_up_on_in_time() {
        /// One piece that ends the program: the device is told.
        fn ends(h: &mut Hearer, id: i64, kind: u8) {
            h.mic(id, &piece(kind));
            let all = steps(h, over);
            let want = json!({"t": "heard", "id": id, "text": "", "end": true, "why": CANNOT});
            assert_eq!(all, [want]);
        }
        let mut h = hearer("hearer-ends");
        ends(&mut h, 1, 2);
        assert!(h.can(), "once is chance");
        h.mic(2, &piece(1));
        h.mic_end(2, false);
        steps(&mut h, over);
        ends(&mut h, 3, 2);
        assert!(h.can(), "it had heard one since");
        ends(&mut h, 4, 2);
        assert!(!h.can());

        let mut h = hearer("hearer-sick");
        ends(&mut h, 1, 3);
        assert!(!h.can(), "it said it cannot work");
    }

    #[test]
    #[ignore = "needs chatq-speech beside this test's exe, its parts and a .wav (16 kHz, 16 bits, one channel): CHATQ_HEAR_PARTS, CHATQ_HEAR_WAV"]
    fn the_real_program_hears_a_recording() {
        let var = |k: &str| PathBuf::from(std::env::var_os(k).expect(k));
        let mut h = Hearer::new(real(), var("CHATQ_HEAR_PARTS"));
        assert!(h.can());
        let wav = std::fs::read(var("CHATQ_HEAR_WAV")).unwrap();
        for id in 1..=2 {
            for p in wav[44..].chunks(PIECE) {
                h.mic(id, p);
            }
            let t0 = Instant::now();
            h.mic_end(id, false);
            let all = steps(&mut h, over);
            println!("{:?}: {}", t0.elapsed(), all.last().unwrap()["text"]);
            assert_ne!(all.last().unwrap()["text"], "");
        }
    }

    /// The bodies the firmware reads, and the ones it writes.
    #[test]
    fn the_bodies_are_the_vectors() {
        let path = concat!(env!("CARGO_MANIFEST_DIR"), "/../vectors/device-talk.json");
        let v: Value = serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap();
        let body = |c: &Value| serde_json::from_str::<Value>(c["body"].as_str().unwrap()).unwrap();
        for c in v["heard"].as_array().unwrap() {
            let (id, text) = (c["id"].as_i64().unwrap(), c["text"].as_str().unwrap());
            let made = heard_body(id, text, c["end"] == true, c["why"].as_str());
            assert_eq!(c["body"], made);
        }
        for c in v["mic"].as_array().unwrap() {
            let b = body(c);
            assert_eq!((&b["t"], &b["id"]), (&json!("mic"), &c["id"]));
            let pcm = chatq_core::wire::b64url_decode(b["pcm"].as_str().unwrap()).unwrap();
            let want = c["pcm"].as_array().unwrap().iter();
            let want: Vec<u8> = want
                .flat_map(|n| (n.as_i64().unwrap() as i16).to_le_bytes())
                .collect();
            assert_eq!(pcm, want);
        }
        for c in v["micEnd"].as_array().unwrap() {
            let b = body(c);
            assert_eq!((&b["t"], &b["id"]), (&json!("mic-end"), &c["id"]));
            assert_eq!(b["drop"] == true, c["drop"] == true);
        }
    }
}
