//! Kokoro, run by ONNX Runtime on the processor.

use std::collections::HashMap;
use std::path::{Path, PathBuf};

use loqui_g2p::{Dialect, G2p, OovFallback};
use ort::session::Session;
use ort::session::builder::GraphOptimizationLevel;
use ort::value::Tensor;

use crate::serve::Speaker;
use crate::{filter, get, text};

/// Faster than the model's own pace: at 1.1 it was slow by ear.
const SPEED: f32 = 1.2;

/// The numbers a voice is, for one length of sentence.
const STYLE: usize = 256;

pub struct Kokoro {
    dir: PathBuf,
    sounds: G2p,
    session: Session,
    voices: HashMap<String, Vec<f32>>,
}

impl Kokoro {
    pub fn load(dir: &Path) -> Result<Self, String> {
        let runtime = dir.join(get::RUNTIME);
        let model = dir.join(get::MODEL);
        if !runtime.exists() || !model.exists() {
            return Err("Speech is not downloaded.".into());
        }
        // the converter takes half a second to start and the model two
        let sounds = std::thread::spawn(|| G2p::new(Dialect::American, OovFallback::Neural));
        let session = session(&runtime, &model).map_err(|e| {
            // Microsoft builds it on the C++ runtime most PCs have, not all
            let hint = if cfg!(windows) {
                " It needs the Microsoft Visual C++ Redistributable."
            } else {
                ""
            };
            format!("The speech model did not load: {e}.{hint}")
        })?;
        let sounds = sounds
            .join()
            .map_err(|_| "it stopped".to_string())
            .and_then(|r| r.map_err(|e| e.to_string()))
            .map_err(|e| format!("Text to sounds did not start: {e}."))?;
        Ok(Kokoro {
            dir: dir.into(),
            sounds,
            session,
            voices: HashMap::new(),
        })
    }
}

fn session(runtime: &Path, model: &Path) -> Result<Session, String> {
    let runtime = std::path::absolute(runtime).map_err(|e| e.to_string())?;
    let env = ort::init_from(runtime)
        .map_err(|e| e.to_string())?
        .build()
        .map_err(|e| e.to_string())?;
    let threads = std::thread::available_parallelism()
        .map_or(1, |n| n.get() / 2)
        .clamp(1, 4);
    Session::builder(&env)
        .map_err(|e| e.to_string())?
        // Not All: ONNX Runtime 1.32 crashes loading this model with it
        // (2026-12-31)
        .with_optimization_level(GraphOptimizationLevel::Level2)
        .map_err(|e| e.to_string())?
        .with_intra_threads(threads)
        .map_err(|e| e.to_string())?
        .commit_from_file(model)
        .map_err(|e| e.to_string())
}

impl Speaker for Kokoro {
    fn has(&self, voice: &str) -> bool {
        // the name becomes a file's: letters and _ only
        !voice.is_empty()
            && voice.bytes().all(|b| b.is_ascii_lowercase() || b == b'_')
            && self.dir.join(get::voice_file(voice)).exists()
    }

    fn speak(&mut self, sentence: &str, voice: &str) -> Result<Vec<f32>, String> {
        if !self.voices.contains_key(voice) {
            let raw = std::fs::read(self.dir.join(get::voice_file(voice)))
                .map_err(|e| format!("The voice could not be read: {e}."))?;
            let v = raw
                .as_chunks::<4>()
                .0
                .iter()
                .map(|b| f32::from_le_bytes(*b))
                .collect();
            self.voices.insert(voice.into(), v);
        }
        let voice = &self.voices[voice];
        let mut out = Vec::new();
        let laugh = text::laugh(sentence);
        let cries = text::cries(sentence);
        let sounds = match laugh {
            Some(_) => text::HA.into(),
            None if cries => text::NO.into(),
            None => text::long_e(&self.sounds.phonemize(&text::spell(sentence))),
        };
        let speed = match laugh {
            // one alone is so short that it is a "huh"
            Some(1) => 1.,
            // there is more of a slower "o" to draw out
            None if cries => 0.9,
            _ => SPEED,
        };
        for ids in text::ids(&sounds) {
            let style = voice
                .get(ids.len() * STYLE..(ids.len() + 1) * STYLE)
                .ok_or("The voice file is too short.")?
                .to_vec();
            let ids = [&[0], &ids[..], &[0]].concat();
            out.extend(
                run(&mut self.session, ids, style, speed)
                    .map_err(|e| format!("The speech model failed: {e}."))?,
            );
        }
        Ok(match laugh {
            Some(n) => filter::laugh(out, n),
            None if cries => filter::cry(out),
            None => out,
        })
    }
}

fn run(session: &mut Session, ids: Vec<i64>, style: Vec<f32>, speed: f32) -> ort::Result<Vec<f32>> {
    let out = session.run(ort::inputs![
        "input_ids" => Tensor::from_array(([1, ids.len()], ids))?,
        "style" => Tensor::from_array(([1, STYLE], style))?,
        "speed" => Tensor::from_array(([1usize], vec![speed]))?,
    ])?;
    Ok(out[0].try_extract_tensor::<f32>()?.1.to_vec())
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The converter itself, with no model: what it makes of the words this
    /// program changes, and that the model has every sound it uses.
    #[test]
    fn the_converter_says_our_words() {
        let g = G2p::new(Dialect::American, OovFallback::Neural).unwrap();
        let say = |s: &str| text::long_e(&g.phonemize(&text::spell(s)));
        assert_eq!(say("VS Code restarted."), "vˌiˈɛs kˈOd ɹistˈɑɹTᵻd.");
        assert!(say("Mk.5").starts_with("mˈɑɹk fˈIv"), "{}", say("Mk.5"));
        assert!(say("2h 14m").contains("ˈWəɹz"), "{}", say("2h 14m"));
        assert_eq!(say("Please wait."), "pliːz wˈAt.");
        assert_eq!(say("Reload needed."), "ɹilˈOd niːdᵻd.");
        // as the converter has them, or the list would never match
        let long = "need needs leave delete deleted deleting complete sleep week reason read \
                    free dreams disagree";
        for w in long.split(' ') {
            assert!(say(w).contains("iː"), "{w}: {}", say(w));
        }
        // in a sentence; alone its stress is on the "re"
        assert_eq!(say("Please reread it."), "pliːz ɹˌiɹiːd ɪt.");
        assert!(!say("Keep it.").contains('ː'), "{}", say("Keep it."));
        assert!(say("3.5B").ends_with("bˈɪljən"), "{}", say("3.5B"));
        assert!(
            say("GPT-5.5").ends_with("fˈIv pYnt fˈIv"),
            "{}",
            say("GPT-5.5")
        );
        for s in [
            "cyberdeck-mk5 needs permission.",
            "Please read data.json, README.md and the TODO at Wed 14:05.",
            "Claude limit resets at 14:09. 87% used, 3.5 GB left.",
            "exit 101, main.rs",
        ] {
            let sounds = say(s);
            let kept: usize = text::ids(&sounds).iter().map(Vec::len).sum();
            assert_eq!(kept, sounds.chars().count(), "{sounds}");
        }
    }

    #[test]
    fn a_folder_with_nothing_in_it_is_told() {
        let e = Kokoro::load(Path::new("no such folder")).err().unwrap();
        assert_eq!(e, "Speech is not downloaded.");
    }
}
