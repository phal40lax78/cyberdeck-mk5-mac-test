//! A line's text on its way to the model: its sentences, the words the
//! converter gets wrong, and the sounds as the model's numbers.

use std::collections::HashMap;
use std::sync::LazyLock;

/// `text` in the parts that are said apart: the first is heard while the rest is
/// made. They are its sentences, and what stands before a colon, for which the
/// model makes no pause ([crate::filter::pause]).
pub fn parts(text: &str) -> Vec<String> {
    let mut out = vec![String::new()];
    let mut end = false;
    for c in text.chars() {
        if c == '\n' || (end && c.is_whitespace() && !goes_on(out.last().unwrap())) {
            out.push(String::new());
            end = false;
            continue;
        }
        end = matches!(c, '.' | '!' | '?' | ':')
            || (end && matches!(c, '"' | '\'' | '”' | '’' | ')'));
        out.last_mut().unwrap().push(c);
    }
    out.into_iter()
        .map(|s| s.trim().to_string())
        .filter(|s| s.chars().any(char::is_alphanumeric))
        .collect()
}

/// The last word of `text` has a point that is no end: "e.g.".
fn goes_on(text: &str) -> bool {
    let last = text.rsplit(char::is_whitespace).next().unwrap_or("");
    let last = last.trim_start_matches(BEFORE).to_ascii_lowercase();
    ["e.g.", "i.e.", "vs."].contains(&last.as_str())
}

/// Words the converter gets wrong, and how each is said (the head of words.tsv).
static WORDS: LazyLock<HashMap<&str, &str>> = LazyLock::new(|| {
    include_str!("words.tsv")
        .lines()
        .filter(|l| !l.starts_with("# "))
        .filter_map(|l| l.split_once('\t'))
        .collect()
});

/// Keys held for another one: `Ctrl+C`.
const HELD: [&str; 8] = [
    "ctrl", "alt", "shift", "win", "cmd", "command", "option", "fn",
];

/// Marks that may stand before a word, and after it.
const BEFORE: [char; 7] = ['"', '\'', '“', '‘', '(', '`', '*'];
const AFTER: [char; 14] = [
    '.', ',', '!', '?', ';', ':', ')', '…', '"', '\'', '”', '’', '`', '*',
];

/// Words the converter gets right, by its sounds for them, whose "ee" the model
/// opens to "ay" in some sentences: "Reload needed." was "Reload neighted.". Not
/// every word with an "ee": in some others [long_e] makes it worse.
const LONG_E: [&str; 17] = [
    "plˈiz",
    "nˈid",
    "nˈidz",
    "nˈidᵻd",
    "lˈiv",
    "dəlˈit",
    "dəlˈiTᵻd",
    "dᵻlˈiTɪŋ",
    "kəmplˈit",
    "slˈip",
    "wˈik",
    "ɹˈizᵊn",
    "ɹˈid",
    "ɹˌiɹˈid",
    "fɹˈi",
    "dɹˈimz",
    "dˌɪsəɡɹˈi",
];

/// Short for a word, after a number: `3.5B`, `2h`, `3.5 GB`. Whether it has an
/// "s" for more than one, and whether it may stand apart from its number.
const UNITS: [(&str, &str, bool, bool); 12] = [
    ("d", "day", true, false),
    ("h", "hour", true, false),
    ("m", "minute", true, false),
    ("s", "second", true, false),
    ("k", "thousand", false, false),
    ("M", "million", false, false),
    ("B", "billion", false, false),
    ("min", "minute", true, true),
    ("KB", "kilobyte", true, true),
    ("MB", "megabyte", true, true),
    ("GB", "gigabyte", true, true),
    ("TB", "terabyte", true, true),
];

/// Said whole before a time: `Wed 13:00`.
const DAYS: [(&str, &str); 7] = [
    ("Mon", "Monday"),
    ("Tue", "Tuesday"),
    ("Wed", "Wednesday"),
    ("Thu", "Thursday"),
    ("Fri", "Friday"),
    ("Sat", "Saturday"),
    ("Sun", "Sunday"),
];

/// A sentence as the converter should get it: the words of [WORDS] as they are
/// said, figures and times as they are read aloud, and the names of files,
/// branches, keys and the like in their words.
pub fn spell(sentence: &str) -> String {
    // the converter reads [word](/sounds/) as an order, and a chat's name may
    // look like one
    let plain = sentence.replace(['[', ']'], " ");
    let words: Vec<&str> = plain.split_whitespace().collect();
    let said = words.iter().enumerate().map(|(i, w)| {
        let core = core_of(w);
        let (open, close) = w.split_once(core).unwrap_or((w, ""));
        // "e.g." with its point, and "VS." is not "vs."
        let pointed = format!("{}.", core.to_ascii_lowercase());
        if let Some(close) = close.strip_prefix('.')
            && core != "VS"
            && let Some(s) = WORDS.get(pointed.as_str())
        {
            return format!("{open}{s}{close}");
        }
        let before = i.checked_sub(1).map_or("", |b| core_of(words[b]));
        let after = words.get(i + 1).map_or("", |a| core_of(a));
        say(core, before, after).map_or(w.to_string(), |s| format!("{open}{s}{close}"))
    });
    said.collect::<Vec<_>>().join(" ")
}

/// A word without the marks around it.
fn core_of(w: &str) -> &str {
    w.trim_start_matches(BEFORE).trim_end_matches(AFTER)
}

/// `3.5`, `1,200`.
fn is_number(w: &str) -> bool {
    w.starts_with(|c: char| c.is_ascii_digit()) && w.replace(',', "").parse::<f32>().is_ok()
}

/// How a word of [WORDS] is said, also with "'s" or a number after it.
fn known(core: &str) -> Option<String> {
    let find = |w: &str| {
        let how = WORDS
            .get(w)
            .or_else(|| WORDS.get(w.to_ascii_lowercase().as_str()))?;
        Some(if how.starts_with('/') {
            format!("[{w}]({how})")
        } else {
            how.to_string()
        })
    };
    if let Some(s) = find(core) {
        return Some(s);
    }
    if let Some(w) = core.strip_suffix("'s").or(core.strip_suffix("’s")) {
        return find(w).map(|s| s + "'s");
    }
    // "Mk5" and "Mk.5"
    let name = core.trim_end_matches(|c: char| c.is_ascii_digit());
    let n = &core[name.len()..];
    let word = find(name.strip_suffix('.').unwrap_or(name))?;
    Some(format!("{word} {n}"))
}

/// How `core` is said between the words `before` and `after`, if not as it is
/// written.
fn say(core: &str, before: &str, after: &str) -> Option<String> {
    if let Some(s) = known(core) {
        return Some(s);
    }
    for (short, name, many, apart) in UNITS {
        let Some(n) = core.strip_suffix(short) else {
            continue;
        };
        let alone = n.is_empty() && apart && is_number(before);
        if !alone && !is_number(n) {
            continue;
        }
        // "a 5 hour limit"
        let one = (if alone { before } else { n }) == "1" || after == "limit";
        let s = if many && !one { "s" } else { "" };
        let gap = if alone { "" } else { " " };
        return Some(format!("{n}{gap}{name}{s}"));
    }
    if let Some(t) = time(core) {
        // "9:00 AM"
        let half = ["AM", "PM", "am", "pm", "a.m", "p.m"].contains(&after);
        return match core.strip_suffix(":00") {
            Some(h) if half => Some(h.to_string()),
            _ => Some(t),
        };
    }
    if let Some((_, day)) = DAYS.iter().find(|(d, _)| *d == core) {
        return time(after).map(|_| day.to_string());
    }
    // "main.rs" and ".env", but not "e.g"
    if let Some((name, end)) = core.rsplit_once('.')
        && name.len() != 1
        && (name.is_empty() || name.ends_with(|c: char| c.is_ascii_alphanumeric()))
        && end.starts_with(|c: char| c.is_ascii_alphabetic())
        && end.bytes().all(|b| b.is_ascii_alphanumeric())
    {
        return Some(format!("{} dot {}", spell(name), spell(end)).trim().into());
    }
    apart(core)
}

/// A name of several words, `fix/login-bug-2`, in its words: the converter
/// reads it as one, and makes sounds of its own up.
fn apart(core: &str) -> Option<String> {
    let cut = |at: &[char]| {
        let words = core.split(at).filter(|p| !p.is_empty());
        // the letter, not the word "a"
        let say = |p: &str| match p {
            "A" => "[A](/ˈA/)".to_string(),
            p => spell(p),
        };
        words.map(say).collect::<Vec<_>>().join(" ")
    };
    let has = |f: fn(char) -> bool| core.contains(f);
    if let Some((key, _)) = core.split_once('+')
        && HELD.contains(&key.to_ascii_lowercase().as_str())
    {
        return Some(cut(&['+']));
    }
    if let Some((a, b)) = core.split_once('-')
        && let (Ok(a), Ok(b)) = (a.parse::<u32>(), b.parse::<u32>())
        && a < b
    {
        return Some(format!("{a} to {b}"));
    }
    // "24/7" and "2027-01-02" are read well as they are
    if !has(char::is_alphabetic) {
        return None;
    }
    if has(|c| matches!(c, '_' | '/' | '\\')) {
        return Some(cut(&['_', '/', '\\']));
    }
    // "built-in" and "Wi-Fi" are words
    let inner = core
        .chars()
        .zip(core.chars().skip(1))
        .any(|(a, b)| a.is_lowercase() && b.is_uppercase());
    let listed = || core.split('-').any(|p| known(p).is_some());
    let name = has(|c| c.is_ascii_digit()) || inner || core.matches('-').count() > 1 || listed();
    (name && core.contains('-')).then(|| cut(&['-']))
}

/// A time of day, `14:05`, as "14 oh 5".
fn time(w: &str) -> Option<String> {
    let (h, m) = w.split_once(':')?;
    let digits = |s: &str| s.bytes().all(|b| b.is_ascii_digit());
    if !(1..=2).contains(&h.len()) || m.len() != 2 || !digits(h) || !digits(m) {
        return None;
    }
    let (h, m): (u32, u32) = (h.parse().ok()?, m.parse().ok()?);
    Some(match (h, m) {
        (24.., _) | (_, 60..) => return None,
        (0, 0) => "midnight".into(),
        (12, 0) => "noon".into(),
        (1..12, 0) => format!("{h} o'clock"),
        (_, 0) => format!("{h} hundred"),
        (0, 1..10) => format!("zero oh {m}"),
        (0, _) => format!("zero {m}"),
        (_, 1..10) => format!("{h} oh {m}"),
        _ => format!("{h} {m}"),
    })
}

/// How many times `sentence` says "ha", if it says nothing else.
pub fn laugh(sentence: &str) -> Option<usize> {
    let all: String = sentence.chars().filter(|c| c.is_alphanumeric()).collect();
    let n = all.len() / 2;
    (n > 0 && all.to_lowercase() == "ha".repeat(n)).then_some(n)
}

/// What [crate::filter::laugh] takes its "ha" from. At the end of a word the
/// model lets go of an open "ah": "Ha ha ha." was "How how how.". And the "ah"
/// of "hock" is its "uh" of "huck" to the ear: only that of "hack" is a "ha".
pub const HA: &str = "hˈæk.";

/// Whether `sentence` is a drawn-out "Noooo!" and nothing else.
pub fn cries(sentence: &str) -> bool {
    let all: String = sentence.chars().filter(|c| c.is_alphanumeric()).collect();
    let all = all.to_lowercase();
    let held = all.strip_prefix('n').unwrap_or_default();
    held.len() > 2 && held.bytes().all(|b| b == b'o')
}

/// What [crate::filter::cry] draws out. The model says one "o" as it says six,
/// and slowed down it breaks the word up.
pub const NO: &str = "nˈO!";

/// How many times as loud "Increasing volume by 33%." makes what comes after
/// it: 2.5 times for every 33%, which with its top bent is 6 dB, as in the game.
/// There 66% is 12 dB, and is the loudest it gets. Here that is 6 times and
/// nearly 10 dB: there is no more room, and past it words break up. None for any
/// other `sentence`.
pub fn louder(sentence: &str) -> Option<f32> {
    const MOST: f32 = 6.;
    let low = sentence.to_lowercase();
    let by = low.strip_prefix("increasing volume by ")?;
    let (n, unit) = by.split_at(by.find(|c: char| !c.is_ascii_digit())?);
    let unit = unit.trim_matches([' ', '.', '!', ':']);
    let n: f32 = n.parse().ok()?;
    ["%", "percent"]
        .contains(&unit)
        .then(|| 2.5_f32.powf(n / 33.).min(MOST))
}

/// The converter's `sounds`, with the words of [LONG_E] as the model says them
/// right: a long "ee" and no stress. Done to the sounds and not to the text, as
/// only the converter knows which "read" it is.
pub fn long_e(sounds: &str) -> String {
    let said = sounds.split(' ').map(|w| {
        let core = w.trim_matches(|c: char| c.is_ascii_punctuation() || "…—“”".contains(c));
        if LONG_E.contains(&core) {
            w.replace("ˈi", "iː")
        } else {
            w.to_string()
        }
    });
    said.collect::<Vec<_>>().join(" ")
}

/// Kokoro's sounds, each at its own number (`vocab` in the config.json of
/// hexgrad/Kokoro-82M). A space stands at a number with no sound; the real
/// one is 16.
const VOCAB: &str = r#" ;:,.!?  —…"()“” ̃ʣʥʦʨᵝꭧAI     O Q ST  W Yᵊabcdef hijklmnopqrstuvwxyzɑɐɒæ  βɔɕç ɖðʤə ɚɛɜ  ɟ ɡ      ɥ ɨɪʝ      ɯɰŋɳɲɴø ɸθœ  ɹ ɾɻ ʁɽʂʃʈʧ ʊʋ ʌɣɤ χʎ   ʒʔ       ˈˌː   ʰ ʲ    ↓ →↗↘   ᵻ"#;

/// The most sounds the model takes at once, without the two ends.
const MOST: usize = 509;

/// `sounds` as the model's numbers, in as many pieces as it needs. A sound
/// the model does not have is left out.
pub fn ids(sounds: &str) -> Vec<Vec<i64>> {
    let mut rest: Vec<i64> = sounds
        .chars()
        .filter_map(|c| {
            if c == ' ' {
                Some(16)
            } else {
                VOCAB.chars().position(|v| v == c).map(|i| i as i64)
            }
        })
        .collect();
    let mut out = Vec::new();
    while rest.len() > MOST {
        // at the last comma or the like, else between two words
        let at = |low: i64, high: i64| rest[..MOST].iter().rposition(|i| (low..=high).contains(i));
        let cut = at(1, 10)
            .filter(|c| *c > MOST / 4)
            .or_else(|| at(16, 16))
            .map_or(MOST, |c| c + 1);
        let more = rest.split_off(cut);
        out.push(std::mem::replace(&mut rest, more));
    }
    out.push(rest);
    // punctuation alone says nothing
    out.retain(|p| p.iter().any(|i| *i > 16));
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_cry_is_known() {
        for s in ["Noooooo!", "NOOOOO!", "nooo"] {
            assert!(cries(s), "{s}");
        }
        for s in ["No!", "Noo.", "Nooooope!", "Ooooo!", "Noooo way!", ""] {
            assert!(!cries(s), "{s}");
        }
        assert_eq!(ids(NO).concat().len(), NO.chars().count());
    }

    #[test]
    fn a_line_that_says_louder_is_known() {
        assert_eq!(louder("Increasing volume by 33%."), Some(2.5));
        for s in [
            "Increasing volume by 66%.",
            "Increasing volume by 300%.",
            "Increasing volume by 300 percent.",
        ] {
            assert_eq!(louder(s), Some(6.), "{s}");
        }
        for s in [
            "Reducing volume by 100%.",
            "Increasing volume by 33 tasks.",
            "Increasing volume by 33",
            "Increasing volume.",
        ] {
            assert_eq!(louder(s), None, "{s}");
        }
    }

    #[test]
    fn a_line_is_cut_after_its_sentences_and_colons() {
        assert_eq!(
            parts("Billing has finished. 3.5 GB left! Why?"),
            ["Billing has finished.", "3.5 GB left!", "Why?"]
        );
        assert_eq!(
            parts("It said \"no.\" Then main.rs broke"),
            ["It said \"no.\"", "Then main.rs broke"]
        );
        assert_eq!(parts("One\ntwo... three"), ["One", "two...", "three"]);
        assert_eq!(
            parts("Bugs found: 1. Resets at 14:09."),
            ["Bugs found:", "1.", "Resets at 14:09."]
        );
        assert_eq!(
            parts("Skins, e.g. Sparky, vs. “none.” Next (i.e. now)."),
            ["Skins, e.g. Sparky, vs. “none.”", "Next (i.e. now)."]
        );
        assert!(parts(" ... \n").is_empty());
    }

    #[test]
    fn words_the_converter_gets_wrong_are_spelt_out() {
        assert_eq!(
            spell("VS Code restarted."),
            "[VS](/vˌiˈɛs/) Code restarted."
        );
        assert_eq!(
            spell("Fix async, then Mk.5."),
            "Fix [async](/ˈAsˌɪŋk/), then [Mk](/mˈɑɹk/) 5."
        );
        assert_eq!(
            spell("2h 14m, 1h, 1.2M and 3k"),
            "2 hours 14 minutes, 1 hour, 1.2 million and 3 thousand"
        );
        for (written, said) in [
            ("3.5B. 4500B", "3.5 billion. 4500 billion"),
            (
                "3.5 GB of 32 GB, 1 GB",
                "3.5 gigabytes of 32 gigabytes, 1 gigabyte",
            ),
            ("120MB, 7d, 5 min.", "120 megabytes, 7 days, 5 minutes."),
            ("the 5h limit", "the 5 hour limit"),
            (
                "at 14:05, 9:00, 16:00.",
                "at 14 oh 5, 9 o'clock, 16 hundred.",
            ),
            ("00:00 12:00 00:30 00:05", "midnight noon zero 30 zero oh 5"),
            ("at Wed 13:10.", "at Wednesday 13 10."),
            ("GPT-5.5 Codex", "GPT 5.5 Codex"),
            ("main.rs crashed.", "main dot rs crashed."),
            ("a/x.json:", "a x dot [json](/ʤˈAsən/):"),
            // the marks around a word
            (
                "(3.5B) `2h` “main.rs”",
                "(3.5 billion) `2 hours` “main dot rs”",
            ),
            ("1,200 MB, 9:00 AM", "1,200 megabytes, 9 AM"),
            ("12:00 PM 9:05 AM", "12 PM 9 oh 5 AM"),
            // any case, the word's own case first, and a word with a point
            ("Ctrl ctrl CTRL's", "control control control's"),
            ("ME me", "[ME](/mˌi/) me"),
            (
                "VS. vs. e.g., vs",
                "[VS](/vˌiˈɛs/). versus for example, versus",
            ),
            ("Redis7 C#", "[Redis](/ɹˈɛdɪs/) 7 C sharp"),
            (".NET .env", "dot net dot env"),
            // names of several words
            ("Ctrl+Shift+A", "control Shift [A](/ˈA/)"),
            ("snake_case_name", "snake case name"),
            (
                "fix/login-bug src\\main.rs",
                "fix login-bug source main dot rs",
            ),
            ("cyberdeck-mk5", "cyberdeck [mk](/mˈɑɹk/) 5"),
            (
                "c---Work-proj-MyTheme marker-5521",
                "c Work proj MyTheme marker 5521",
            ),
            ("chatq-speech", "[chatq](/ʧˈæt kjˈu/) speech"),
            ("10-15 gpt-5.5-codex", "10 to 15 gpt 5.5 codex"),
        ] {
            assert_eq!(spell(written), said);
        }
        // near misses stay as they are
        for same in [
            "VSIX asyncify Mkdir",
            "items them AM M k h",
            "infM nanM v2h",
            "GB left, a min",
            "They sat. Sat there",
            "25:00 1:5 3:60 a:10",
            "v1.7.0 0.01 24/7 2027-01-02 15-10 -5% --:--",
            "built-in Wi-Fi Uh-oh C++ U+200D don't",
        ] {
            assert_eq!(spell(same), same);
        }
        assert_eq!(spell("[a](/b/) end"), "a (b) end");
        assert_eq!(spell("한글 title"), "한글 title");
    }

    #[test]
    fn a_laugh_is_known() {
        for (s, n) in [
            ("Ha Ha Ha.", 3),
            ("Haha!", 2),
            ("HA, ha… ha?", 3),
            ("Ha.", 1),
        ] {
            assert_eq!(laugh(s), Some(n), "{s}");
        }
        for s in ["Ha, funny.", "Aha!", "Hah.", "...", "한", "hahahah"] {
            assert_eq!(laugh(s), None, "{s}");
        }
        assert_eq!(ids(HA).concat().len(), HA.chars().count());
    }

    #[test]
    fn the_word_list_is_whole() {
        let lines = include_str!("words.tsv").lines();
        let rows: Vec<&str> = lines
            .filter(|l| !l.is_empty() && !l.starts_with("# "))
            .collect();
        assert_eq!(
            WORDS.len(),
            rows.len(),
            "a word twice, or a row with no tab"
        );
        for (word, how) in WORDS.iter() {
            assert!(!word.contains(' ') && !how.is_empty(), "{word}");
            let Some(sounds) = how.strip_prefix('/') else {
                assert!(how.is_ascii(), "{word}");
                continue;
            };
            let sounds = sounds.strip_suffix('/').expect(word);
            assert_eq!(
                ids(sounds).concat().len(),
                sounds.chars().count(),
                "{word}: a sound the model has not"
            );
        }
    }

    #[test]
    fn sounds_are_the_models_numbers() {
        assert_eq!(VOCAB.chars().count(), 178);
        // the first and last few, and one beside each gap
        for (c, n) in [
            (';', 1),
            ('?', 6),
            ('—', 9),
            ('A', 24),
            ('O', 31),
            ('ᵊ', 42),
            ('z', 68),
            ('ɡ', 92),
            ('ˈ', 156),
            ('ᵻ', 177),
        ] {
            assert_eq!(VOCAB.chars().position(|v| v == c), Some(n), "{c}");
        }
        assert_eq!(ids("hˈO O."), [[50, 156, 31, 16, 31, 4]]);
        assert_eq!(ids("h한O"), [[50, 31]]);
        assert!(ids(" ...").is_empty());
    }

    #[test]
    fn too_long_a_sentence_goes_in_pieces() {
        let p = ids(&"hO hO, ".repeat(200));
        assert!(p.len() > 1 && p.iter().all(|p| p.len() <= MOST));
        assert_eq!(
            p.iter().map(Vec::len).sum::<usize>(),
            1400,
            "nothing is lost"
        );
        assert_eq!(*p[0].last().unwrap(), 3, "cut after a comma");
        assert_eq!(
            *ids(&"hO ".repeat(300))[0].last().unwrap(),
            16,
            "else after a word"
        );
        assert_eq!(
            ids(&"h".repeat(1200))
                .iter()
                .map(Vec::len)
                .collect::<Vec<_>>(),
            [509, 509, 182]
        );
    }
}
