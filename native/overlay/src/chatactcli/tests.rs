//! `--chat-act` over scratch roots: every home is the test's own, the
//! process table and the liveness check are seams, and the bin is a stand-in
//! that removes. Nothing reaches the Recycle Bin or a real chat.

use super::*;
use crate::scratch::scratch;
use chatq_overlay_collect::remove::guard;
use serde_json::{Value, json};
use std::fs;
use std::sync::atomic::{AtomicUsize, Ordering};

const SID: &str = "aaaaaaaa-0000-4000-8000-0000000000aa";

struct Chat {
    ai: Ai,
    root: PathBuf,
    transcript: PathBuf,
    len: u64,
    binned: Arc<AtomicUsize>,
    takes: bool,
}

fn ms(at: Instant) -> i64 {
    at.timestamp_millis()
}

fn iso(at: Instant) -> String {
    at.to_rfc3339_opts(chrono::SecondsFormat::Millis, true)
}

fn line(content: Value) -> String {
    let at = chrono::Utc::now() - chrono::Duration::minutes(30);
    let mut v = json!({"type": "user", "timestamp": iso(at), "sessionId": SID,
        "entrypoint": "claude-vscode"});
    for (k, x) in content.as_object().expect("fields") {
        v[k] = x.clone();
    }
    format!("{v}\n")
}

impl Chat {
    fn new(name: &str) -> Chat {
        let root = scratch("chatactcli", name);
        let transcript = root
            .join("claude/projects/C--work")
            .join(format!("{SID}.jsonl"));
        fs::create_dir_all(transcript.parent().unwrap()).unwrap();
        let said = line(json!({"message": {"role": "user", "content": "hello"}}));
        fs::write(&transcript, &said).unwrap();
        fs::create_dir_all(root.join("claude/sessions")).unwrap();
        fs::create_dir_all(root.join("data/queue")).unwrap();
        Chat {
            ai: Ai::Claude,
            len: said.len() as u64,
            root,
            transcript,
            binned: Arc::default(),
            takes: true,
        }
    }

    /// A closed chat of `ai`, last written to an hour ago.
    fn of(ai: Ai, name: &str) -> Chat {
        let c = Chat::new(name);
        let rel = match ai {
            Ai::Codex => {
                format!("codex/sessions/2026/12/01/rollout-2026-12-01T10-00-00-{SID}.jsonl")
            }
            Ai::Antigravity => format!(
                ".gemini/antigravity-cli/brain/{SID}/.system_generated/logs/transcript.jsonl"
            ),
            _ => format!("copilot/session-state/{SID}/events.jsonl"),
        };
        let transcript = c.root.join(rel);
        fs::create_dir_all(transcript.parent().unwrap()).unwrap();
        let text = format!(
            "{}\n",
            json!({"type": "session_meta", "payload": {"id": SID}})
        );
        fs::write(&transcript, &text).unwrap();
        if ai == Ai::Antigravity {
            let db = c.root.join(".gemini/antigravity-cli/conversations");
            fs::create_dir_all(&db).unwrap();
            fs::write(db.join(format!("{SID}.db")), "x").unwrap();
        }
        let hour = std::time::SystemTime::now() - std::time::Duration::from_secs(3600);
        let f = fs::File::options().write(true).open(&transcript).unwrap();
        f.set_modified(hour).unwrap();
        Chat {
            ai,
            transcript,
            len: text.len() as u64,
            ..c
        }
    }

    fn argv(&self, act: &str) -> Vec<OsString> {
        let head = [
            "--chat-act",
            "--format",
            FORMAT,
            "--provider",
            self.ai.name(),
        ];
        let mut argv: Vec<OsString> = head
            .iter()
            .chain(&["--act", act])
            .map(OsString::from)
            .collect();
        let mut put = |flag: &str, v: OsString| {
            argv.push(flag.into());
            argv.push(v);
        };
        put("--data", self.root.join("data").into());
        put("--sid", SID.into());
        put("--cwd", r"C:\work".into());
        put("--title", "a chat".into());
        put("--home", self.root.join("claude").into());
        put("--transcript", self.transcript.clone().into());
        put("--at", ms(chrono::Utc::now()).to_string().into());
        // chatqd knows a Claude transcript's length alone
        if self.ai == Ai::Claude {
            put("--len", self.len.to_string().into());
        }
        put("--out", self.root.join("data/native/out.json").into());
        argv
    }

    /// The registry's one entry, of this chat, alive.
    fn open(&self, status: &str, entrypoint: &str) {
        let now = ms(chrono::Utc::now());
        let e = json!({"pid": 4848, "sessionId": SID, "cwd": r"C:\work", "status": status,
            "kind": "interactive", "entrypoint": entrypoint, "updatedAt": now,
            "startedAt": now - 3_600_000});
        fs::write(self.root.join("claude/sessions/4848.json"), e.to_string()).unwrap();
    }

    fn job(&self, seq: u32, state: &str, auto: bool) -> PathBuf {
        let id = format!("20261208-025821-{seq:04}");
        let p = self.root.join("data/queue").join(format!("{id}.json"));
        let j = json!({"id": id, "seq": seq, "sessionId": SID, "state": state,
            "kind": "continue", "provider": "claude", "auto": auto});
        fs::write(&p, j.to_string()).unwrap();
        p
    }

    fn act(&self, act: &str) -> (i32, Value) {
        let seams = RemoveSeams {
            procs: Arc::new(|| Some(Vec::new())),
            alive: Some(Arc::new(|_| true)),
            now: Arc::new(chrono::Utc::now),
            asked: None,
            keep: Arc::new(guard::remove),
            across: false,
            takes: Arc::new(|_| true),
            step: None,
            bin: {
                let n = self.binned.clone();
                Arc::new(move |p: &Path, roots: &[&Path]| {
                    n.fetch_add(1, Ordering::SeqCst);
                    guard::remove(p, roots)
                })
            },
        };
        let takes = self.takes;
        let machine = Env {
            claude_home: self.root.join("claude"),
            codex_home: self.root.join("codex"),
            copilot_home: self.root.join("copilot"),
            user_home: self.root.clone(),
            ..Env::real(Flavour::Desktop)
        };
        let code = run(&self.argv(act), &machine, &seams, Arc::new(move |_| takes));
        let out = fs::read_to_string(self.root.join("data/native/out.json"))
            .map_or(Value::Null, |t| serde_json::from_str(&t).unwrap());
        (code, out)
    }

    fn kept(&self, act: &str, say: &str) -> Value {
        let (code, out) = self.act(act);
        assert_eq!((code, &out["ok"]), (1, &json!(false)), "{out}");
        assert_eq!(out["say"], say, "{out}");
        assert!(self.transcript.exists(), "kept: {out}");
        assert_eq!(self.binned.load(Ordering::SeqCst), 0, "nothing binned");
        out
    }
}

fn words(list: &[&str]) -> Vec<OsString> {
    list.iter().map(OsString::from).collect()
}

#[test]
fn a_bad_line_is_64_and_another_format_3_with_nothing_touched() {
    let c = Chat::new("usage");
    let full = c.argv("delete");
    assert!(parse(&full).is_ok());
    for flag in [
        "--provider",
        "--act",
        "--data",
        "--sid",
        "--cwd",
        "--home",
        "--transcript",
        "--out",
    ] {
        let mut argv = full.clone();
        let at = argv.iter().position(|a| a == flag).unwrap();
        argv.drain(at..at + 2);
        assert_eq!(parse(&argv).err(), Some(USAGE), "no {flag}");
    }
    for (flag, value) in [
        ("--act", "open"),
        ("--provider", "nova"),
        ("--sid", r"..\x"),
        ("--sid", ""),
        ("--len", "x"),
    ] {
        let mut argv = full.clone();
        let at = argv.iter().position(|a| a == flag).unwrap();
        argv[at + 1] = value.into();
        assert_eq!(parse(&argv).err(), Some(USAGE), "{flag} {value}");
    }
    let mut argv = full.clone();
    argv[2] = "3".into();
    argv.push("--new".into());
    assert_eq!(parse(&argv).err(), Some(OTHER_FORMAT));
    assert!(wants(&full));
    assert!(!wants(&words(&["--open-chat", "--chat-act"])));
    assert!(c.transcript.exists() && !c.root.join("data/native/out.json").exists());
}

#[test]
fn a_quiet_chat_is_deleted_into_the_bin() {
    let c = Chat::new("deleted");
    let (code, out) = c.act("delete");
    assert_eq!(code, 0, "{out}");
    assert_eq!(
        out,
        json!({"ok": true, "say": "Deleted \"a chat\".", "why": null})
    );
    assert!(!c.transcript.exists());
    assert!(c.binned.load(Ordering::SeqCst) > 0);
}

#[test]
fn a_quiet_chat_is_archived() {
    let c = Chat::new("archived");
    let (code, out) = c.act("archive");
    assert_eq!(code, 0, "{out}");
    assert_eq!(out["say"], "Archived \"a chat\".", "{out}");
    assert!(!c.transcript.exists());
    let manifest = c
        .root
        .join("data/archive/claude")
        .join(SID)
        .join("manifest.json");
    assert!(manifest.exists());
    assert_eq!(c.binned.load(Ordering::SeqCst), 0);
}

#[test]
fn a_closed_chat_of_another_ai_is_deleted_and_archived() {
    for ai in [Ai::Codex, Ai::Antigravity, Ai::CopilotCli] {
        let n = ai.name();
        // off Windows nothing tells whether agy has it open, so it stays
        if ai == Ai::Antigravity && !cfg!(windows) {
            let c = Chat::of(ai, "other-unsure");
            for (act, done) in [("delete", "deleted"), ("archive", "archived")] {
                let say =
                    format!("could not tell whether agy has \"a chat\" open - nothing {done}.");
                c.kept(act, &say);
            }
            continue;
        }
        let c = Chat::of(ai, &format!("other-{n}"));
        let (code, out) = c.act("delete");
        assert_eq!((code, &out["ok"]), (0, &json!(true)), "{n}: {out}");
        assert!(!c.transcript.exists(), "{n}");
        assert!(c.binned.load(Ordering::SeqCst) > 0, "{n}");
        // Codex's own archive is codex's to make: no codex here, so it stays
        let c = Chat::of(ai, &format!("other-kept-{n}"));
        let (code, out) = c.act("archive");
        assert_eq!(code == 0, ai != Ai::Codex, "{n}: {out}");
        assert_eq!(c.transcript.exists(), ai == Ai::Codex, "{n}");
        assert_eq!(c.binned.load(Ordering::SeqCst), 0, "{n}");
    }
}

#[test]
fn a_chat_of_another_ai_written_to_since_or_elsewhere_is_kept() {
    let moved = "that chat moved on at the PC - the list is out of date, refresh it";
    for ai in [Ai::Antigravity, Ai::CopilotCli] {
        let c = Chat::of(ai, &format!("other-since-{}", ai.name()));
        let f = fs::File::options().write(true).open(&c.transcript).unwrap();
        f.set_modified(std::time::SystemTime::now() + std::time::Duration::from_secs(5))
            .unwrap();
        drop(f);
        c.kept("delete", moved);
        c.kept("archive", moved);
    }
    // a transcript that is not the one its AI has under that id
    let mut c = Chat::of(Ai::CopilotCli, "other-elsewhere");
    let away = c.root.join("away.jsonl");
    fs::copy(&c.transcript, &away).unwrap();
    let real = std::mem::replace(&mut c.transcript, away);
    c.kept(
        "delete",
        "that chat could not be deleted - replies.log at the PC says why",
    );
    assert!(real.exists());
}

#[test]
fn a_chat_that_is_not_there_is_gone() {
    let c = Chat::new("gone");
    fs::remove_file(&c.transcript).unwrap();
    let (code, out) = c.act("delete");
    assert_eq!((code, &out["say"]), (1, &json!("that chat is gone")));
}

#[test]
fn a_chat_typed_into_since_the_board_is_kept() {
    let c = Chat::new("moved");
    let mut text = fs::read_to_string(&c.transcript).unwrap();
    let at = iso(chrono::Utc::now() + chrono::Duration::seconds(5));
    let more = json!({"type": "user", "timestamp": at, "sessionId": SID,
        "message": {"role": "user", "content": "typed at the PC"}});
    text.push_str(&format!("{more}\n"));
    fs::write(&c.transcript, text).unwrap();
    for act in ["delete", "archive"] {
        c.kept(
            act,
            "that chat moved on at the PC - the list is out of date, refresh it",
        );
    }
}

#[test]
fn a_chat_at_work_in_a_terminal_or_with_a_queued_prompt_running_is_kept() {
    for (status, entry, say) in [
        (
            "busy",
            "claude-vscode",
            "\"a chat\" is working - delete it once it finishes.",
        ),
        (
            "idle",
            "cli",
            "\"a chat\" is open in a terminal - end it there first.",
        ),
        (
            "idle",
            "sdk-cli",
            "\"a chat\" has a queued prompt running in it - delete it once that ends.",
        ),
    ] {
        let c = Chat::new(&format!("open-{status}-{entry}"));
        c.open(status, entry);
        c.kept("delete", say);
    }
}

#[test]
fn a_registry_that_will_not_read_keeps_the_chat() {
    let c = Chat::new("registry");
    fs::write(c.root.join("claude/sessions/4848.json"), "{ torn").unwrap();
    for (act, done) in [("delete", "deleted"), ("archive", "archived")] {
        let say = format!("that chat could not be {done} - replies.log at the PC says why");
        let out = c.kept(act, &say);
        assert_eq!(out["why"], "the registry of open chats cannot be read");
    }
}

#[test]
fn background_work_of_an_idle_chat_keeps_it() {
    let c = Chat::new("background");
    let at = iso(chrono::Utc::now() - chrono::Duration::minutes(1));
    let wf = json!({"type": "user", "timestamp": at, "sessionId": SID,
        "entrypoint": "claude-vscode",
        "message": {"role": "user", "content": [{"tool_use_id": "toolu_ca",
            "type": "tool_result", "content": "launched"}]},
        "toolUseResult": {"status": "async_launched", "taskId": "wca0001",
            "taskType": "local_workflow", "workflowName": "review", "runId": "wf_ca-0001"}});
    let mut text = fs::read_to_string(&c.transcript).unwrap();
    text.push_str(&format!("{wf}\n"));
    fs::write(&c.transcript, &text).unwrap();
    let c = Chat {
        len: text.len() as u64,
        ..c
    };
    c.open("idle", "claude-vscode");
    for act in ["delete", "archive"] {
        let say =
            format!("that chat still has work running in the background - {act} it once that ends");
        c.kept(act, &say);
    }
}

#[test]
fn a_prompt_queued_for_it_keeps_it_and_drops_nothing() {
    let c = Chat::new("queued");
    let auto = c.job(1, "queued", true);
    let typed = c.job(2, "queued", false);
    c.kept(
        "delete",
        "\"a chat\" has #2 queued for it - kept. chatrm -DropJobs drops them first.",
    );
    c.kept(
        "archive",
        "\"a chat\" has #2 queued for it - kept. chatarchive -DropJobs drops them first.",
    );
    fs::remove_file(&typed).unwrap();
    let running = c.job(3, "running", true);
    c.kept(
        "delete",
        "\"a chat\" has #3 queued for it - kept. chatrm -DropJobs drops them first.",
    );
    assert!(auto.exists() && running.exists(), "nothing dropped");
}

#[test]
fn an_auto_continue_goes_with_the_chat() {
    let c = Chat::new("auto");
    let auto = c.job(1, "queued", true);
    let (code, out) = c.act("delete");
    assert_eq!(code, 0, "{out}");
    assert!(!auto.exists() && !c.transcript.exists());
}

#[test]
fn a_job_file_that_will_not_read_keeps_the_chat() {
    let c = Chat::new("queue");
    let auto = c.job(1, "queued", true);
    fs::write(
        c.root.join("data/queue/20261208-025821-0002.json"),
        "{ torn",
    )
    .unwrap();
    let out = c.kept(
        "delete",
        "that chat could not be deleted - replies.log at the PC says why",
    );
    assert_eq!(out["why"], "the queue cannot be read");
    assert!(auto.exists());
}

#[test]
fn a_chat_the_bin_will_not_keep_stays_with_its_jobs() {
    let mut c = Chat::new("no-bin");
    c.takes = false;
    let auto = c.job(1, "queued", true);
    c.kept(
        "delete",
        if cfg!(target_os = "macos") {
            "\"a chat\" cannot go to the Trash (its volume has none, or macOS would not move it there) - nothing deleted."
        } else {
            "\"a chat\" cannot go to the Recycle Bin (a network drive, the bin off, or a file too large or too deep for it) - nothing deleted."
        },
    );
    assert!(auto.exists());
    // an archive is a move, which needs no bin
    let (code, out) = c.act("archive");
    assert_eq!(code, 0, "{out}");
}

#[test]
fn an_archived_copy_there_already_keeps_the_chat() {
    let c = Chat::new("twice");
    let there = c.root.join("data/archive/claude").join(SID);
    fs::create_dir_all(&there).unwrap();
    fs::write(there.join("theirs.txt"), "x").unwrap();
    let auto = c.job(1, "queued", true);
    c.kept(
        "archive",
        "\"a chat\" could not be archived - another process holds it, or it is archived already.",
    );
    assert!(auto.exists());
}

#[test]
fn an_out_file_that_cannot_be_written_is_1() {
    let c = Chat::new("unsaved");
    fs::create_dir_all(c.root.join("data/native/out.json")).unwrap();
    let (code, _) = c.act("delete");
    assert_eq!(code, KEPT);
}
