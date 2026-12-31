//! A line's text on its way to the model: its sentences, the words the
//! converter gets wrong, and the sounds as the model's numbers.

/// `text` in sentences, so that the first is heard while the rest is made.
pub fn sentences(text: &str) -> Vec<String> {
    let mut out = vec![String::new()];
    let mut end = false;
    for c in text.chars() {
        if c == '\n' || (end && c.is_whitespace()) {
            out.push(String::new());
            end = false;
            continue;
        }
        end = matches!(c, '.' | '!' | '?') || (end && matches!(c, '"' | '\'' | ')'));
        out.last_mut().unwrap().push(c);
    }
    out.into_iter()
        .map(|s| s.trim().to_string())
        .filter(|s| s.chars().any(char::is_alphanumeric))
        .collect()
}

/// Words the converter says wrong, with their sounds.
const WORDS: [(&str, &str); 3] = [("VS", "vˌiˈɛs"), ("async", "ˈAsˌɪŋk"), ("Mk", "mˈɑɹk")];

/// A sentence as the converter should get it: the words of [WORDS] with their
/// sounds, and "2h 14m", "1.2M" and "3k" in words.
pub fn spell(sentence: &str) -> String {
    // the converter reads [word](/sounds/) as an order, and a chat's name may
    // look like one
    let plain = sentence.replace(['[', ']'], " ");
    let words = plain.split_whitespace().map(|w| {
        let core = w.trim_end_matches(['.', ',', '!', '?', ';', ':', ')']);
        let tail = &w[core.len()..];
        if let Some((word, rest)) = WORDS
            .iter()
            .find_map(|(k, s)| Some((format!("[{k}](/{s}/)"), core.strip_prefix(k)?)))
        {
            // "Mk.5" is "Mk" and "5"
            let rest = rest.strip_prefix('.').unwrap_or(rest);
            if rest.is_empty() {
                return word + tail;
            }
            if rest.bytes().all(|b| b.is_ascii_digit()) {
                return format!("{word} {rest}{tail}");
            }
        }
        let unit = core.chars().last().and_then(|c| {
            Some(match c {
                'h' => ("hour", true),
                'm' => ("minute", true),
                's' => ("second", true),
                'k' => ("thousand", false),
                'M' => ("million", false),
                _ => return None,
            })
        });
        if let Some((name, many)) = unit {
            let n = &core[..core.len() - 1];
            if n.starts_with(|c: char| c.is_ascii_digit()) && n.parse::<f32>().is_ok() {
                let s = if many && n != "1" { "s" } else { "" };
                return format!("{n} {name}{s}{tail}");
            }
        }
        w.to_string()
    });
    words.collect::<Vec<_>>().join(" ")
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
    fn a_line_is_cut_after_its_sentences() {
        assert_eq!(
            sentences("Billing has finished. 3.5 GB left! Why?"),
            ["Billing has finished.", "3.5 GB left!", "Why?"]
        );
        assert_eq!(
            sentences("It said \"no.\" Then main.rs broke"),
            ["It said \"no.\"", "Then main.rs broke"]
        );
        assert_eq!(sentences("One\ntwo... three"), ["One", "two...", "three"]);
        assert!(sentences(" ... \n").is_empty());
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
        // near misses stay as they are
        for same in ["VSIX asyncio Mkdir", "items them AM M k h", "infM nanM v2h"] {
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
