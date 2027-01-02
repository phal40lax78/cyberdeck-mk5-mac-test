//! The console's job buttons as writes to the job store, each over what the
//! file holds now ([crate::jobs::update_job]): Cancel ([stop_run]); the
//! prompt Save ([save_prompt]); and `chatqrun -First`'s ([set_first]).
//! Vector: native/vectors/jobs-update.json. The When dropdown
//! ([set_when]); vector:
//! native/vectors/overlay-consolejob.json. And the run-as chips
//! ([set_run_as]); vector:
//! native/vectors/jobs-runas.json.
//!
//! What differs from PowerShell, on purpose: a job removed meanwhile is made
//! again there (putting a job first, and completing one, save without
//! `-Existing`) and here is not.

use crate::fsx;
use crate::jobs::{Updated, set_prop, state_in, update_job};
use crate::json::{get, ieq, to_ps_string, truthy};
use crate::paths::{self, Paths};
use crate::provider::Cli;
use crate::time::{Flavour, Instant, Zone, date_of_in, stamp_utc};
use crate::{attach, board, jobs, livesend, log, utf8};
use regex::Regex;
use serde_json::{Value, json};
use std::fs;
use std::io;
use std::path::PathBuf;
use std::sync::LazyLock;

/// Run next: `first` stamped (the queue's stamp),
/// so the job goes to the front of its lane, the latest one put first
/// ahead. Whatever its state, as PowerShell does.
pub fn set_first(p: &Paths, id: &str, fl: Flavour, now: Instant) -> io::Result<Updated> {
    update_job(p, id, fl, |job| {
        set_prop(job, "first", Value::String(stamp_utc(now)));
        true
    })
}

/// What [stop_run] came to.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Stopped {
    /// the caller's copy is not `running`: it ended before the click, and
    /// what it ended with stands
    NotRunning,
    /// a watcher is alive: `<id>.cancel` is written for it to read
    Cancelling,
    /// no watcher is alive: the job is `failed`, `cancelled`
    Failed,
    /// Not decided here, the step answers: the job is no longer there, no
    /// longer running, or has no history
    Step,
}

/// The stop of `job`, the caller's copy: its
/// state is the copy's, as there. `alive` is
/// whether a watcher runs (`fsx::lock_held` of
/// data/watcher.lock): the cancel file for the watcher to read within
/// seconds, else the job left running by a watcher that died is ended
/// `failed`, `cancelled - its watcher
/// was already gone`, over the file as it is now and only while that
/// still says `running`.
pub fn stop_run(
    p: &Paths,
    job: &Value,
    (fl, zone, now): (Flavour, Zone, Instant),
    alive: bool,
) -> io::Result<Stopped> {
    if !state_in(job, &["running"]) {
        return Ok(Stopped::NotRunning);
    }
    let id = to_ps_string(get(Some(job), "id"));
    if alive {
        let file = PathBuf::from(paths::join(&p.queue, &format!("{id}.cancel")));
        fsx::save_text(&file, "cancel")?;
        return Ok(Stopped::Cancelling);
    }
    // a repeating job cancelled has no next copy ([crate::repeat::add])
    let result = json!({ "kind": "failed", "reason": "cancelled - its watcher was already gone" });
    Ok(
        match jobs::finish_job(
            p,
            &id,
            (&["running"], "failed", "cancelled"),
            result,
            (fl, now, Some(zone)),
        )? {
            jobs::Written::Saved(_) => Stopped::Failed,
            _ => Stopped::Step,
        },
    )
}

/// What [save_prompt] came to.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Prompted {
    /// the prompt file is written
    Saved,
    /// the caller's copy is not `queued`: an edit now changes nothing
    NotQueued,
    /// Not decided here, the step answers: the job names no prompt file
    Step,
}

/// The head the queue wrote, which an edited prompt keeps, as
/// `^\s*<!--\s*chatq:.*?-->\s*` finds it: a prompt without it is no job's.
static HEAD: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"(?s)\A\s*<!--\s*chatq:.*?-->\s*").expect("the head pattern is valid")
});

/// The console's prompt save
/// `save`, of `job`, the caller's copy: a queued job's prompt file written
/// with the head it already has ([HEAD], read from the file as .NET reads
/// it) and `text`, written whole. A file not there is
/// an empty one. The job's own file is not touched.
pub fn save_prompt(p: &Paths, job: &Value, text: &str, fl: Flavour) -> io::Result<Prompted> {
    if !state_in(job, &["queued"]) {
        return Ok(Prompted::NotQueued);
    }
    let name = to_ps_string(get(Some(job), "promptFile"));
    if name.is_empty() {
        return Ok(Prompted::Step);
    }
    let file = PathBuf::from(paths::join(&p.queue, &name));
    let old = if file.is_file() {
        utf8::read_text(&fs::read(&file)?, fl).0
    } else {
        String::new()
    };
    let head = HEAD.find(&old).map_or("", |m| m.as_str());
    fsx::save_text(&file, &format!("{head}{text}"))?;
    Ok(Prompted::Saved)
}

/// `$script:ChatqDot`
const DOT: char = '\u{00B7}';

/// The chip of a waiting job that [set_run_as] sets (its `-What`).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Chip {
    /// `mode`: the permission mode, a Codex job's sandbox
    Mode,
    /// `model`: the job's `runModel`
    Model,
}

impl Chip {
    /// `-What`, as the words say it.
    fn word(self) -> &'static str {
        match self {
            Chip::Mode => "mode",
            Chip::Model => "model",
        }
    }
}

/// What [set_run_as] came to.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum RanAs {
    /// written over the job's file, and the line in jobs.log made
    /// (PowerShell's `$null` answer)
    Set,
    /// not done: the words it returns, for the console to say
    Refused(String),
}

/// Why `model` cannot name a
/// model, or None - a name with a space, a quote or a `%` in it, which could
/// never reach an npm claude.cmd.
pub fn model_refusal(model: &str) -> Option<String> {
    let m = model.trim();
    m.chars()
        .any(|c| c.is_whitespace() || c == '"' || c == '%')
        .then(|| format!("-Model '{m}': a model's name holds no space, quote or %"))
}

/// Why a job of `provider` cannot
/// run in `mode`, or None. A Codex chat's mode is one of the three sandbox
/// words (case counts), a Claude chat's is never one of them; an
/// Antigravity chat takes default, plan or acceptEdits (case counts) and
/// nothing else, bypassPermissions included; a Copilot CLI chat takes default,
/// plan or bypassPermissions; none given is the chat's own.
pub fn mode_refusal(provider: &str, mode: &str) -> Option<String> {
    let m = mode.trim();
    if m.is_empty() {
        return None;
    }
    let sandbox = Cli::Codex.mode(m).is_some();
    if ieq(provider, "codex") && !sandbox {
        return Some(format!(
            "a Codex chat runs in a sandbox - -Sandbox read-only, workspace-write or danger-full-access - not in mode {m}"
        ));
    }
    if ieq(provider, "antigravity") {
        if sandbox {
            return Some(format!(
                "{m} is a Codex sandbox - an Antigravity chat takes -Mode"
            ));
        }
        if Cli::Antigravity.mode(m).is_none() {
            return Some(format!(
                "an Antigravity chat takes -Mode default, plan or acceptEdits - not {m}"
            ));
        }
        return None;
    }
    if ieq(provider, "copilotcli") {
        if sandbox {
            return Some(format!(
                "{m} is a Codex sandbox - a Copilot CLI chat takes -Mode"
            ));
        }
        if Cli::CopilotCli.mode(m).is_none() {
            return Some(format!(
                "a Copilot CLI chat takes -Mode default, plan or bypassPermissions - not {m}"
            ));
        }
        return None;
    }
    if !ieq(provider, "codex") && sandbox {
        return Some(format!(
            "{m} is a Codex sandbox - a Claude chat takes -Mode"
        ));
    }
    None
}

/// A job's provider in words: its name
/// title-cased (`ToTitleCase` leaves an all-capitals word as it is), Claude
/// where it is empty.
fn provider_word(provider: &str) -> String {
    if provider.is_empty() {
        return "Claude".into();
    }
    if ieq(provider, "copilotcli") {
        return "Copilot CLI".into();
    }
    if !provider.chars().any(char::is_lowercase) {
        return provider.into();
    }
    let mut cs = provider.chars();
    let first = cs.next().map(|c| c.to_uppercase().to_string());
    first.unwrap_or_default() + &cs.as_str().to_lowercase()
}

/// What a run-as change checks of a job as its file has it, and then does
/// to it, for `v`, the value trimmed: the words it refuses with.
fn run_as_edit(job: &mut Value, chip: Chip, v: &str) -> Result<(), String> {
    let seq = to_ps_string(get(Some(job), "seq"));
    if !jobs::state_in(job, &["queued"]) {
        let state = to_ps_string(get(Some(job), "state"));
        return Err(format!(
            "#{seq} is {state} - its {} is fixed now",
            chip.word()
        ));
    }
    let own = if v.is_empty() {
        Value::Null
    } else {
        Value::String(v.to_string())
    };
    match chip {
        Chip::Model => {
            if let Some(no) = model_refusal(v) {
                return Err(no);
            }
            set_prop(job, "runModel", own);
        }
        Chip::Mode => {
            let provider = to_ps_string(get(Some(job), "provider"));
            if let Some(no) = mode_refusal(&provider, v) {
                let whose = provider_word(&provider);
                return Err(format!("#{seq} is a {whose} chat's: {no}"));
            }
            set_prop(job, "mode", own);
        }
    }
    Ok(())
}

/// The run-as change of `job`, the caller's copy: the
/// chip's `value` (trimmed; none puts back the chat's own, the property set
/// to null) set over the job as its file has it now, and only while that
/// says `queued`, the watcher reading both as the run starts. The job is
/// found again by its id ([jobs::update_job]): an id two files hold is
/// refused in its words, and one no file holds is `#<seq> is gone`, after the
/// checks PowerShell makes of the caller's copy then. The jobs.log line is
/// the job log's, stamped in `zone`.
pub fn set_run_as(
    p: &Paths,
    job: &Value,
    chip: Chip,
    value: &str,
    (fl, zone, now): (Flavour, Zone, Instant),
) -> io::Result<RanAs> {
    let id = to_ps_string(get(Some(job), "id"));
    let seq = to_ps_string(get(Some(job), "seq"));
    let v = value.trim();
    let mut checked = false;
    let mut no = None;
    let updated = update_job(p, &id, fl, |j| {
        checked = true;
        match run_as_edit(j, chip, v) {
            Ok(()) => true,
            Err(why) => {
                no = Some(why);
                false
            }
        }
    })?;
    Ok(match updated {
        Updated::Twin(n) => RanAs::Refused(format!(
            "#{seq}'s id is in {n} job files - put that right first"
        )),
        // no file holds it: PowerShell goes on with the caller's copy, which
        // may refuse before the save finds the file gone
        Updated::Gone if !checked => RanAs::Refused(
            run_as_edit(&mut job.clone(), chip, v)
                .err()
                .unwrap_or_else(|| format!("#{seq} is gone")),
        ),
        Updated::Gone => RanAs::Refused(format!("#{seq} is gone")),
        Updated::Declined(_) => RanAs::Refused(no.unwrap_or_default()),
        Updated::Saved(saved) => {
            let codex = ieq(&to_ps_string(get(Some(&saved), "provider")), "codex");
            let word = if chip == Chip::Mode && codex {
                "sandbox"
            } else {
                chip.word()
            };
            let line = format!(
                "#{} {word} {} {DOT} {}",
                to_ps_string(get(Some(&saved), "seq")),
                if v.is_empty() {
                    "as the chat has it"
                } else {
                    v
                },
                to_ps_string(get(Some(&saved), "title"))
            );
            // best effort, as the job log is
            let _ = log::add_log_line_in(&p.log_dir(), "jobs.log", &line, now, zone);
            RanAs::Set
        }
    })
}

/// Where [set_when] puts a waiting job: its `-When`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Place {
    /// `now`: the front of its lane, the watcher then asked to try it
    Now,
    /// `first`: next in line, the front of its lane
    First,
    /// `turn`: behind what is queued
    Turn,
}

/// The `#n` of the run that the waiting job `id` can be cut into: one in its
/// chat that takes more ([livesend::run_ahead]), and a prompt it takes
/// ([livesend::cuts]). None for any other job.
pub fn cuts_into(p: &Paths, id: &str, fl: Flavour, zone: Zone) -> io::Result<Option<String>> {
    let all = jobs::get_jobs(&p.queue_dir(), fl, zone);
    let waiting = jobs::find_exact(&all, id).filter(|j| state_in(j, &["queued"]));
    let Some((job, run)) = waiting.and_then(|j| Some((j, livesend::run_ahead(&all, j)?))) else {
        return Ok(None);
    };
    let prompt = board::read_prompt(&p.queue, job)?.unwrap_or_default();
    let goes = livesend::cuts(job, &prompt, !attach::list_for(p, id).is_empty());
    Ok(goes.then(|| to_ps_string(get(Some(run), "seq"))))
}

/// Now, for a job that waits behind a run in its own chat: `cutIn` set, so the
/// watcher does not hold it for that run but puts it into the chat, which
/// reads it in the middle of its turn. What [cuts_into] says; None
/// sets nothing. The watcher takes the mark off as it starts the job, so one
/// that did not go in waits as any other.
pub fn cut_in(p: &Paths, id: &str, fl: Flavour, zone: Zone) -> io::Result<Option<String>> {
    let Some(run) = cuts_into(p, id, fl, zone)? else {
        return Ok(None);
    };
    let set = update_job(p, id, fl, |j| {
        let waits = state_in(j, &["queued"]);
        if waits {
            set_prop(j, "cutIn", Value::Bool(true));
        }
        waits
    })?;
    Ok(matches!(set, Updated::Saved(_)).then_some(run))
}

/// What [set_when] came to.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Placed {
    /// written over the job's file; `dropped`, a notBefore still ahead was
    /// cleared with it
    Set { dropped: bool },
    /// not done: the words for the console to say
    Refused(String),
}

/// What a change of when checks of a job as its file has it, and then does to
/// it: whether it dropped a set time, or the words it refuses with.
fn when_edit(
    job: &mut Value,
    at: Place,
    (fl, zone, now): (Flavour, Zone, Instant),
) -> Result<bool, String> {
    if !jobs::state_in(job, &["queued"]) {
        let seq = to_ps_string(get(Some(job), "seq"));
        let state = to_ps_string(get(Some(job), "state"));
        return Err(format!("#{seq} is {state} - its place is fixed now"));
    }
    let ahead = date_of_in(get(Some(job), "notBefore"), fl, zone).filter(|t| *t > now);
    // a repeating job's slot is kept for its next copy, so one run early is
    // not sent again at that slot
    if let Some(slot) = ahead.filter(|_| truthy(get(Some(job), "every"))) {
        set_prop(job, "repeatFrom", Value::String(stamp_utc(slot)));
    }
    let first = match at {
        Place::Now | Place::First => Value::String(stamp_utc(now)),
        Place::Turn => Value::Null,
    };
    set_prop(job, "first", first);
    set_prop(job, "notBefore", Value::Null);
    // only a job back in its turn gives up a send past the usage reserve
    if at == Place::Turn {
        set_prop(job, "sendNow", Value::Bool(false));
    }
    if at != Place::Now && get(Some(job), "cutIn").is_some() {
        set_prop(job, "cutIn", Value::Null);
    }
    Ok(ahead.is_some())
}

/// The change of when of `job`, the caller's copy: its
/// place in the queue set over the job as its file has it now, and only while
/// that says `queued`. `whenSpare` is never touched. An id two files hold,
/// and a job gone, are refused as [set_run_as] refuses them.
pub fn set_when(
    p: &Paths,
    job: &Value,
    at: Place,
    clock: (Flavour, Zone, Instant),
) -> io::Result<Placed> {
    let id = to_ps_string(get(Some(job), "id"));
    let seq = to_ps_string(get(Some(job), "seq"));
    let mut said = None;
    let updated = update_job(p, &id, clock.0, |j| {
        let done = when_edit(j, at, clock);
        let ok = done.is_ok();
        said = Some(done);
        ok
    })?;
    Ok(match updated {
        Updated::Twin(n) => Placed::Refused(format!(
            "#{seq}'s id is in {n} job files - put that right first"
        )),
        // no file holds it: PowerShell goes on with the caller's copy, which
        // may refuse before the save finds the file gone
        Updated::Gone => Placed::Refused(
            said.unwrap_or_else(|| when_edit(&mut job.clone(), at, clock))
                .err()
                .unwrap_or_else(|| format!("#{seq} is gone")),
        ),
        Updated::Declined(_) => Placed::Refused(said.and_then(Result::err).unwrap_or_default()),
        Updated::Saved(_) => Placed::Set {
            dropped: said.and_then(Result::ok).unwrap_or_default(),
        },
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Only a plain prompt behind a run that takes more cuts in; the mark goes
    /// with a place that is not Now.
    #[test]
    fn a_prompt_cuts_into_a_run_that_takes_more_alone() {
        let root = std::env::temp_dir().join(format!("cutin-{}", crate::live::signals::guid()));
        let p = Paths::new(root.to_str().unwrap());
        fs::create_dir_all(p.queue_dir()).unwrap();
        let (fl, zone) = (Flavour::Desktop, Zone::Local);
        let put = |id: &str, seq: i64, more: Value| {
            let mut j = json!({"id": id, "seq": seq, "state": "queued", "provider": "claude",
                "kind": "prompt", "sessionId": "s-1", "title": "t", "history": [],
                "promptFile": format!("{id}.md")});
            for (k, v) in more.as_object().unwrap() {
                j[k] = v.clone();
            }
            fs::write(p.queue_dir().join(format!("{id}.json")), j.to_string()).unwrap();
        };
        let words = |id: &str, t: &str| {
            fs::write(p.queue_dir().join(format!("{id}.md")), t).unwrap();
        };
        let cut = |id: &str| cut_in(&p, id, fl, zone).unwrap();
        words("b", "do it");
        put("b", 2, json!({}));
        assert_eq!(cut("b"), None, "no run");
        put("a", 1, json!({"state": "running"}));
        assert_eq!(cut("b"), None, "a run that takes no more");
        put(
            "a",
            1,
            json!({"state": "running", "cutInto": true, "sessionId": "s-2"}),
        );
        assert_eq!(cut("b"), None, "another chat's");
        put("a", 1, json!({"state": "running", "cutInto": true}));
        words("b", "/compact");
        assert_eq!(cut("b"), None, "a command");
        words("b", "do it");
        put("b", 2, json!({"mode": "plan"}));
        assert_eq!(cut("b"), None, "a mode of its own");
        put("b", 2, json!({}));
        assert_eq!(cut("b").as_deref(), Some("1"));
        let job = || jobs::find_exact(&jobs::get_jobs(&p.queue_dir(), fl, zone), "b").cloned();
        assert_eq!(job().unwrap()["cutIn"], true);
        set_when(
            &p,
            &job().unwrap(),
            Place::Turn,
            (fl, zone, chrono::Utc::now()),
        )
        .unwrap();
        assert!(job().unwrap()["cutIn"].is_null());
        // the other programs' hooks have a limit of their own
        for cli in ["codex", "antigravity", "copilotcli"] {
            put(
                "a",
                1,
                json!({"state": "running", "cutInto": true, "provider": cli}),
            );
            put("b", 2, json!({"provider": cli}));
            words("b", "do it");
            assert_eq!(cut("b").as_deref(), Some("1"), "{cli}");
            words("b", "/compact");
            assert_eq!(cut("b"), None, "{cli}");
        }
        fs::remove_dir_all(&root).unwrap();
    }

    fn head(t: &str) -> &str {
        HEAD.find(t).map_or("", |m| m.as_str())
    }

    #[test]
    fn a_codex_sandbox_on_a_copilot_cli_chat_is_refused_as_one() {
        assert_eq!(
            mode_refusal("copilotcli", "read-only").as_deref(),
            Some("read-only is a Codex sandbox - a Copilot CLI chat takes -Mode")
        );
        assert_eq!(mode_refusal("copilotcli", "plan"), None);
    }

    #[test]
    fn the_head_is_the_queues_comment_and_the_space_after_it() {
        assert_eq!(
            head("<!-- chatq: x -->\n\nFix it."),
            "<!-- chatq: x -->\n\n"
        );
        assert_eq!(
            head("  \n<!--chatq:a\nb-->  Fix"),
            "  \n<!--chatq:a\nb-->  "
        );
        // the first close ends it
        assert_eq!(head("<!-- chatq: a --> b -->c"), "<!-- chatq: a --> ");
        assert_eq!(head("Fix it.\n<!-- chatq: x -->"), "");
        assert_eq!(head("<!-- other: x -->"), "");
        assert_eq!(head(""), "");
    }
}
