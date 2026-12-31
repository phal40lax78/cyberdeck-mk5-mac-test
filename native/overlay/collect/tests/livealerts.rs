//! native/vectors/overlay-livealerts.json
//! against alerts.rs: the live alerts' candidates over scripted passes,
//! config.json and state.json in a data folder of the case's own, the
//! config's 10 s on a monotonic clock moved as the passes' wall clock is.

mod common;

use chatq_core::time::{Flavour, Instant, Zone};
use chatq_overlay_collect::alerts::{self, State};
use chatq_overlay_collect::paths::OverlayPaths;
use chatq_overlay_collect::types::{AutoState, BgInfo, CiMap, Entry, Env, JobView, Row, TextEntry};
use chrono::{DateTime, FixedOffset, TimeDelta, Utc};
use common::Case;
use serde_json::{Value, json};
use std::time::Duration;

fn zone() -> Zone {
    Zone::Fixed(FixedOffset::east_opt(9 * 3600).unwrap())
}

fn base() -> Instant {
    DateTime::parse_from_rfc3339("2026-03-01T00:00:00Z")
        .unwrap()
        .with_timezone(&Utc)
}

fn arr(v: &Value) -> Vec<Value> {
    v.as_array().cloned().unwrap_or_default()
}

fn run(case: &Case, i: usize, fl: Flavour) -> Value {
    let input = &case.input;
    let root = std::env::temp_dir().join(format!(
        "chatq-livealerts-{}-{i}-{fl:?}",
        std::process::id()
    ));
    let _ = std::fs::remove_dir_all(&root);
    let data = root.join("data");
    std::fs::create_dir_all(&data).unwrap();
    let paths = OverlayPaths::from_data(&data.to_string_lossy());
    // its write time the pass's, a second before the first: two writes in
    // one tick of the file system's clock would leave it as it was
    let put = |c: &Value, sec: f64| {
        let p = paths.core.config();
        std::fs::write(&p, c.to_string()).unwrap();
        let t = base() + TimeDelta::milliseconds((sec * 1000.0).round() as i64);
        let f = std::fs::File::options().write(true).open(&p).unwrap();
        f.set_modified(t.into()).unwrap();
    };
    put(&input["config"], -1.0);
    if let Some(s) = input["state"].as_str() {
        std::fs::write(paths.core.state(), json!({ "current": s }).to_string()).unwrap();
    } else if input["state"].is_object() {
        // a file with a set of runs
        let s = &input["state"];
        let f = json!({ "current": s["current"], "runs": s["runs"] });
        std::fs::write(paths.core.state(), f.to_string()).unwrap();
    }
    // each chat's last reply, as its transcript
    let mut texts: CiMap<TextEntry> = CiMap::new();
    if let Some(o) = input["replies"].as_object() {
        for (sid, t) in o {
            let p = data.join(format!("{sid}.jsonl"));
            let stop = t
                .as_str()
                .is_some_and(|t| t.starts_with("[Request interrupted"));
            let by = if stop { "user" } else { "assistant" };
            let line = json!({
                "type": by, "uuid": "u1", "timestamp": "2026-03-01T00:00:00Z",
                "message": { "role": by, "stop_reason": "end_turn",
                    "content": [{ "type": "text", "text": t }] },
            });
            std::fs::write(&p, format!("{line}\n")).unwrap();
            let e = TextEntry {
                path: Some(p),
                ..TextEntry::default()
            };
            texts.insert(sid.clone(), e);
        }
    }
    let mut env = Env::real(fl);
    env.zone = zone();
    let mut st = State::default();
    let mono = std::time::Instant::now();
    let mut out = Vec::new();
    for p in arr(&input["passes"]) {
        let sec = p["atSec"].as_f64().unwrap();
        if let Some(c) = p.get("config") {
            put(c, sec);
        }
        let now = zone().wall(base() + TimeDelta::milliseconds((sec * 1000.0).round() as i64));
        let idle = p["idle"].as_f64();
        let live: Vec<Entry> = arr(&p["live"])
            .into_iter()
            .map(|e| serde_json::from_value(e).unwrap())
            .collect();
        let mut auto = CiMap::new();
        if let Some(o) = p["auto"].as_object() {
            for (sid, a) in o {
                let s: AutoState =
                    serde_json::from_value(json!({ "state": a["state"], "jobId": a["jobId"] }))
                        .unwrap();
                auto.insert(sid.clone(), s);
            }
        }
        let mut bg: CiMap<BgInfo> = CiMap::new();
        if let Some(o) = p["background"].as_object() {
            for (sid, b) in o {
                let n = |k: &str| b[k].as_i64().unwrap() as i32;
                let b = BgInfo {
                    count: n("count"),
                    shells: n("shells"),
                    since: b["sinceSec"]
                        .as_f64()
                        .map(|s| base().timestamp_millis() + (s * 1000.0) as i64),
                    ..BgInfo::default()
                };
                bg.insert(sid.clone(), b);
            }
        }
        let jobs: Vec<JobView> = arr(&p["jobs"])
            .into_iter()
            .map(|j| JobView {
                job: j,
                ..JobView::default()
            })
            .collect();
        let mut logs = Vec::new();
        let mut got = alerts::update(
            &mut st,
            &live,
            &[],
            &|_| false,
            &auto,
            &bg,
            &texts,
            &jobs,
            &paths,
            now,
            mono + Duration::from_secs_f64(sec),
            &move || idle,
            &env,
            &mut logs,
        );
        got.sort_by_key(|c| c.sid.to_lowercase());
        logs.sort();
        let alerts: Vec<Value> = got
            .iter()
            .map(|c| json!({ "event": c.event, "sessionId": c.sid, "jobId": c.job_id }))
            .collect();
        out.push(json!({ "alerts": alerts, "logs": logs }));
    }
    let _ = std::fs::remove_dir_all(&root);
    Value::Array(out)
}

/// A chat whose permission request waits has its hook to say so: no `needs
/// input` for it, one for the chat beside it, and one for it too once it
/// still waits 20 s after the request is over (native/SPEC.md 5.5.9).
#[test]
#[cfg(windows)]
fn a_chat_with_a_request_of_its_own_gets_no_needs_input() {
    let root = std::env::temp_dir().join(format!("chatq-livealerts-asking-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&root);
    let data = root.join("data");
    let dir = data.join("permit-live");
    std::fs::create_dir_all(&dir).unwrap();
    let paths = OverlayPaths::from_data(&data.to_string_lossy());
    let cfg = json!({ "ntfy": { "topic": "t" }, "phoneWhilePresent": true });
    std::fs::write(paths.core.config(), cfg.to_string()).unwrap();
    let (rid, raw) = ("aaaaaaaaaa", "{}");
    let until = chatq_core::time::stamp_utc(base() + TimeDelta::hours(1));
    let req = json!({ "v": 1, "rid": rid, "state": "open", "session": "s1", "lock": true,
        "tool": "Bash", "inputRaw": raw, "until": until,
        "digest": chatq_core::permitbridge::digest(rid, "Bash", raw) });
    std::fs::write(dir.join(format!("{rid}.req.json")), req.to_string()).unwrap();
    let held = chatq_core::fsx::try_lock(&dir.join(format!("{rid}.lock"))).unwrap();
    let mut env = Env::real(Flavour::Desktop);
    env.zone = zone();
    let mut st = State::default();
    let mono = std::time::Instant::now();
    let live: Vec<Entry> = ["s1", "s2"]
        .iter()
        .map(|s| Entry {
            session_id: s.to_string(),
            status: "waiting".into(),
            ..Entry::default()
        })
        .collect();
    let mut pass = |live: &[Entry], sec: i64| -> Vec<String> {
        let mut got: Vec<String> = alerts::update(
            &mut st,
            live,
            &[],
            &|_| false,
            &CiMap::new(),
            &CiMap::new(),
            &CiMap::new(),
            &[],
            &paths,
            zone().wall(base() + TimeDelta::seconds(sec)),
            mono + Duration::from_secs(sec as u64),
            &|| None,
            &env,
            &mut Vec::new(),
        )
        .into_iter()
        .map(|c| c.sid)
        .collect();
        got.sort();
        got
    };
    let busy: Vec<Entry> = live
        .iter()
        .map(|e| Entry {
            status: "busy".into(),
            ..e.clone()
        })
        .collect();
    assert!(pass(&busy, 0).is_empty());
    assert!(pass(&live, 1).is_empty());
    assert_eq!(pass(&live, 25), ["s2"]);
    assert!(pass(&live, 40).is_empty());
    drop(held);
    // answered from the phone: the chat reads as waiting a moment longer
    assert!(pass(&live, 46).is_empty());
    assert!(pass(&live, 59).is_empty());
    assert_eq!(pass(&live, 60), ["s1"]);
    let _ = std::fs::remove_dir_all(&root);
}

#[test]
fn overlay_livealerts_vectors() {
    let mut rep = common::Report::new("overlay-livealerts");
    for (i, case) in common::load("overlay-livealerts").iter().enumerate() {
        for fl in case.flavours() {
            let got = run(case, i, fl);
            rep.check_ordered(case, fl, &got);
        }
    }
    rep.finish();
}

/// No done alert for a `claude -p`, by its kind or its `sdk-*` entrypoint,
/// nor for a chat the watcher runs a job in; one for the chat beside them,
/// with you away - whichever window is in front, which is not asked.
#[test]
fn a_print_run_and_a_watchers_job_alert_nobody() {
    let root = std::env::temp_dir().join(format!("chatq-livealerts-none-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&root);
    let data = root.join("data");
    std::fs::create_dir_all(&data).unwrap();
    let paths = OverlayPaths::from_data(&data.to_string_lossy());
    std::fs::write(
        paths.core.config(),
        json!({ "ntfy": "made-up" }).to_string(),
    )
    .unwrap();
    let mut env = Env::real(Flavour::Desktop);
    env.zone = zone();
    let mut st = State::default();
    let mono = std::time::Instant::now();
    let entry = |sid: &str, kind: &str, entrypoint: &str, status: &str| Entry {
        session_id: sid.into(),
        status: status.into(),
        kind: kind.into(),
        entrypoint: entrypoint.into(),
        ..Entry::default()
    };
    let live = |status: &str| {
        vec![
            entry("chat", "interactive", "claude-vscode", status),
            entry("printed", "print", "cli", status),
            entry("sdk", "interactive", "sdk-cli", status),
            entry("run", "interactive", "claude-vscode", status),
        ]
    };
    let jobs = [JobView {
        job: json!({ "id": "j1", "state": "running", "sessionId": "run" }),
        ..JobView::default()
    }];
    let mut pass = |live: &[Entry], sec: i64| -> Vec<String> {
        alerts::update(
            &mut st,
            live,
            &[],
            &|_| false,
            &CiMap::new(),
            &CiMap::new(),
            &CiMap::new(),
            &jobs,
            &paths,
            zone().wall(base() + TimeDelta::seconds(sec)),
            mono + Duration::from_secs(sec as u64),
            &|| Some(100_000.0),
            &env,
            &mut Vec::new(),
        )
        .into_iter()
        .map(|c| c.sid)
        .collect()
    };
    assert!(pass(&live("busy"), 0).is_empty());
    assert!(pass(&live("idle"), 1).is_empty());
    assert_eq!(pass(&live("idle"), 8), ["chat"]);
    let _ = std::fs::remove_dir_all(&root);
}

/// The other providers' open chats, from their rows: `needs input` for one
/// that waits, `done` for one that went idle, held while its background work
/// is out; none for a turn stopped by hand or a chat a job runs in.
#[test]
fn another_providers_chats_alert_as_claudes_do() {
    for (i, provider) in ["codex", "antigravity", "copilotcli"]
        .into_iter()
        .enumerate()
    {
        let root =
            std::env::temp_dir().join(format!("chatq-livealerts-other-{}-{i}", std::process::id()));
        let _ = std::fs::remove_dir_all(&root);
        let data = root.join("data");
        std::fs::create_dir_all(&data).unwrap();
        let paths = OverlayPaths::from_data(&data.to_string_lossy());
        std::fs::write(
            paths.core.config(),
            json!({ "ntfy": "made-up" }).to_string(),
        )
        .unwrap();
        let mut env = Env::real(Flavour::Desktop);
        env.zone = zone();
        let mut st = State::default();
        let mono = std::time::Instant::now();
        let row = |sid: &str, status: &str| {
            let v = json!({ "sessionId": sid, "provider": provider, "status": status,
                "title": "Fix it", "cwd": "C:\\w", "detail": "run a tool",
                "path": "C:\\none\\record.jsonl" });
            v.as_object()
                .unwrap()
                .iter()
                .map(|(k, x)| (k.clone(), x.clone()))
                .collect::<Row>()
        };
        let rows = |status: &str| -> Vec<Row> {
            ["plain", "stopped", "run", "bg"]
                .iter()
                .map(|s| row(s, status))
                // one that waits at the first pass is no news, as Claude's
                .chain([row(
                    "asks",
                    if status == "busy" { status } else { "waiting" },
                )])
                .collect()
        };
        let jobs = [JobView {
            job: json!({ "id": "j1", "state": "running", "sessionId": "run" }),
            ..JobView::default()
        }];
        let mut pass = |status: &str, out: bool, sec: i64| -> Vec<alerts::Candidate> {
            let mut bg = CiMap::new();
            if out {
                bg.insert(
                    "bg",
                    BgInfo {
                        count: 1,
                        agents: 1,
                        ..BgInfo::default()
                    },
                );
            }
            alerts::update(
                &mut st,
                &[],
                &rows(status),
                &|sid| sid == "stopped",
                &CiMap::new(),
                &bg,
                &CiMap::new(),
                &jobs,
                &paths,
                zone().wall(base() + TimeDelta::seconds(sec)),
                mono + Duration::from_secs(sec as u64),
                &|| Some(100_000.0),
                &env,
                &mut Vec::new(),
            )
        };
        let sids = |c: &[alerts::Candidate]| {
            let mut s: Vec<(String, &str)> = c.iter().map(|c| (c.sid.clone(), c.event)).collect();
            s.sort();
            s
        };
        assert!(pass("busy", true, 0).is_empty());
        assert!(pass("idle", true, 1).is_empty());
        let done = pass("idle", true, 8);
        assert_eq!(sids(&done), [("plain".to_string(), "done")], "{provider}");
        assert_eq!(
            done[0].other,
            Some((provider, "C:\\none\\record.jsonl".to_string()))
        );
        assert_eq!(done[0].entries[0]["Name"], "Fix it");
        let asked = pass("idle", true, 30);
        assert_eq!(sids(&asked), [("asks".to_string(), "needs input")]);
        assert_eq!(asked[0].entries[0]["WaitingFor"], "run a tool");
        // the work ends: its done follows, 5 s on
        assert!(pass("idle", false, 31).is_empty());
        assert_eq!(
            sids(&pass("idle", false, 40)),
            [("bg".to_string(), "done")],
            "{provider}"
        );
        let _ = std::fs::remove_dir_all(&root);
    }
}
