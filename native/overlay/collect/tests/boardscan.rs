//! [boardscan::scan](chatq_overlay_collect::boardscan::scan): the one pass
//! behind `chatq-overlay --board-scan`, on a fixture. Its config is its own
//! whatever config.json says, it reads a transcript whole, and it leaves the
//! data folder as it found it.

use chatq_core::culture::Culture;
use chatq_core::time::{Flavour, Instant, Zone};
use chatq_overlay_collect::boardscan::scan;
use chatq_overlay_collect::paths::OverlayPaths;
use chatq_overlay_collect::types::{Env, Seams};
use chrono::{DateTime, FixedOffset, TimeDelta};
use serde_json::{Value, json};
use std::fs;
use std::path::{Path, PathBuf};

const CWD: &str = r"D:\work\proj";
/// Claude's folder for [CWD]
const SLUG: &str = "D--work-proj";
const NOW: &str = "2026-10-20T03:00:00Z";

fn instant(s: &str) -> Instant {
    DateTime::parse_from_rfc3339(s)
        .unwrap_or_else(|e| panic!("{s}: {e}"))
        .to_utc()
}

/// A session id as a transcript's name must be: 36 hex digits and dashes.
fn sid(n: u32) -> String {
    format!("00000000-0000-0000-0000-{n:012}")
}

/// A fresh folder for one test: `data/` and `claude/` under it.
/// A fresh folder for one test: `data/` and `claude/` under it.
struct Fixture {
    root: PathBuf,
}

impl Fixture {
    fn new(name: &str) -> Fixture {
        let root = PathBuf::from(env!("CARGO_TARGET_TMPDIR"))
            .join("boardscan")
            .join(name);
        if root.exists() {
            fs::remove_dir_all(&root).expect("clear the fixture");
        }
        fs::create_dir_all(root.join("data")).expect("the data folder");
        fs::create_dir_all(root.join("claude").join("sessions")).expect("the registry");
        Fixture { root }
    }

    fn data(&self) -> PathBuf {
        self.root.join("data")
    }

    fn home(&self) -> PathBuf {
        self.root.join("claude")
    }

    fn transcript_path(&self, id: &str) -> PathBuf {
        self.home()
            .join("projects")
            .join(SLUG)
            .join(format!("{id}.jsonl"))
    }

    /// A transcript of `lines`, then `filler` bytes of lines no area reads.
    fn transcript(&self, id: &str, lines: &[Value], filler: usize) -> PathBuf {
        let p = self.transcript_path(id);
        fs::create_dir_all(p.parent().unwrap()).expect("a project folder");
        let mut text = String::new();
        for l in lines {
            text.push_str(&l.to_string());
            text.push('\n');
        }
        let pad = format!(
            "{{\"type\":\"progress\",\"pad\":\"{}\"}}\n",
            "x".repeat(1000)
        );
        while text.len() < filler {
            text.push_str(&pad);
        }
        fs::write(&p, text).expect("a transcript");
        p
    }

    /// `sessions/<pid>.json`: an idle interactive chat.
    fn session(&self, pid: i32, id: &str) {
        let e = json!({
            "pid": pid, "sessionId": id, "cwd": CWD, "status": "idle",
            "kind": "interactive", "entrypoint": "claude-vscode",
            "startedAt": instant("2026-01-01T00:00:00Z").timestamp_millis(),
            "updatedAt": instant("2026-10-20T02:00:00Z").timestamp_millis(),
        });
        fs::write(
            self.home().join("sessions").join(format!("{pid}.json")),
            e.to_string(),
        )
        .expect("a registry entry");
    }

    fn paths(&self) -> OverlayPaths {
        OverlayPaths::from_data(&self.data().to_string_lossy())
    }

    fn env(&self) -> Env {
        Env {
            fl: Flavour::Desktop,
            zone: Zone::Fixed(FixedOffset::east_opt(9 * 3600).unwrap()),
            culture: Culture::invariant(),
            claude_home: self.home(),
            codex_home: self.root.join("codex"),
            copilot_home: self.root.join("copilot"),
            user_home: self.root.clone(),
        }
    }
}

fn user_line(id: &str, text: &str) -> Value {
    json!({
        "type": "user", "cwd": CWD, "sessionId": id, "timestamp": "2026-10-20T01:00:00Z",
        "message": { "role": "user", "content": text },
    })
}

/// Every registry entry alive, no processes, the clock fixed, every folder
/// there.
fn seams() -> Seams {
    Seams {
        sender: std::sync::Arc::new(|_, _| Ok(())),
        clock: Box::new(|| instant(NOW)),
        procs: Box::new(|| Some(Vec::new())),
        foreground: Box::new(|| 0),
        alive: Some(Box::new(|_| true)),
        shell_child: None,
        folder: Some(Box::new(|_| true)),
        net_drive: Some(Box::new(|_| false)),
        machine: "TEST".into(),
        is_windows: false,
        commit: Box::new(|| None),
        sys: Box::new(|_| None),
        sums: Box::new(|| Ok(None)),
        code_logs: None,
    }
}

fn row<'a>(snap: &'a Value, id: &str) -> &'a Value {
    snap["rows"]
        .as_array()
        .expect("rows")
        .iter()
        .find(|r| r["sessionId"] == id)
        .unwrap_or_else(|| panic!("no row for {id} in {}", snap["rows"]))
}

/// The limit's synthetic message, as Claude Code writes it.
fn limit_line(id: &str, uuid: &str, at: &str, resets_secs: Option<i64>) -> Value {
    let mut v = json!({
        "type": "assistant", "uuid": uuid, "sessionId": id, "timestamp": at, "cwd": CWD,
        "isApiErrorMessage": true, "error": "rate_limit",
        "message": { "role": "assistant", "content": [{ "type": "text", "text": "You have hit your limit" }] },
    });
    if let Some(r) = resets_secs {
        v["quotaLimits"] = json!({ "resetsAt": r });
    }
    v
}

/// A transcript's write time, an hour before [NOW].
fn touched(p: &Path) {
    let fh = fs::OpenOptions::new()
        .write(true)
        .open(p)
        .expect("the transcript");
    fh.set_modified((instant(NOW) - TimeDelta::hours(1)).into())
        .expect("a write time");
}

/// A chat the limit cut off at `at`.
fn cut_chat(fx: &Fixture, id: &str, at: &str, resets_secs: Option<i64>) {
    let lines = [
        user_line(id, "ask"),
        limit_line(id, &format!("lim-{id}"), at, resets_secs),
    ];
    touched(&fx.transcript(id, &lines, 0));
}

fn gone_host(fx: &Fixture, id: &str, extra: Value) -> PathBuf {
    let t = fx.transcript(id, &[user_line(id, "go on")], 0);
    touched(&t);
    let host_work = fx.paths().host_work();
    fs::create_dir_all(&host_work).expect("host-work");
    let mut note = json!({
        "v": 1, "hostPid": 4242, "hostStart": "2026-10-20T00:00:00.0000000Z",
        "at": "2026-10-20T02:50:00.0000000Z",
        "chats": [{ "sessionId": id, "cwd": CWD, "file": t.to_string_lossy(), "why": "turn", "size": 1 }],
    });
    for (k, v) in extra.as_object().into_iter().flatten() {
        note[k] = v.clone();
    }
    fs::write(host_work.join("4242.json"), note.to_string()).expect("a note");
    t
}

fn scanned(fx: &Fixture) -> Value {
    scan(&fx.data().to_string_lossy(), &fx.env(), &seams())
}

/// Every path under `dir`, a file's with its length and write time. A
/// folder's write time is left out: NTFS brings it up to date late.
fn listing(dir: &Path) -> Vec<String> {
    let mut all = Vec::new();
    for e in fs::read_dir(dir).expect("a folder") {
        let e = e.expect("an entry");
        let m = e.metadata().expect("its facts");
        all.push(if m.is_dir() {
            e.path().display().to_string()
        } else {
            format!("{} {} {:?}", e.path().display(), m.len(), m.modified().ok())
        });
        if m.is_dir() {
            all.extend(listing(&e.path()));
        }
    }
    all.sort();
    all
}

#[test]
fn the_cut_off_rows_and_their_resets_show_whatever_config_json_turned_off() {
    let fx = Fixture::new("cut-off");
    let id = sid(1);
    let reset = instant("2026-10-20T06:00:00Z").timestamp();
    cut_chat(&fx, &id, "2026-10-20T01:00:00Z", Some(reset));
    fs::write(
        fx.data().join("config.json"),
        json!({ "overlay": { "cutOff": false, "autoContinue": "off" } }).to_string(),
    )
    .expect("config.json");
    let before = listing(&fx.data());

    let snap = scanned(&fx);
    assert_eq!(row(&snap, &id)["status"], "cutoff", "{}", snap["rows"]);
    assert_eq!(snap["cutInfo"][&id], json!(reset * 1000), "{}", snap);
    assert_eq!(snap["header"]["error"], Value::Null);
    assert_eq!(listing(&fx.data()), before, "nothing written");
}

#[test]
fn no_row_is_made_of_a_restart_while_config_json_has_powershell_continue_them() {
    let fx = Fixture::new("restart");
    let id = sid(1);
    gone_host(&fx, &id, json!({ "cause": "oom" }));
    let before = listing(&fx.data());

    let snap = scanned(&fx);
    assert!(
        !snap["rows"]
            .as_array()
            .expect("rows")
            .iter()
            .any(|r| r["status"] == "cutoff"),
        "{}",
        snap["rows"]
    );
    assert_eq!(listing(&fx.data()), before, "nothing written");
}

#[test]
fn an_agent_started_past_one_passes_8_mb_shows_in_the_one_pass() {
    let fx = Fixture::new("background-whole");
    let id = sid(1);
    fx.session(101, &id);
    let start = json!({
        "type": "user", "timestamp": "2026-10-20T02:00:00Z", "sessionId": id,
        "toolUseResult": { "status": "async_launched", "agentId": "a1", "description": "dig" },
    });
    // the start in the first 8 MB, the transcript's end past them
    fx.transcript(&id, &[user_line(&id, "go"), start], 9 * 1024 * 1024 + 4096);

    let snap = scanned(&fx);
    let r = row(&snap, &id);
    assert_eq!(r["status"], "busy", "{r}");
    assert_eq!(r["background"]["agents"], json!(1), "{r}");
}
