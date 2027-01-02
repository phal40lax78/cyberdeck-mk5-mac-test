// The overlay's sounds (docs/sound-spec.md): a short WAV at a few moments,
// each a slot. It is the user's own data/sounds/<slot>.wav, else the chosen
// sound pack's (docs/side-packs-spec.md), else the one the skin pack worn
// brings (its sounds/<slot>.wav), else the built-in one (../sounds, made by
// tools/make_sounds.py), which 14 slots have; the others are silent without
// a file. Here: which sound may play (ranks and rate limits), the
// WAVs read and checked, and their loudness. Playing is the system's:
// sound/win.rs, mac/sound.rs.

use std::io::Read;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant, SystemTime};

use crate::selflog;

#[cfg_attr(windows, path = "sound/win.rs")]
#[cfg_attr(not(windows), path = "mac/sound.rs")]
mod sys;

/// The user's own file or a pack's: its size and its length at most.
pub const MAX_BYTES: u64 = 2 * 1024 * 1024;
const MAX_SECONDS: usize = 5;

/// The file a unit test's sounds are named in (Player::new).
pub const NAMES: &str = "sound-names";

/// A moment with a sound.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Slot {
    CardOpen,
    CardClose,
    Press,
    Refused,
    Ask,
    Sent,
    Reset,
    Complete,
    // these have a built-in file only where Slot::built_in says so
    Hover,
    Tick,
    Hold,
    Deleted,
    Loading,
    Boot,
    MenuOpen,
    MenuClose,
    SettingsOpen,
    SettingsClose,
    ValueUp,
    ValueDown,
    Created,
    Installed,
    QuestNew,
    QuestFailed,
    Flatlined,
    LevelUp,
}

impl Slot {
    pub const ALL: [Slot; 26] = [
        Slot::CardOpen,
        Slot::CardClose,
        Slot::Press,
        Slot::Refused,
        Slot::Ask,
        Slot::Sent,
        Slot::Reset,
        Slot::Complete,
        Slot::Hover,
        Slot::Tick,
        Slot::Hold,
        Slot::Deleted,
        Slot::Loading,
        Slot::Boot,
        Slot::MenuOpen,
        Slot::MenuClose,
        Slot::SettingsOpen,
        Slot::SettingsClose,
        Slot::ValueUp,
        Slot::ValueDown,
        Slot::Created,
        Slot::Installed,
        Slot::QuestNew,
        Slot::QuestFailed,
        Slot::Flatlined,
        Slot::LevelUp,
    ];

    /// The name of its file, without `.wav`.
    pub fn name(self) -> &'static str {
        match self {
            Slot::CardOpen => "card-open",
            Slot::CardClose => "card-close",
            Slot::Press => "press",
            Slot::Refused => "refused",
            Slot::Ask => "ask",
            Slot::Sent => "sent",
            Slot::Reset => "reset",
            Slot::Complete => "complete",
            Slot::Hover => "hover",
            Slot::Tick => "tick",
            Slot::Hold => "hold",
            Slot::Deleted => "deleted",
            Slot::Loading => "loading",
            Slot::Boot => "boot",
            Slot::MenuOpen => "menu-open",
            Slot::MenuClose => "menu-close",
            Slot::SettingsOpen => "settings-open",
            Slot::SettingsClose => "settings-close",
            Slot::ValueUp => "value-up",
            Slot::ValueDown => "value-down",
            Slot::Created => "created",
            Slot::Installed => "installed",
            Slot::QuestNew => "quest-new",
            Slot::QuestFailed => "quest-failed",
            Slot::Flatlined => "flatlined",
            Slot::LevelUp => "level-up",
        }
    }

    /// Its built-in file; an optional slot has none.
    fn built_in(self) -> Option<&'static [u8]> {
        Some(match self {
            Slot::CardOpen => include_bytes!("../sounds/card-open.wav"),
            Slot::CardClose => include_bytes!("../sounds/card-close.wav"),
            Slot::Press => include_bytes!("../sounds/press.wav"),
            Slot::Refused => include_bytes!("../sounds/refused.wav"),
            Slot::Ask => include_bytes!("../sounds/ask.wav"),
            Slot::Sent => include_bytes!("../sounds/sent.wav"),
            Slot::Reset => include_bytes!("../sounds/reset.wav"),
            Slot::Complete => include_bytes!("../sounds/complete.wav"),
            Slot::QuestNew => include_bytes!("../sounds/quest-new.wav"),
            Slot::QuestFailed => include_bytes!("../sounds/quest-failed.wav"),
            Slot::Flatlined => include_bytes!("../sounds/flatlined.wav"),
            Slot::LevelUp => include_bytes!("../sounds/level-up.wav"),
            Slot::Created => include_bytes!("../sounds/created.wav"),
            Slot::Deleted => include_bytes!("../sounds/deleted.wav"),
            _ => return None,
        })
    }

    /// A sound gives way to one of a higher rank.
    fn rank(self) -> u8 {
        match self {
            Slot::Ask => 2,
            Slot::Sent
            | Slot::Reset
            | Slot::Complete
            | Slot::QuestNew
            | Slot::QuestFailed
            | Slot::Flatlined
            | Slot::LevelUp => 1,
            _ => 0,
        }
    }

    /// The least time between two of it: ten chats waiting at once ring
    /// once, and a pointer run over the rows does not rattle.
    fn gap(self) -> Duration {
        Duration::from_millis(if self.rank() == 0 { 80 } else { 1000 })
    }

    /// Its peak at full volume, 1 the loudest a sample can be. Whatever the
    /// file's own peak, it is brought here.
    fn level(self) -> f32 {
        match self {
            Slot::CardOpen
            | Slot::Press
            | Slot::Hover
            | Slot::Tick
            | Slot::Hold
            | Slot::ValueUp
            | Slot::ValueDown => 0.35,
            Slot::CardClose => 0.4,
            Slot::Refused
            | Slot::Deleted
            | Slot::Loading
            | Slot::Boot
            | Slot::MenuOpen
            | Slot::MenuClose
            | Slot::SettingsOpen
            | Slot::SettingsClose
            | Slot::Created
            | Slot::Installed => 0.55,
            Slot::Sent
            | Slot::Reset
            | Slot::Complete
            | Slot::QuestNew
            | Slot::QuestFailed
            | Slot::Flatlined
            | Slot::LevelUp => 0.7,
            Slot::Ask => 0.9,
        }
    }
}

/// Which sounds may play, by the clock alone.
#[derive(Debug, Default)]
struct Gate {
    /// the rank of the one that plays, and when it ends
    playing: Option<(u8, Instant)>,
    /// when each slot last played
    last: [Option<Instant>; Slot::ALL.len()],
}

impl Gate {
    fn open(&self, slot: Slot, now: Instant) -> bool {
        let outranked = self
            .playing
            .is_some_and(|(rank, end)| now < end && rank > slot.rank());
        let too_soon =
            self.last[slot as usize].is_some_and(|t| now.saturating_duration_since(t) < slot.gap());
        !outranked && !too_soon
    }

    fn played(&mut self, slot: Slot, now: Instant, length: Duration) {
        self.playing = Some((slot.rank(), now + length));
        self.last[slot as usize] = Some(now);
    }
}

/// A WAV's sound: PCM, 16-bit.
#[derive(Clone, Debug, PartialEq, Eq)]
struct Pcm {
    channels: u16,
    rate: u32,
    /// the channels' samples by turns
    samples: Vec<i16>,
}

impl Pcm {
    /// The sound in a .wav's bytes, or why it cannot be played.
    fn parse(wav: &[u8]) -> Result<Pcm, String> {
        let u16_at = |b: &[u8], i: usize| u16::from_le_bytes([b[i], b[i + 1]]);
        let u32_at = |b: &[u8], i: usize| u32::from_le_bytes([b[i], b[i + 1], b[i + 2], b[i + 3]]);
        if wav.len() < 12 || &wav[..4] != b"RIFF" || &wav[8..12] != b"WAVE" {
            return Err("not a WAV file".into());
        }
        let mut rest = &wav[12..];
        let mut format = None;
        while rest.len() >= 8 {
            let size = u32_at(rest, 4) as usize;
            // a file cut short, or one whose writer did not know its length:
            // what is there
            let body = &rest[8..][..size.min(rest.len() - 8)];
            match &rest[..4] {
                b"fmt " => {
                    if body.len() < 16 {
                        return Err("a broken format block".into());
                    }
                    let (tag, channels, rate) = (u16_at(body, 0), u16_at(body, 2), u32_at(body, 4));
                    if tag != 1 || u16_at(body, 14) != 16 {
                        return Err("not 16-bit PCM".into());
                    }
                    if !(1..=2).contains(&channels) {
                        return Err(format!("{channels} channels, not 1 or 2"));
                    }
                    if !(8_000..=192_000).contains(&rate) {
                        return Err(format!("{rate} samples a second"));
                    }
                    format = Some((channels, rate));
                }
                b"data" => {
                    let (channels, rate) = format.ok_or("no format block before its sound")?;
                    let frame = 2 * channels as usize;
                    let samples: Vec<i16> = body[..body.len() / frame * frame]
                        .as_chunks::<2>()
                        .0
                        .iter()
                        .map(|b| i16::from_le_bytes(*b))
                        .collect();
                    if samples.len() > MAX_SECONDS * rate as usize * channels as usize {
                        return Err(format!("longer than {MAX_SECONDS} seconds"));
                    }
                    if samples.iter().all(|s| *s == 0) {
                        return Err("silent".into());
                    }
                    return Ok(Pcm {
                        channels,
                        rate,
                        samples,
                    });
                }
                _ => {}
            }
            // a chunk of an odd size has a byte after it
            rest = rest.get(8 + body.len() + (size & 1)..).unwrap_or(&[]);
        }
        Err("no sound in it".into())
    }

    fn length(&self) -> Duration {
        let frames = self.samples.len() / self.channels as usize;
        Duration::from_secs_f64(frames as f64 / f64::from(self.rate))
    }

    /// A .wav of it whose peak is `peak` of full scale. The volume is in the
    /// samples because PlaySoundW takes none.
    fn wav(&self, peak: f32) -> Vec<u8> {
        let top = self.samples.iter().map(|s| s.unsigned_abs()).max();
        let gain = peak * f32::from(i16::MAX) / f32::from(top.unwrap_or(1).max(1));
        let bytes = 2 * self.samples.len() as u32;
        let frame = 2 * self.channels;
        let mut out = Vec::with_capacity(44 + bytes as usize);
        out.extend(b"RIFF");
        out.extend((36 + bytes).to_le_bytes());
        out.extend(b"WAVEfmt ");
        out.extend(16u32.to_le_bytes());
        out.extend(1u16.to_le_bytes());
        out.extend(self.channels.to_le_bytes());
        out.extend(self.rate.to_le_bytes());
        out.extend((self.rate * u32::from(frame)).to_le_bytes());
        out.extend(frame.to_le_bytes());
        out.extend(16u16.to_le_bytes());
        out.extend(b"data");
        out.extend(bytes.to_le_bytes());
        for s in &self.samples {
            // `as` holds a float past the ends at the ends
            out.extend(((f32::from(*s) * gain).round() as i16).to_le_bytes());
        }
        out
    }
}

/// Why a WAV would be passed over, None for a good one: an import says it of
/// a pack's (packzip.rs).
pub fn fault(wav: &[u8]) -> Option<String> {
    Pcm::parse(wav).err()
}

/// What tells one state of a file from another; None: it is not there.
type Stamp = Option<(u64, Option<SystemTime>)>;

fn stamp(path: &Path) -> Stamp {
    std::fs::metadata(path)
        .ok()
        .filter(|m| m.is_file())
        .map(|m| (m.len(), m.modified().ok()))
}

/// The user's own file or a pack's, or why it is passed over.
fn read_own(path: &Path) -> Result<Pcm, String> {
    let file = std::fs::File::open(path).map_err(|e| e.to_string())?;
    let mut bytes = Vec::new();
    // one byte past the limit is enough to know
    file.take(MAX_BYTES + 1)
        .read_to_end(&mut bytes)
        .map_err(|e| e.to_string())?;
    if bytes.len() as u64 > MAX_BYTES {
        return Err("larger than 2 MB".into());
    }
    Pcm::parse(&bytes)
}

/// A slot's sound as last read.
struct Loaded {
    /// the user's file, the chosen pack's and the worn one's, as they were
    files: [Stamp; 3],
    /// None: no good file, and none built in
    pcm: Option<Pcm>,
}

/// Where a sound goes.
enum Out {
    System(sys::Out),
    /// A test's: the slot's name, a line each, and no sound
    Names(PathBuf),
    /// Nowhere: a driven or cloaked overlay's
    Quiet,
}

pub struct Player {
    /// the user's own files: <data folder>/sounds
    dir: PathBuf,
    /// the chosen sound pack's folder: `data/sound-packs/<id>`
    chosen: Option<PathBuf>,
    /// the worn pack's: <its folder>/sounds
    pack: Option<PathBuf>,
    out: Out,
    on: bool,
    /// 5 to 100, %
    volume: i32,
    gate: Gate,
    loaded: [Option<Loaded>; Slot::ALL.len()],
}

impl Player {
    /// `data`: the data folder; `quiet`: nothing is heard. With
    /// CHATQ_SOUND_NAMES set, the slots' names go into that file and nothing
    /// is heard either; a unit test's go into NAMES in its data folder.
    pub fn new(data: &Path, quiet: bool) -> Player {
        let names = std::env::var_os("CHATQ_SOUND_NAMES")
            .map(PathBuf::from)
            .or_else(|| cfg!(test).then(|| data.join(NAMES)));
        let out = match names {
            Some(file) => Out::Names(file),
            None if quiet => Out::Quiet,
            None => Out::System(sys::Out::default()),
        };
        Player::with(data, out)
    }

    fn with(data: &Path, out: Out) -> Player {
        Player {
            dir: data.join("sounds"),
            chosen: None,
            pack: None,
            out,
            on: true,
            volume: 50,
            gate: Gate::default(),
            loaded: Default::default(),
        }
    }

    /// Settings' `sounds` (`ask` is on, not answered yet) and `soundVolume`.
    pub fn set(&mut self, sounds: &str, volume: i32) {
        self.on = sounds != "off";
        self.volume = volume.clamp(5, 100);
    }

    /// The chosen sound pack, by its folder; None for the character's own.
    /// Its sounds play where the user has no file, whatever is worn.
    pub fn choose(&mut self, pack: Option<PathBuf>) {
        if self.chosen != pack {
            self.chosen = pack;
            self.loaded = Default::default();
        }
    }

    /// The pack worn, by its folder; None for the built-in one. Its sounds
    /// play where neither the user nor the chosen pack has a file.
    pub fn wear(&mut self, pack: Option<&Path>) {
        let pack = pack.map(|p| p.join("sounds"));
        if self.pack != pack {
            self.pack = pack;
            self.loaded = Default::default();
        }
    }

    /// The slot's sound, unless sounds are off, a higher one plays, it
    /// played a moment ago or it has none. True: it plays, to be heard.
    pub fn play(&mut self, slot: Slot) -> bool {
        self.play_at(slot, Instant::now())
    }

    fn play_at(&mut self, slot: Slot, now: Instant) -> bool {
        if !self.on || !self.gate.open(slot, now) {
            return false;
        }
        let peak = slot.level() * self.volume as f32 / 100.0;
        let Some(pcm) = self.load(slot) else {
            return false;
        };
        let length = pcm.length();
        let wav = pcm.wav(peak);
        self.gate.played(slot, now, length);
        match &mut self.out {
            Out::System(out) => out.play(wav),
            Out::Names(file) => {
                use std::io::Write;
                let _ = std::fs::File::options()
                    .create(true)
                    .append(true)
                    .open(file)
                    .and_then(|mut f| writeln!(f, "{}", slot.name()));
            }
            Out::Quiet => return false,
        }
        true
    }

    /// Waits for the sound that plays to end: a process about to exit would
    /// cut it. The margin is for the sound device's opening.
    pub fn finish(&self) {
        if let (Out::System(_), Some((_, end))) = (&self.out, self.gate.playing) {
            let end = end + Duration::from_millis(150);
            std::thread::sleep(end.saturating_duration_since(Instant::now()));
        }
    }

    /// The slot's sound: the user's file, else the chosen pack's, else the
    /// worn pack's, each read again once it has changed, else the built-in
    /// one, if it has one.
    fn load(&mut self, slot: Slot) -> Option<&Pcm> {
        let name = format!("{}.wav", slot.name());
        let paths = [Some(&self.dir), self.chosen.as_ref(), self.pack.as_ref()]
            .map(|d| d.map(|d| d.join(&name)));
        let files = paths.each_ref().map(|p| p.as_deref().and_then(stamp));
        let kept = &mut self.loaded[slot as usize];
        if kept.as_ref().is_none_or(|l| l.files != files) {
            let mut there = paths
                .iter()
                .zip(files)
                .filter_map(|(path, file)| file.and(path.as_ref()));
            let read = there.find_map(|path| {
                read_own(path)
                    .map_err(|e| selflog::line(&format!("sound {}: {e}", path.display())))
                    .ok()
            });
            let pcm = read.or_else(|| {
                let wav = slot.built_in()?;
                Some(Pcm::parse(wav).expect("a built-in sound is a good WAV"))
            });
            *kept = Some(Loaded { files, pcm });
        }
        kept.as_ref().and_then(|l| l.pcm.as_ref())
    }
}

/// Every slot given a file of the user's in the data folder: a test then
/// hears the optional ones too.
#[cfg(test)]
pub(crate) fn give_all(data: &Path) {
    let dir = data.join("sounds");
    std::fs::create_dir_all(&dir).unwrap();
    let wav = Slot::Press.built_in().unwrap();
    for slot in Slot::ALL {
        std::fs::write(dir.join(format!("{}.wav", slot.name())), wav).unwrap();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::scratch::scratch;

    /// A second of `rate` at the most, or `frames`, of one loudness.
    fn pcm(channels: u16, rate: u32, frames: usize, sample: i16) -> Pcm {
        Pcm {
            channels,
            rate,
            samples: vec![sample; frames * channels as usize],
        }
    }

    fn peak(wav: &[u8]) -> i16 {
        let p = Pcm::parse(wav).unwrap();
        p.samples.iter().map(|s| s.abs()).max().unwrap()
    }

    fn player(name: &str) -> (Player, PathBuf, PathBuf) {
        let dir = scratch("sound", name);
        std::fs::create_dir_all(dir.join("sounds")).unwrap();
        let names = dir.join("names.txt");
        let p = Player::with(&dir, Out::Names(names.clone()));
        (p, dir.join("sounds"), names)
    }

    /// The 14 are there, as the spec sizes them: mono, 16-bit, under
    /// 500 KB together, the ones under the pointer the shortest.
    #[test]
    fn the_built_in_sounds_are_good_and_small() {
        let mut bytes = 0;
        for (i, slot) in Slot::ALL.into_iter().enumerate() {
            assert_eq!(slot as usize, i);
        }
        let ours = || Slot::ALL.into_iter().filter(|s| s.built_in().is_some());
        assert_eq!(ours().count(), 14);
        for slot in ours() {
            let wav = slot.built_in().unwrap();
            let p = Pcm::parse(wav).unwrap_or_else(|e| panic!("{}: {e}", slot.name()));
            assert_eq!((p.channels, p.rate), (1, 44100), "{}", slot.name());
            assert!(p.length() < Duration::from_secs(1), "{}", slot.name());
            bytes += wav.len();
        }
        assert!(bytes < 500 * 1024, "{bytes}");
        let length = |s: Slot| Pcm::parse(s.built_in().unwrap()).unwrap().length();
        for quiet in [Slot::Press, Slot::CardOpen] {
            for other in ours() {
                if !matches!(other, Slot::Press | Slot::CardOpen) {
                    assert!(length(quiet) < length(other));
                    assert!(quiet.level() < other.level());
                }
            }
        }
    }

    #[test]
    fn a_wav_is_read_back_as_written() {
        for p in [pcm(1, 44100, 10, -32767), pcm(2, 48000, 7, 32767)] {
            assert_eq!(Pcm::parse(&p.wav(1.0)).unwrap(), p);
        }
        // another block before the sound, of an odd size with its pad byte
        let mut wav = pcm(1, 44100, 4, 32767).wav(1.0);
        wav.splice(36..36, *b"LIST\x03\0\0\0abc\0");
        assert_eq!(Pcm::parse(&wav).unwrap().samples.len(), 4);
        // a length its writer never filled in
        let mut wav = pcm(2, 44100, 4, 32767).wav(1.0);
        wav[40..44].copy_from_slice(&u32::MAX.to_le_bytes());
        wav.push(1);
        assert_eq!(Pcm::parse(&wav).unwrap().samples.len(), 8);
    }

    #[test]
    fn a_file_that_cannot_be_played_says_why() {
        let good = pcm(1, 8000, 100, 9).wav(1.0);
        let with = |at: usize, byte: u8| {
            let mut w = good.clone();
            w[at] = byte;
            Pcm::parse(&w).unwrap_err()
        };
        assert_eq!(Pcm::parse(b"").unwrap_err(), "not a WAV file");
        assert_eq!(with(0, b'X'), "not a WAV file");
        assert_eq!(with(20, 3), "not 16-bit PCM"); // float
        assert_eq!(with(34, 24), "not 16-bit PCM");
        assert_eq!(with(22, 0), "0 channels, not 1 or 2");
        assert_eq!(with(22, 6), "6 channels, not 1 or 2");
        assert_eq!(with(25, 0), "64 samples a second");
        assert_eq!(with(12, b'x'), "no format block before its sound");
        assert_eq!(with(36, b'x'), "no sound in it");
        assert_eq!(
            Pcm::parse(&good[..30]).unwrap_err(),
            "a broken format block"
        );
        assert_eq!(Pcm::parse(&good[..44]).unwrap_err(), "silent");
        let long = pcm(1, 8000, 5 * 8000, 9);
        assert!(Pcm::parse(&long.wav(1.0)).is_ok());
        let long = pcm(1, 8000, 5 * 8000 + 1, 9);
        assert_eq!(
            Pcm::parse(&long.wav(1.0)).unwrap_err(),
            "longer than 5 seconds"
        );
        // cut anywhere it is an answer, never a panic
        for n in 0..good.len() {
            let _ = Pcm::parse(&good[..n]);
        }
    }

    /// A loud file and a quiet one come out alike, at the peak asked for.
    #[test]
    fn a_sound_is_brought_to_its_peak() {
        for sample in [40, -9000, i16::MAX, i16::MIN] {
            assert_eq!(peak(&pcm(1, 8000, 3, sample).wav(0.5)), 16384);
        }
        assert_eq!(peak(&pcm(1, 8000, 3, 1000).wav(1.0)), i16::MAX);
    }

    #[test]
    fn a_higher_sound_cuts_and_a_lower_one_waits_for_none() {
        let t = Instant::now();
        let ms = |n| t + Duration::from_millis(n);
        let mut g = Gate::default();
        g.played(Slot::Complete, t, Duration::from_millis(700));
        assert!(!g.open(Slot::Press, ms(699)));
        assert!(g.open(Slot::Press, ms(700)), "it has ended");
        assert!(g.open(Slot::Sent, ms(10)), "a newer one of its rank");
        assert!(g.open(Slot::Ask, ms(10)));
        g.played(Slot::Ask, ms(10), Duration::from_millis(600));
        for slot in Slot::ALL {
            assert!(!g.open(slot, ms(300)), "{}", slot.name());
        }
    }

    #[test]
    fn a_slot_does_not_rattle() {
        let t = Instant::now();
        let ms = |n| t + Duration::from_millis(n);
        let mut g = Gate::default();
        let blip = Duration::from_millis(5);
        g.played(Slot::Ask, t, blip);
        assert!(!g.open(Slot::Ask, ms(999)));
        assert!(g.open(Slot::Ask, ms(1000)));
        g.played(Slot::CardOpen, ms(2000), blip);
        assert!(!g.open(Slot::CardOpen, ms(2079)));
        assert!(g.open(Slot::CardOpen, ms(2080)));
        assert!(g.open(Slot::CardClose, ms(2001)), "each slot by itself");
    }

    #[test]
    fn off_plays_nothing_and_ask_plays() {
        let (mut p, _, names) = player("off");
        let t = Instant::now();
        p.set("off", 50);
        assert!(!p.play_at(Slot::Ask, t));
        assert!(!names.exists());
        p.set("ask", 50);
        // the one that was not heard does not count as played
        assert!(p.play_at(Slot::Ask, t));
        assert!(!p.play_at(Slot::Press, t));
        p.set("on", 50);
        assert!(p.play_at(Slot::Press, t + Duration::from_secs(2)));
        assert_eq!(std::fs::read_to_string(&names).unwrap(), "ask\npress\n");
    }

    /// The user's file plays in place of the built-in one, a new one is
    /// read, and a bad or a removed one gives the built-in back.
    #[test]
    fn your_own_file_replaces_the_built_in_one() {
        let (mut p, dir, _) = player("own");
        let built_in = Pcm::parse(Slot::Press.built_in().unwrap()).unwrap();
        let file = dir.join("press.wav");
        assert_eq!(p.load(Slot::Press), Some(&built_in));
        let own = pcm(2, 48000, 20, 32767);
        std::fs::write(&file, own.wav(1.0)).unwrap();
        assert_eq!(p.load(Slot::Press), Some(&own));
        let newer = pcm(1, 48000, 30, 32767);
        std::fs::write(&file, newer.wav(1.0)).unwrap();
        assert_eq!(p.load(Slot::Press), Some(&newer));
        std::fs::write(&file, b"no sound").unwrap();
        assert_eq!(p.load(Slot::Press), Some(&built_in));
        std::fs::write(&file, vec![0; MAX_BYTES as usize + 1]).unwrap();
        assert_eq!(read_own(&file).unwrap_err(), "larger than 2 MB");
        std::fs::remove_file(&file).unwrap();
        assert_eq!(p.load(Slot::Press), Some(&built_in));
        // a folder's files are not read
        std::fs::create_dir_all(dir.join("ask.wav")).unwrap();
        assert_eq!(p.load(Slot::Ask).unwrap().channels, 1);
    }

    /// The user's file goes before the worn pack's, and that before the
    /// built-in one; a bad one gives way to the next. Another pack's, or none
    /// once it is off.
    #[test]
    fn a_pack_brings_its_own_sounds() {
        let (mut p, own, _) = player("pack");
        let packs = own.parent().unwrap().join("skins");
        let wav = |n| pcm(1, 8000, n, 32767);
        for (pack, n) in [("a", 10), ("b", 20)] {
            let dir = packs.join(pack).join("sounds");
            std::fs::create_dir_all(&dir).unwrap();
            for name in ["press", "hover"] {
                std::fs::write(dir.join(format!("{name}.wav")), wav(n).wav(1.0)).unwrap();
            }
        }
        let built_in = Pcm::parse(Slot::Press.built_in().unwrap()).unwrap();
        assert_eq!(p.load(Slot::Press), Some(&built_in));
        p.wear(Some(&packs.join("a")));
        assert_eq!(p.load(Slot::Press), Some(&wav(10)));
        assert_eq!(p.load(Slot::Hover), Some(&wav(10)));
        assert!(p.load(Slot::Ask).is_some() && p.load(Slot::Tick).is_none());
        p.wear(Some(&packs.join("b")));
        assert_eq!(p.load(Slot::Press), Some(&wav(20)));

        let file = own.join("press.wav");
        std::fs::write(&file, wav(30).wav(1.0)).unwrap();
        assert_eq!(p.load(Slot::Press), Some(&wav(30)));
        std::fs::write(&file, b"no sound").unwrap();
        assert_eq!(p.load(Slot::Press), Some(&wav(20)), "the pack's again");
        std::fs::write(packs.join("b/sounds/press.wav"), b"nor this").unwrap();
        assert_eq!(p.load(Slot::Press), Some(&built_in));

        p.wear(None);
        assert_eq!(p.load(Slot::Hover), None);
    }

    /// A slot with none built in plays its file and nothing without a good
    /// one, and then holds no other sound back.
    #[test]
    fn an_optional_slot_plays_only_your_file() {
        let (mut p, dir, names) = player("optional");
        let t = Instant::now();
        let file = dir.join("boot.wav");
        assert!(!p.play_at(Slot::Boot, t));
        std::fs::write(&file, b"no sound").unwrap();
        assert!(!p.play_at(Slot::Boot, t));
        assert!(p.play_at(Slot::Press, t), "nothing was played before it");
        std::fs::write(&file, pcm(1, 8000, 80, 9).wav(1.0)).unwrap();
        assert!(p.play_at(Slot::Boot, t));
        std::fs::remove_file(&file).unwrap();
        assert!(!p.play_at(Slot::Boot, t + Duration::from_secs(9)));
        let heard = std::fs::read_to_string(&names).unwrap();
        assert_eq!(heard, "press\nboot\n");
    }

    #[test]
    fn the_volume_stays_in_its_range() {
        let (mut p, _, _) = player("volume");
        for (given, kept) in [(0, 5), (5, 5), (70, 70), (400, 100)] {
            p.set("on", given);
            assert_eq!(p.volume, kept);
        }
    }

    /// The user's file goes before the chosen sound pack's, that before the
    /// worn skin's and that before the built-in one; a bad one gives way to
    /// the next, and a pack that is not there is none.
    #[test]
    fn the_chosen_sound_pack_goes_between_yours_and_the_skins() {
        let (mut p, own, _) = player("chosen");
        let data = own.parent().unwrap();
        let chosen = data.join("sound-packs/mine");
        let skin = data.join("skins/a/sounds");
        let wav = |n| pcm(1, 8000, n, 32767);
        for (dir, n) in [(&chosen, 20), (&skin, 30), (&own, 10)] {
            std::fs::create_dir_all(dir).unwrap();
            std::fs::write(dir.join("press.wav"), wav(n).wav(1.0)).unwrap();
        }
        let built_in = Pcm::parse(Slot::Press.built_in().unwrap()).unwrap();
        p.wear(Some(&data.join("skins/a")));
        p.choose(Some(chosen.clone()));
        assert_eq!(p.load(Slot::Press), Some(&wav(10)));
        std::fs::write(own.join("press.wav"), b"bad").unwrap();
        assert_eq!(p.load(Slot::Press), Some(&wav(20)));
        std::fs::write(chosen.join("press.wav"), b"bad one").unwrap();
        assert_eq!(p.load(Slot::Press), Some(&wav(30)));
        std::fs::write(skin.join("press.wav"), b"bad too!").unwrap();
        assert_eq!(p.load(Slot::Press), Some(&built_in));
        std::fs::write(skin.join("press.wav"), wav(30).wav(1.0)).unwrap();
        std::fs::remove_dir_all(&chosen).unwrap();
        assert_eq!(p.load(Slot::Press), Some(&wav(30)));
        p.choose(None);
        assert_eq!(p.load(Slot::Press), Some(&wav(30)));
    }
}
