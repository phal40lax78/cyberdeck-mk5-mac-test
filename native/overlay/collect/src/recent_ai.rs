//! The other AIs' chats under Recent: the closed ones of Codex, Antigravity
//! and Copilot CLI, put among Claude's ([crate::recent], whose own listing
//! PowerShell's answers pin and which this leaves as it is). The Rust host's
//! own.
//!
//! VS Code's own Copilot chats are none: nothing says which of them is open
//! ([crate::copilot_chat]).

use crate::index::{Homes, Newest, Provider};
use crate::recent::{POOL, RecentState, folder_there, project_leaf, split_recent};
use crate::remove::take::Places;
use crate::types::{CiSet, Env, Pass, RecentRow, Seams, fold};
use chatq_core::live::index::IndexRow;
use chrono::{NaiveDateTime, TimeDelta};
use std::path::Path;

const AIS: [Provider; 3] = [Provider::Codex, Provider::Antigravity, Provider::CopilotCli];
/// The folders are listed again after this long, and at once when a chat
/// opened, closed or was snoozed.
const LIST_S: i64 = 60;

#[derive(Clone, Debug, Default)]
pub struct Others {
    /// the last listing; None for one due now
    pub at: Option<NaiveDateTime>,
    /// the chats that had a row of their own then
    skip: Vec<String>,
    /// what the transcripts read so far said
    read: Vec<IndexRow>,
    rows: Vec<RecentRow>,
}

/// Claude's rows alone, as [crate::recent::update_recent] left them.
pub fn part(st: &mut RecentState) {
    let claude = |r: &RecentRow| r.provider.is_empty();
    st.recent.retain(claude);
    st.more.retain(claude);
}

/// The other AIs' closed chats put in by their time, `count` of them all
/// shown and the rest past it. `skip` are the chats with a row of their own.
pub fn join(
    st: &mut RecentState,
    count: i32,
    skip: &CiSet,
    data: &Path,
    pass: &Pass,
    seams: &Seams,
    env: &Env,
) {
    let mut ids: Vec<String> = skip.keys().map(fold).collect();
    ids.sort();
    let o = &mut st.others;
    let due = o.at.is_none_or(|at| {
        pass.wall < at || pass.wall - at >= TimeDelta::seconds(LIST_S) || ids != o.skip
    });
    if due {
        o.at = Some(pass.wall);
        o.skip = ids;
        o.rows = list(&mut o.read, skip, data, seams, env);
    }
    if o.rows.is_empty() {
        return;
    }
    let mut all: Vec<RecentRow> = st.recent.drain(..).chain(st.more.drain(..)).collect();
    all.extend(st.others.rows.iter().cloned());
    all.sort_by_key(|r| std::cmp::Reverse(r.since));
    all.truncate(POOL as usize);
    (st.recent, st.more) = split_recent(&all, count);
}

/// Where each AI keeps its chats, by `env`.
pub(crate) fn homes(env: &Env) -> Homes {
    let (gemini, code_user) = Places::folders(env);
    Homes {
        claude: env.claude_home.clone(),
        codex: env.codex_home.clone(),
        gemini,
        copilot: env.copilot_home.clone(),
        code_user,
    }
}

fn list(
    read: &mut Vec<IndexRow>,
    skip: &CiSet,
    data: &Path,
    seams: &Seams,
    env: &Env,
) -> Vec<RecentRow> {
    let homes = homes(env);
    let ask = Newest {
        ais: &AIS,
        homes: &homes,
        data,
        env,
    };
    let mut out = Vec::new();
    ask.each(read, &|id| skip.contains_key(id), &mut |row, since| {
        let cwd = row.cwd.clone().unwrap_or_default();
        // nothing was said in one with no words, which the index titles so
        let words = !row.title.is_empty() && row.title != "(empty)";
        // as for Claude's: a chat of a folder that is gone is not offered
        let shown = !row.hidden && words && (cwd.is_empty() || folder_there(&cwd, seams));
        if shown {
            out.push(RecentRow {
                key: format!("recent:{}", row.id),
                provider: row.provider.clone(),
                path: row.path.clone(),
                project: project_leaf(&cwd, env.fl).unwrap_or_default(),
                title: row.title.clone(),
                session_id: row.id.clone(),
                cwd,
                state_text: String::new(),
                since,
            });
        }
        out.len() < POOL as usize
    });
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::index::testkit::{Sandbox, env};

    use std::path::PathBuf;
    use std::time::{Duration, SystemTime};

    const A: &str = "aaaaaaaa-1111-4222-8333-000000000001";
    const B: &str = "bbbbbbbb-1111-4222-8333-000000000002";
    const C: &str = "cccccccc-1111-4222-8333-000000000003";
    const D: &str = "dddddddd-1111-4222-8333-000000000004";

    struct Box_ {
        sb: Sandbox,
        env: Env,
        seams: Seams,
        st: RecentState,
    }

    fn boxed(name: &str) -> Box_ {
        let sb = Sandbox::new(name);
        let env = Env {
            user_home: sb.root.clone(),
            copilot_home: sb.root.join("copilot"),
            ..env(&sb)
        };
        let seams = Seams {
            folder: Some(Box::new(|p| p != "D:\\gone")),
            ..Seams::real()
        };
        let st = RecentState::default();
        Box_ { sb, env, seams, st }
    }

    impl Box_ {
        fn aged(&self, path: PathBuf, text: &str, mins: u64) -> PathBuf {
            self.sb.put(&path, text);
            let f = std::fs::File::options().write(true).open(&path).unwrap();
            f.set_modified(SystemTime::now() - Duration::from_secs(mins * 60))
                .unwrap();
            path
        }

        fn codex(&self, id: &str, meta: &str, mins: u64) -> PathBuf {
            let p = format!("sessions/2026/12/01/rollout-2026-12-01T10-00-00-{id}.jsonl");
            self.aged(self.sb.codex.join(p), &format!(
                "{{\"type\":\"session_meta\",\"payload\":{{\"id\":\"{id}\",\"cwd\":\"D:\\\\work\\\\app\"{meta}}}}}\n{{\"payload\":{{\"role\":\"user\",\"content\":[{{\"type\":\"input_text\",\"text\":\"codex ask\"}}]}}}}\n"
            ), mins)
        }

        fn cli(&self, id: &str, cwd: &str, mins: u64) -> PathBuf {
            let dir = self.sb.root.join("copilot/session-state").join(id);
            self.sb.put(
                &dir.join("workspace.yaml"),
                &format!("cwd: {cwd}\nname: a cli chat\n"),
            );
            self.aged(
                dir.join("events.jsonl"),
                "{\"type\":\"user.message\",\"data\":{\"content\":\"cli ask\"}}\n",
                mins,
            )
        }

        fn agy(&self, id: &str, mins: u64) -> PathBuf {
            let p = format!(
                ".gemini/antigravity-cli/brain/{id}/.system_generated/logs/transcript.jsonl"
            );
            self.aged(
                self.sb.root.join(p),
                "{\"type\":\"USER_INPUT\",\"content\":\"ask agy\"}\n",
                mins,
            )
        }

        fn claude(&mut self, id: &str, mins: i64) {
            self.st.recent.push(RecentRow {
                key: format!("recent:{id}"),
                session_id: id.into(),
                title: "claude".into(),
                since: chrono::Utc::now().timestamp_millis() - mins * 60_000,
                ..RecentRow::default()
            });
        }

        fn pass(&mut self, count: i32, skip: &[&str], secs: i64) -> Vec<(String, String)> {
            let mut set = CiSet::new();
            for s in skip {
                set.insert((*s).to_string(), ());
            }
            let mut pass = Pass::start(chrono::Utc::now(), self.env.zone);
            pass.wall += TimeDelta::seconds(secs);
            part(&mut self.st);
            let data = self.sb.data();
            join(
                &mut self.st,
                count,
                &set,
                &data,
                &pass,
                &self.seams,
                &self.env,
            );
            self.st
                .recent
                .iter()
                .chain(&self.st.more)
                .map(|r| (r.provider.clone(), r.session_id.clone()))
                .collect()
        }
    }

    fn of(want: &[(&str, &str)]) -> Vec<(String, String)> {
        want.iter()
            .map(|(p, i)| ((*p).to_string(), (*i).to_string()))
            .collect()
    }

    #[test]
    fn the_other_ais_closed_chats_are_put_among_claudes_by_time() {
        let mut b = boxed("recent-ai");
        let path = b.codex(A, "", 30);
        b.cli(B, "D:\\work\\cli", 10);
        b.agy(C, 20);
        b.claude(D, 15);
        let all = of(&[("copilotcli", B), ("", D), ("antigravity", C), ("codex", A)]);
        assert_eq!(b.pass(2, &[], 0), all);
        assert_eq!((b.st.recent.len(), b.st.more.len()), (2, 2));
        let codex = &b.st.more[1];
        assert_eq!(
            (
                codex.title.as_str(),
                codex.project.as_str(),
                codex.cwd.as_str()
            ),
            ("codex ask", "app", "D:\\work\\app")
        );
        assert_eq!(PathBuf::from(&codex.path), path);
        // the next pass has each once
        assert_eq!(b.pass(3, &[], 1), all);
        assert_eq!(b.st.recent.len(), 3);
    }

    #[test]
    fn one_open_snoozed_or_deleted_is_left_out() {
        let mut b = boxed("recent-ai-skip");
        let path = b.codex(A, "", 30);
        b.cli(B, "D:\\work\\cli", 10);
        assert_eq!(b.pass(5, &[], 0).len(), 2);
        assert_eq!(b.pass(5, &[&B.to_uppercase()], 1), of(&[("codex", A)]));
        assert_eq!(b.pass(5, &[], 2).len(), 2);
        // a delete's follow-up asks for the listing at once
        std::fs::remove_file(path).unwrap();
        assert_eq!(b.pass(5, &[], 3).len(), 2);
        b.st.others.at = None;
        assert_eq!(b.pass(5, &[], 4), of(&[("copilotcli", B)]));
    }

    #[test]
    fn a_spawned_thread_a_gone_folder_and_a_chat_with_no_words_are_none() {
        let mut b = boxed("recent-ai-none");
        b.codex(A, &format!(",\"parent_thread_id\":\"{B}\""), 5);
        b.cli(C, "D:\\gone", 5);
        let p = format!("sessions/2026/12/01/rollout-2026-12-01T10-00-00-{D}.jsonl");
        b.aged(
            b.sb.codex.join(p),
            "{\"type\":\"session_meta\",\"payload\":{}}\n",
            5,
        );
        assert!(b.pass(5, &[], 0).is_empty());
    }

    #[test]
    fn a_thread_started_again_is_one_chat() {
        let mut b = boxed("recent-ai-twice");
        b.codex(A, "", 30);
        let later = format!("sessions/2026/12/02/rollout-2026-12-02T10-00-00-{A}_{B}.jsonl");
        let text = std::fs::read_to_string(b.codex(A, "", 30)).unwrap();
        b.aged(b.sb.codex.join(later), &text, 5);
        assert_eq!(b.pass(5, &[], 0), of(&[("codex", A)]));
        assert!(b.pass(5, &[A], 1).is_empty());
    }
}
