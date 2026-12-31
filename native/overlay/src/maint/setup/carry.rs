// Codex's, Antigravity's and Copilot's setup in an export (docs/maintenance-spec.md
// 5.1.1, 5.1.6, 5.2.3): which files go in, what is taken out of them, and how
// each meets the one already on the other PC. The walk, the zip and the write
// are export.rs's, plan.rs's and import.rs's.
//
// Only what their docs name as the user's to edit is carried. The rest of
// their folders is state of that PC or a login, and is never read here:
//   https://learn.chatgpt.com/docs/agent-configuration/agents-md (and rules,
//   subagents beside it), https://learn.chatgpt.com/docs/hooks
//   https://docs.github.com/en/copilot/reference/copilot-cli-reference/cli-config-dir-reference
//   https://antigravity.google/docs/customization-discovery/
//   https://antigravity.google/docs/settings/
//   https://code.visualstudio.com/docs/copilot/reference/mcp-configuration

use std::fs;
use std::path::PathBuf;
use std::sync::LazyLock;
use std::time::Duration;

use regex::Regex;
use serde_json::{Map, Value, json};
use toml_edit::{DocumentMut, Item, Table};

use super::view::others as view;
use super::{jsonc, plugins, secrets, switches};
use crate::maint::env::Env;
use crate::maint::run::Cmd;

/// The files and folders carried, by their name in the zip. Each is a pick row.
const ITEMS: [&str; 36] = [
    // its config.toml, the one TOML file with keys in it, is export.rs's;
    // [CODEX_CONFIG] is what is taken out of it here
    "home/.codex/AGENTS.md",
    "home/.codex/AGENTS.override.md",
    "home/.codex/hooks.json",
    "home/.codex/rules",
    "home/.codex/skills",
    "home/.codex/agents",
    "home/.copilot/settings.json",
    "home/.copilot/mcp-config.json",
    "home/.copilot/lsp-config.json",
    "home/.copilot/copilot-instructions.md",
    "home/.copilot/instructions",
    "home/.copilot/agents",
    "home/.copilot/skills",
    "home/.copilot/hooks",
    "home/.copilot/extensions",
    "home/.gemini/AGENTS.md",
    "home/.gemini/GEMINI.md",
    "home/.gemini/skills",
    "home/.gemini/config/AGENTS.md",
    "home/.gemini/config/GEMINI.md",
    "home/.gemini/config/hooks.json",
    "home/.gemini/config/mcp_config.json",
    "home/.gemini/config/skills.json",
    "home/.gemini/config/rules.json",
    "home/.gemini/config/agents.json",
    "home/.gemini/config/plugins.json",
    "home/.gemini/config/workflows.json",
    "home/.gemini/config/skills",
    "home/.gemini/config/rules",
    "home/.gemini/config/agents",
    "home/.gemini/config/plugins",
    "home/.gemini/antigravity-cli/settings.json",
    "home/.gemini/antigravity-cli/keybindings.json",
    "home/.gemini/antigravity-cli/themes",
    "home/.gemini/antigravity-cli/skills",
    // Codex, Antigravity and Copilot all read it
    "home/.agents/skills",
];

/// Codex's hooks, under `hooks` by event. Chat Manager's are among them.
pub const CODEX_HOOKS: &str = "home/.codex/hooks.json";
const COPILOT_SETTINGS: &str = "home/.copilot/settings.json";
const AGY_SETTINGS: &str = "home/.gemini/antigravity-cli/settings.json";
const AGY_HOOKS: &str = "home/.gemini/config/hooks.json";
/// MCP servers by name, and the key they are under.
const SERVERS: [(&str, &str); 3] = [
    ("home/.copilot/mcp-config.json", "mcpServers"),
    ("home/.gemini/config/mcp_config.json", "mcpServers"),
    ("vscode/mcp.json", "servers"),
];
/// The folders the CLI may read and write unasked: this PC's own answer.
const TRUSTED: &str = "trustedWorkspaces";
/// Codex's settings. The hooks and folders the user has trusted are in them
/// ([CODEX_TRUST]), and a trusted hook runs unasked: this PC's own answer too.
pub const CODEX_CONFIG: &str = "home/.codex/config.toml";
const CODEX_TRUST: [(&str, Option<&str>); 2] = [("hooks", Some("state")), ("projects", None)];
/// The list Import installs Copilot's plugins from.
pub const COPILOT_PLUGINS: &str = "copilot-plugins.json";

/// Where a `home/...` file is on this PC: the AI's own folder, which a
/// variable (`CODEX_HOME`, `COPILOT_HOME`) may have moved.
pub fn target(env: &Env, name: &str) -> Option<PathBuf> {
    let parts: Vec<&str> = name.strip_prefix("home/")?.split('/').collect();
    let (mut at, rest) = match parts[0] {
        ".codex" => (env.codex.clone(), &parts[1..]),
        ".copilot" => (env.copilot.clone(), &parts[1..]),
        ".gemini" => (env.gemini.clone(), &parts[1..]),
        _ => (env.home.clone(), &parts[..]),
    };
    at.extend(rest);
    Some(at)
}

/// The pick row of a `home/...` file: the item it belongs to, else itself.
pub fn group(name: &str) -> &str {
    ITEMS
        .into_iter()
        .find(|i| {
            name.strip_prefix(i)
                .is_some_and(|r| r.is_empty() || r.starts_with('/'))
        })
        .unwrap_or(name)
}

/// Each item with its place on this PC.
pub fn items(env: &Env) -> impl Iterator<Item = (&'static str, PathBuf)> + '_ {
    ITEMS.into_iter().filter_map(|i| Some((i, target(env, i)?)))
}

/// A file the other PC gets without the user: a hook file Chat Manager puts
/// there itself, a skill that comes with Codex.
pub fn is_own_file(name: &str) -> bool {
    name.starts_with("home/.codex/skills/.system/")
        || name
            .strip_prefix("home/.copilot/hooks/")
            .is_some_and(|f| f.starts_with("chatq-"))
}

/// A settings file whose named values may be secret: those above, and the same
/// kinds of file inside a plugin.
pub fn is_config(name: &str) -> bool {
    if name == CODEX_HOOKS || SERVERS.iter().any(|(n, _)| *n == name) {
        return true;
    }
    if !name.starts_with("home/.copilot/") && !name.starts_with("home/.gemini/") {
        return false;
    }
    let file = name.rsplit('/').next().unwrap_or(name);
    (name.ends_with(".json") && (ITEMS.contains(&name) || name.starts_with("home/.copilot/hooks/")))
        || matches!(
            file,
            "hooks.json" | "mcp_config.json" | "mcp-config.json" | ".mcp.json" | "plugin.json"
        )
}

/// What is left of a [is_config] file's text.
pub enum Stripped {
    /// nothing was in it, or nothing but Chat Manager's own
    Nothing,
    Same,
    New(String),
    /// not JSON, so nothing can be taken out of it
    Unread,
}

/// [is_config]'s file as an export carries it (spec 5.1.6). `whats` gets each
/// thing taken out; Chat Manager's own hook goes unsaid.
pub fn strip(name: &str, text: &str, whats: &mut Vec<String>) -> Stripped {
    if text.trim().is_empty() {
        return Stripped::Nothing;
    }
    let Some(was) = jsonc::parse_value(text) else {
        return Stripped::Unread;
    };
    let mut v = was.clone();
    if name == AGY_HOOKS
        && let Some(o) = v.as_object_mut()
    {
        o.retain(|k, _| !own_hook(k));
        if o.is_empty() {
            return Stripped::Nothing;
        }
    }
    if name == CODEX_HOOKS {
        keep_codex_hooks(&mut v, &|h| !own_codex_hook(h));
        if v.get("hooks").is_none_or(|h| h == &json!({})) {
            return Stripped::Nothing;
        }
    }
    if name == AGY_SETTINGS
        && let Some(o) = v.as_object_mut()
        && o.shift_remove(TRUSTED).is_some()
    {
        whats.push(TRUSTED.into());
    }
    if name == COPILOT_SETTINGS {
        plugins::strip_settings(&mut v, whats);
    }
    strip_named(&mut v, "", whats);
    secrets::redact_strings(&mut v, "", whats);
    if v == was {
        Stripped::Same
    } else {
        Stripped::New(chatq_core::json::to_pretty(&v) + "\n")
    }
}

fn own_hook(name: &str) -> bool {
    name.starts_with("chatq")
}

/// Whether one of Codex's hooks is Chat Manager's: `chatqd` with the word its
/// two are written with (chatq-core's `permitclifile` and `hooklive`).
fn own_codex_hook(hook: &Value) -> bool {
    static OWN: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r"(?i)chatqd.*\b(permit-hook|offer-hook)\b").expect("a fixed pattern")
    });
    hook.get("command")
        .and_then(Value::as_str)
        .is_some_and(|c| OWN.is_match(c))
}

/// Takes the hooks `keep` turns down out of Codex's file, and each group and
/// event left with none.
fn keep_codex_hooks(doc: &mut Value, keep: &dyn Fn(&Value) -> bool) {
    let Some(events) = doc.get_mut("hooks").and_then(Value::as_object_mut) else {
        return;
    };
    events.retain(|_, groups| {
        let Some(groups) = groups.as_array_mut() else {
            return false;
        };
        groups.retain_mut(|g| {
            let Some(hooks) = g.get_mut("hooks").and_then(Value::as_array_mut) else {
                return false;
            };
            hooks.retain(keep);
            !hooks.is_empty()
        });
        !groups.is_empty()
    });
}

/// The secret-named entries of every server, `env` and `headers` in the tree.
fn strip_named(v: &mut Value, at: &str, whats: &mut Vec<String>) {
    match v {
        Value::Object(m) => {
            for (k, x) in m.iter_mut() {
                let p = if at.is_empty() {
                    k.clone()
                } else {
                    format!("{at}.{k}")
                };
                match (k.as_str(), &mut *x) {
                    ("mcpServers" | "servers", Value::Object(servers)) => {
                        for (name, s) in servers.iter_mut() {
                            secrets::strip_mcp_server(name, s, whats);
                        }
                    }
                    ("env" | "headers", Value::Object(o)) => secrets::strip_named(o, &p, whats),
                    _ => {}
                }
                strip_named(x, &p, whats);
            }
        }
        Value::Array(a) => {
            for (i, x) in a.iter_mut().enumerate() {
                strip_named(x, &format!("{at}[{i}]"), whats);
            }
        }
        _ => {}
    }
}

// ---- Copilot's plugins, and Antigravity's that are off -----------------------

fn read(path: PathBuf) -> Value {
    fs::read_to_string(path)
        .ok()
        .and_then(|t| jsonc::parse_value(&t))
        .unwrap_or(Value::Null)
}

fn known(settings: &Value) -> impl Iterator<Item = (&String, &Value)> {
    settings
        .get("extraKnownMarketplaces")
        .and_then(Value::as_object)
        .into_iter()
        .flatten()
}

/// [COPILOT_PLUGINS], and each plugin or marketplace it leaves out with why.
/// Copilot's own files say both; no program is run.
pub fn copilot_plugins(env: &Env) -> (Option<Value>, Vec<(String, String)>) {
    let settings = read(env.copilot.join("settings.json"));
    let mut left = Vec::new();
    let mut gone = Vec::new();
    let mut markets = Vec::new();
    for (name, m) in known(&settings).filter(|(n, _)| !n.starts_with("chatq-")) {
        if plugins::marketplace_arg(m) == plugins::Arg::Never {
            left.push((
                format!("{COPILOT_PLUGINS}: marketplace {name}"),
                "its source is a folder of this PC".into(),
            ));
            gone.push(name.as_str());
        } else {
            markets.push(json!({"name": name, "source": m.get("source")}));
        }
    }
    let mut list = Vec::new();
    for (id, version, on) in view::copilot_list(env) {
        if switches::own_plugin(&id) {
            continue;
        }
        let why = match id.rsplit_once('@') {
            None => "it was not installed from a marketplace",
            Some((_, m)) if gone.contains(&m) => "its marketplace is not carried",
            Some(_) => {
                list.push(json!({"id": id, "version": version, "enabled": on}));
                continue;
            }
        };
        left.push((format!("{COPILOT_PLUGINS}: plugin {id}"), why.into()));
    }
    let any = !markets.is_empty() || !list.is_empty();
    (
        any.then(|| json!({"marketplaces": markets, "plugins": list})),
        left,
    )
}

/// The carried Antigravity plugins that are off here. Which are is in
/// `config/config.json`, state no document describes, so it is not carried:
/// the to-do names them.
pub fn agy_plugins_off(env: &Env) -> Vec<String> {
    let config = env.gemini.join("config");
    read(config.join("config.json"))
        .get("plugins")
        .and_then(Value::as_object)
        .into_iter()
        .flatten()
        .filter(|(name, p)| {
            p.get("enabled").and_then(Value::as_bool) == Some(false)
                && config.join("plugins").join(name).is_dir()
        })
        .map(|(name, _)| name.clone())
        .collect()
}

/// One of Copilot's installs a plan lists.
pub struct Wanted {
    pub id: String,
    pub kind: &'static str,
    pub what: String,
    pub cmd: Cmd,
    pub off_after: bool,
    pub skip: Option<String>,
}

pub const MARKETPLACE: &str = "Copilot marketplace";
pub const PLUGIN: &str = "Copilot plugin";

/// What of [COPILOT_PLUGINS] this PC does not have.
pub fn copilot_wanted(env: &Env, list: &Value) -> Vec<Wanted> {
    let rows = |key: &str| {
        list.get(key)
            .and_then(Value::as_array)
            .into_iter()
            .flatten()
    };
    let settings = read(env.copilot.join("settings.json"));
    let have = view::copilot_list(env);
    let mut out = Vec::new();
    for m in rows("marketplaces") {
        let Some(name) = m.get("name").and_then(Value::as_str) else {
            continue;
        };
        if known(&settings).any(|(n, _)| n == name) {
            continue;
        }
        let (arg, skip) = match plugins::marketplace_arg(m) {
            // a word that starts with a dash would be read as an option
            plugins::Arg::Add(a) if !a.starts_with('-') => (a, None),
            plugins::Arg::Never => continue,
            _ => (
                name.to_string(),
                Some("a marketplace source this version cannot add".to_string()),
            ),
        };
        out.push(Wanted {
            id: format!("cma:{name}"),
            kind: MARKETPLACE,
            what: name.to_string(),
            cmd: Cmd::new("copilot", &["plugin", "marketplace", "add", &arg])
                .timeout(Duration::from_secs(120)),
            off_after: false,
            skip,
        });
    }
    for p in rows("plugins") {
        let Some(id) = plugins::plugin_id(p).filter(|i| !i.starts_with('-')) else {
            continue;
        };
        if have.iter().any(|(h, _, _)| h == id) {
            continue;
        }
        out.push(Wanted {
            id: format!("cpl:{id}"),
            kind: PLUGIN,
            what: id.to_string(),
            cmd: Cmd::new("copilot", &["plugin", "install", id]).timeout(Duration::from_secs(300)),
            off_after: p.get("enabled").and_then(Value::as_bool) == Some(false),
            skip: None,
        });
    }
    out
}

// ---- what Codex was told to trust ----------------------------------------------

/// Codex's settings without their trust, each part taken out named in `whats`.
/// None when there is none in them, or they are not TOML.
pub fn untrusted(text: &str, whats: &mut Vec<String>) -> Option<String> {
    let (bom, mut doc) = toml(text)?;
    let had = take_trust(&mut doc);
    for ((key, sub), _) in CODEX_TRUST.iter().zip(&had).filter(|(_, i)| i.is_some()) {
        whats.push(sub.map_or(key.to_string(), |s| format!("{key}.{s}")));
    }
    had.iter()
        .any(Option::is_some)
        .then(|| toml_text(bom, &doc, text))
}

/// The zip's settings with the trust of `here` in the place of their own, which
/// a zip made before [untrusted] still has.
fn own_trust(here: &str, zip: &str) -> Option<String> {
    let (bom, mut doc) = toml(zip)?;
    let was = take_trust(&mut doc);
    let mine = toml(here)
        .map(|(_, mut d)| take_trust(&mut d))
        .unwrap_or_default();
    if was.iter().chain(&mine).all(Option::is_none) {
        return None;
    }
    for ((key, sub), item) in CODEX_TRUST.into_iter().zip(mine) {
        let Some(item) = item else { continue };
        match sub {
            None => {
                doc.insert(key, item);
            }
            Some(sub) => {
                let mut empty = Table::new();
                empty.set_implicit(true);
                doc.entry(key)
                    .or_insert(Item::Table(empty))
                    .as_table_like_mut()?
                    .insert(sub, item);
            }
        }
    }
    Some(toml_text(bom, &doc, zip))
}

fn toml(text: &str) -> Option<(&'static str, DocumentMut)> {
    let (bom, body) = match text.strip_prefix('\u{feff}') {
        Some(t) => ("\u{feff}", t),
        None => ("", text),
    };
    Some((bom, body.parse().ok()?))
}

/// The document's text, with the line ends of the text it was read from.
fn toml_text(bom: &str, doc: &DocumentMut, was: &str) -> String {
    let mut t = doc.to_string();
    if was.contains("\r\n") {
        t = t.replace("\r\n", "\n").replace('\n', "\r\n");
    }
    format!("{bom}{t}")
}

/// Each of [CODEX_TRUST] taken out, and a table left with nothing.
fn take_trust(doc: &mut DocumentMut) -> [Option<Item>; 2] {
    CODEX_TRUST.map(|(key, sub)| {
        let Some(sub) = sub else {
            return doc.remove(key);
        };
        let table = doc.get_mut(key)?.as_table_like_mut()?;
        let item = table.remove(sub);
        if item.is_some() && table.is_empty() {
            doc.remove(key);
        }
        item
    })
}

// ---- meeting the file that is here -------------------------------------------

/// Whether Import merges this file into the one here instead of replacing it.
pub fn merges(name: &str) -> bool {
    [
        CODEX_CONFIG,
        CODEX_HOOKS,
        COPILOT_SETTINGS,
        AGY_SETTINGS,
        AGY_HOOKS,
    ]
    .contains(&name)
        || SERVERS.iter().any(|(n, _)| *n == name)
}

fn object(bytes: &[u8]) -> Option<Map<String, Value>> {
    match jsonc::parse_value(std::str::from_utf8(bytes).ok()?)? {
        Value::Object(o) => Some(o),
        _ => None,
    }
}

/// The text of a [merges] file: a server that is here stays as it is, its keys
/// with it, and the zip's others are added; a settings or hooks file is the
/// zip's with this PC's own part kept. None: the zip's file goes in as it is.
/// `here` is empty for a [CODEX_CONFIG] that is new on this PC.
pub fn merge(name: &str, here: &[u8], zip: &[u8]) -> Option<String> {
    if name == CODEX_CONFIG {
        let here = std::str::from_utf8(here).unwrap_or("");
        return own_trust(here, std::str::from_utf8(zip).ok()?);
    }
    let (here, zip) = (object(here)?, object(zip)?);
    let out = if let Some((_, key)) = SERVERS.iter().find(|(n, _)| *n == name) {
        add_servers(here, zip, key)
    } else if name == COPILOT_SETTINGS {
        plugins::merge_settings(&Value::Object(here), &Value::Object(zip))?
    } else if name == CODEX_HOOKS {
        add_own_codex_hooks(Value::Object(here), Value::Object(zip))?
    } else {
        let mine = |k: &str| match name {
            AGY_SETTINGS => k == TRUSTED,
            _ => own_hook(k),
        };
        let kept: Vec<_> = here.into_iter().filter(|(k, _)| mine(k)).collect();
        if kept.is_empty() {
            return None;
        }
        let mut out = zip;
        out.extend(kept);
        Value::Object(out)
    };
    Some(chatq_core::json::to_pretty(&out) + "\n")
}

/// The zip's hooks with this PC's Chat Manager ones after them; None when it
/// has none here.
fn add_own_codex_hooks(mut here: Value, mut zip: Value) -> Option<Value> {
    keep_codex_hooks(&mut here, &own_codex_hook);
    let own = here.get("hooks")?.as_object().filter(|o| !o.is_empty())?;
    let events = zip.get_mut("hooks")?.as_object_mut()?;
    for (event, groups) in own {
        events
            .entry(event)
            .or_insert_with(|| json!([]))
            .as_array_mut()?
            .extend(groups.as_array()?.iter().cloned());
    }
    Some(zip)
}

fn add_servers(mut here: Map<String, Value>, zip: Map<String, Value>, key: &str) -> Value {
    for (k, theirs) in zip {
        match (here.get_mut(&k), theirs) {
            (None, v) => {
                here.insert(k, v);
            }
            (Some(Value::Object(mine)), Value::Object(v)) if k == key => {
                for (name, server) in v {
                    mine.entry(name).or_insert(server);
                }
            }
            // VS Code's questions for a server's secrets, each with an id
            (Some(Value::Array(mine)), Value::Array(v)) if k == "inputs" => {
                for i in v {
                    if !mine.iter().any(|m| m.get("id") == i.get("id")) {
                        mine.push(i);
                    }
                }
            }
            _ => {}
        }
    }
    Value::Object(here)
}

// ---- the hooks a setup brings --------------------------------------------------

/// Whether [hooks] reads this file.
pub fn has_hooks(name: &str) -> bool {
    [CODEX_HOOKS, COPILOT_SETTINGS].contains(&name)
        || (name.starts_with("home/.copilot/hooks/") && name.ends_with(".json"))
        || (name.starts_with("home/.gemini/config/") && name.ends_with("/hooks.json"))
}

/// Event, matcher and command of each hook of a [has_hooks] file, and the file.
pub fn hooks(name: &str, bytes: &[u8]) -> Vec<Value> {
    let Some(doc) = object(bytes) else {
        return Vec::new();
    };
    // Antigravity's are in groups with a name; Codex's and Copilot's under `hooks`
    let groups: Vec<&Value> = if name.starts_with("home/.gemini/") {
        doc.values().collect()
    } else {
        doc.get("hooks").into_iter().collect()
    };
    groups
        .into_iter()
        .flat_map(view::hook_runs)
        .map(|(event, matcher, command)| {
            json!({"event": event, "matcher": matcher, "command": command, "from": name})
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    const TRUSTING: &str = "# mine\r\nmodel = \"m\"\r\n\r\n[projects.'c:\\w']\r\ntrust_level = \"trusted\"\r\n\r\n[mcp_servers.x]\r\ncommand = \"x\"\r\n\r\n[hooks.state]\r\n\r\n[hooks.state.'c:\\h:stop:0:0']\r\ntrusted_hash = \"sha256:zip\"\r\n";

    #[test]
    fn codexs_trust_is_taken_out_of_its_settings_and_the_rest_stays() {
        let mut whats = Vec::new();
        assert_eq!(
            untrusted(TRUSTING, &mut whats).unwrap(),
            "# mine\r\nmodel = \"m\"\r\n\r\n[mcp_servers.x]\r\ncommand = \"x\"\r\n"
        );
        assert_eq!(whats, ["hooks.state", "projects"]);
        // a hook written in the settings is no trust
        let hook = "[[hooks.Stop]]\nmatcher = \"a\"\n";
        assert_eq!(untrusted(hook, &mut whats), None);
        assert_eq!(untrusted("not toml", &mut whats), None);
        assert_eq!(whats.len(), 2);
    }

    #[test]
    fn a_setup_never_brings_codexs_trust_and_this_pcs_stays() {
        let read = |t: &str| view::toml_value(t).unwrap();
        // new here: none
        let new = merge(CODEX_CONFIG, b"", TRUSTING.as_bytes()).unwrap();
        assert_eq!(
            read(&new),
            json!({"model": "m", "mcp_servers": {"x": {"command": "x"}}})
        );
        // here already: its own
        let here = "model = \"old\"\n[projects.'d:\\w']\ntrust_level = \"trusted\"\n[hooks.state.'d:\\h:stop:0:0']\ntrusted_hash = \"sha256:here\"\n";
        let want = json!({
            "model": "m", "mcp_servers": {"x": {"command": "x"}},
            "projects": {"d:\\w": {"trust_level": "trusted"}},
            "hooks": {"state": {"d:\\h:stop:0:0": {"trusted_hash": "sha256:here"}}}
        });
        let both = merge(CODEX_CONFIG, here.as_bytes(), TRUSTING.as_bytes()).unwrap();
        assert_eq!(read(&both), want);
        // beside a hook the zip's settings have
        let hooked = "[[hooks.Stop]]\nmatcher = \"a\"\n";
        let both = read(&merge(CODEX_CONFIG, here.as_bytes(), hooked.as_bytes()).unwrap());
        assert_eq!(both["hooks"]["Stop"], json!([{"matcher": "a"}]));
        assert_eq!(both["hooks"]["state"], want["hooks"]["state"]);
        // no trust on either side: the zip's file as it is
        assert_eq!(merge(CODEX_CONFIG, b"a = 1\n", b"a = 2\n"), None);
    }

    fn stripped(name: &str, v: Value) -> (Value, Vec<String>) {
        let mut whats = Vec::new();
        match strip(name, &v.to_string(), &mut whats) {
            Stripped::New(t) => (serde_json::from_str(&t).unwrap(), whats),
            Stripped::Same => (v, whats),
            _ => panic!("{name} did not come through"),
        }
    }

    #[test]
    fn a_file_belongs_to_its_item_and_goes_to_that_ais_folder() {
        assert_eq!(
            group("home/.copilot/skills/s/SKILL.md"),
            "home/.copilot/skills"
        );
        assert_eq!(
            group("home/.gemini/config/skills.json"),
            "home/.gemini/config/skills.json"
        );
        assert_eq!(group("home/.codex/config.toml"), "home/.codex/config.toml");
        let mut env = Env::under(std::path::Path::new("C:/h"), std::path::Path::new("C:/r"));
        env.copilot = "E:/cp".into();
        env.gemini = "E:/g/.gemini".into();
        env.codex = "E:/cx".into();
        let at = |n: &str| target(&env, n).unwrap();
        assert_eq!(
            at("home/.copilot/skills/s/SKILL.md"),
            PathBuf::from("E:/cp/skills/s/SKILL.md")
        );
        assert_eq!(
            at("home/.gemini/GEMINI.md"),
            PathBuf::from("E:/g/.gemini/GEMINI.md")
        );
        assert_eq!(
            at("home/.codex/config.toml"),
            PathBuf::from("E:/cx/config.toml")
        );
        assert_eq!(
            at("home/.agents/skills/a"),
            PathBuf::from("C:/h/.agents/skills/a")
        );
    }

    #[test]
    fn servers_lose_their_keys_and_keep_what_only_names_one() {
        let (v, whats) = stripped(
            "home/.gemini/config/mcp_config.json",
            json!({"mcpServers": {"a": {
                "serverUrl": "https://h/mcp?api_key=1&x=2",
                "headers": {"Authorization": "Bearer q", "X-Team": "t"},
                "oauth": {"clientId": "id", "clientSecret": "s"}}}}),
        );
        assert_eq!(
            v["mcpServers"]["a"],
            json!({"serverUrl": "https://h/mcp?x=2", "headers": {"X-Team": "t"}, "oauth": {"clientId": "id"}})
        );
        assert_eq!(whats.len(), 3, "{whats:?}");
        // a reference names a secret and is none
        let doc = json!({"inputs": [{"id": "k", "password": true}], "servers": {"p": {
            "command": "npx", "env": {"API_KEY": "${input:k}"}}}});
        assert_eq!(stripped("vscode/mcp.json", doc.clone()), (doc, vec![]));
        let (v, whats) = stripped(
            "vscode/mcp.json",
            json!({"servers": {"p": {"env": {"API_KEY": "${K:-real}"}}}}),
        );
        assert_eq!(v["servers"]["p"]["env"], json!({}));
        assert_eq!(whats, ["mcpServers.p.env.API_KEY"]);
    }

    #[test]
    fn own_hooks_trust_and_broken_files_are_not_carried() {
        let mut w = Vec::new();
        let own = r#"{"chatq": {"Stop": [{"command": "x"}]}}"#;
        assert!(matches!(strip(AGY_HOOKS, own, &mut w), Stripped::Nothing));
        assert!(matches!(
            strip(SERVERS[1].0, " \n", &mut w),
            Stripped::Nothing
        ));
        assert!(matches!(
            strip(SERVERS[0].0, "{ no", &mut w),
            Stripped::Unread
        ));
        assert!(w.is_empty());
        let (v, whats) = stripped(
            AGY_SETTINGS,
            json!({"trustedWorkspaces": ["C:/w"], "colorScheme": "x"}),
        );
        assert_eq!(v, json!({"colorScheme": "x"}));
        assert_eq!(whats, [TRUSTED]);
        // a comment is no error, and a hook's env is looked into
        let (v, whats) = stripped(
            "home/.copilot/hooks/mine.json",
            json!({"version": 1, "hooks": {"stop": [{"bash": "x", "env": {"MY_TOKEN": "1", "A": "b"}}]}}),
        );
        assert_eq!(v["hooks"]["stop"][0]["env"], json!({"A": "b"}));
        assert_eq!(whats, ["hooks.stop[0].env.MY_TOKEN"]);
        assert!(is_own_file("home/.copilot/hooks/chatq-permit.json"));
        assert!(is_own_file("home/.codex/skills/.system/s/SKILL.md"));
        assert!(!is_own_file("home/.codex/skills/s/SKILL.md"));
        assert!(!is_own_file("home/.copilot/hooks/mine.json"));
        assert!(!is_config("home/.copilot/skills/s/data.json"));
        assert!(is_config("home/.gemini/config/plugins/p/mcp_config.json"));
    }

    #[test]
    fn codex_hooks_go_without_chat_managers_and_meet_this_pcs() {
        let hook = |c: &str| json!({"type": "command", "command": c});
        let offer = r#"cmd.exe /d /c call "C:\a\chatqd.exe" offer-hook --tool codex --root "C:\a""#;
        let permit =
            r#"cmd.exe /d /c call "C:\a\chatqd.exe" permit-hook --root "C:\a" --provider codex"#;
        // one group is Chat Manager's alone, one it shares
        let zip = json!({"description": "d", "hooks": {
            "PermissionRequest": [{"hooks": [hook(permit)]}],
            "PostToolUse": [
                {"hooks": [hook(offer)]},
                {"matcher": "Bash", "hooks": [hook("lint.cmd"), hook(offer)]}]}});
        let (v, whats) = stripped(CODEX_HOOKS, zip);
        assert_eq!(
            v,
            json!({"description": "d", "hooks": {
                "PostToolUse": [{"matcher": "Bash", "hooks": [hook("lint.cmd")]}]}})
        );
        assert!(whats.is_empty(), "{whats:?}");
        let own = json!({"hooks": {"PostToolUse": [{"hooks": [hook(offer)]}]}});
        assert!(matches!(
            strip(CODEX_HOOKS, &own.to_string(), &mut Vec::new()),
            Stripped::Nothing
        ));

        let met = |here: &Value| {
            merge(
                CODEX_HOOKS,
                here.to_string().as_bytes(),
                v.to_string().as_bytes(),
            )
            .map(|t| serde_json::from_str::<Value>(&t).unwrap())
        };
        // this PC's own user hook goes, as a replaced file's would
        let here = json!({"hooks": {
            "Stop": [{"hooks": [hook("old.cmd")]}],
            "PermissionRequest": [{"hooks": [hook(permit)]}],
            "PostToolUse": [{"hooks": [hook(offer)]}]}});
        assert_eq!(
            met(&here),
            Some(json!({"description": "d", "hooks": {
                "PostToolUse": [
                    {"matcher": "Bash", "hooks": [hook("lint.cmd")]},
                    {"hooks": [hook(offer)]}],
                "PermissionRequest": [{"hooks": [hook(permit)]}]}}))
        );
        assert_eq!(
            met(&json!({"hooks": {"Stop": [{"hooks": [hook("old.cmd")]}]}})),
            None
        );
        assert_eq!(met(&json!({})), None);
    }

    #[test]
    fn a_merge_keeps_what_is_this_pcs() {
        let m = |name: &str, here: Value, zip: Value| -> Option<Value> {
            let t = merge(
                name,
                here.to_string().as_bytes(),
                zip.to_string().as_bytes(),
            )?;
            serde_json::from_str(&t).ok()
        };
        assert_eq!(
            m(
                "vscode/mcp.json",
                json!({"servers": {"a": {"env": {"K": "mine"}}}, "inputs": [{"id": "1"}]}),
                json!({"servers": {"a": {}, "b": {"url": "u"}}, "inputs": [{"id": "1"}, {"id": "2"}]}),
            ),
            Some(
                json!({"servers": {"a": {"env": {"K": "mine"}}, "b": {"url": "u"}},
                        "inputs": [{"id": "1"}, {"id": "2"}]})
            )
        );
        assert_eq!(
            m(
                AGY_HOOKS,
                json!({"chatq": {"Stop": []}, "old": {}}),
                json!({"new": {}})
            ),
            Some(json!({"new": {}, "chatq": {"Stop": []}}))
        );
        assert_eq!(
            m(
                AGY_SETTINGS,
                json!({"trustedWorkspaces": ["D:/a"], "x": 1}),
                json!({"x": 2})
            ),
            Some(json!({"x": 2, "trustedWorkspaces": ["D:/a"]}))
        );
        assert_eq!(m(AGY_SETTINGS, json!({"x": 1}), json!({"x": 2})), None);
        // an empty file here is no file
        assert!(merge(SERVERS[1].0, b"", b"{\"mcpServers\":{}}").is_none());
    }
}
