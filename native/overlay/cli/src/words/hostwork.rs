//! `host-work --host-pid N [--host-start MS] [--claude DIR]`: the Claude
//! chats one VS Code window runs and what keeps each working
//! ([Get-ChatHostWork](src/host-work.ps1)), its line
//! ([ConvertTo-ChatHostWorkJson](src/host-work.ps1)) and the note it leaves
//! ([Save-ChatHostWorkNote](src/host-work.ps1)).

use super::{Args, FL, ZONE};
use chatq_core::json::{get, ieq, to_pretty, to_ps_string};
use chatq_core::live::background::{
    background_tasks, entry_start, instant_of_filetime, min_wall, print_live, wall_of,
};
use chatq_core::live::chatidle::last_written;
use chatq_core::live::idleended::{HostStarts, host_is_here, read_notes};
use chatq_core::live::procs;
use chatq_core::live::registry::{RegistryCache, is_session_alive, read_registry, registry_dir};
use chatq_core::live::transcript::find_transcript_in;
use chatq_core::live::types::{Entry, Proc};
use chatq_core::paths::Paths;
use chatq_core::time::stamp_utc;
use chatq_core::{fsx, jobs, phoneboard, prelive};
use chatq_overlay_collect::types::Seams;
use chatq_overlay_collect::unread::{PassProcs, process_chain};
use chrono::{DateTime, Duration, NaiveDateTime, Utc};
use serde_json::{Value, json};
use std::collections::HashMap;
use std::path::{Path, PathBuf};

/// `$script:ChatIdleSeconds`
const SECONDS: i64 = 60;
/// `$script:ChatHostWorkHours`
const KEEP_HOURS: u64 = 12;

/// One chat of the window.
struct Chat {
    sid: String,
    pids: Vec<i32>,
    cwd: String,
    file: Option<PathBuf>,
    why: &'static str,
    written: bool,
    since: Option<NaiveDateTime>,
    shells: i32,
}

struct Look {
    known: bool,
    chats: Vec<Chat>,
}

pub(super) fn run(a: &Args) -> Result<Value, String> {
    let host: i32 = a
        .get("host-pid")
        .parse()
        .map_err(|_| "--host-pid is no number".to_string())?;
    let start: i64 = a.get("host-start").parse().unwrap_or(0);
    let claude = match a.get("claude") {
        "" => chatq_overlay_collect::paths::user_home().join(".claude"),
        dir => PathBuf::from(dir),
    };
    let paths = a.paths();
    let now = Utc::now();
    let look = look(&paths, &claude, host, now)?;
    save_note(&paths, host, start, &look, now);
    let chats: Vec<Value> = look
        .chats
        .iter()
        .map(|c| {
            json!({
                "sessionId": c.sid,
                "pids": c.pids,
                "file": c.file.as_ref().map(|f| f.to_string_lossy()),
                "why": c.why,
                "written": c.written,
            })
        })
        .collect();
    Ok(json!({ "hostPid": host, "known": look.known, "chats": chats }))
}

/// Whether `file` was written in the last [SECONDS], by a record of a turn.
fn written(file: Option<&Path>, cut: NaiveDateTime) -> bool {
    let Some(file) = file else { return false };
    let Some(wrote) = mtime(file) else {
        return false;
    };
    wrote > cut && last_written(file, wrote, FL, ZONE) > cut
}

fn mtime(file: &Path) -> Option<NaiveDateTime> {
    let t = std::fs::metadata(file).ok()?.modified().ok()?;
    Some(wall_of(t, ZONE))
}

/// The chat's transcript, for an id that is one.
fn transcript(claude: &Path, cwd: &str, sid: &str) -> Option<PathBuf> {
    if !phoneboard::is_guid(sid) {
        return None;
    }
    find_transcript_in(claude, cwd, sid, FL)
}

fn look(paths: &Paths, claude: &Path, host: i32, now: DateTime<Utc>) -> Result<Look, String> {
    // no table, no answer: every chat would read as dead, and a reload would
    // go ahead over one that works. Failed here, the caller takes the chats
    // as not checked, and the window's note stays
    let list = super::processes(procs::table).ok_or("the processes cannot be listed")?;
    let table: HashMap<u32, Proc> = list.iter().map(|p| (p.pid, p.clone())).collect();
    let machine = chatq_overlay_collect::sys::machine_name();
    let sessions = registry_dir(&claude.to_string_lossy(), Path::new(""));
    let live: Vec<Entry> = read_registry(&sessions, &mut RegistryCache::default(), FL)?
        .into_iter()
        .filter(|e| is_session_alive(e, &table, ZONE, None, &machine, FL))
        .collect();

    // the parents that tell one window's chats from another's: Windows alone
    let chain_table = cfg!(windows).then_some(&table);
    let mut known = true;
    let mut mine: Vec<&Entry> = Vec::new();
    let seams = Seams::real();
    let mut chains = HashMap::new();
    let mut pass = PassProcs {
        taken: true,
        table: chain_table.cloned(),
        took_ms: 0,
    };
    for e in &live {
        if !e.kind.is_empty() && !ieq(&e.kind, "interactive") {
            continue;
        }
        if chain_table.is_none() {
            known = false;
            if e.entrypoint.is_empty() || ieq(&e.entrypoint, "claude-vscode") {
                mine.push(e);
            }
        } else if process_chain(&mut chains, e, &mut pass, &seams).contains(&host) {
            mine.push(e);
        }
    }
    let running: Vec<Value> = jobs::get_jobs(&paths.queue_dir(), FL, ZONE)
        .into_iter()
        .filter(|j| {
            ieq(&to_ps_string(get(Some(j), "state")), "running")
                && !to_ps_string(get(Some(j), "sessionId")).is_empty()
        })
        .collect();
    let ended: Vec<Value> = read_notes(&Path::new(&paths.data).join("idle-ended.json"))
        .into_iter()
        .filter(|n| {
            to_ps_string(get(Some(n), "hostPid")) == host.to_string()
                && print_live(&live, &to_ps_string(get(Some(n), "sessionId")))
        })
        .filter(|n| {
            if chain_table.is_none() {
                return true;
            }
            let mut starts = HostStarts::new();
            if let Ok(pid) = u32::try_from(host)
                && table.contains_key(&pid)
            {
                starts.insert(host, procs::start_of(pid).and_then(instant_of_filetime));
            }
            host_is_here(n, &starts)
        })
        .collect();
    let cut = ZONE.wall(now - Duration::seconds(SECONDS));
    let shells = |pids: &[i32]| prelive::shell_child_count(&list, pids, cfg!(windows)).unwrap_or(0);

    // one chat a session, in the order first met
    let mut by_sid: Vec<(String, Vec<&Entry>)> = Vec::new();
    for e in mine {
        if e.session_id.is_empty() {
            continue;
        }
        match by_sid.iter_mut().find(|(s, _)| ieq(s, &e.session_id)) {
            Some((_, es)) => es.push(e),
            None => by_sid.push((e.session_id.clone(), vec![e])),
        }
    }
    let job_of = |sid: &str| {
        running
            .iter()
            .any(|j| ieq(&to_ps_string(get(Some(j), "sessionId")), sid))
    };
    let mut procs_once = Some(Some(list.clone()));
    let mut chats = Vec::new();
    for (sid, es) in &by_sid {
        let cwd = es[0].cwd.clone();
        let file = transcript(claude, &cwd, sid);
        let wrote = file.as_deref().and_then(mtime);
        let starts: Vec<NaiveDateTime> = es
            .iter()
            .map(|e| entry_start(e, &mut procs_once, &mut procs::table, ZONE))
            .collect();
        let status = |w: &str| es.iter().any(|e| ieq(&e.status, w));
        let why = if status("busy") {
            "turn"
        } else if status("waiting") {
            "prompt"
        } else if print_live(&live, sid) || job_of(sid) {
            "run"
        } else if let (Some(wrote), Some(file)) = (wrote, file.as_deref())
            // untouched since a process started: it has started nothing. No
            // print-mode run of it is alive, so what one started is dead
            && starts.iter().any(|&since| {
                wrote >= since && !background_tasks(file, since, true, FL, ZONE).is_empty()
            })
        {
            "background"
        } else {
            ""
        };
        let pids: Vec<i32> = es.iter().map(|e| e.pid).collect();
        let shells = if why == "run" { 0 } else { shells(&pids) };
        chats.push(Chat {
            sid: sid.clone(),
            written: written(file.as_deref(), cut),
            since: starts.into_iter().filter(|&s| s > min_wall()).min(),
            pids,
            cwd,
            file,
            why,
            shells,
        });
    }
    let listed = |chats: &[Chat], sid: &str| chats.iter().any(|c| ieq(&c.sid, sid));
    // the running jobs no process of this window held: a run each
    for j in &running {
        let sid = to_ps_string(get(Some(j), "sessionId"));
        if listed(&chats, &sid) {
            continue;
        }
        let path = to_ps_string(get(Some(j), "path"));
        let file = (!path.is_empty()).then(|| PathBuf::from(path));
        chats.push(Chat {
            sid,
            pids: Vec::new(),
            cwd: to_ps_string(get(Some(j), "cwd")),
            written: written(file.as_deref(), cut),
            file,
            why: "run",
            since: None,
            shells: 0,
        });
    }
    // the noted chats a claude -p goes into: a run each, with no pids
    for n in &ended {
        let sid = to_ps_string(get(Some(n), "sessionId"));
        if listed(&chats, &sid) {
            continue;
        }
        let cwd = live
            .iter()
            .find(|e| ieq(&e.session_id, &sid))
            .map_or_else(String::new, |e| e.cwd.clone());
        let file = transcript(claude, &cwd, &sid);
        chats.push(Chat {
            written: written(file.as_deref(), cut),
            sid,
            pids: Vec::new(),
            cwd,
            file,
            why: "run",
            since: None,
            shells: 0,
        });
    }
    Ok(Look { known, chats })
}

/// data/host-work/<host pid>.json: what the window's chats were doing, kept
/// while one works so a reload that goes ahead leaves its cut-offs; removed
/// when none does. Notes past 12 h go. Never fails.
fn save_note(paths: &Paths, host: i32, start: i64, look: &Look, now: DateTime<Utc>) {
    let dir = Path::new(&paths.data).join("host-work");
    let old = std::time::SystemTime::now() - std::time::Duration::from_secs(KEEP_HOURS * 3600);
    for f in std::fs::read_dir(&dir).into_iter().flatten().flatten() {
        let json = f
            .path()
            .extension()
            .is_some_and(|e| e.eq_ignore_ascii_case("json"));
        let stale = f
            .metadata()
            .and_then(|m| m.modified())
            .is_ok_and(|t| t < old);
        if json && stale {
            let _ = std::fs::remove_file(f.path());
        }
    }
    if host <= 0 {
        return;
    }
    let path = dir.join(format!("{host}.json"));
    let work: Vec<Value> = look
        .chats
        .iter()
        .filter_map(|c| {
            let file = c.file.as_ref()?;
            let why = match c.why {
                "turn" | "prompt" | "background" => c.why,
                "" if c.shells > 0 => "shell",
                _ => return None,
            };
            let size = std::fs::metadata(file).map_or(0, |m| m.len());
            let since = c.since.as_ref().map(|s| stamp_utc(ZONE.instant_of(s)));
            let mut row = json!({
                "sessionId": c.sid, "cwd": c.cwd, "file": file.to_string_lossy(),
                "why": why, "size": size, "since": since,
            });
            if c.shells > 0 {
                row["shells"] = c.shells.into();
            }
            Some(row)
        })
        .collect();
    if !look.known || work.is_empty() {
        let _ = std::fs::remove_file(&path);
        return;
    }
    let started = (start > 0)
        .then(|| DateTime::<Utc>::from_timestamp_millis(start).map(stamp_utc))
        .flatten();
    let note = json!({
        "v": 1, "hostPid": host, "hostStart": started, "at": stamp_utc(now), "chats": work,
    });
    let _ = std::fs::create_dir_all(&dir);
    let _ = fsx::save_text(&path, &to_pretty(&note));
}
