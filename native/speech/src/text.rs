//! A line's text on its way to the model: its sentences, the words the
//! converter gets wrong, and the sounds as the model's numbers.

/// `text` in the parts that are said apart: the first is heard while the rest is
/// made. They are its sentences, and what stands before a colon, for which the
/// model makes no pause ([crate::filter::pause]).
pub fn parts(text: &str) -> Vec<String> {
    let mut out = vec![String::new()];
    let mut end = false;
    for c in text.chars() {
        if c == '\n' || (end && c.is_whitespace()) {
            out.push(String::new());
            end = false;
            continue;
        }
        end = matches!(c, '.' | '!' | '?' | ':') || (end && matches!(c, '"' | '\'' | ')'));
        out.last_mut().unwrap().push(c);
    }
    out.into_iter()
        .map(|s| s.trim().to_string())
        .filter(|s| s.chars().any(char::is_alphanumeric))
        .collect()
}

/// Words said wrong, with the sounds that put them right. The converter has most
/// of them wrong. "please" it has right, and the model opens its "ee" to "ay" at
/// the start of a sentence; without the stress and with a long "ee" it does not.
const WORDS: [(&str, &str); 11] = [
    ("VS", "vˌiˈɛs"),
    ("async", "ˈAsˌɪŋk"),
    ("Mk", "mˈɑɹk"),
    ("please", "pliːz"),
    ("Please", "pliːz"),
    ("JSON", "ʤˈAsən"),
    ("json", "ʤˈAsən"),
    ("README", "ɹˈidmˌi"),
    ("TODO", "tədˈu"),
    ("NOOOOO", "nˈO"),
    ("Noooooo", "nˈO"),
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

/// A sentence as the converter should get it: the words of [WORDS] with their
/// sounds, and figures, times and file names as they are read aloud.
pub fn spell(sentence: &str) -> String {
    // the converter reads [word](/sounds/) as an order, and a chat's name may
    // look like one
    let plain = sentence.replace(['[', ']'], " ");
    let words: Vec<&str> = plain.split_whitespace().collect();
    let said = words.iter().enumerate().map(|(i, w)| {
        let core = core_of(w);
        let before = i.checked_sub(1).map_or("", |b| words[b]);
        let after = words.get(i + 1).map_or("", |a| core_of(a));
        say(core, before, after).map_or(w.to_string(), |s| s + &w[core.len()..])
    });
    said.collect::<Vec<_>>().join(" ")
}

/// A word without the marks after it.
fn core_of(w: &str) -> &str {
    w.trim_end_matches(['.', ',', '!', '?', ';', ':', ')'])
}

fn is_number(w: &str) -> bool {
    w.starts_with(|c: char| c.is_ascii_digit()) && w.parse::<f32>().is_ok()
}

/// How `core` is said between the words `before` and `after`, if not as it is
/// written.
fn say(core: &str, before: &str, after: &str) -> Option<String> {
    if let Some((word, rest)) = WORDS
        .iter()
        .find_map(|(k, s)| Some((format!("[{k}](/{s}/)"), core.strip_prefix(k)?)))
    {
        // "Mk.5" is "Mk" and "5"
        let rest = rest.strip_prefix('.').unwrap_or(rest);
        if rest.is_empty() {
            return Some(word);
        }
        if rest.bytes().all(|b| b.is_ascii_digit()) {
            return Some(format!("{word} {rest}"));
        }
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
        return Some(t);
    }
    if let Some((_, day)) = DAYS.iter().find(|(d, _)| *d == core) {
        return time(after).map(|_| day.to_string());
    }
    // "GPT-5.5": after a hyphen the converter leaves the point out
    if let Some((name, n)) = core.rsplit_once('-')
        && n.contains('.')
        && is_number(n)
        && name.ends_with(|c: char| c.is_ascii_alphabetic())
    {
        return Some(format!("{name} {n}"));
    }
    // "main.rs", but not "e.g"
    let (name, end) = core.rsplit_once('.')?;
    let file = name.len() > 1
        && name.ends_with(|c: char| c.is_ascii_alphanumeric())
        && end.starts_with(|c: char| c.is_ascii_alphabetic())
        && end.bytes().all(|b| b.is_ascii_alphanumeric());
    file.then(|| format!("{} dot {}", spell(name), spell(end)))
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
            ("a/x.json:", "a/x dot [json](/ʤˈAsən/):"),
            ("Please. Be pleased.", "[Please](/pliːz/). Be pleased."),
        ] {
            assert_eq!(spell(written), said);
        }
        // near misses stay as they are
        for same in [
            "VSIX asyncio Mkdir",
            "items them AM M k h",
            "infM nanM v2h",
            "GB left, a min",
            "They sat. Sat there",
            "25:00 1:5 3:60 a:10",
            "e.g. v1.7.0 0.01 mk-5",
        ] {
            assert_eq!(spell(same), same);
        }
        assert_eq!(spell("[a](/b/) end"), "a (/b/) end");
        assert_eq!(spell("한글 title"), "한글 title");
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
