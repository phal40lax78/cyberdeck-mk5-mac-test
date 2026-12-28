//! Turning on and off what the plugin chatq-ask holds, for the setup window:
//! [Set-ChatqAskChanges](src/ask.ps1) and
//! [Set-ChatqPermitChats](src/ask.ps1), in PowerShell's order. The order is
//! the point: a key that makes a hook act is set only once the hook is
//! installed, and cleared before it is taken out, so a step that fails leaves
//! no chat waiting on a hook that is not there and no hook acting for a
//! setting that reads off. `-Manual` and `-AskWait` are the command line's
//! and are not here. Claude Code's CLI comes in as a value.
//! Vectors: native/vectors/ask-change.json.

use crate::askhook::config::ask_config;
use crate::askplugin::{self, Cli, Setup, Want};
use crate::config::read_config;
use crate::configfile;
use crate::json::{get, ieq, truthy};
use crate::pairing::{key_of, set};
use crate::replyconfig;
use serde_json::{Map, Value, json};
use std::path::Path;

/// One line of what was done, as the window takes it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Line {
    pub text: String,
    /// `ok`, `warn` or `dim`: PowerShell's Green, Yellow and DarkGray
    pub tone: &'static str,
    pub code: Option<&'static str>,
}

fn line(text: impl Into<String>, tone: &'static str, code: Option<&'static str>) -> Line {
    Line {
        text: text.into(),
        tone,
        code,
    }
}

/// `$ins.Say` of an install that holds the question hook.
const ASK_INSTALLED: &str = "the question hook is installed as the Claude Code plugin chatq-ask - new chats can be answered from the phone; reload a VS Code window for the chats open in it";

/// Can `name`'s block of config.json take a key: PowerShell adds one to a
/// value that is set and no object in a way of its own.
pub fn block_fits(cfg: &Value, name: &str) -> bool {
    let v = get(Some(cfg), name);
    !truthy(v) || v.is_some_and(Value::is_object)
}

/// `<block>.<key>` set, read and saved under config.json's lock.
fn put(s: &Setup, block: &str, key: &str, v: bool) -> Result<(), String> {
    configfile::change(s.paths, s.fl, |cfg| {
        let mut b = key_of(cfg, block)
            .and_then(|k| cfg.get(&k))
            .and_then(Value::as_object)
            .cloned()
            .unwrap_or_else(Map::new);
        set(&mut b, key, json!(v));
        set(cfg, block, Value::Object(b));
        Ok(true)
    })
    .map_err(String::from)
}

/// The plugin as the config as it stands wants it, with `change` for what is
/// not saved yet.
fn want(s: &Setup, change: impl FnOnce(&mut Want)) -> Want {
    let cfg = read_config(&s.paths.config(), s.fl);
    let mut w = askplugin::wanted(&cfg, askplugin::saver_on(s.paths), s.fl);
    change(&mut w);
    w.at(&s.site)
}

/// The plugin installed or updated to hold `want`; the inner Err is its own
/// words, the outer one a file that could not be written.
fn install(s: &Setup, want: Want, cli: Cli) -> Result<Result<(), String>, String> {
    askplugin::install(&Setup { want, ..*s }, cli).map_err(|e| e.to_string())
}

/// `-Ask on|off`. The Err is what PowerShell would have thrown: the lock held
/// by another, or a file that could not be written.
pub fn set_ask(s: &Setup, cli: Cli, on: bool) -> Result<Vec<Line>, String> {
    let mut out = Vec::new();
    if on {
        let w = want(s, |w| w.ask = true);
        if let Err(say) = install(s, w, &mut *cli)? {
            let text = format!("questions from the phone stay off - {say}");
            return Ok(vec![line(text, "warn", None)]);
        }
        put(s, "ask", "on", true)?;
        put(s, "ask", "manual", false)?;
        out.push(line(
            "questions from the phone on - a chat you run yourself that asks a question can be answered from the board or its alert; the PC's dialog stays open too",
            "ok",
            None,
        ));
        out.push(line(ASK_INSTALLED, "dim", None));
        let cfg = read_config(&s.paths.config(), s.fl);
        if !replyconfig::read(&cfg, s.now, s.fl).links {
            out.push(line(
                "no phone is paired - the questions only show at the PC (chatnotify -Pair)",
                "warn",
                Some("ask-no-pair"),
            ));
        }
        return Ok(out);
    }
    let manual = ask_config(&read_config(&s.paths.config(), s.fl), s.fl).manual;
    put(s, "ask", "on", false)?;
    if manual {
        out.push(line(
            "questions from the phone off - take the PermissionRequest hook naming ask-hook.ps1 out of your Claude settings",
            "dim",
            None,
        ));
        return Ok(out);
    }
    let left = want(s, |_| {});
    out.push(if left.any() {
        // the plugin stays for the other hooks, without the question's
        match install(s, left, cli)? {
            Ok(()) => line(
                format!(
                    "questions from the phone off - the plugin chatq-ask stays for {}",
                    askplugin::holds_text(&left)
                ),
                "dim",
                None,
            ),
            Err(say) => line(
                format!(
                    "questions from the phone off, but the plugin still holds the question hook - {say}; chatnotify -Ask off again"
                ),
                "warn",
                Some("ask-hook-kept"),
            ),
        }
    } else {
        match askplugin::uninstall(s, cli) {
            Ok(()) => line(
                "questions from the phone off - the question hook is removed",
                "dim",
                None,
            ),
            Err(say) => line(
                format!(
                    "questions from the phone off, but the plugin is still installed - {say}; chatnotify -Ask off again"
                ),
                "warn",
                Some("ask-plugin-kept"),
            ),
        }
    });
    Ok(out)
}

/// `-PermitChats on|off`: approvals in the user's own chats. The Err as
/// [set_ask]'s.
pub fn set_permit_chats(s: &Setup, cli: Cli, on: bool) -> Result<Vec<Line>, String> {
    if on {
        // there is no PowerShell approval hook, so no chatqd means no hook
        let w = want(s, |w| w.permits = cfg!(windows));
        if !w.permits {
            return Ok(vec![line(
                "approvals in your own chats need chatqd, which is not in use here - not switched on",
                "warn",
                Some("permit-chats-no-chatqd"),
            )]);
        }
        if let Err(say) = install(s, w, cli)? {
            let text = format!("approvals in your own chats stay off - {say}");
            return Ok(vec![line(text, "warn", None)]);
        }
        put(s, "permit", "chats", true)?;
        let mut out = vec![line(
            "approvals in your own chats on - open chats pick it up after the VS Code window reloads or the terminal chat restarts; an Allow on the phone runs a command on this PC",
            "ok",
            None,
        )];
        let rc = replyconfig::read(&read_config(&s.paths.config(), s.fl), s.now, s.fl);
        if !rc.paired {
            out.push(line(
                "no phone is paired, so the prompts only show at the PC - chatnotify -Pair",
                "warn",
                Some("permit-chats-no-pair"),
            ));
        } else if !rc.on {
            out.push(line(
                "replies from the phone are off, so the prompts only show at the PC - chatnotify -Reply on",
                "warn",
                Some("permit-chats-reply-off"),
            ));
        }
        return Ok(out);
    }
    put(s, "permit", "chats", false)?;
    let left = want(s, |_| {});
    let said = if left.any() {
        match install(s, left, cli)? {
            Ok(()) => line("approvals in your own chats off", "dim", None),
            Err(say) => line(
                format!(
                    "approvals in your own chats off, but the plugin still holds their hook - {say}; chatnotify -PermitChats off again"
                ),
                "warn",
                Some("permit-hook-kept"),
            ),
        }
    } else {
        match askplugin::uninstall(s, cli) {
            Ok(()) => line(
                "approvals in your own chats off - the plugin chatq-ask is removed",
                "dim",
                None,
            ),
            Err(say) => line(
                format!(
                    "approvals in your own chats off, but the plugin is still installed - {say}; chatnotify -PermitChats off again"
                ),
                "warn",
                Some("permit-plugin-kept"),
            ),
        }
    };
    Ok(vec![said])
}

/// Would [Sync-ChatqPermitCliHooks](src/permit.ps1) do and say nothing:
/// permit.chatsIn names neither Codex nor Copilot CLI, and neither one's hook
/// file holds an entry of chatq's to take out. A file that cannot be read as
/// UTF-8 is not clear.
pub fn cli_hooks_clear(cfg: &Value, codex_home: &Path, copilot_home: &Path) -> bool {
    let named = get(get(Some(cfg), "permit"), "chatsIn")
        .and_then(Value::as_array)
        .is_some_and(|l| {
            l.iter()
                .filter_map(Value::as_str)
                .any(|v| ieq(v, "codex") || ieq(v, "copilotcli"))
        });
    let untouched = |file: &Path| {
        if !file.exists() {
            return true;
        }
        std::fs::read(file)
            .ok()
            .and_then(|b| String::from_utf8(b).ok())
            .is_some_and(|t| !t.to_lowercase().contains("permit-hook"))
    };
    !named
        && untouched(&codex_home.join("hooks.json"))
        && untouched(&copilot_home.join("hooks").join("chatq-permit.json"))
}
