//! The copilot provider of the index, VS Code's Copilot Chat: its `Discover`,
//! `Describe`, `IsEmpty` and the workspace's name, over VS Code's User folder
//! (native/vectors/cli-find.json). The console's sync never asks for it: the
//! commands of chatq-cli do.

use super::Rec;
use super::scan::{self, Found};
use crate::types::Env;
use crate::words::format_title;
use chatq_core::autoscan::read::is_noise_in;
use chatq_core::describe::{distinct_run, read_all_text};
use chatq_core::live::tail::read_chunk_in;
use chatq_core::time::{Flavour, Instant};
use chatq_core::transcript::{get_json_string, like_has, net_trim, squash, unescape_json};
use regex::Regex;
use serde_json::Value;
use std::collections::HashSet;
use std::fs::File;
use std::io::{BufRead, BufReader};
use std::path::{Path, PathBuf};
use std::sync::LazyLock;

const COUNT: usize = 3;
/// The chunk read's default size.
const CHUNK: u64 = 524_288;
/// A session file no bigger than this can be one with no request yet.
const GHOST: i64 = 65_536;

fn regex(pattern: &str) -> Regex {
    Regex::new(pattern).expect("a copilot pattern")
}

/// What was typed, in a request of the session's JSON.
static PROMPT: LazyLock<Regex> =
    LazyLock::new(|| regex(r#""message":\s*\{\s*"text":\s*"((?:[^"\\]|\\.)*)""#));
/// PowerShell's `-match` takes no case.
static LAST_AT: LazyLock<Regex> = LazyLock::new(|| regex(r#"(?i)"lastMessageDate":\s*(\d+)"#));
static MADE_AT: LazyLock<Regex> = LazyLock::new(|| regex(r#"(?i)"creationDate":\s*(\d+)"#));
static NO_REQUESTS: LazyLock<Regex> = LazyLock::new(|| regex(r#"(?i)"requests":\s*\[\s*\]"#));

/// A chat file's id, and whether it is the log of changes (`.jsonl`) VS Code
/// keeps since 1.109, not the whole chat as one JSON (`.json`).
fn chat_file(name: &str) -> Option<(&str, bool)> {
    let (id, ext) = name.rsplit_once('.')?;
    let log = ext.eq_ignore_ascii_case("jsonl");
    (log || ext.eq_ignore_ascii_case("json")).then_some((id, log))
}

fn is_log(path: &Path) -> bool {
    let name = path.file_name().map(|n| n.to_string_lossy());
    name.is_some_and(|n| chat_file(&n).is_some_and(|(_, log)| log))
}

/// The two folders chats lie under: a folder's or a workspace's, and those of
/// a window with no folder open (VS Code's chatSessionStore.ts).
pub(crate) fn roots(code_user: &Path) -> [PathBuf; 2] {
    [
        code_user.join("workspaceStorage"),
        code_user
            .join("globalStorage")
            .join("emptyWindowChatSessions"),
    ]
}

/// `workspaceStorage/<hash>/chatSessions/<id>.json` and `.jsonl`, and
/// `globalStorage/emptyWindowChatSessions/<id>` as those; where a chat has
/// both in one folder, the log alone, which is the one VS Code reads.
///
/// VS Code copies the chats of a window with no folder into the folder opened
/// in it, and leaves them where they were. Each copy is listed: from then on
/// they are written to apart, and one id names them all to `chatrm`.
pub(super) fn discover(code_user: &Path) -> Vec<Found> {
    let [root, empty] = roots(code_user);
    let mut dirs: Vec<PathBuf> = (scan::list(&root).dirs.into_iter())
        .map(|(hash, _)| root.join(hash).join("chatSessions"))
        .collect();
    dirs.push(empty);
    let mut out = Vec::new();
    for dir in dirs {
        let files = scan::list(&dir).files;
        let logs: HashSet<String> = (files.iter())
            .filter_map(|(name, _)| chat_file(name).filter(|(_, log)| *log))
            .map(|(id, _)| id.to_lowercase())
            .collect();
        for (name, md) in files {
            let Some((id, log)) = chat_file(&name) else {
                continue;
            };
            if !log && logs.contains(&id.to_lowercase()) {
                continue;
            }
            let Ok(modified) = md.modified() else {
                continue;
            };
            let mtime = Instant::from(modified);
            out.push(Found {
                path: dir.join(&name),
                base: id.to_string(),
                size: i64::try_from(md.len()).unwrap_or(i64::MAX),
                ticks: crate::cutoff::ticks_of_instant(mtime),
                mtime,
            });
        }
    }
    out
}

/// A session no prompt was ever sent in (the provider's `IsEmpty`).
pub(super) fn is_empty(path: &Path, len: i64, fl: Flavour) -> bool {
    if len > GHOST {
        return false;
    }
    if is_log(path) {
        return Log::read(path).is_some_and(|l| l.empty());
    }
    read_all_text(path, fl).is_some_and(|t| NO_REQUESTS.is_match(&t))
}

/// What a chat's log of changes comes to. Each line is one: 0 the whole chat,
/// 1 a value set, 2 a list cut at `i` and added to, 3 a value taken away, at
/// the path `k` (VS Code's objectMutationLog.ts and chatSessionOperationLog.ts).
#[derive(Default)]
struct Log {
    /// the whole chat was given, which every other line builds on
    begun: bool,
    /// a line that did not read, or is of no kind known here
    odd: bool,
    title: String,
    made: Option<i64>,
    asks: Vec<Ask>,
    /// a prompt was queued in it once
    queued: bool,
}

/// One prompt of the chat, and when it was sent (Unix ms).
struct Ask {
    text: String,
    at: Option<i64>,
}

fn said_in(message: &Value) -> String {
    let text = message.as_str().or_else(|| message["text"].as_str());
    text.unwrap_or_default().to_string()
}

fn ask_of(request: &Value) -> Ask {
    Ask {
        text: said_in(&request["message"]),
        at: request["timestamp"].as_i64(),
    }
}

fn asks_in(requests: &Value) -> impl Iterator<Item = Ask> {
    requests.as_array().into_iter().flatten().map(ask_of)
}

impl Log {
    /// None where the file will not read.
    fn read(path: &Path) -> Option<Log> {
        let mut log = Log::default();
        for line in BufReader::new(File::open(path).ok()?).split(b'\n') {
            let line = line.ok()?;
            if line.is_empty() {
                continue;
            }
            match serde_json::from_slice::<Value>(&line) {
                Ok(v) => log.change(&v),
                Err(_) => log.odd = true,
            }
        }
        Some(log)
    }

    fn change(&mut self, line: &Value) {
        let v = &line["v"];
        let kind = line["kind"].as_u64();
        if kind == Some(0) {
            self.begun = true;
            self.title = v["customTitle"].as_str().unwrap_or_default().to_string();
            self.made = v["creationDate"].as_i64();
            self.asks = asks_in(&v["requests"]).collect();
            self.queued |= asks_in(&v["pendingRequests"]).next().is_some();
            return;
        }
        let (Some(1..=3), Some(path)) = (kind, line["k"].as_array()) else {
            self.odd = true;
            return;
        };
        let key = |i: usize| path.get(i).and_then(Value::as_str);
        match (key(0), path.len()) {
            (Some("customTitle"), 1) => {
                self.title = v.as_str().unwrap_or_default().to_string();
            }
            (Some("creationDate"), 1) => self.made = v.as_i64(),
            (Some("pendingRequests"), _) => self.queued = true,
            (Some("requests"), 1) => {
                // only a push keeps what is there, up to its `i`
                let kept = match (kind, line["i"].as_u64()) {
                    (Some(2), Some(i)) => i as usize,
                    (Some(2), None) => usize::MAX,
                    _ => 0,
                };
                self.asks.truncate(kept);
                self.asks.extend(asks_in(v));
            }
            (Some("requests"), n) => {
                let at = path[1].as_u64().map(|i| i as usize);
                let Some(ask) = at.and_then(|i| self.asks.get_mut(i)) else {
                    return;
                };
                match (n, key(2), key(3)) {
                    (2, ..) => *ask = ask_of(v),
                    (3, Some("message"), _) | (4, Some("message"), Some("text")) => {
                        ask.text = said_in(v);
                    }
                    (3, Some("timestamp"), _) => ask.at = v.as_i64(),
                    _ => {}
                }
            }
            _ => {}
        }
    }

    /// No prompt was ever sent, as far as every line of it says.
    fn empty(&self) -> bool {
        self.begun && !self.odd && !self.queued && self.asks.is_empty()
    }
}

fn prompts(text: &str, fl: Flavour) -> Vec<String> {
    if !like_has(text, "\"message\"", fl) {
        return Vec::new();
    }
    distinct_run(
        PROMPT
            .captures_iter(text)
            .filter_map(|m| shown(&unescape_json(&m[1], fl), fl))
            .collect(),
    )
}

/// A prompt on one line; None for one that is no prompt of the user's.
fn shown(said: &str, fl: Flavour) -> Option<String> {
    let said = squash(said);
    let said = net_trim(&said);
    (!said.is_empty() && !is_noise_in(said, fl)).then(|| said.to_string())
}

fn last_few(all: &[String]) -> Vec<String> {
    all[all.len().saturating_sub(COUNT)..].to_vec()
}

/// The folder a chat belongs to, by its leaf name; its storage folder's own
/// where none is named, and "" for a chat of a window with no folder.
fn group_of(chat: &Path, fl: Flavour) -> Option<String> {
    let dir = chat.parent()?;
    let named = |n: &str| dir.file_name().is_some_and(|d| d.eq_ignore_ascii_case(n));
    if named("emptyWindowChatSessions") {
        return Some(String::new());
    }
    Some(workspace_name(dir.parent()?, fl))
}

fn workspace_name(storage: &Path, fl: Flavour) -> String {
    let own = storage
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_default();
    read_all_text(&storage.join("workspace.json"), fl)
        .and_then(|t| serde_json::from_str::<Value>(&t).ok())
        .and_then(|v| v.get("folder")?.as_str().map(unescape_uri))
        .filter(|u| !u.is_empty())
        .map_or(own, |u| scan::split_leaf(&u))
}

/// `[Uri]::UnescapeDataString`: each `%XX` a byte of UTF-8; one that is no
/// hex stays as it lies.
fn unescape_uri(text: &str) -> String {
    let b = text.as_bytes();
    let hex = |i: usize| b.get(i).and_then(|&c| char::from(c).to_digit(16));
    let mut out = Vec::with_capacity(b.len());
    let mut i = 0;
    while i < b.len() {
        match (b[i], hex(i + 1), hex(i + 2)) {
            (b'%', Some(h), Some(l)) => {
                out.push((h * 16 + l) as u8);
                i += 3;
            }
            (c, ..) => {
                out.push(c);
                i += 1;
            }
        }
    }
    String::from_utf8_lossy(&out).into_owned()
}

/// `Describe`: None where the file will not read.
pub(super) fn describe(f: &Found, env: &Env) -> Option<Rec> {
    let fl = env.fl;
    if is_log(&f.path) {
        let log = Log::read(&f.path).filter(|l| l.begun)?;
        let asks = log.asks.iter();
        let all = distinct_run(asks.filter_map(|a| shown(&a.text, fl)).collect());
        let when = log.asks.iter().rev().find_map(|a| a.at).or(log.made);
        let first = all.iter().take(COUNT).cloned().collect();
        return rec(f, log.title, when, first, last_few(&all), fl);
    }
    let c = read_chunk_in(&f.path, CHUNK, fl)?;
    let split = c.split;
    let mut head = c.head;
    let mut meta = if split { c.tail } else { head.clone() };
    let first_of = |t: &str| -> Vec<String> { prompts(t, fl).into_iter().take(COUNT).collect() };
    let last_of = |t: &str| -> Vec<String> { last_few(&prompts(t, fl)) };
    let (mut first, mut last) = (first_of(&head), last_of(&meta));
    if first.is_empty() && split {
        head = read_all_text(&f.path, fl)?;
        meta = head.clone();
        first = first_of(&head);
        last = last_of(&meta);
    }
    let title = get_json_string(&meta, "customTitle").unwrap_or_default();
    let when = [&*LAST_AT, &*MADE_AT]
        .into_iter()
        .find_map(|rx| rx.captures(&meta))
        .and_then(|m| m[1].parse::<i64>().ok());
    rec(f, unescape_json(&title, fl), when, first, last, fl)
}

/// The chat's record: `title` as VS Code has it, or its first prompt, and
/// `when` in Unix ms, or the file's own time.
fn rec(
    f: &Found,
    title: String,
    when: Option<i64>,
    first: Vec<String>,
    last: Vec<String>,
    fl: Flavour,
) -> Option<Rec> {
    let (title, titled) = if title.is_empty() {
        (first.first().cloned().unwrap_or_default(), "first message")
    } else {
        (title, "renamed")
    };
    let when = when
        .and_then(Instant::from_timestamp_millis)
        .unwrap_or(f.mtime);
    Some(Rec {
        id: f.base.clone(),
        title: format_title(&title, 60),
        titled,
        group: group_of(&f.path, fl)?,
        cwd: None,
        hidden: false,
        when,
        first,
        last,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    /// A storage folder of the case's own, and its `chatSessions`.
    fn chats(name: &str) -> (PathBuf, PathBuf) {
        let user = crate::host::test_data().join(format!("index-copilot-{name}"));
        let _ = std::fs::remove_dir_all(&user);
        let dir = user.join("workspaceStorage/h1/chatSessions");
        std::fs::create_dir_all(&dir).unwrap();
        let ws = json!({"folder": "file:///c%3A/w/My%20App"}).to_string();
        std::fs::write(user.join("workspaceStorage/h1/workspace.json"), ws).unwrap();
        (user, dir)
    }

    fn put(dir: &Path, name: &str, lines: &[Value]) -> PathBuf {
        let text: String = lines.iter().map(|l| format!("{l}\n")).collect();
        let path = dir.join(name);
        std::fs::write(&path, text).unwrap();
        path
    }

    fn ask(text: &str, at: i64) -> Value {
        json!({"requestId": text, "timestamp": at, "message": {"text": text, "parts": []}})
    }

    #[test]
    fn a_log_of_changes_is_read_as_vs_code_reads_it() {
        let (user, dir) = chats("log");
        let said_back = json!([{"value": "\"message\":{\"text\":\"no\"}"}]);
        put(
            &dir,
            "a.jsonl",
            &[
                json!({"kind": 0, "v": {"creationDate": 1_000, "requests": [ask("one", 2_000)]}}),
                json!({"kind": 2, "k": ["requests"], "v": [ask("gone", 3_000), ask("too", 4_000)]}),
                json!({"kind": 1, "k": ["requests", 0, "response"], "v": said_back}),
                // sent again from the second on
                json!({"kind": 2, "k": ["requests"], "i": 1,
                    "v": [ask("two", 5_000), ask("three", 6_000)]}),
                json!({"kind": 2, "k": ["requests"], "v": [ask("4", 7_000)]}),
                json!({"kind": 1, "k": ["requests", 3, "message", "text"], "v": "four"}),
                json!({"kind": 1, "k": ["customTitle"], "v": "Named \"so\""}),
            ],
        );
        // the older file of the same chat is not a second one
        put(&dir, "a.json", &[json!({"requests": [ask("old", 1)]})]);
        put(&dir, "b.json", &[json!({"requests": [ask("flat", 1)]})]);
        put(&dir, "c.txt", &[json!({})]);
        let found = discover(&user);
        let mut names: Vec<_> = (found.iter())
            .map(|f| f.path.file_name().unwrap().to_string_lossy().into_owned())
            .collect();
        names.sort();
        assert_eq!(names, ["a.jsonl", "b.json"]);
        let env = Env::real(Flavour::Desktop);
        let a = found.iter().find(|f| f.base == "a").unwrap();
        let r = describe(a, &env).unwrap();
        assert_eq!((r.title.as_str(), r.titled), ("Named \"so\"", "renamed"));
        assert_eq!(r.first, ["one", "two", "three"]);
        assert_eq!(r.last, ["two", "three", "four"]);
        assert_eq!(r.when.timestamp_millis(), 7_000);
        assert_eq!(r.group, "My App");
        // the name taken away again: the first prompt
        let gone = json!({"kind": 3, "k": ["customTitle"]});
        let more = format!("{}{gone}\n", std::fs::read_to_string(&a.path).unwrap());
        std::fs::write(&a.path, more).unwrap();
        let r = describe(a, &env).unwrap();
        assert_eq!((r.title.as_str(), r.titled), ("one", "first message"));
    }

    #[test]
    fn a_chat_of_a_window_with_no_folder_is_listed_with_no_group() {
        let (user, dir) = chats("no-folder");
        let empty = user.join("globalStorage/emptyWindowChatSessions");
        std::fs::create_dir_all(&empty).unwrap();
        let log = |text: &str| [json!({"kind": 0, "v": {"requests": [ask(text, 2_000)]}})];
        put(&empty, "a.jsonl", &log("alone"));
        put(&empty, "a.json", &[json!({"requests": [ask("old", 1)]})]);
        // carried into the folder opened in that window, and gone on there
        put(&empty, "b.jsonl", &log("before"));
        put(&dir, "b.jsonl", &log("after"));
        let env = Env::real(Flavour::Desktop);
        let mut rows: Vec<_> = (discover(&user).iter())
            .map(|f| describe(f, &env).unwrap())
            .map(|r| (r.id, r.title, r.group))
            .collect();
        rows.sort();
        let row = |id: &str, title: &str, group: &str| (id.into(), title.into(), group.into());
        assert_eq!(
            rows,
            [
                row("a", "alone", ""),
                row("b", "after", "My App"),
                row("b", "before", ""),
            ]
        );
    }

    /// A chat called empty can be deleted for it: anything unsure is not.
    #[test]
    fn a_log_is_empty_only_where_every_line_says_so() {
        let (_, dir) = chats("empty");
        let new = json!({"kind": 0, "v": {"requests": [], "pendingRequests": []}});
        let empty = |lines: &[Value]| {
            let p = put(&dir, "s.jsonl", lines);
            is_empty(&p, 100, Flavour::Desktop)
        };
        let draft = json!({"kind": 1, "k": ["inputState", "inputText"], "v": "typing"});
        assert!(empty(&[new.clone(), draft.clone()]));
        let sent = json!({"kind": 2, "k": ["requests"], "v": [ask("hi", 1)]});
        assert!(!empty(&[new.clone(), sent.clone()]));
        // taken back again, so none is left
        let undone = json!({"kind": 2, "k": ["requests"], "i": 0});
        assert!(empty(&[new.clone(), sent, undone]));
        let queued = json!({"kind": 2, "k": ["pendingRequests"], "v": [{"id": "q"}]});
        assert!(!empty(&[new.clone(), queued]));
        assert!(!empty(&[new.clone(), json!({"kind": 9})]));
        assert!(!empty(&[draft]), "no whole chat to build on");
        assert!(!empty(&[]));
        std::fs::write(dir.join("s.jsonl"), format!("{new}\n{{\"kind\":2,")).unwrap();
        assert!(!is_empty(&dir.join("s.jsonl"), 100, Flavour::Desktop));
    }

    #[test]
    fn a_folder_uri_reads_as_its_path() {
        assert_eq!(
            unescape_uri("file:///c%3A/a/My%20App"),
            "file:///c:/a/My App"
        );
        assert_eq!(unescape_uri("%ED%95%9C 100% %4"), "\u{d55c} 100% %4");
    }
}
