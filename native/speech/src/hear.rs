//! The talk with the program that has a recording to be understood
//! (README.md): a JSON line in for each thing to do, a piece of sound right
//! after the line that names it, and out, a JSON line for each sentence.

use std::collections::HashSet;
use std::io::{BufRead, Read, Write};
use std::path::Path;
use std::sync::mpsc::{RecvTimeoutError, channel};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use serde_json::{Value, json};
use tinyasr::{DEFAULT_BEAM, Models, Transcription};

use crate::get;

/// What makes words of sound.
pub trait Listener {
    fn listen(&self) -> Box<dyn Hearing + '_>;
}

/// One recording being heard.
pub trait Hearing {
    /// The next piece of it, 16,000 a second.
    fn sound(&mut self, piece: &[f32]);
    /// That was all of it.
    fn end(&mut self);
    /// The next sentence, or None until more sound has come.
    fn sentence(&mut self) -> Option<String>;
}

enum Line {
    Hear(i64),
    Sound(i64, Vec<u8>),
    End(i64),
    Drop(i64),
}

/// The next line of `input` with its sound, or None once it has closed.
fn read(input: &mut impl BufRead) -> Option<Line> {
    loop {
        let mut line = Vec::new();
        if input.read_until(b'\n', &mut line).ok()? == 0 {
            return None;
        }
        let Ok(v) = serde_json::from_slice::<Value>(&line) else {
            continue;
        };
        if let Some(id) = v["sound"].as_i64() {
            let n = v["bytes"].as_u64().unwrap_or(0);
            let mut pcm = Vec::new();
            input.take(n).read_to_end(&mut pcm).ok()?;
            return Some(Line::Sound(id, pcm));
        }
        for (k, what) in [
            ("hear", Line::Hear as fn(i64) -> Line),
            ("end", Line::End),
            ("drop", Line::Drop),
        ] {
            if let Some(id) = v[k].as_i64() {
                return Some(what(id));
            }
        }
    }
}

/// Answer `input` until it closes, or nothing has come for `idle`.
pub fn serve<L: Listener>(
    mut input: impl BufRead + Send + 'static,
    out: &mut impl Write,
    load: impl FnOnce() -> Result<L, String>,
    idle: Duration,
) -> Result<(), String> {
    let (to, lines) = channel();
    let dropped = Arc::new(Mutex::new(HashSet::new()));
    let closed = Arc::new(Mutex::new(false));
    let (drops, close) = (dropped.clone(), closed.clone());
    // read apart, so that a drop is heard while words are being made
    std::thread::spawn(move || {
        while let Some(line) = read(&mut input) {
            if let Line::Drop(id) = line {
                drops.lock().unwrap().insert(id);
            }
            let _ = to.send(line);
        }
        *close.lock().unwrap() = true;
    });

    let listener = load()?;
    let mut tell = |v: Value| {
        writeln!(out, "{v}")
            .and_then(|()| out.flush())
            .map_err(|e| e.to_string())
    };
    let over = |id: i64| json!({ "id": id, "end": true });
    let mut now: Option<(i64, Box<dyn Hearing + '_>)> = None;
    loop {
        let line = match lines.recv_timeout(idle) {
            Ok(l) => l,
            Err(RecvTimeoutError::Timeout | RecvTimeoutError::Disconnected) => return Ok(()),
        };
        // the sentences there are by now, while anybody wants them
        let mut words = |id: i64, h: &mut dyn Hearing| {
            let unwanted = || *closed.lock().unwrap() || dropped.lock().unwrap().contains(&id);
            while !unwanted() {
                let Some(s) = h.sentence() else { break };
                if !unwanted() {
                    tell(json!({ "id": id, "words": s }))?;
                }
            }
            Ok::<(), String>(())
        };
        match (line, &mut now) {
            (Line::Hear(id), _) => {
                // one is heard at a time: the newer one is what the user wants
                if let Some((old, _)) = now.replace((id, listener.listen())) {
                    tell(over(old))?;
                }
            }
            (Line::Sound(id, pcm), Some((i, h))) if *i == id => {
                let piece: Vec<f32> = pcm
                    .as_chunks()
                    .0
                    .iter()
                    .map(|b| f32::from(i16::from_le_bytes(*b)) / 32768.0)
                    .collect();
                h.sound(&piece);
                words(id, h.as_mut())?;
            }
            (Line::End(id), Some((i, h))) if *i == id => {
                h.end();
                words(id, h.as_mut())?;
                now = None;
                tell(over(id))?;
            }
            (Line::Drop(id), Some((i, _))) if *i == id => {
                now = None;
                tell(over(id))?;
            }
            // of one that is over already
            _ => {}
        }
    }
}

/// TinyASR's model for English, and the one that tells speech from silence.
pub struct Tiny(Models);

impl Tiny {
    pub fn load(dir: &Path) -> Result<Tiny, String> {
        let mut m = Models::load_file(dir.join(get::HEAR_MODEL), dir.join(get::HEAR_VAD))
            .map_err(|e| format!("The speech to text model could not be loaded: {e}."))?;
        m.set_threads(4);
        Ok(Tiny(m))
    }
}

impl Listener for Tiny {
    fn listen(&self) -> Box<dyn Hearing + '_> {
        // the recording mode, not the live one: the same words, and no work
        // thrown away on guesses nobody sees
        Box::new(Transcription::new(&self.0, "en", DEFAULT_BEAM).expect("the model has English"))
    }
}

impl Hearing for Transcription<'_> {
    fn sound(&mut self, piece: &[f32]) {
        self.push(piece);
    }
    fn end(&mut self) {
        self.finish();
    }
    fn sentence(&mut self) -> Option<String> {
        let mut s = String::new();
        for w in self.next()? {
            if !w.join && !s.is_empty() {
                s.push(' ');
            }
            s += &w.text;
        }
        Some(s)
    }
}

#[cfg(test)]
mod tests {
    use std::io::{BufReader, PipeWriter, pipe};
    use std::time::Instant;

    use super::*;

    /// Hears a sentence in every four samples, and says their first as it
    /// came; what is left over is a sentence at the end. 9 takes a while.
    struct Fake;
    #[derive(Default)]
    struct FakeHearing(Vec<f32>, bool);

    impl Listener for Fake {
        fn listen(&self) -> Box<dyn Hearing + '_> {
            Box::<FakeHearing>::default()
        }
    }

    impl Hearing for FakeHearing {
        fn sound(&mut self, piece: &[f32]) {
            self.0.extend(piece);
        }
        fn end(&mut self) {
            self.1 = true;
        }
        fn sentence(&mut self) -> Option<String> {
            let n = if self.1 { self.0.len().min(4) } else { 4 };
            if n == 0 || self.0.len() < n {
                return None;
            }
            let first = self.0.drain(..n).next()? * 32768.0;
            if first == 9.0 {
                std::thread::sleep(Duration::from_millis(400));
            }
            Some(format!("{first}"))
        }
    }

    type Program = (
        PipeWriter,
        BufReader<std::io::PipeReader>,
        std::thread::JoinHandle<Result<(), String>>,
    );

    /// The program on two pipes, as another program has it.
    fn start(idle: Duration) -> Program {
        let (hear, to) = pipe().unwrap();
        let (from, mut say) = pipe().unwrap();
        let t =
            std::thread::spawn(move || serve(BufReader::new(hear), &mut say, || Ok(Fake), idle));
        (to, BufReader::new(from), t)
    }

    const LONG: Duration = Duration::from_secs(20);

    fn line(to: &mut PipeWriter, v: Value) {
        writeln!(to, "{v}").unwrap();
    }

    fn sound(to: &mut PipeWriter, id: i64, samples: &[i16]) {
        line(to, json!({ "sound": id, "bytes": samples.len() * 2 }));
        let pcm: Vec<u8> = samples.iter().flat_map(|s| s.to_le_bytes()).collect();
        to.write_all(&pcm).unwrap();
    }

    fn next(from: &mut impl BufRead) -> Value {
        let mut line = String::new();
        from.read_line(&mut line).unwrap();
        serde_json::from_str(&line).unwrap()
    }

    #[test]
    fn words_come_sentence_by_sentence() {
        let (mut to, mut from, t) = start(LONG);
        line(&mut to, json!({"hear": -7}));
        // 10 is a line's end too: sound is counted, not read as lines
        sound(&mut to, -7, &[1, 10, 2570]);
        sound(&mut to, -7, &[0, -5, 0]);
        assert_eq!(
            next(&mut from),
            json!({"id": -7, "words": "1"}),
            "before the recording ends"
        );
        line(&mut to, json!({"end": -7}));
        assert_eq!(next(&mut from), json!({"id": -7, "words": "-5"}));
        assert_eq!(next(&mut from), json!({"id": -7, "end": true}));
        drop(to);
        t.join().unwrap().unwrap();
    }

    #[test]
    fn a_recording_with_nothing_said_has_no_words() {
        let (mut to, mut from, _t) = start(LONG);
        line(&mut to, json!({"hear": 1}));
        line(&mut to, json!({"end": 1}));
        assert_eq!(next(&mut from), json!({"id": 1, "end": true}));
    }

    #[test]
    fn a_dropped_recording_gives_no_words_and_the_next_is_heard() {
        let (mut to, mut from, _t) = start(LONG);
        line(&mut to, json!({"hear": 1}));
        sound(&mut to, 1, &[9, 0, 0, 0, 2, 0, 0, 0]);
        line(&mut to, json!({"end": 1}));
        std::thread::sleep(Duration::from_millis(100));
        line(&mut to, json!({"drop": 1}));
        line(&mut to, json!({"hear": 2}));
        sound(&mut to, 2, &[3]);
        line(&mut to, json!({"end": 2}));
        assert_eq!(
            next(&mut from),
            json!({"id": 1, "end": true}),
            "not even the sentence in the making"
        );
        assert_eq!(next(&mut from), json!({"id": 2, "words": "3"}));
        assert_eq!(next(&mut from), json!({"id": 2, "end": true}));
    }

    #[test]
    fn one_dropped_before_its_end_ends_once() {
        let (mut to, mut from, _t) = start(LONG);
        line(&mut to, json!({"hear": 1}));
        sound(&mut to, 1, &[3]);
        line(&mut to, json!({"drop": 1}));
        line(&mut to, json!({"end": 1}));
        line(&mut to, json!({"hear": 2}));
        line(&mut to, json!({"end": 2}));
        for id in 1..=2 {
            assert_eq!(next(&mut from), json!({"id": id, "end": true}));
        }
    }

    #[test]
    fn a_newer_recording_takes_the_older_ones_place() {
        let (mut to, mut from, _t) = start(LONG);
        line(&mut to, json!({"hear": 1}));
        sound(&mut to, 1, &[3]);
        line(&mut to, json!({"hear": 2}));
        // what still comes of the older one is read over
        sound(&mut to, 1, &[4, 4, 4, 4]);
        writeln!(to, "not JSON").unwrap();
        sound(&mut to, 2, &[5]);
        line(&mut to, json!({"end": 2}));
        assert_eq!(next(&mut from), json!({"id": 1, "end": true}));
        assert_eq!(next(&mut from), json!({"id": 2, "words": "5"}));
        assert_eq!(next(&mut from), json!({"id": 2, "end": true}));
    }

    #[test]
    fn it_ends_when_idle() {
        let t0 = Instant::now();
        let (_to, _from, t) = start(Duration::from_millis(200));
        t.join().unwrap().unwrap();
        assert!(t0.elapsed() >= Duration::from_millis(200));
    }

    #[test]
    fn it_ends_when_its_owner_does() {
        let (mut to, _from, t) = start(LONG);
        line(&mut to, json!({"hear": 1}));
        sound(&mut to, 1, &[9; 32]);
        std::thread::sleep(Duration::from_millis(100));
        let t0 = Instant::now();
        drop(to);
        t.join().unwrap().unwrap();
        assert!(
            t0.elapsed() < Duration::from_secs(2),
            "it does not hear the rest first"
        );
    }

    #[test]
    fn a_folder_without_the_model_is_an_error() {
        let none = Path::new(env!("CARGO_MANIFEST_DIR")).join("no such folder");
        let e = serve(&b""[..], &mut Vec::new(), move || Tiny::load(&none), LONG).unwrap_err();
        assert!(e.contains("could not be loaded"), "{e}");
    }
}
