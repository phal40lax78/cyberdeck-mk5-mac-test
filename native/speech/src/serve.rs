//! The talk with the program that wants speech (README.md): a JSON line in
//! for each thing to say, and out, for each part of it, a JSON line and the
//! part's sound right after it.

use std::collections::HashSet;
use std::io::{BufRead, Write};
use std::sync::mpsc::{RecvTimeoutError, channel};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use serde_json::{Value, json};

use crate::filter::{self, Loud};
use crate::text;

/// With nothing to say for this long the program ends, and its 300 MB of
/// memory with it. Starting again takes about 3 s.
pub const IDLE: Duration = Duration::from_secs(300);

/// What makes the sound of one part of a line ([text::parts]), at [filter::FROM].
pub trait Speaker {
    fn has(&self, voice: &str) -> bool;
    fn speak(&mut self, sentence: &str, voice: &str) -> Result<Vec<f32>, String>;
}

struct Say {
    id: i64,
    voice: String,
    filter: String,
    text: String,
}

/// Answer `input` until it closes, or nothing has come for `idle`.
pub fn serve<S: Speaker>(
    input: impl BufRead + Send + 'static,
    out: &mut impl Write,
    load: impl FnOnce(&dyn Fn() -> bool) -> Result<S, String>,
    idle: Duration,
) -> Result<(), String> {
    let (to, says) = channel();
    let dropped = Arc::new(Mutex::new(HashSet::new()));
    let closed = Arc::new(Mutex::new(false));
    let (drops, close) = (dropped.clone(), closed.clone());
    // read apart, so that a drop is heard while a sentence is being made
    std::thread::spawn(move || {
        for line in input.lines().map_while(Result::ok) {
            let Ok(v) = serde_json::from_str::<Value>(&line) else {
                continue;
            };
            if let Some(id) = v["drop"].as_i64() {
                drops.lock().unwrap().insert(id);
            } else if let Some(id) = v["say"].as_i64() {
                let word = |k: &str| v[k].as_str().unwrap_or_default().to_string();
                let _ = to.send(Say {
                    id,
                    voice: word("voice"),
                    filter: word("filter"),
                    text: word("text"),
                });
            }
        }
        *close.lock().unwrap() = true;
    });

    // it may have to wait its turn, and is told when nobody waits for it
    let mut speaker = load(&|| *closed.lock().unwrap())?;
    loop {
        let say = match says.recv_timeout(idle) {
            Ok(s) => s,
            Err(RecvTimeoutError::Timeout | RecvTimeoutError::Disconnected) => return Ok(()),
        };
        let mut tell = |v: Value, sound: &[u8]| {
            writeln!(out, "{v}")
                .and_then(|()| out.write_all(sound))
                .and_then(|()| out.flush())
                .map_err(|e| e.to_string())
        };
        let id = say.id;
        if !speaker.has(&say.voice) || !filter::known(&say.filter) {
            tell(
                json!({ "id": id, "err": "There is no such voice or filter." }),
                &[],
            )?;
            continue;
        }
        let mut wrong = None;
        let parts = text::parts(&say.text);
        let loud = louds(&parts);
        for (i, s) in parts.iter().enumerate() {
            if *closed.lock().unwrap() {
                return Ok(());
            }
            if dropped.lock().unwrap().contains(&id) {
                break;
            }
            match speaker.speak(s, &say.voice) {
                Ok(x) => {
                    let mut sound = filter::finish(filter::trim(x), &say.filter, loud[i]);
                    if i + 1 < parts.len() {
                        sound.extend(filter::pause(s));
                    }
                    let pcm: Vec<u8> = sound.iter().flat_map(|v| v.to_le_bytes()).collect();
                    // dropped while it was being made: nobody wants it now
                    if !pcm.is_empty() && !dropped.lock().unwrap().contains(&id) {
                        tell(json!({ "id": id, "bytes": pcm.len() }), &pcm)?;
                    }
                }
                Err(e) => {
                    wrong = Some(e);
                    break;
                }
            }
        }
        dropped.lock().unwrap().remove(&id);
        match wrong {
            Some(e) => tell(json!({ "id": id, "err": e }), &[])?,
            None => tell(json!({ "id": id, "end": true }), &[])?,
        }
    }
}

/// How each of a line's `parts` is said. "Increasing volume by 33%." is said as
/// any other and holds for what comes after it; where nothing does, it gets
/// louder itself.
fn louds(parts: &[String]) -> Vec<Loud> {
    let mut now = Loud::Even;
    let one = |(i, s): (usize, &String)| {
        let up = text::louder(s);
        let loud = match up {
            _ if text::cries(s) => Loud::Scream,
            Some(gain) if i + 1 == parts.len() => Loud::Climb(gain),
            _ => now,
        };
        now = up.map_or(now, Loud::Up);
        loud
    };
    parts.iter().enumerate().map(one).collect()
}

#[cfg(test)]
mod tests {
    use std::io::{BufReader, PipeWriter, Read, pipe};
    use std::time::Instant;

    use super::*;

    #[test]
    fn a_line_gets_louder_where_it_says_so() {
        let of = |s: &str| louds(&text::parts(s));
        let (even, up, top) = (Loud::Even, Loud::Up(2.5), Loud::Up(6.));
        assert_eq!(
            of("Hi. Increasing volume by 33%. Ho. Ha."),
            [even, even, up, up]
        );
        assert_eq!(
            of("Hi. Increasing volume by 33%."),
            [even, Loud::Climb(2.5)]
        );
        assert_eq!(
            of("Increasing volume by 300%. Noooooo! Again!"),
            [even, Loud::Scream, top]
        );
        assert_eq!(of("NOOOOO!"), [Loud::Scream]);
    }

    /// Says each part as a tenth of a second of sound; "slow" takes a
    /// while, "bad" fails.
    struct Fake;

    impl Speaker for Fake {
        fn has(&self, voice: &str) -> bool {
            voice == "v"
        }
        fn speak(&mut self, s: &str, _: &str) -> Result<Vec<f32>, String> {
            if s.contains("slow") {
                std::thread::sleep(Duration::from_millis(400));
            }
            if s.contains("bad") {
                return Err("It broke.".into());
            }
            Ok(vec![0.5; filter::FROM / 10])
        }
    }

    /// The program on two pipes, as another program has it.
    fn start(
        idle: Duration,
    ) -> (
        PipeWriter,
        BufReader<impl Read>,
        std::thread::JoinHandle<Result<(), String>>,
    ) {
        let (hear, to) = pipe().unwrap();
        let (from, mut say) = pipe().unwrap();
        let t =
            std::thread::spawn(move || serve(BufReader::new(hear), &mut say, |_| Ok(Fake), idle));
        (to, BufReader::new(from), t)
    }

    const LONG: Duration = Duration::from_secs(20);

    /// The next answer, its sound read off.
    fn next(from: &mut impl BufRead) -> Value {
        let mut line = String::new();
        from.read_line(&mut line).unwrap();
        let v: Value = serde_json::from_str(&line).unwrap();
        let mut sound = vec![0; v["bytes"].as_u64().unwrap_or(0) as usize];
        from.read_exact(&mut sound).unwrap();
        v
    }

    #[test]
    fn a_line_comes_part_by_part() {
        let (mut to, mut from, t) = start(LONG);
        // a number below 0 is one like any other: the device's own words have them
        writeln!(to, r#"{{"say":-7,"voice":"v","text":"One. Two."}}"#).unwrap();
        // a pause after each but the last
        for n in [
            filter::TO / 10 + filter::pause("One.").len(),
            filter::TO / 10,
        ] {
            assert_eq!(next(&mut from), json!({"id": -7, "bytes": n * 2}));
        }
        assert_eq!(next(&mut from), json!({"id": -7, "end": true}));
        drop(to);
        t.join().unwrap().unwrap();
    }

    #[test]
    fn a_dropped_line_ends_and_the_next_is_said() {
        let (mut to, mut from, _t) = start(LONG);
        writeln!(
            to,
            r#"{{"say":1,"voice":"v","text":"slow one. Two. Three."}}"#
        )
        .unwrap();
        writeln!(
            to,
            r#"{{"say":2,"voice":"v","filter":"metal","text":"Next."}}"#
        )
        .unwrap();
        std::thread::sleep(Duration::from_millis(100));
        writeln!(to, r#"{{"drop":1}}"#).unwrap();
        assert_eq!(
            next(&mut from),
            json!({"id": 1, "end": true}),
            "not even the sentence in the making"
        );
        assert_eq!(next(&mut from)["id"], 2);
    }

    #[test]
    fn what_goes_wrong_is_told_and_the_next_is_said() {
        let (mut to, mut from, _t) = start(LONG);
        for say in [
            r#"{"say":1,"voice":"x","text":"Hello."}"#,
            r#"{"say":2,"voice":"v","filter":"x","text":"Hello."}"#,
            r#"{"say":3,"voice":"v","text":"bad"}"#,
            "not JSON",
            r#"{"say":4,"voice":"v","text":""}"#,
        ] {
            writeln!(to, "{say}").unwrap();
        }
        for id in 1..=3 {
            let v = next(&mut from);
            assert!(v["id"] == id && v["err"].is_string(), "{v}");
        }
        assert_eq!(next(&mut from), json!({"id": 4, "end": true}));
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
        let (mut to, mut from, t) = start(LONG);
        // a pipe holds less than a sentence
        std::thread::spawn(move || from.read_to_end(&mut Vec::new()));
        writeln!(
            to,
            r#"{{"say":1,"voice":"v","text":"slow. slow. slow. slow. slow. slow. slow. slow."}}"#
        )
        .unwrap();
        std::thread::sleep(Duration::from_millis(100));
        let t0 = Instant::now();
        drop(to);
        t.join().unwrap().unwrap();
        assert!(
            t0.elapsed() < Duration::from_secs(2),
            "it does not finish the line first"
        );
    }

    #[test]
    fn a_model_that_does_not_load_is_an_error() {
        let e = serve(
            &b""[..],
            &mut Vec::new(),
            |_| Err::<Fake, _>("No model.".into()),
            LONG,
        )
        .unwrap_err();
        assert_eq!(e, "No model.");
    }
}
