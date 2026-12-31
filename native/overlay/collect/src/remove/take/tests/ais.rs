use super::super::super::{answer, archivable, deletable};
use super::*;
use crate::types::Proc;
use serde_json::json;

// ---------------------------------------------------------------- Copilot CLI

fn cli_box(name: &str) -> (Sandbox, PathBuf) {
    let b = scratch(name);
    let chat = b.file(&format!("copilot/session-state/{ID}/events.jsonl"), "{}\n");
    b.file(
        &format!("copilot/session-state/{ID}/workspace.yaml"),
        "cwd: x\n",
    );
    b.file(
        &format!("copilot/session-state/{OTHER}/events.jsonl"),
        "{}\n",
    );
    (b, chat)
}

fn running(b: &mut Sandbox, pid: u32, name: &'static str) {
    b.seams.procs = Arc::new(move || {
        Some(vec![Proc {
            pid,
            parent: 0,
            name: name.into(),
            created: None,
        }])
    });
}

#[test]
fn copilot_cli_bins_the_sessions_whole_folder() {
    let (b, chat) = cli_box("cli");
    let got = b.run(Ai::CopilotCli, ID, &chat);
    assert_eq!((got.gone, got.notes), (true, Vec::<String>::new()));
    assert!(!chat.parent().expect("dir").exists());
    assert_eq!(b.names(), [ID]);
    let other = format!("copilot/session-state/{OTHER}/events.jsonl");
    assert!(b.dir.join(other).exists());
    assert!(b.read("data/rewritten.txt").contains(ID));
}

#[test]
fn copilot_cli_says_what_its_search_index_still_has() {
    let (b, chat) = cli_box("cli-index");
    let db = b.file("copilot/session-store.db", "x");
    let got = b.run(Ai::CopilotCli, ID, &chat);
    assert!(got.gone && got.notes[0].contains("search index"), "{got:?}");
    assert!(db.exists());
}

#[test]
fn copilot_cli_keeps_a_session_it_has_open_and_not_one_it_was_killed_in() {
    for (procs, name, stays) in [
        (true, "copilot", true),
        (true, "node", true),
        // the number went to another program
        (true, "notepad", false),
        // no process table to ask
        (false, "", true),
    ] {
        let (mut b, chat) = cli_box(&format!("cli-lock-{name}-{procs}"));
        b.file(&format!("copilot/session-state/{ID}/inuse.77.lock"), "");
        if procs {
            running(&mut b, 77, name);
        } else {
            b.seams.procs = Arc::new(|| None);
        }
        let got = b.run(Ai::CopilotCli, ID, &chat);
        assert_eq!(chat.exists(), stays, "{name}: {got:?}");
        assert_eq!(b.names().is_empty(), stays, "{name}");
    }
    let (mut b, chat) = cli_box("cli-lock-stale");
    b.file(&format!("copilot/session-state/{ID}/inuse.77.lock"), "");
    running(&mut b, 78, "copilot");
    assert!(b.run(Ai::CopilotCli, ID, &chat).gone);
}

#[test]
fn copilot_cli_keeps_what_is_just_written_or_not_a_session_or_not_for_the_bin() {
    let (mut b, chat) = cli_box("cli-kept");
    let stray = b.file("copilot/session-state/events.jsonl", "{}\n");
    let away = b.file(&format!("copilot/other/{ID}/events.jsonl"), "{}\n");
    for (id, path) in [(ID, &stray), (ID, &away), (OTHER, &chat), ("..", &chat)] {
        let got = b.run(Ai::CopilotCli, id, path);
        assert!(!got.gone && got.why.is_some(), "{id} {}", path.display());
    }
    b.seams.takes = Arc::new(|_| false);
    assert!(!b.run(Ai::CopilotCli, ID, &chat).gone);
    b.seams.takes = Arc::new(|_| true);
    b.seams.bin = Arc::new(|_: &Path, _: &[&Path]| Err(io::Error::other("held")));
    assert!(!b.run(Ai::CopilotCli, ID, &chat).gone);
    // a chat that stayed is not one to hide
    let tombs = fs::read_to_string(b.dir.join("data/rewritten.txt")).unwrap_or_default();
    assert!(!tombs.contains(ID), "{tombs}");
    b.seams.now = Arc::new(chrono::Utc::now);
    let got = b.run(Ai::CopilotCli, ID, &chat);
    assert!(got.why.expect("why").contains("last minute"));
    assert!(chat.exists() && stray.exists() && away.exists() && b.names().is_empty());
}

// ------------------------------------------------- the archive, for each AI

fn gemini_box(name: &str) -> (Sandbox, PathBuf) {
    let b = scratch(name);
    let chat = b.file(
        "gemini/tmp/p/chats/session-2026-12-01-aaaaaaaa.jsonl",
        &format!("{{\"sessionId\":\"{ID}\"}}\n"),
    );
    b.file(&format!("gemini/tmp/p/{ID}/plan"), "x");
    (b, chat)
}

/// Every AI with files of its own for a chat, and no archive.
fn boxes(tag: &str) -> Vec<(Ai, Sandbox, PathBuf)> {
    let (g, gc) = gemini_box(&format!("{tag}-gemini"));
    let (c, cc) = cli_box(&format!("{tag}-cli"));
    #[allow(unused_mut)]
    let mut all = vec![(Ai::Gemini, g, gc), (Ai::CopilotCli, c, cc)];
    #[cfg(windows)]
    {
        let (a, ac) = agy_box(&format!("{tag}-agy"), "antigravity-cli");
        all.push((Ai::Antigravity, a, ac));
    }
    all
}

/// Every file under the AIs' homes, with its text.
fn homes(b: &Sandbox) -> Vec<(PathBuf, String)> {
    fn walk(d: &Path, out: &mut Vec<(PathBuf, String)>) {
        for e in fs::read_dir(d).into_iter().flatten().flatten() {
            let p = e.path();
            if p.is_dir() {
                walk(&p, out);
            } else {
                out.push((p.clone(), fs::read_to_string(&p).expect("text")));
            }
        }
    }
    let mut out = Vec::new();
    walk(&b.dir.join("gemini"), &mut out);
    walk(&b.dir.join("copilot"), &mut out);
    out.sort();
    out
}

#[test]
fn an_archived_chat_of_each_ai_comes_back_as_it_was() {
    for (ai, b, chat) in boxes("round") {
        let n = ai.name();
        let before = homes(&b);
        let c = chat_of(ai, ID, &chat);
        let got = shell::archive(&b.env, &b.seams, &c, "g", false);
        assert!(
            got.taken.gone && got.taken.notes.is_empty(),
            "{n}: {:?}",
            got.taken
        );
        assert!(!chat.exists() && b.names().is_empty(), "{n}");
        // no other chat's went with it, and none of its own stayed
        assert!(
            homes(&b)
                .iter()
                .all(|(p, _)| !p.to_string_lossy().contains(ID)),
            "{n}"
        );
        // a chat that was only put away is not one to hide
        let tombs = fs::read_to_string(b.dir.join("data/rewritten.txt")).unwrap_or_default();
        assert!(!tombs.contains(ID), "{n}: {tombs}");
        let row = only_archive(&b);
        assert_eq!((row.provider.as_str(), row.id.as_str()), (n, ID));
        assert_eq!(putaway::restore(&b.env, &b.seams, &row), Ok(None), "{n}");
        assert_eq!(homes(&b), before, "{n}");
        assert!(putaway::archived(&b.env, &|_| None).is_empty(), "{n}");
    }
}

#[test]
fn an_archive_of_which_one_file_will_not_go_moves_none() {
    for (ai, b, chat) in boxes("held") {
        // Copilot CLI's is one folder: it goes or it stays
        if ai == Ai::CopilotCli {
            continue;
        }
        let n = ai.name();
        let before = homes(&b);
        // a folder where the second file would go
        let key = if ai == Ai::Gemini {
            "session-2026-12-01-aaaaaaaa"
        } else {
            ID
        };
        let mut b = b;
        let (dir, once) = (
            b.dir.join(format!("data/archive/{n}/{key}/files")),
            Mutex::new(false),
        );
        b.seams.step = Some(Arc::new(move |_: &str| {
            let mut done = once.lock().expect("once");
            if dir.is_dir() && !*done {
                *done = true;
                for name in [format!("1-{ID}"), format!("1-{ID}.db-wal")] {
                    fs::create_dir_all(dir.join(name).join("theirs")).expect("dir");
                }
            }
        }));
        let c = chat_of(ai, ID, &chat);
        let got = shell::archive(&b.env, &b.seams, &c, "g", false);
        assert!(!got.taken.gone, "{n}: {:?}", got.taken);
        assert_eq!(homes(&b), before, "{n}");
    }
}

#[test]
fn a_restore_never_writes_over_a_chat_that_came_since() {
    for (ai, b, chat) in boxes("since") {
        let n = ai.name();
        let c = chat_of(ai, ID, &chat);
        assert!(
            shell::archive(&b.env, &b.seams, &c, "g", false).taken.gone,
            "{n}"
        );
        let row = only_archive(&b);
        fs::create_dir_all(chat.parent().expect("dir")).expect("dir");
        fs::write(&chat, "newer").expect("newer");
        let why = putaway::restore(&b.env, &b.seams, &row).expect_err(n);
        assert!(why.contains("Kept in the archive"), "{n}: {why}");
        assert_eq!(fs::read_to_string(&chat).expect("chat"), "newer", "{n}");
        assert_eq!(putaway::archived(&b.env, &|_| None).len(), 1, "{n}");
    }
}

#[test]
fn a_restore_goes_only_to_the_ais_own_folder() {
    for (ai, mut b, chat) in boxes("away") {
        let c = chat_of(ai, ID, &chat);
        assert!(shell::archive(&b.env, &b.seams, &c, "g", false).taken.gone);
        let row = only_archive(&b);
        b.env.places.gemini = b.dir.join("gemini2");
        b.env.env.copilot_home = b.dir.join("copilot2");
        let why = putaway::restore(&b.env, &b.seams, &row).expect_err("kept");
        assert!(why.contains("another"), "{why}");
        assert!(!chat.exists());
    }
}

#[test]
fn an_archive_keeps_a_chat_just_written_or_with_a_queued_prompt() {
    for (ai, mut b, chat) in boxes("busy") {
        let n = ai.name();
        let job = job(&b, 1, ID, "");
        let c = chat_of(ai, ID, &chat);
        let got = shell::archive(&b.env, &b.seams, &c, "g", false);
        assert!(got.taken.why.expect("why").contains("#1 queued"), "{n}");
        still_queued(&job);
        fs::remove_file(&job).expect("job");
        if ai != Ai::Antigravity {
            b.seams.now = Arc::new(chrono::Utc::now);
            let got = shell::archive(&b.env, &b.seams, &c, "g", false);
            assert!(got.taken.why.expect("why").contains("last minute"), "{n}");
        }
        assert!(chat.exists(), "{n}");
    }
}

#[test]
fn vs_code_archives_its_own_chats() {
    let b = scratch("copilot-archive");
    let chat = b.file("code/workspaceStorage/w/chatSessions/s1.json", "{}");
    let got = shell::archive(
        &b.env,
        &b.seams,
        &chat_of(Ai::Copilot, "s1", &chat),
        "g",
        false,
    );
    assert!(got.taken.why.expect("why").contains("VS Code"));
    assert!(chat.exists());
}

// ------------------------------------------------------------ the panel's verb

#[test]
fn a_chat_is_found_by_its_id_in_its_own_ais_folder_alone() {
    let (b, chat) = cli_box("locate");
    let g = b.file(
        "gemini/tmp/p/chats/session-2026-12-01-aaaaaaaa.jsonl",
        &format!("{{\"sessionId\":\"{ID}\"}}\n"),
    );
    let old = rollout(&b, "sessions/2026/12/01", ID, "");
    let new = b.file(
        &format!("codex/sessions/2026/12/02/rollout-2026-12-02T10-00-00-{ID}_{KID}.jsonl"),
        "{}\n",
    );
    assert_eq!(locate(&b.env, Ai::CopilotCli, ID), Some(chat));
    assert_eq!(locate(&b.env, Ai::Gemini, ID), Some(g));
    assert_eq!(locate(&b.env, Ai::Codex, ID), Some(new));
    fs::remove_file(&old).expect("old");
    for ai in Ai::ALL {
        for id in [KID.to_uppercase().as_str(), "..", "", "a/b"] {
            let found = locate(&b.env, ai, id);
            let codex = ai == Ai::Codex && ieq(id, KID);
            assert_eq!(found.is_some(), codex, "{} {id}", ai.name());
        }
    }
    assert_eq!(locate(&b.env, Ai::Antigravity, ID), None);
}

fn row(ai: Ai, kind: &str, status: &str) -> Value {
    json!({ "key": "k1", "kind": kind, "provider": ai.name(), "sessionId": ID,
        "status": status, "where": "panel", "cwd": "C:/p/hc", "title": "t" })
}

#[test]
fn a_recent_row_of_each_ai_is_deleted_and_archived() {
    for op in ["delete", "archive"] {
        for (ai, b, chat) in boxes(&format!("verb-{op}")) {
            let n = ai.name();
            let r = row(ai, "recent", "recent");
            assert!(deletable(Some(&r)) && archivable(Some(&r)), "{n}");
            let got = answer(&format!("{op} k1"), Some(&r), &b.env, &b.seams, &mut |_| {})
                .expect("answered");
            assert!(got.done, "{op} {n}");
            assert!(!chat.exists(), "{op} {n}");
            assert_eq!(b.names().is_empty(), op == "archive", "{op} {n}");
            // gone now: said, and nothing else touched
            let binned = b.names().len();
            let got = answer(&format!("{op} k1"), Some(&r), &b.env, &b.seams, &mut |_| {})
                .expect("answered");
            assert!(!got.done && b.names().len() == binned, "{op} {n}");
        }
    }
}

#[test]
fn an_open_chat_of_another_ai_stays_but_an_idle_codex_one_can_be_archived() {
    for (ai, b, chat) in boxes("verb-open") {
        let r = row(ai, "session", "idle");
        assert!(!deletable(Some(&r)) && !archivable(Some(&r)));
        for op in ["delete k1", "archive k1"] {
            let got = answer(op, Some(&r), &b.env, &b.seams, &mut |_| {}).expect("answered");
            assert!(!got.done && chat.exists(), "{} {op}", ai.name());
        }
    }
    let (mut b, chat) = codex_box("verb-codex");
    b.env.places.codex = Some(fake_codex(&b));
    let idle = row(Ai::Codex, "session", "idle");
    assert!(!deletable(Some(&idle)) && archivable(Some(&idle)));
    assert!(!archivable(Some(&row(Ai::Codex, "session", "busy"))));
    let got = answer("delete k1", Some(&idle), &b.env, &b.seams, &mut |_| {}).expect("answered");
    assert!(!got.done && chat.exists());
    let got = answer("archive k1", Some(&idle), &b.env, &b.seams, &mut |_| {}).expect("answered");
    assert!(got.done);
    assert!(b.read("fake/ran.txt").contains(&format!("archive {ID}")));
}

#[test]
fn a_row_of_an_ai_this_version_does_not_know_touches_nothing() {
    let (b, chat) = claude_box("verb-unknown");
    let mut r = row(Ai::Claude, "recent", "recent");
    r["provider"] = "nova".into();
    let got = answer("delete k1", Some(&r), &b.env, &b.seams, &mut |_| {}).expect("answered");
    assert!(!got.done && chat.exists() && b.names().is_empty());
}
