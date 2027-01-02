//! Which AIs a new chat can be had of on this PC, and where: in VS Code (its
//! extension is there) or in a terminal (its program is). Looked for when the
//! new chat's card comes up; the overlay keeps the answer for a while.

use std::path::Path;

use chatq_core::clifind;
use chatq_core::provider::Cli;

use crate::paths;

/// The card's order.
pub const ALL: [Cli; 4] = [Cli::Claude, Cli::Codex, Cli::Antigravity, Cli::CopilotCli];

/// An AI that is installed, and where a new chat of it can open.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct NewAi {
    pub cli: Cli,
    pub code: bool,
    pub terminal: bool,
}

/// What its extension's folder is named, before the version.
fn extension(cli: Cli) -> &'static str {
    match cli {
        Cli::Claude => "anthropic.claude-code-",
        Cli::Codex => "openai.chatgpt-",
        Cli::Antigravity => "google.google-antigravity-",
        Cli::CopilotCli => "github.copilot-chat-",
    }
}

/// The AIs installed here, in the card's order.
pub fn installed() -> Vec<NewAi> {
    let home = paths::user_home();
    let env = clifind::Env::process(&home, &paths::claude_home());
    installed_in(&env, &paths::code_user())
}

/// VS Code ships Copilot Chat itself, in no extensions folder: there it is
/// known by the storage it has once it has run.
fn installed_in(env: &clifind::Env, code_user: &Path) -> Vec<NewAi> {
    let dirs: Vec<String> = std::fs::read_dir(env.home.join(".vscode").join("extensions"))
        .into_iter()
        .flatten()
        .flatten()
        .map(|e| e.file_name().to_string_lossy().to_lowercase())
        .collect();
    let storage = code_user.join("globalStorage").join("github.copilot-chat");
    ALL.into_iter()
        .map(|cli| NewAi {
            cli,
            code: dirs.iter().any(|d| d.starts_with(extension(cli)))
                || cli == Cli::CopilotCli && storage.is_dir(),
            terminal: clifind::exe_pick(cli.name(), env).is_some(),
        })
        .filter(|a| a.code || a.terminal)
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::ffi::OsString;
    use std::fs;
    use std::path::PathBuf;

    fn env(home: PathBuf) -> clifind::Env {
        clifind::Env {
            chatq_claude: String::new(),
            chatq_codex: String::new(),
            chatq_antigravity: String::new(),
            chatq_copilotcli: String::new(),
            claude_home: home.join(".claude"),
            home,
            path: OsString::new(),
            pathext: ".EXE".into(),
            windows: true,
        }
    }

    #[test]
    fn an_ai_is_offered_where_its_extension_or_its_program_is() {
        let root = std::env::temp_dir().join(format!("chatq-new-ai-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let code = root.join("User");
        let mut e = env(root.join("home"));
        assert!(installed_in(&e, &code).is_empty(), "nothing installed");

        let ext = e.home.join(".vscode").join("extensions");
        // another of the same publisher is not it
        for d in [
            "openai.chatgpt-26.1218.102019-win32-x64",
            "openai.codex-audio-26.1",
            "google.google-antigravity-1.14.0",
        ] {
            fs::create_dir_all(ext.join(d)).unwrap();
        }
        // VS Code's own Copilot Chat, once it has run
        fs::create_dir_all(code.join("globalStorage").join("github.copilot-chat")).unwrap();
        e.chatq_claude = "claude-of-mine".into();
        e.chatq_antigravity = "agy-of-mine".into();
        let ai = |cli, code, terminal| NewAi {
            cli,
            code,
            terminal,
        };
        assert_eq!(
            installed_in(&e, &code),
            [
                ai(Cli::Claude, false, true),
                ai(Cli::Codex, true, false),
                ai(Cli::Antigravity, true, true),
                ai(Cli::CopilotCli, true, false),
            ]
        );
        let _ = fs::remove_dir_all(&root);
    }
}
