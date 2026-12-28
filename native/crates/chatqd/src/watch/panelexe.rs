//! The release's own `chatq-overlay.exe`, run for the phone board: the
//! index sync of `list` and the open of `open`
//! ([launch::overlay_path](chatq_core::launch::overlay_path), never
//! `bin/current`).
//!
//! Two rules of starting it. No pipes: `code -n` may inherit them, and
//! reading to their end could then last as long as VS Code. No tree kill: at
//! the deadline that one process is ended, never a VS Code it started.
//!
//! The homes the verbs are given are `$script:Chat*Home` of
//! [src/core.ps1], read through [Panel].

use super::probe;
use chatq_core::launch::overlay_path;
use std::cell::{Cell, RefCell};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

/// The longest the `list` sync may take.
pub const SYNC_WAIT: Duration = Duration::from_secs(30);
/// The longest an open may take.
pub const OPEN_WAIT: Duration = Duration::from_secs(45);
/// `$script:ChatIndexFormat`
const INDEX_FORMAT: &str = "1";

/// What the plan of a `list` or an `open` and its run both read:
/// [Live](super::looping::Live) and its poller hold the one.
pub struct Panel {
    /// the index sync of a `list` hung, did not start or ended as it would
    /// again: a `list` that needs one is the step's. PowerShell keeps this
    /// for one process, here it is the watcher's life
    pub index_refused: Cell<bool>,
    /// the longest the sync and an open may take, a test's shorter
    pub sync_wait: Cell<Duration>,
    pub open_wait: Cell<Duration>,
    /// where the homes and the two `=ps` switches are read
    env: RefCell<EnvVars>,
}

/// One environment variable by name.
pub type EnvVars = Box<dyn Fn(&str) -> Option<String>>;

impl Default for Panel {
    /// chatqd's own environment.
    fn default() -> Panel {
        Panel {
            index_refused: Cell::new(false),
            sync_wait: Cell::new(SYNC_WAIT),
            open_wait: Cell::new(OPEN_WAIT),
            env: RefCell::new(Box::new(|name| std::env::var(name).ok())),
        }
    }
}

impl Panel {
    /// The environment's `name`; an empty one is none.
    pub fn var(&self, name: &str) -> Option<String> {
        (self.env.borrow())(name).filter(|v| !v.is_empty())
    }

    /// `([string]$env:<name>).Trim() -eq 'ps'`
    pub fn says_ps(&self, name: &str) -> bool {
        self.var(name)
            .is_some_and(|v| v.trim().eq_ignore_ascii_case("ps"))
    }

    /// The test's environment, in place of the process's.
    #[cfg(all(test, windows))]
    pub fn set_env(&self, env: EnvVars) {
        *self.env.borrow_mut() = env;
    }
}

/// Where each provider's chats are.
pub struct Homes {
    /// `$HOME`
    pub user: PathBuf,
    pub claude: PathBuf,
    pub codex: PathBuf,
    pub gemini: PathBuf,
    pub copilot: PathBuf,
}

impl Homes {
    /// As [src/core.ps1] sets them, `$HOME` being `USERPROFILE` (`HOME` off
    /// Windows), else `root`. Full paths, so that the exe reads them as
    /// chatqd does.
    pub fn read(env: &Panel, root: &str) -> Homes {
        let full = |p: PathBuf| std::path::absolute(&p).unwrap_or(p);
        let var = if cfg!(windows) { "USERPROFILE" } else { "HOME" };
        let user = env.var(var).unwrap_or_else(|| root.to_string());
        let of = |name: &str, under: &str| {
            full(
                env.var(name)
                    .map_or_else(|| Path::new(&user).join(under), PathBuf::from),
            )
        };
        Homes {
            claude: of("CLAUDE_CONFIG_DIR", ".claude"),
            codex: of("CODEX_HOME", ".codex"),
            gemini: full(probe::gemini_home(env.var("GEMINI_CLI_HOME"), &user)),
            copilot: full(probe::copilot_home(env.var("COPILOT_HOME"), &user)),
            user: PathBuf::from(user),
        }
    }
}

/// The exe of this release under `root`, where it is there.
pub fn exe(p: &chatq_core::paths::Paths) -> Option<PathBuf> {
    Some(overlay_path(p, crate::VERSION)).filter(|e| e.is_file())
}

/// How a run of the exe ended.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum End {
    Exit(i32),
    TimedOut,
    NotStarted,
}

impl End {
    pub fn code(self) -> Option<i32> {
        match self {
            End::Exit(c) => Some(c),
            End::TimedOut | End::NotStarted => None,
        }
    }

    /// For a log line, `wait` being the run's limit.
    pub fn words(self, wait: Duration) -> String {
        match self {
            End::Exit(c) => format!("exit {c}"),
            End::TimedOut => format!("timed out after {} s", wait.as_secs()),
            End::NotStarted => "not started".into(),
        }
    }
}

/// The arguments of `--index-sync` for the list's four providers.
pub fn sync_args(data: &str, homes: &Homes) -> Vec<String> {
    let text = |p: &Path| p.to_string_lossy().into_owned();
    let data = std::path::absolute(data).map_or_else(|_| data.to_string(), |d| text(&d));
    [
        "--index-sync",
        "--format",
        INDEX_FORMAT,
        "--data",
        &data,
        "--claude-home",
        &text(&homes.claude),
        "--codex-home",
        &text(&homes.codex),
        "--gemini-home",
        &text(&homes.gemini),
        "--copilot-home",
        &text(&homes.copilot),
        "--provider",
        "claude,codex,antigravity,copilotcli",
    ]
    .map(String::from)
    .to_vec()
}

/// `exe` run with `args` and no pipe, waited for up to `wait`, then ended:
/// that process alone.
pub fn run(exe: &Path, args: &[String], wait: Duration) -> End {
    let mut c = Command::new(exe);
    c.args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NO_WINDOW: u32 = 0x0800_0000;
        c.creation_flags(CREATE_NO_WINDOW);
    }
    let Ok(mut child) = c.spawn() else {
        return End::NotStarted;
    };
    let until = Instant::now() + wait;
    loop {
        match child.try_wait() {
            Ok(Some(status)) => return End::Exit(status.code().unwrap_or(-1)),
            Ok(None) if Instant::now() < until => std::thread::sleep(Duration::from_millis(50)),
            _ => {
                let _ = child.kill();
                let _ = child.wait();
                return End::TimedOut;
            }
        }
    }
}
