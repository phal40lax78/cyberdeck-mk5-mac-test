//! Where a chat of Codex, Antigravity or Copilot CLI is now, asked as it is
//! opened ([crate::chip]). The panel's row is up to a pass old, and a chat
//! opened a second time has two programs writing it.

use std::path::Path;

use chatq_core::provider::Cli;

use crate::agy_live::{self, AgyState};
use crate::codex_live::{self, CodexState};
use crate::copilot_cli::{self, CopilotState};
use crate::remove::take::{Ai, locate_in, rollout_name};
use crate::types::{Env, Pass, Seams};

/// Who has the chat open.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Held {
    /// nothing has
    Closed,
    /// a terminal's program, by its processes
    Terminal(Vec<i32>),
    /// its AI's sidebar in a VS Code window
    VsCode,
}

/// The chat `sid` of `cli` by its AI's own files: the id its program resumes
/// it by, which for Codex is the thread's and not a later rollout's, and who
/// has it open. None for a chat that is gone, and for Claude's, which
/// [crate::judge] judges. The readers are the panel's own, each at its first
/// pass; Codex's and Antigravity's know who is open on Windows only.
pub fn held(cli: Cli, sid: &str, data: &Path, seams: &Seams, env: &Env) -> Option<(String, Held)> {
    let ai = match cli {
        Cli::Claude => return None,
        Cli::Codex => Ai::Codex,
        Cli::Antigravity => Ai::Antigravity,
        Cli::CopilotCli => Ai::CopilotCli,
    };
    let path = locate_in(&crate::recent_ai::homes(env), ai, sid)?;
    let id = match cli {
        Cli::Codex => rollout_name(&path)?.0,
        _ => sid.to_string(),
    };
    let pass = Pass::start((seams.clock)(), env.zone);
    let open = match cli {
        Cli::Codex => {
            let mut st = CodexState::default();
            codex_live::refresh(&mut st, &pass, seams, env);
            st.held(&id)
        }
        Cli::Antigravity => {
            let mut st = AgyState::default();
            agy_live::refresh(&mut st, &pass, seams, env, data);
            st.held(&id)
        }
        _ => {
            let mut st = CopilotState::default();
            copilot_cli::refresh(&mut st, &pass, seams, env);
            st.held(&id)
        }
    };
    let held = match open {
        None => Held::Closed,
        Some(("vscode", _)) => Held::VsCode,
        Some((_, pids)) => Held::Terminal(pids.into_iter().map(|p| p as i32).collect()),
    };
    Some((id, held))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::types::Proc;
    use chatq_core::time::Flavour;
    use std::fs;
    use std::path::PathBuf;

    const ID: &str = "aaaaaaaa-0000-4000-8000-000000000001";
    const LATER: &str = "bbbbbbbb-0000-4000-8000-000000000002";

    fn rig(name: &str) -> (PathBuf, Env) {
        let exe = std::env::current_exe().unwrap();
        let d = exe.parent().unwrap().join("tmp").join(name);
        let _ = fs::remove_dir_all(&d);
        let env = Env {
            claude_home: d.join("claude"),
            codex_home: d.join("codex"),
            copilot_home: d.join("copilot"),
            user_home: d.join("user"),
            ..Env::real(Flavour::Desktop)
        };
        (d, env)
    }

    fn put(path: PathBuf, text: &str) {
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(path, text).unwrap();
    }

    fn seams(procs: Vec<Proc>) -> Seams {
        let mut s = Seams::real();
        s.procs = Box::new(move || Some(procs.clone()));
        s
    }

    #[test]
    fn a_codex_chat_is_resumed_by_its_thread_whichever_rollout_the_row_names() {
        let (d, env) = rig("openother-codex");
        let day = env.codex_home.join("sessions/2026/12/30");
        put(
            day.join(format!("rollout-2026-12-30T10-00-00-{ID}_{LATER}.jsonl")),
            "{}\n",
        );
        for sid in [ID, LATER] {
            assert_eq!(
                held(Cli::Codex, sid, &d, &seams(Vec::new()), &env),
                Some((ID.to_string(), Held::Closed))
            );
        }
    }

    #[test]
    fn a_chat_that_is_gone_is_none() {
        let (d, env) = rig("openother-gone");
        for cli in [Cli::Claude, Cli::Codex, Cli::Antigravity, Cli::CopilotCli] {
            assert_eq!(held(cli, ID, &d, &seams(Vec::new()), &env), None, "{cli:?}");
        }
    }

    #[test]
    fn a_copilot_chat_is_where_its_live_program_has_it() {
        let (d, env) = rig("openother-copilot");
        let chat = env.copilot_home.join("session-state").join(ID);
        put(chat.join("events.jsonl"), "{}\n");
        put(chat.join("inuse.77.lock"), "77\n");
        let procs = || {
            vec![Proc {
                pid: 77,
                parent: 0,
                name: "copilot".into(),
                created: None,
            }]
        };
        let ask = |p| held(Cli::CopilotCli, ID, &d, &seams(p), &env).unwrap().1;
        // a dead program's lock holds nothing
        assert_eq!(ask(Vec::new()), Held::Closed);
        assert_eq!(ask(procs()), Held::Terminal(vec![77]));
        put(
            chat.join("workspace.yaml"),
            "client_name: vscode-agent-host\n",
        );
        assert_eq!(ask(procs()), Held::VsCode);
    }
}
