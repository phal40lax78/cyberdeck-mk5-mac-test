// Sound packs and background packs (docs/side-packs-spec.md): the two kinds
// beside a skin pack, each a folder of its own in the data folder with a
// pack.json at its top. This is what says which files a kind holds, lists the
// packs there are and checks one. The .zip work is packzip.rs's, as a skin
// pack's; a sound pack's files are played by sound.rs, and a background is
// laid behind the character by device/pack.rs.

use std::path::{Path, PathBuf};

use serde_json::Value;
use slint::{Rgba8Pixel, SharedPixelBuffer};

use crate::anim;
use crate::skin::{self, AtlasMeta};
use crate::sound;

/// The settings' own words for no pack, which no pack may take for its id.
pub const CHARACTER: &str = "character";
pub const NONE: &str = "none";

const ROOT: &str = "pack.json";

/// A sound pack's files, in the order export writes them: a WAV for each of
/// [sound::Slot::ALL].
const SOUND_FILES: [&str; 29] = [
    ROOT,
    "LICENSE",
    "NOTICE",
    "card-open.wav",
    "card-close.wav",
    "press.wav",
    "refused.wav",
    "ask.wav",
    "sent.wav",
    "reset.wav",
    "complete.wav",
    "hover.wav",
    "tick.wav",
    "hold.wav",
    "deleted.wav",
    "loading.wav",
    "boot.wav",
    "menu-open.wav",
    "menu-close.wav",
    "settings-open.wav",
    "settings-close.wav",
    "value-up.wav",
    "value-down.wav",
    "created.wav",
    "installed.wav",
    "quest-new.wav",
    "quest-failed.wav",
    "flatlined.wav",
    "level-up.wav",
];

const BACKGROUND_FILES: [&str; 5] = [ROOT, "loop.json", "loop.png", "LICENSE", "NOTICE"];

/// A kind of pack that comes as a folder and a .zip.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Skin,
    Sound,
    Background,
}

impl Kind {
    /// As the command line, pack.json and the answers say it.
    pub fn word(self) -> &'static str {
        match self {
            Kind::Skin => "skin",
            Kind::Sound => "sound",
            Kind::Background => "background",
        }
    }

    /// A kind of `--pack-*`: a skin has its own words (`--skin-*`).
    pub fn of(word: &str) -> Option<Kind> {
        [Kind::Sound, Kind::Background]
            .into_iter()
            .find(|k| k.word() == word)
    }

    /// As the texts say it.
    pub fn noun(self) -> &'static str {
        match self {
            Kind::Skin => "skin pack",
            Kind::Sound => "sound pack",
            Kind::Background => "background pack",
        }
    }

    /// The folder of its packs, in the data folder.
    pub fn folder(self) -> &'static str {
        match self {
            Kind::Skin => "skins",
            Kind::Sound => "sound-packs",
            Kind::Background => "backgrounds",
        }
    }

    /// The file a pack's .zip has its root at.
    pub fn root(self) -> &'static str {
        match self {
            Kind::Skin => "skin.json",
            _ => ROOT,
        }
    }

    /// Every file a pack of it may hold.
    pub fn files(self) -> &'static [&'static str] {
        match self {
            Kind::Skin => &crate::packzip::PACK_FILES,
            Kind::Sound => &SOUND_FILES,
            Kind::Background => &BACKGROUND_FILES,
        }
    }
}

/// An id a sound or background pack may have, and so a folder's name that no
/// path can hide in.
pub fn valid(id: &str) -> bool {
    skin::valid_id(id) && id.len() <= crate::packzip::MAX_ID && id != CHARACTER && id != NONE
}

/// The folder of the chosen sound pack, `id` as `overlay.soundPack` has it:
/// None for `character`. It need not be there (sound.rs reads what is).
pub fn sound_dir(data: &Path, id: &str) -> Option<PathBuf> {
    valid(id).then(|| data.join(Kind::Sound.folder()).join(id))
}

/// What pack.json says of a pack.
#[derive(Clone, Debug, PartialEq)]
pub struct Manifest {
    pub id: String,
    pub name: String,
    pub version: String,
}

/// Where a pack of another kind is imported.
fn place(kind: &str) -> Option<&'static str> {
    match kind {
        "sound" => Some("This is a sound pack. Import it with Sound pack on the General page."),
        "background" => {
            Some("This is a background pack. Import it with Background on the Desk device page.")
        }
        "skin" => Some(SKIN_PLACE),
        _ => None,
    }
}

/// The same for a skin pack, which has no pack.json.
pub const SKIN_PLACE: &str = "This is a skin pack. Import it on the Skin page.";

/// Why a pack is not one, as the texts say it: the whole text of a pack of
/// another kind, else the rule broken.
#[derive(Clone, Debug, PartialEq)]
pub enum Broken {
    Other(&'static str),
    Rule(String),
}

impl Broken {
    pub fn words(&self) -> String {
        match self {
            Broken::Other(t) => t.to_string(),
            Broken::Rule(r) => r.clone(),
        }
    }
}

fn manifest(kind: Kind, dir: &Path, id: &str) -> Result<Manifest, Broken> {
    let rule = |r: &str| Broken::Rule(format!("{ROOT}: {r}"));
    let bytes = std::fs::read(dir.join(ROOT)).map_err(|_| rule("cannot be read"))?;
    let m = skin::object(&bytes).map_err(|e| Broken::Rule(format!("{ROOT} {e}")))?;
    let text = |k: &str| m.get(k).and_then(Value::as_str).unwrap_or_default();
    match skin::format_of(&m) {
        Some((1, _)) => {}
        Some((major, _)) => return Err(rule(&format!("format {major} is not 1"))),
        None => return Err(rule("format must be 1")),
    }
    if text("kind") != kind.word() {
        return Err(match place(text("kind")) {
            Some(t) => Broken::Other(t),
            None => rule(&format!("kind must be {}", kind.word())),
        });
    }
    if text("id") != id || !valid(id) {
        return Err(rule(
            "id must be the folder's name, [a-z0-9-]+, and neither character nor none",
        ));
    }
    if text("name").is_empty() {
        return Err(rule("name must be a non-empty string"));
    }
    Ok(Manifest {
        id: id.to_string(),
        name: text("name").to_string(),
        version: text("version").to_string(),
    })
}

/// The pack in `dir`, whose id is `id`, checked whole: its pack.json and what
/// the kind needs, with a note for each file that is passed over.
pub fn check(kind: Kind, dir: &Path, id: &str) -> Result<(Manifest, Vec<String>), Broken> {
    let m = manifest(kind, dir, id)?;
    let mut notes = Vec::new();
    match kind {
        Kind::Sound => {
            let mut playable = 0;
            for slot in sound::Slot::ALL {
                let name = format!("{}.wav", slot.name());
                let Ok(bytes) = std::fs::read(dir.join(&name)) else {
                    continue;
                };
                match sound::fault(&bytes) {
                    None => playable += 1,
                    Some(why) => {
                        notes.push(format!("sound pack {id}: {name}: {why}; not played"));
                    }
                }
            }
            if playable == 0 {
                return Err(Broken::Rule("it has no WAV that can be played".into()));
            }
        }
        Kind::Background => {
            read_loop(dir).map_err(Broken::Rule)?;
        }
        Kind::Skin => unreachable!("a skin pack is skin::load's"),
    }
    Ok((m, notes))
}

/// A background's loop: its atlas, the sheet decoded, and the bytes of the
/// files it was read from, for the device pack's `src`.
pub struct Backdrop {
    pub meta: AtlasMeta,
    pub sheet: SharedPixelBuffer<Rgba8Pixel>,
    pub files: [(&'static str, Vec<u8>); 3],
}

fn read_loop(dir: &Path) -> Result<Backdrop, String> {
    let atlas = skin::loop_atlas(dir).map_err(|e| e.to_string())?;
    let file = |name: &'static str| {
        std::fs::read(dir.join(name))
            .map(|b| (name, b))
            .map_err(|_| format!("{name}: cannot be read"))
    };
    let files = [file(ROOT)?, file("loop.json")?, file("loop.png")?];
    let sheet =
        anim::decode_straight(&files[2].1, &atlas.meta).map_err(|e| format!("loop.png: {e}"))?;
    Ok(Backdrop {
        meta: atlas.meta,
        sheet,
        files,
    })
}

/// The background pack `id`, where it is there and loads.
pub fn backdrop(data: &Path, id: &str) -> Option<Backdrop> {
    if !valid(id) {
        return None;
    }
    let dir = data.join(Kind::Background.folder()).join(id);
    let read = manifest(Kind::Background, &dir, id)
        .map_err(|e| e.words())
        .and_then(|_| read_loop(&dir));
    read.map_err(|why| {
        crate::selflog::line(&format!("background {id}: {why}; not shown"));
    })
    .ok()
}

/// A pack as the settings' dropdowns list it.
#[derive(Clone, Debug, PartialEq)]
pub struct Pack {
    pub id: String,
    pub name: String,
    pub version: String,
    /// why it does not load, None for one that does
    pub broken: Option<String>,
}

/// The sound or background packs in the data folder, by name. No folder is no
/// packs.
pub fn scan(data: &Path, kind: Kind) -> Vec<Pack> {
    let Ok(dir) = std::fs::read_dir(data.join(kind.folder())) else {
        return Vec::new();
    };
    let mut out: Vec<Pack> = dir
        .flatten()
        .filter_map(|e| {
            let id = e.file_name().into_string().ok()?;
            // .replaced, a staging folder and the lock are none
            if id.starts_with('.') || !e.path().is_dir() {
                return None;
            }
            Some(match check(kind, &e.path(), &id) {
                Ok((m, _)) => Pack {
                    name: crate::packzip::clean(&m.name, 120),
                    version: crate::packzip::clean(&m.version, 120),
                    id,
                    broken: None,
                },
                Err(why) => Pack {
                    name: id.clone(),
                    version: String::new(),
                    id,
                    broken: Some(why.words()),
                },
            })
        })
        .collect();
    out.sort_by(|a, b| (a.name.to_lowercase(), &a.id).cmp(&(b.name.to_lowercase(), &b.id)));
    out
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;

    /// pack.json of a pack of `kind`.
    pub(crate) fn pack_json(kind: Kind, id: &str, name: &str) -> String {
        serde_json::json!({
            "format": 1, "kind": kind.word(), "id": id, "name": name,
            "version": "1.0.0", "author": "A test",
        })
        .to_string()
    }

    /// A WAV of `frames` samples of one loudness, mono at 8 kHz.
    pub(crate) fn wav(frames: usize) -> Vec<u8> {
        let data = 2 * frames as u32;
        let mut out = b"RIFF".to_vec();
        out.extend((36 + data).to_le_bytes());
        out.extend(b"WAVEfmt ");
        out.extend(16u32.to_le_bytes());
        for v in [1u16, 1] {
            out.extend(v.to_le_bytes());
        }
        for v in [8000u32, 16000] {
            out.extend(v.to_le_bytes());
        }
        for v in [2u16, 16] {
            out.extend(v.to_le_bytes());
        }
        out.extend(b"data");
        out.extend(data.to_le_bytes());
        out.extend(1000i16.to_le_bytes().repeat(frames));
        out
    }

    fn pack_dir(data: &Path, kind: Kind, id: &str, name: &str) -> PathBuf {
        let dir = data.join(kind.folder()).join(id);
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join(ROOT), pack_json(kind, id, name)).unwrap();
        dir
    }

    /// A sound pack in the data folder with `<slot>.wav` for each of `slots`.
    pub(crate) fn write_sound(data: &Path, id: &str, name: &str, slots: &[&str]) -> PathBuf {
        let dir = pack_dir(data, Kind::Sound, id, name);
        for (i, slot) in slots.iter().enumerate() {
            std::fs::write(dir.join(format!("{slot}.wav")), wav(10 + i)).unwrap();
        }
        dir
    }

    /// A background pack in the data folder: two 8x4 frames of one colour.
    pub(crate) fn write_background(data: &Path, id: &str, name: &str, rgba: [u8; 4]) -> PathBuf {
        let dir = pack_dir(data, Kind::Background, id, name);
        let meta = serde_json::json!({"frames": 2, "fps": 2, "w": 8, "h": 4, "cols": 2});
        std::fs::write(dir.join("loop.json"), meta.to_string()).unwrap();
        let mut png = Vec::new();
        let mut enc = png::Encoder::new(&mut png, 16, 4);
        enc.set_color(png::ColorType::Rgba);
        enc.set_depth(png::BitDepth::Eight);
        enc.write_header()
            .unwrap()
            .write_image_data(&rgba.repeat(64))
            .unwrap();
        std::fs::write(dir.join("loop.png"), png).unwrap();
        dir
    }

    #[test]
    fn a_pack_is_listed_with_why_it_does_not_load() {
        let data = crate::scratch::scratch("sidepacks", "scan");
        assert!(scan(&data, Kind::Sound).is_empty());
        write_sound(&data, "zed", "Alpha", &["press"]);
        // a bad file is noted and the pack still loads
        let dir = write_sound(&data, "mine", "beta", &["ask"]);
        std::fs::write(dir.join("press.wav"), b"no sound").unwrap();
        let (_, notes) = check(Kind::Sound, &dir, "mine").unwrap();
        assert_eq!(notes.len(), 1);
        assert!(
            notes[0].starts_with("sound pack mine: press.wav: "),
            "{notes:?}"
        );
        write_sound(&data, "none-to-play", "gamma", &[]);
        std::fs::create_dir_all(data.join("sound-packs/.replaced")).unwrap();
        let got = scan(&data, Kind::Sound);
        let ids: Vec<(&str, bool)> = got
            .iter()
            .map(|p| (p.id.as_str(), p.broken.is_none()))
            .collect();
        assert_eq!(
            ids,
            [("zed", true), ("mine", true), ("none-to-play", false)]
        );

        write_background(&data, "city", "City", [1, 2, 3, 255]);
        let b = backdrop(&data, "city").unwrap();
        assert_eq!((b.meta.frames, b.meta.w, b.meta.h), (2, 8, 4));
        assert_eq!(b.files.map(|f| f.0), [ROOT, "loop.json", "loop.png"]);
        std::fs::remove_file(data.join("backgrounds/city/loop.png")).unwrap();
        assert!(backdrop(&data, "city").is_none());
        assert!(backdrop(&data, "gone").is_none());
        assert!(scan(&data, Kind::Background)[0].broken.is_some());
    }

    #[test]
    fn a_sound_packs_files_are_its_slots() {
        let want: Vec<String> = sound::Slot::ALL
            .iter()
            .map(|s| format!("{}.wav", s.name()))
            .collect();
        assert_eq!(SOUND_FILES[3..], want[..]);
    }

    #[test]
    fn an_id_is_a_skin_ids_and_not_a_settings_word() {
        for good in ["a", "my-sounds", "x1"] {
            assert!(valid(good), "{good}");
        }
        for bad in [
            "",
            "A",
            "a b",
            "..",
            "a/b",
            "character",
            "none",
            &"a".repeat(65),
        ] {
            assert!(!valid(bad), "{bad}");
        }
        let data = Path::new("data");
        assert_eq!(sound_dir(data, CHARACTER), None);
        assert_eq!(sound_dir(data, "../skins"), None);
        assert_eq!(
            sound_dir(data, "mine"),
            Some(data.join("sound-packs").join("mine"))
        );
    }
}
