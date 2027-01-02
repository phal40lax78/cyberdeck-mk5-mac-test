// The sound the speech program has made, kept (docs/desk-device-spec.md 9.5,
// "Speech"): a line said again is not made again, and needs no program. One
// file for each line, whole, 16 kHz, 16 bits, one channel, named by the program
// that made it and by what it says and how, so its words are not in the name.

use std::fs;
use std::path::{Path, PathBuf};
use std::time::SystemTime;

use chatq_core::fsx;

use crate::selflog;
use crate::skin::Speech;

/// The most they take, some ten minutes of sound: past it, those not said for
/// the longest go.
const MOST: u64 = 20 * 1024 * 1024;

pub struct Said {
    dir: PathBuf,
    /// the program that makes them, as their names begin
    by: String,
    most: u64,
}

impl Said {
    /// Those in `dir`. What another program than `exe` made goes: its voice is
    /// another.
    pub fn new(dir: PathBuf, exe: Option<&Path>) -> Said {
        let by = exe.and_then(|e| fsx::sha256_file(e).ok());
        let by = by.map_or("none".into(), |h| h[..12].to_string());
        let said = Said {
            dir,
            by,
            most: MOST,
        };
        let own = format!("{}-", said.by);
        for f in fsx::list_dir(&said.dir).unwrap_or_default() {
            if !f.file_name().to_string_lossy().starts_with(&own) {
                let _ = fs::remove_file(f.path());
            }
        }
        said
    }

    /// The name of `text`, said as `how` has it.
    pub fn name(&self, how: &Speech, text: &str) -> String {
        let all = [how.voice.as_str(), &how.filter, text].join("\0");
        format!("{}-{}.pcm", self.by, fsx::sha256_hex(all.as_bytes()))
    }

    /// The sound kept as `name`, which counts as said now.
    pub fn get(&self, name: &str) -> Option<Vec<u8>> {
        let path = self.dir.join(name);
        let sound = fs::read(&path).ok()?;
        if let Ok(f) = fs::File::options().write(true).open(&path) {
            let _ = f.set_modified(SystemTime::now());
        }
        Some(sound)
    }

    pub fn keep(&self, name: &str, sound: &[u8]) {
        if sound.is_empty() {
            return;
        }
        if let Err(e) = fsx::save_bytes(&self.dir.join(name), sound) {
            selflog::line(&format!("device: a line's sound is not kept: {e}"));
        }
        self.trim();
    }

    fn trim(&self) {
        let of = |f: &fs::DirEntry| {
            let m = f.metadata().ok()?;
            Some((m.modified().ok()?, m.len(), f.path()))
        };
        let all = fsx::list_dir(&self.dir).unwrap_or_default();
        let mut all: Vec<_> = all.iter().filter_map(of).collect();
        all.sort();
        let mut total: u64 = all.iter().map(|f| f.1).sum();
        for (_, len, path) in all {
            if total <= self.most {
                return;
            }
            if fs::remove_file(path).is_ok() {
                total -= len;
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::device::testkit;
    use std::time::Duration;

    fn how(voice: &str, filter: &str) -> Speech {
        Speech {
            voice: voice.into(),
            filter: filter.into(),
        }
    }

    #[test]
    fn a_sound_is_kept_by_its_words_its_voice_and_its_program() {
        let data = testkit::data_dir("said-names");
        let (dir, exe) = (data.join("said"), data.join("exe"));
        fs::write(&exe, b"one").unwrap();
        let said = Said::new(dir.clone(), Some(&exe));
        let name = said.name(&how("am_echo", "metal"), "Hi.");
        assert!(said.get(&name).is_none());
        said.keep(&name, &[1, 2]);
        said.keep(&said.name(&how("am_echo", "metal"), "Nothing."), &[]);
        assert_eq!(said.get(&name), Some(vec![1, 2]));
        assert_eq!(fsx::list_dir(&dir).unwrap().len(), 1, "no empty one");
        for (h, text) in [
            (how("am_echo", "metal"), "Ho."),
            (how("am_echo", ""), "Hi."),
            (how("am_other", "metal"), "Hi."),
        ] {
            assert!(said.get(&said.name(&h, text)).is_none(), "{text}");
        }
        // the same program started again has them, another has none
        assert!(Said::new(dir.clone(), Some(&exe)).get(&name).is_some());
        fs::write(&exe, b"two").unwrap();
        let other = Said::new(dir.clone(), Some(&exe));
        assert!(
            other
                .get(&other.name(&how("am_echo", "metal"), "Hi."))
                .is_none()
        );
        assert!(fsx::list_dir(&dir).unwrap().is_empty());
    }

    #[test]
    fn past_the_most_the_ones_not_said_for_the_longest_go() {
        let dir = testkit::data_dir("said-most").join("said");
        let mut said = Said::new(dir.clone(), None);
        said.most = 10;
        let old = |name: &str, s: u64| {
            let f = fs::File::options().write(true).open(dir.join(name));
            let t = SystemTime::now() - Duration::from_secs(s);
            f.unwrap().set_modified(t).unwrap();
        };
        for (name, s) in [("none-a", 300), ("none-b", 200)] {
            said.keep(name, &[0; 4]);
            old(name, s);
        }
        assert!(said.get("none-a").is_some(), "said again just now");
        said.keep("none-c", &[0; 4]);
        assert!(!dir.join("none-b").exists());
        assert!(dir.join("none-a").exists() && dir.join("none-c").exists());
    }
}
