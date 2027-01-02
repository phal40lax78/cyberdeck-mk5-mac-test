// A chat's gear, as its card says it: the branch it is on, the model that
// answers and how full its context is. The collector puts them on the chat's
// row of data/overlay.json (`branch`, `modelSaid`, `ctx`); the panel's card,
// the desk device's and the phone's board word them by these, so that the
// three say the same.

use serde_json::{Value, json};

/// A token count as it is spoken, new: Format-ChatUsageCount's steps
/// (usagehist::format_count: `12.3k` to 99.9k, `123k` to 999k, `4.1M`, `123M`)
/// carried on to `B` from a billion, a trailing `.0` dropped (`45k`, not
/// `45.0k`).
pub fn count_words(n: i64) -> String {
    let n = n.max(0);
    if n < 1000 {
        return n.to_string();
    }
    let units = [(1_000, "k"), (1_000_000, "M"), (1_000_000_000, "B")];
    for (i, (div, unit)) in units.into_iter().enumerate() {
        // 99.95 and 999.5 of the unit: where the rounding of one step
        // reaches the next
        if n < div * 9995 / 100 {
            let t = (n * 10 + div / 2) / div;
            return if t % 10 == 0 {
                format!("{}{unit}", t / 10)
            } else {
                format!("{}.{}{unit}", t / 10, t % 10)
            };
        }
        if n < div * 9995 / 10 || i == units.len() - 1 {
            return format!("{}{unit}", (n + div / 2) / div);
        }
    }
    unreachable!("the last unit takes every count")
}

/// The percent of a chat's context left before its ceiling, floored, and
/// the tone it takes: `warning` at 30 or less, `critical` at 10 or less, else
/// none. None with no ceiling, where no percent is honest.
pub fn context_left(row: &Value) -> Option<(i64, Option<&'static str>)> {
    let c = row.get("ctx")?;
    let used = c.get("used")?.as_i64()?;
    let ceiling = c.get("ceiling")?.as_i64().filter(|&n| n > 0)?;
    // a turn overshoots the ceiling: none left, not less than none
    let left = ((ceiling - used).max(0) * 100 / ceiling).min(100);
    let tone = match left {
        ..=10 => Some("critical"),
        11..=30 => Some("warning"),
        _ => None,
    };
    Some((left, tone))
}

/// row["branch"] apart: the branch's name, or the commit's 7 hex digits with
/// true for a detached HEAD; None with no branch. The collector writes the
/// words (context.rs branch_words), which -Print keeps.
pub fn branch_parts(row: &Value) -> Option<(String, bool)> {
    let words = row.get("branch")?.as_str().filter(|w| !w.is_empty())?;
    Some(match words.strip_prefix("detached at ") {
        Some(hex) => (hex.to_string(), true),
        None => (
            words.strip_prefix("branch ").unwrap_or(words).to_string(),
            false,
        ),
    })
}

/// A chat's context as its card's marks say it.
pub struct ContextFigures {
    /// the share of the ceiling used, 1 at most; None with no ceiling
    pub used: Option<f64>,
    /// that ceiling is where the chat compacts
    pub compacts: bool,
    /// `190k / 250k`, or `155k` with no ceiling
    pub figures: String,
}

pub fn context_figures(row: &Value) -> Option<ContextFigures> {
    let c = row.get("ctx")?;
    let used = c.get("used")?.as_i64()?;
    let ceiling = c.get("ceiling").and_then(Value::as_i64).filter(|&n| n > 0);
    Some(ContextFigures {
        used: ceiling.map(|of| (used.max(0) as f64 / of as f64).min(1.0)),
        compacts: ceiling.is_some() && c["compacts"] == true,
        figures: match ceiling {
            Some(of) => format!("{} / {}", count_words(used), count_words(of)),
            None => count_words(used),
        },
    })
}

/// The longest of each: a model's name, and a branch's.
const MODEL: usize = 24;
const BRANCH: usize = 40;

/// What a card elsewhere (the desk device, the phone) draws of it, each part
/// left out where the row has none: `m` the model, `b` the branch (`det` with
/// a detached HEAD's hex digits), and `ctx` with what is used (`u`), its
/// ceiling (`of`) and the share of it in percent, the tone (`warning`,
/// `critical`) and whether the chat compacts there (`c`). None for a row that
/// says none of them.
pub fn gear(row: &Value) -> Option<Value> {
    let mut out = json!({});
    if let Some(m) = row["modelSaid"].as_str().filter(|m| !m.is_empty()) {
        out["m"] = cut(m, MODEL).into();
    }
    if let Some((name, detached)) = branch_parts(row) {
        out["b"] = cut(&name, BRANCH).into();
        if detached {
            out["det"] = true.into();
        }
    }
    if let Some(c) = context_figures(row) {
        let (used, of) = c.figures.split_once(" / ").unwrap_or((&c.figures, ""));
        let mut ctx = json!({ "u": used });
        if let Some(share) = c.used {
            ctx["of"] = of.into();
            ctx["pct"] = json!((share * 100.0).round() as i64);
        }
        if let Some((_, Some(tone))) = context_left(row) {
            ctx["tone"] = tone.into();
        }
        if c.compacts {
            ctx["c"] = true.into();
        }
        out["ctx"] = ctx;
    }
    out.as_object()
        .is_some_and(|o| !o.is_empty())
        .then_some(out)
}

/// The first `max` characters, an ellipsis for the last where it is longer.
fn cut(text: &str, max: usize) -> String {
    if text.chars().count() <= max {
        return text.to_string();
    }
    let mut out: String = text.chars().take(max - 1).collect();
    out.push('\u{2026}');
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_rows_gear_is_what_it_says_and_nothing_more() {
        let row = json!({"modelSaid": "Opus 5.6", "branch": "branch main",
            "ctx": {"used": 190_000, "ceiling": 250_000, "compacts": true}});
        assert_eq!(
            gear(&row),
            Some(json!({"m": "Opus 5.6", "b": "main", "ctx":
                {"u": "190k", "of": "250k", "pct": 76, "tone": "warning", "c": true}}))
        );
        // no ceiling known: the figure alone, no share and no tone
        let bare = json!({"ctx": {"used": 155_000, "ceiling": null, "compacts": false}});
        assert_eq!(gear(&bare), Some(json!({"ctx": {"u": "155k"}})));
        let off = json!({"branch": "detached at 1a2b3c4"});
        assert_eq!(gear(&off), Some(json!({"b": "1a2b3c4", "det": true})));
        assert_eq!(gear(&json!({"branch": "", "modelSaid": ""})), None);
        let long = gear(&json!({"branch": format!("branch {}", "b".repeat(90))})).unwrap();
        assert_eq!(long["b"].as_str().unwrap().chars().count(), BRANCH);
    }
}
