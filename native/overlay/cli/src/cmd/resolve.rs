//! Which chat a typed target means ([Resolve-ChatqTarget](src/queue.ps1),
//! which chatq still runs in the shell; this is chatchanges' way to it).

use super::rows::{self, Ctx};
use chatq_core::live::index::IndexRow;
use icu_normalizer::ComposingNormalizer;
use regex::Regex;
use std::collections::HashMap;
use std::sync::LazyLock;

/// One limit window: chats this close cannot be told apart by their age.
const WINDOW_HOURS: i64 = 5;

static ID: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"^[0-9a-fA-F]{6,}(-[0-9a-fA-F-]*)?$").expect("the id pattern"));
static WORD: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"^[\p{L}\p{Nd}]$").expect("the letter pattern"));

fn nfc(text: &str) -> String {
    ComposingNormalizer::new_nfc().normalize(text).into_owned()
}

/// ConvertTo-ChatqNorm: composed, one space between words. macOS types Hangul
/// decomposed, the transcript holds it composed.
fn norm(text: &str) -> String {
    nfc(text).split_whitespace().collect::<Vec<_>>().join(" ")
}

/// Character pairs of each word, padded so a word's ends count too.
fn bigrams(text: &str) -> HashMap<(char, char), i64> {
    let spaced: String = nfc(text)
        .chars()
        .map(|c| {
            let low = c.to_lowercase().next().unwrap_or(c);
            let mut buf = [0; 4];
            // past U+FFFF PowerShell sees two units, neither a letter
            if u32::from(low) <= 0xFFFF && WORD.is_match(low.encode_utf8(&mut buf)) {
                low
            } else {
                ' '
            }
        })
        .collect();
    let mut out = HashMap::new();
    for word in spaced.split_whitespace() {
        let p: Vec<char> = std::iter::once(' ')
            .chain(word.chars())
            .chain(std::iter::once(' '))
            .collect();
        for pair in p.windows(2) {
            *out.entry((pair[0], pair[1])).or_insert(0) += 1;
        }
    }
    out
}

fn cosine(a: &HashMap<(char, char), i64>, b: &HashMap<(char, char), i64>) -> f64 {
    let dot: i64 = a.iter().map(|(k, n)| n * b.get(k).unwrap_or(&0)).sum();
    if dot == 0 {
        return 0.0;
    }
    let square = |m: &HashMap<(char, char), i64>| m.values().map(|n| n * n).sum::<i64>() as f64;
    dot as f64 / (square(a).sqrt() * square(b).sqrt())
}

/// Get-ChatqRelevance with no prompt: 0.6 on the title, 0.4 on the chat's own
/// prompts.
fn relevance(row: &IndexRow, typed: &str) -> f64 {
    let asked = bigrams(typed);
    let body: Vec<&str> = row
        .first
        .iter()
        .chain(&row.last)
        .map(String::as_str)
        .collect();
    let score = 0.6 * cosine(&asked, &bigrams(&row.title))
        + 0.4 * cosine(&asked, &bigrams(&body.join(" ")));
    (score * 1000.0).round_ties_even() / 1000.0
}

/// Test-ChatqTitleEquals: the index clips a long title with '...', so its
/// stem counts.
fn title_is(title: &str, typed: &str) -> bool {
    let t = norm(title).to_lowercase();
    let typed = typed.to_lowercase();
    t == typed
        || (t.encode_utf16().count() > 10
            && t.strip_suffix("...")
                .is_some_and(|stem| typed.starts_with(stem)))
}

/// The one chat meant, or why none is. An id is that chat; otherwise the
/// exact title, then the title holding it, then every word - this project
/// first; nothing matched is a guess among this project's chats. Of several,
/// the newest, unless others were active within 5 h of it: then the most
/// relevant.
pub fn resolve(
    ctx: &Ctx,
    rows: Vec<IndexRow>,
    target: &str,
    all_projects: bool,
) -> Result<IndexRow, String> {
    let typed = norm(target.trim().trim_matches(['\'', '"']));
    if typed.is_empty() {
        return Err("no target given".into());
    }
    let all: Vec<IndexRow> = rows
        .into_iter()
        .filter(|r| !r.hidden && r.title != "(empty)")
        .collect();
    if all.is_empty() {
        return Err("no chats found on this machine".into());
    }
    // naming a Copilot chat says why, rather than quietly taking another
    let pick = |row: &IndexRow| {
        if rows::same(&row.provider, "copilot") {
            Err(format!(
                "'{}' is a Copilot Chat session of VS Code - only a chat started in Copilot CLI can be resumed, so nothing can deliver a prompt to it. Type more of the title to pick a Claude, Codex, Antigravity or Copilot CLI chat.",
                row.title
            ))
        } else {
            Ok(row.clone())
        }
    };
    if ID.is_match(&typed) {
        let low = typed.to_lowercase();
        let hit: Vec<&IndexRow> = all
            .iter()
            .filter(|r| r.id.to_lowercase().starts_with(&low))
            .collect();
        match hit.len() {
            // 'facade' is a fine title and valid hex
            0 => {}
            1 => return pick(hit[0]),
            n => return Err(format!("'{typed}' starts {n} chat ids - type more of it")),
        }
    }
    let here = rows::scope(&ctx.cwd, ctx.fl);
    let mut mine: Vec<&IndexRow> = all
        .iter()
        .filter(|r| all_projects || rows::in_project(r, &here))
        .collect();
    let no_project = mine.is_empty();
    if no_project {
        mine = all.iter().collect();
    }
    let mut pools = vec![mine.clone()];
    if !all_projects && !no_project {
        pools.push(all.iter().collect());
    }
    let low = typed.to_lowercase();
    let words: Vec<&str> = low.split(' ').collect();
    let mut found: Vec<&IndexRow> = Vec::new();
    'pools: for pool in &pools {
        for tier in 0..3 {
            found = pool
                .iter()
                .copied()
                .filter(|r| match tier {
                    0 => title_is(&r.title, &typed),
                    1 => norm(&r.title).to_lowercase().contains(&low),
                    _ => {
                        let t = norm(&r.title).to_lowercase();
                        words.len() > 1 && words.iter().all(|w| t.contains(w))
                    }
                })
                .collect();
            if !found.is_empty() {
                break 'pools;
            }
        }
    }
    if found.is_empty() {
        if no_project && !all_projects {
            return Err(format!(
                "no chat title matches '{typed}', and this folder is not a project - cd into the project, type more of the title, or add -AllProjects to guess across all of them"
            ));
        }
        found = mine
            .into_iter()
            .filter(|r| {
                ["claude", "codex", "antigravity", "copilotcli"]
                    .iter()
                    .any(|p| rows::same(&r.provider, p))
            })
            .collect();
        if found.is_empty() {
            return Err(format!(
                "no chat title matches '{typed}', and this project has no Claude, Codex, Antigravity or Copilot CLI chat to guess from"
            ));
        }
    }
    found.sort_by_key(|r| std::cmp::Reverse(ctx.when(r)));
    let newest = ctx.when(found[0]);
    let close: Vec<&IndexRow> = found
        .into_iter()
        .filter(|r| match (newest, ctx.when(r)) {
            (Some(a), Some(b)) => a - b <= chrono::Duration::hours(WINDOW_HOURS),
            _ => true,
        })
        .collect();
    if close.len() == 1 {
        return pick(close[0]);
    }
    let mut best = close[0];
    let mut score = relevance(best, &typed);
    for r in &close[1..] {
        let s = relevance(r, &typed);
        if s > score {
            (best, score) = (r, s);
        }
    }
    pick(best)
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    /// native/vectors/cli-resolve.json: the chat each target means, or why
    /// there is none.
    #[test]
    fn the_chat_meant_is_the_powershells() {
        rows::test::replay("cli-resolve", |dir, fl, input, now| {
            let ctx = rows::test::ctx(dir, fl, input["cwd"].as_str().unwrap(), now);
            let rows = rows::test::rows(dir, &input["chats"], now);
            let target = input["target"].as_str().unwrap();
            let got = resolve(&ctx, rows, target, input["allProjects"] == true);
            json!(got.map_or_else(|why| why, |row| row.id))
        });
    }

    #[test]
    fn hangul_typed_decomposed_reads_composed() {
        assert_eq!(norm("  \u{1112}\u{1161}\u{11AB}  a "), "\u{D55C} a");
    }
}
