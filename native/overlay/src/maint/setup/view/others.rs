// The setup view of Codex, Antigravity and Copilot (docs/maintenance-spec.md
// 7.2): the sections view.rs has for Claude Code, read from the files each
// program's own docs name. Reading only, and no program is run. A child of
// view.rs, for its rows and its rules about secrets.
//
//   Codex        $CODEX_HOME/config.toml and hooks.json, rules/*.rules,
//                AGENTS.md; the project's .codex/ (once Codex trusts the
//                project) and AGENTS.md; skills of ~/.agents/skills,
//                $CODEX_HOME/skills and the project's .agents/skills
//                https://learn.chatgpt.com/docs/config-file/config-reference
//   Antigravity  ~/.gemini/config/ (mcp_config.json, hooks.json, skills/,
//                plugins/, rules/), ~/.gemini/antigravity-cli/settings.json's
//                `permissions`; the project's .agents/
//                https://antigravity.google/docs/customization-discovery/
//   Copilot      $COPILOT_HOME/ (settings.json, mcp-config.json, hooks/,
//                skills/, permissions-config.json); the project's .github/,
//                .agents/, .claude/ and .mcp.json. Copilot's chats in VS Code
//                read the same files.
//                https://docs.github.com/en/copilot/reference/copilot-cli-reference/cli-config-dir-reference
//
// What a docs page does not say is not guessed: the sections' header lines
// name what is not listed
// (Deferred: DEFERRED.md "AI setup: what the other AIs cannot do there"). A row is switchable only where the docs name an off
// switch (switches/others.rs).

use toml_edit::{DocumentMut, Item};

use super::*;
use crate::maint::setup::ai::Ai;

const NOT_TRUSTED: &str = "not trusted";

/// What a page with no project says; one line, with what is never read.
const NO_PROJECT: &str = "No project is picked: only the user scope is shown.";
pub const NO_ADMIN: &str = "What an administrator has set is not listed.";

/// One section of `opts.ai`, which is not Claude Code.
pub(super) fn section(env: &Env, opts: &Opts, f: &mut Found) {
    let home = match opts.ai {
        Ai::Codex => &env.codex,
        Ai::Antigravity => &env.gemini,
        _ => &env.copilot,
    };
    if !home.is_dir() {
        f.header.push(format!(
            "{} has no setup on this PC: there is no {}.",
            opts.ai.label(),
            home.display()
        ));
    }
    f.header.push(if opts.project.is_none() {
        format!("{NO_PROJECT} {NO_ADMIN}")
    } else {
        NO_ADMIN.to_string()
    });
    let s = opts.section.as_str();
    if s == "vscode" {
        let prefixes: &[&str] = match opts.ai {
            Ai::Codex => &["chatgpt."],
            Ai::Antigravity => &["antigravity."],
            _ => &["github.copilot.", "chat."],
        };
        return vscode_section(env, prefixes, f);
    }
    match (opts.ai, s) {
        (Ai::Codex, "plugins") => codex_plugins(env, opts, f),
        (Ai::Codex, "skills") => codex_skills(env, opts, f),
        (Ai::Codex, "hooks") => codex_hooks(env, opts, f),
        (Ai::Codex, "mcp") => codex_mcp(env, opts, f),
        (Ai::Codex, "permissions") => codex_permissions(env, opts, f),
        (Ai::Codex, _) => codex_files(env, opts, f),
        (Ai::Antigravity, "plugins") => agy_plugins(env, opts, f),
        (Ai::Antigravity, "skills") => agy_skills(env, opts, f),
        (Ai::Antigravity, "hooks") => agy_hooks(env, opts, f),
        (Ai::Antigravity, "mcp") => agy_mcp(env, opts, f),
        (Ai::Antigravity, "permissions") => agy_permissions(env, f),
        (Ai::Antigravity, _) => agy_files(env, opts, f),
        (_, "plugins") => copilot_plugins(env, opts, f),
        (_, "skills") => copilot_skills(env, opts, f),
        (_, "hooks") => copilot_hooks(env, opts, f),
        (_, "mcp") => copilot_mcp(env, opts, f),
        (_, "permissions") => copilot_permissions(env, opts, f),
        _ => copilot_files(env, opts, f),
    }
}

// ---- shared ---------------------------------------------------------------------------

/// A settings file and whether the program takes it (a project it does not
/// trust is read here and not by it).
struct Layer {
    scope: Scope,
    path: PathBuf,
    doc: Value,
    live: bool,
}

/// The project's folder and its parents up to the repository's root, nearest
/// first; the project alone when it is in no repository. The home is never one
/// of them: what is there is the user's.
fn levels(env: &Env, opts: &Opts) -> Vec<PathBuf> {
    let Some(p) = &opts.project else {
        return Vec::new();
    };
    let up: Vec<&Path> = p.ancestors().collect();
    let n = up
        .iter()
        .position(|d| d.join(".git").exists())
        .map_or(1, |i| i + 1);
    up[..n]
        .iter()
        .filter(|d| !same_file(d, &env.home))
        .map(|d| d.to_path_buf())
        .collect()
}

/// [read_value], and a file with nothing in it is no file: Antigravity makes
/// an empty mcp_config.json.
fn read_json(path: &Path, notes: &mut Vec<String>) -> Option<Value> {
    let empty = std::fs::metadata(path).is_ok_and(|m| m.len() < 64)
        && read_text(path, 64).is_some_and(|t| t.trim().is_empty());
    if empty { None } else { read_value(path, notes) }
}

fn toml_scalar(v: &toml_edit::Value) -> Value {
    match v {
        toml_edit::Value::String(s) => json!(s.value()),
        toml_edit::Value::Integer(i) => json!(i.value()),
        toml_edit::Value::Float(x) => json!(x.value()),
        toml_edit::Value::Boolean(b) => json!(b.value()),
        toml_edit::Value::Datetime(d) => json!(d.value().to_string()),
        toml_edit::Value::Array(a) => a.iter().map(toml_scalar).collect(),
        toml_edit::Value::InlineTable(t) => Value::Object(
            t.iter()
                .map(|(k, v)| (k.to_string(), toml_scalar(v)))
                .collect(),
        ),
    }
}

fn toml_table(t: &toml_edit::Table) -> Value {
    Value::Object(
        t.iter()
            .filter_map(|(k, i)| {
                let v = match i {
                    Item::None => return None,
                    Item::Value(v) => toml_scalar(v),
                    Item::Table(t) => toml_table(t),
                    Item::ArrayOfTables(a) => a.iter().map(toml_table).collect(),
                };
                Some((k.to_string(), v))
            })
            .collect(),
    )
}

/// TOML text as JSON data; None when it is not TOML.
pub fn toml_value(text: &str) -> Option<Value> {
    let text = text.strip_prefix('\u{feff}').unwrap_or(text);
    Some(toml_table(text.parse::<DocumentMut>().ok()?.as_table()))
}

fn read_toml(path: &Path, notes: &mut Vec<String>) -> Option<Value> {
    if too_large(path, MAX_JSON, notes) {
        return None;
    }
    let v = toml_value(&read_text(path, MAX_JSON)?);
    if v.is_none() {
        notes.push(format!(
            "{} is not valid TOML; nothing in it is listed",
            path.display()
        ));
    }
    v
}

/// The state of `name` as `l` sets it: the first live layer that names it is
/// in effect.
fn layered(top: &mut HashMap<String, Scope>, name: &str, l: &Layer) -> String {
    if !l.live {
        return NOT_TRUSTED.to_string();
    }
    match top.get(name) {
        Some(t) => format!("overridden by {}", t.word()),
        None => {
            top.insert(name.to_string(), l.scope);
            IN_EFFECT.to_string()
        }
    }
}

/// What is in effect and switched off is off.
fn or_off(state: String, on: bool) -> String {
    if state == IN_EFFECT && !on {
        OFF.to_string()
    } else {
        state
    }
}

fn is_on(v: &Value) -> bool {
    v.get("enabled").and_then(Value::as_bool) != Some(false)
}

fn strings<'a>(v: &'a Value, key: &str) -> Vec<&'a str> {
    v.get(key)
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
        .collect()
}

fn members<'a>(v: &'a Value, key: &str) -> impl Iterator<Item = (&'a String, &'a Value)> {
    v.get(key).and_then(Value::as_object).into_iter().flatten()
}

/// The entries of a folder that `keep` takes, sorted.
fn listed(dir: &Path, keep: impl Fn(&Path) -> bool) -> Vec<PathBuf> {
    let mut v: Vec<PathBuf> = std::fs::read_dir(dir)
        .into_iter()
        .flatten()
        .flatten()
        .map(|e| e.path())
        .filter(|p| keep(p))
        .collect();
    v.sort();
    v
}

fn file_name(p: &Path) -> String {
    p.file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_default()
}

/// The files of `dir` whose name ends in `end`.
fn ending(dir: &Path, end: &str) -> Vec<PathBuf> {
    listed(dir, |p| {
        p.is_file() && file_name(p).to_ascii_lowercase().ends_with(end)
    })
}

struct Skill {
    /// its folder under the skills folder, `/` between two
    folder: String,
    name: String,
    desc: String,
    file: PathBuf,
}

/// The skills of a skills folder: `<name>/SKILL.md`, and with `deep`
/// `<package>/<version>/SKILL.md`.
fn skills_in(dir: &Path, deep: bool) -> Vec<Skill> {
    let mut files: Vec<(String, PathBuf)> = Vec::new();
    for d in listed(dir, Path::is_dir) {
        let file = d.join("SKILL.md");
        if file.is_file() {
            files.push((file_name(&d), file));
        } else if deep {
            for v in listed(&d, |p| p.join("SKILL.md").is_file()) {
                files.push((
                    format!("{}/{}", file_name(&d), file_name(&v)),
                    v.join("SKILL.md"),
                ));
            }
        }
    }
    files
        .into_iter()
        .map(|(folder, file)| {
            let (name, desc) = read_text(&file, MAX_TEXT)
                .map(|t| front_matter(&t))
                .unwrap_or((None, None));
            Skill {
                name: name.unwrap_or_else(|| folder.clone()),
                desc: safe(&desc.unwrap_or_default()),
                folder,
                file,
            }
        })
        .collect()
}

/// One hook that runs: its event, its group's matcher, and where it is.
struct Handler<'a> {
    event: &'a str,
    matcher: &'a str,
    group: usize,
    at: usize,
    hook: &'a Value,
}

/// The hooks of an object of events. An event's list holds groups with a
/// `hooks` list of their own, or the hooks themselves (Copilot's, and
/// Antigravity's events that take no matcher).
fn handlers(events: &Value) -> Vec<Handler<'_>> {
    let mut out = Vec::new();
    for (event, list) in events.as_object().into_iter().flatten() {
        for (group, g) in list.as_array().into_iter().flatten().enumerate() {
            let matcher = g.get("matcher").and_then(Value::as_str).unwrap_or("");
            let own = std::slice::from_ref(g);
            let hooks = match g.get("hooks").and_then(Value::as_array) {
                Some(a) => a.as_slice(),
                None => own,
            };
            for (at, hook) in hooks.iter().enumerate().filter(|(_, h)| h.is_object()) {
                out.push(Handler {
                    event,
                    matcher,
                    group,
                    at,
                    hook,
                });
            }
        }
    }
    out
}

impl Handler<'_> {
    fn name(&self) -> String {
        if self.matcher.is_empty() {
            self.event.to_string()
        } else {
            format!("{} {}", self.event, self.matcher)
        }
    }

    /// What Copilot's own keys run: `exec` and `args`, `powershell` or `bash`.
    fn copilot_line(&self) -> Option<String> {
        let text = |k: &str| self.hook.get(k).and_then(Value::as_str);
        match text("exec") {
            Some(exe) => Some(
                std::iter::once(exe)
                    .chain(strings(self.hook, "args"))
                    .collect::<Vec<_>>()
                    .join(" "),
            ),
            None => text("powershell").or(text("bash")).map(str::to_string),
        }
    }

    /// [hook_detail], with Copilot's own keys read as Claude Code's:
    /// [Handler::copilot_line], `timeoutSec`.
    fn detail(&self) -> String {
        let mut h = self.hook.clone();
        if self.hook.get("command").and_then(Value::as_str).is_none()
            && let Some(l) = self.copilot_line()
        {
            h["command"] = json!(l);
        }
        if let Some(t) = self.hook.get("timeoutSec") {
            h["timeout"] = t.clone();
        }
        hook_detail(&h)
    }
}

/// Event, matcher and command (or address) of each hook of an object of
/// events, as an import's plan lists them.
pub fn hook_runs(events: &Value) -> Vec<(String, String, String)> {
    handlers(events)
        .iter()
        .filter_map(|h| {
            let text = |k: &str| h.hook.get(k).and_then(Value::as_str).map(str::to_string);
            // Codex runs commandWindows instead of command where there is one
            let runs = text("commandWindows")
                .or_else(|| text("command"))
                .or_else(|| h.copilot_line())
                .or_else(|| text("url"))?;
            Some((h.event.to_string(), h.matcher.to_string(), runs))
        })
        .collect()
}

/// [server_detail], with Antigravity's `serverUrl` read as `url`.
fn mcp_detail(name: &str, server: &Value) -> String {
    let mut s = server.clone();
    if let Some(u) = server.get("serverUrl") {
        s["url"] = u.clone();
    }
    server_detail(name, &s)
}

fn file_row(scope: &str, file: &Path, state: &str, f: &mut Found) {
    if file.is_file() {
        f.rows.push(row(
            &file_name(file),
            &lines_of(file),
            scope,
            file,
            state,
            "",
        ));
    }
}

// ---- Codex ----------------------------------------------------------------------------

/// Codex's config.toml of each folder it reads, highest first; a folder with
/// none is a layer of nothing, for the hooks.json beside it.
fn codex_layers(env: &Env, opts: &Opts, notes: &mut Vec<String>) -> Vec<Layer> {
    let path = env.codex.join("config.toml");
    let user = read_toml(&path, notes).unwrap_or(Value::Null);
    let dirs = levels(env, opts);
    let live = dirs.iter().any(|d| {
        let want = path_key(&d.to_string_lossy());
        members(&user, "projects").any(|(k, v)| {
            path_key(k) == want && v.get("trust_level").and_then(Value::as_str) == Some("trusted")
        })
    });
    let mut out: Vec<Layer> = dirs
        .iter()
        .map(|d| d.join(".codex").join("config.toml"))
        .filter(|p| !same_file(p, &path))
        .map(|path| Layer {
            scope: Scope::Project,
            doc: read_toml(&path, notes).unwrap_or(Value::Null),
            path,
            live,
        })
        .collect();
    out.push(Layer {
        scope: Scope::User,
        path,
        doc: user,
        live: true,
    });
    out
}

/// Where Codex keeps the copy of a plugin `<name>@<marketplace>` it runs: the
/// newest folder of `plugins/cache/<marketplace>/<name>/`, and its name.
fn codex_plugin_dir(env: &Env, id: &str) -> Option<(PathBuf, String)> {
    let (name, market) = id.split_once('@')?;
    let dir = env
        .codex
        .join("plugins")
        .join("cache")
        .join(market)
        .join(name);
    listed(&dir, |p| p.join(".codex-plugin").is_dir())
        .into_iter()
        .max_by_key(|p| std::fs::metadata(p).and_then(|m| m.modified()).ok())
        .map(|p| {
            let v = file_name(&p);
            (p, v)
        })
}

/// The plugins Codex has from its online catalog, by id: it leaves this file by
/// each one's versions, and runs them with no entry in `config.toml`. Some it
/// installs itself (`INSTALLED_BY_DEFAULT` in `codex plugin list --json`).
pub fn codex_catalog_plugins(env: &Env) -> Vec<String> {
    const NOTE: &str = ".codex-remote-plugin-install.json";
    listed(&env.codex.join("plugins").join("cache"), Path::is_dir)
        .iter()
        .flat_map(|market| {
            listed(market, |p| p.join(NOTE).is_file())
                .into_iter()
                .map(move |p| format!("{}@{}", file_name(&p), file_name(market)))
        })
        .filter(|id| codex_plugin_dir(env, id).is_some())
        .collect()
}

const FROM_CATALOG: &str = "from Codex's online catalog";

/// Whether a plugin that `config.toml` does not name is on.
pub fn codex_plugin_default(doc: &Value) -> bool {
    doc.get("plugins")
        .and_then(|p| p.get("_default"))
        .is_none_or(is_on)
}

/// The plugins that are on, with their folders.
fn codex_enabled(env: &Env, layers: &[Layer]) -> Vec<(String, PathBuf)> {
    let mut seen: HashMap<&str, bool> = HashMap::new();
    let mut out = Vec::new();
    for l in layers.iter().filter(|l| l.live) {
        for (id, v) in members(&l.doc, "plugins") {
            if seen.insert(id, true).is_none()
                && is_on(v)
                && let Some((dir, _)) = codex_plugin_dir(env, id)
            {
                out.push((id.clone(), dir));
            }
        }
    }
    let user = layers.iter().find(|l| l.scope == Scope::User);
    if user.is_none_or(|l| codex_plugin_default(&l.doc)) {
        for id in codex_catalog_plugins(env) {
            if !seen.contains_key(id.as_str())
                && let Some((dir, _)) = codex_plugin_dir(env, &id)
            {
                out.push((id, dir));
            }
        }
    }
    out
}

fn codex_plugins(env: &Env, opts: &Opts, f: &mut Found) {
    let layers = codex_layers(env, opts, &mut f.notes);
    let catalog = codex_catalog_plugins(env);
    let mut top = HashMap::new();
    for l in &layers {
        for (id, v) in members(&l.doc, "plugins") {
            let on = is_on(v);
            let mut detail = if on { "enabled" } else { "disabled" }.to_string();
            let copy = codex_plugin_dir(env, id);
            if let Some((_, version)) = &copy {
                detail.push_str(&format!("; installed {version}"));
            }
            let state = or_off(layered(&mut top, id, l), on);
            let note = if catalog.contains(id) {
                FROM_CATALOG
            } else {
                ""
            };
            let mut r = row(id, &detail, l.scope.word(), &l.path, &state, note);
            r.folder = copy.map(|(dir, _)| dir);
            if l.scope == Scope::User && id != "_default" && !switches::own_plugin(id) {
                r = r.switchable("codex:plugin", id, on);
            }
            f.rows.push(r);
        }
        for (name, m) in members(&l.doc, "marketplaces") {
            let source = m.get("source").and_then(Value::as_str).unwrap_or("");
            f.rows.push(row(
                name,
                &format!("marketplace; {}", safe(source)),
                l.scope.word(),
                &l.path,
                if l.live { IN_EFFECT } else { NOT_TRUSTED },
                "",
            ));
        }
    }
    let user = layers.iter().find(|l| l.scope == Scope::User);
    let on = user.is_none_or(|l| codex_plugin_default(&l.doc));
    for id in catalog {
        if user.is_some_and(|l| members(&l.doc, "plugins").any(|(n, _)| *n == id)) {
            continue;
        }
        let Some((dir, version)) = codex_plugin_dir(env, &id) else {
            continue;
        };
        let state = match top.get(&id) {
            Some(t) => format!("overridden by {}", t.word()),
            None => or_off(IN_EFFECT.to_string(), on),
        };
        let mut r = row(
            &id,
            &format!(
                "{}; installed {version}",
                if on { "enabled" } else { "disabled" }
            ),
            Scope::User.word(),
            &dir.join(".codex-plugin").join("plugin.json"),
            &state,
            FROM_CATALOG,
        );
        r.folder = Some(dir);
        f.rows.push(r.switchable("codex:plugin", &id, on));
    }
}

/// Which entry of `skills.config` counts for a skill: the last that names its
/// file or its name.
pub fn codex_skill_at(config: &[&Value], file: &Path, name: &str) -> Option<usize> {
    config.iter().rposition(
        |e| match (e.get("path").and_then(Value::as_str), e.get("name")) {
            (Some(p), _) => same_file(Path::new(p), file),
            (None, Some(n)) => n.as_str() == Some(name),
            _ => false,
        },
    )
}

/// Whether `skills.config` leaves a skill on.
pub fn codex_skill_on(config: &[&Value], file: &Path, name: &str) -> bool {
    codex_skill_at(config, file, name).is_none_or(|i| is_on(config[i]))
}

/// The user's skills folders, and the one of the skills that come with Codex.
fn codex_skill_dirs(env: &Env) -> [PathBuf; 3] {
    let own = env.codex.join("skills");
    let system = own.join(".system");
    [env.home.join(".agents").join("skills"), own, system]
}

/// The name of the skill whose SKILL.md `file` is, when it is in one of
/// [codex_skill_dirs].
pub fn codex_skill_name(env: &Env, file: &Path) -> Option<String> {
    codex_skill_dirs(env)
        .iter()
        .flat_map(|d| skills_in(d, false))
        .find(|s| same_file(&s.file, file))
        .map(|s| s.name)
}

/// The entries of a config.toml's `skills.config`.
pub fn codex_skill_config(doc: &Value) -> Vec<&Value> {
    doc.get("skills")
        .and_then(|s| s.get("config"))
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
        .collect()
}

fn codex_skills(env: &Env, opts: &Opts, f: &mut Found) {
    let layers = codex_layers(env, opts, &mut f.notes);
    // lowest first, so the last match is the highest layer's
    let config: Vec<&Value> = layers
        .iter()
        .rev()
        .filter(|l| l.live)
        .flat_map(|l| codex_skill_config(&l.doc))
        .collect();
    let bundled = layers.iter().filter(|l| l.live).find_map(|l| {
        l.doc
            .get("skills")?
            .get("bundled")?
            .get("enabled")?
            .as_bool()
    }) != Some(false);
    let mut add = |scope: &str, dir: &Path, prefix: &str, note: &str, may: bool, all: bool| {
        for s in skills_in(dir, false) {
            let on = all && codex_skill_on(&config, &s.file, &s.name);
            let mut r = row(
                &format!("{prefix}{}", s.name),
                &s.desc,
                scope,
                &s.file,
                if on { IN_EFFECT } else { OFF },
                note,
            );
            if may {
                r = r.switchable("codex:skill", &s.file.to_string_lossy(), on);
            }
            f.rows.push(r);
        }
    };
    let [agents, own, system] = codex_skill_dirs(env);
    for d in levels(env, opts) {
        add(
            "project",
            &d.join(".agents").join("skills"),
            "",
            "",
            false,
            true,
        );
    }
    add("user", &agents, "", "", true, true);
    add("user", &own, "", "", true, true);
    let note = if bundled {
        ""
    } else {
        "skills.bundled.enabled is false: every skill that comes with Codex is off"
    };
    add("system", &system, "", note, bundled, bundled);
    for (id, dir) in codex_enabled(env, &layers) {
        add(
            "plugin",
            &dir.join("skills"),
            &format!("{}:", plugin_name(&id)),
            &format!("plugin {id}"),
            false,
            true,
        );
    }
}

/// `PostToolUse` as `hooks.state` writes it: `post_tool_use`.
fn snake(event: &str) -> String {
    let mut out = String::new();
    for (i, c) in event.chars().enumerate() {
        if c.is_ascii_uppercase() && i > 0 {
            out.push('_');
        }
        out.push(c.to_ascii_lowercase());
    }
    out
}

fn codex_hooks(env: &Env, opts: &Opts, f: &mut Found) {
    let layers = codex_layers(env, opts, &mut f.notes);
    let all = layers
        .iter()
        .filter(|l| l.live)
        .find_map(|l| l.doc.get("features")?.get("hooks")?.as_bool())
        != Some(false);
    f.header.push(
        "Codex runs a hook only once you have trusted it. /hooks in Codex trusts one, and turns one off and on."
            .into(),
    );
    if !all {
        f.header
            .push("features.hooks is false in config.toml: Codex runs no hook.".into());
    }
    // what /hooks keeps of each hook, by file, event and place
    let kept = layers.last().and_then(|l| l.doc.get("hooks")?.get("state"));
    let mut add = |scope: &str, file: &Path, events: &Value, live: bool, note: &str| {
        for h in handlers(events) {
            let key = format!("{}:{}:{}:{}", file.display(), snake(h.event), h.group, h.at);
            let on = all && kept.and_then(|k| k.get(&key)).is_none_or(is_on);
            let state = match (live, on) {
                (false, _) => NOT_TRUSTED,
                (true, true) => IN_EFFECT,
                (true, false) => OFF,
            };
            f.rows
                .push(row(&h.name(), &h.detail(), scope, file, state, note));
        }
    };
    for l in &layers {
        if let Some(h) = l.doc.get("hooks") {
            add(l.scope.word(), &l.path, h, l.live, "");
        }
        let file = l.path.with_file_name("hooks.json");
        if let Some(h) = read_json(&file, &mut f.notes)
            .as_ref()
            .and_then(|d| d.get("hooks"))
        {
            add(l.scope.word(), &file, h, l.live, "");
        }
    }
    for (id, dir) in codex_enabled(env, &layers) {
        let file = dir.join("hooks").join("hooks.json");
        if let Some(h) = read_json(&file, &mut f.notes)
            .as_ref()
            .and_then(|d| d.get("hooks"))
        {
            add("plugin", &file, h, true, &format!("plugin {id}"));
        }
    }
}

fn codex_mcp(env: &Env, opts: &Opts, f: &mut Found) {
    let layers = codex_layers(env, opts, &mut f.notes);
    let mut top = HashMap::new();
    for l in &layers {
        for (name, server) in members(&l.doc, "mcp_servers") {
            let on = is_on(server);
            let state = or_off(layered(&mut top, name, l), on);
            let mut r = row(
                name,
                &mcp_detail(name, server),
                l.scope.word(),
                &l.path,
                &state,
                "",
            );
            if l.scope == Scope::User {
                r = r.switchable("codex:mcp", name, on);
            }
            f.rows.push(r);
        }
    }
}

/// The `prefix_rule(...)` calls of a rules file: each one's pattern as it is
/// written and its decision (`allow` when it names none, as Codex takes it).
fn prefix_rules(text: &str) -> Vec<(String, String)> {
    static RE: OnceLock<[Regex; 2]> = OnceLock::new();
    let [open, decision] = RE.get_or_init(|| {
        let re = |p: &str| Regex::new(p).expect("a fixed pattern");
        [
            re(r"\bprefix_rule\s*\("),
            re(r#"\bdecision\s*=\s*["']([a-z]+)["']"#),
        ]
    });
    let text: String = text
        .lines()
        .filter(|l| !l.trim_start().starts_with('#'))
        .collect::<Vec<_>>()
        .join("\n");
    let mut out = Vec::new();
    for m in open.find_iter(&text) {
        let Some(call) = closed(&text[m.end() - 1..]) else {
            continue;
        };
        let pattern = call
            .find("pattern")
            .and_then(|i| Some(&call[i + call[i..].find('[')?..]))
            .and_then(closed)
            .unwrap_or_default();
        let pattern = pattern.split_whitespace().collect::<Vec<_>>().join(" ");
        let said = decision
            .captures(call)
            .map_or("allow".to_string(), |c| c[1].to_string());
        out.push((pattern, said));
    }
    out
}

/// `text` from its opening bracket to the one that closes it, strings skipped.
fn closed(text: &str) -> Option<&str> {
    let (mut depth, mut quote, mut skip) = (0usize, None, false);
    for (i, c) in text.char_indices() {
        if skip {
            skip = false;
            continue;
        }
        match (quote, c) {
            (Some(_), '\\') => skip = true,
            (Some(q), _) if c == q => quote = None,
            (Some(_), _) => {}
            (None, '"' | '\'') => quote = Some(c),
            (None, '(' | '[' | '{') => depth += 1,
            (None, ')' | ']' | '}') => {
                depth = depth.checked_sub(1)?;
                if depth == 0 {
                    return Some(&text[..i + 1]);
                }
            }
            _ => {}
        }
    }
    None
}

fn codex_permissions(env: &Env, opts: &Opts, f: &mut Found) {
    let layers = codex_layers(env, opts, &mut f.notes);
    let mut top = HashMap::new();
    for l in &layers {
        for key in [
            "approval_policy",
            "approvals_reviewer",
            "sandbox_mode",
            "default_permissions",
        ] {
            let Some(v) = l.doc.get(key) else {
                continue;
            };
            let detail = match v {
                Value::String(s) => s.clone(),
                other => other.to_string(),
            };
            let state = layered(&mut top, key, l);
            f.rows
                .push(row(key, &detail, l.scope.word(), &l.path, &state, ""));
        }
    }
    // a rule adds to the others: the strictest of those that match decides
    for l in &layers {
        for file in ending(&l.path.with_file_name("rules"), ".rules") {
            let state = if l.live { IN_EFFECT } else { NOT_TRUSTED };
            for (pattern, said) in prefix_rules(&read_text(&file, MAX_TEXT).unwrap_or_default()) {
                f.rows.push(row(
                    &scrub(&pattern),
                    &said,
                    l.scope.word(),
                    &file,
                    state,
                    "",
                ));
            }
        }
    }
}

fn codex_files(env: &Env, opts: &Opts, f: &mut Found) {
    for d in levels(env, opts) {
        for name in ["AGENTS.override.md", "AGENTS.md"] {
            file_row("project", &d.join(name), IN_EFFECT, f);
        }
    }
    for name in ["AGENTS.override.md", "AGENTS.md"] {
        file_row("user", &env.codex.join(name), IN_EFFECT, f);
    }
}

// ---- Antigravity ----------------------------------------------------------------------

/// The folders of customizations, highest first: the project's `.agents` and
/// its parents', then `~/.gemini/config`.
fn agy_dirs(env: &Env, opts: &Opts) -> Vec<(Scope, PathBuf)> {
    let mut v: Vec<(Scope, PathBuf)> = levels(env, opts)
        .into_iter()
        .map(|d| (Scope::Project, d.join(".agents")))
        .collect();
    v.push((Scope::User, env.gemini.join("config")));
    v
}

/// The top-level `exclude` of a manifest (`skills.json`, `plugins.json`) of
/// each folder: what it names is hidden everywhere.
fn agy_excluded(
    dirs: &[(Scope, PathBuf)],
    manifest: &str,
    notes: &mut Vec<String>,
) -> Vec<(Scope, String)> {
    let mut out = Vec::new();
    for (scope, dir) in dirs {
        if let Some(doc) = read_json(&dir.join(manifest), notes) {
            out.extend(
                strings(&doc, "exclude")
                    .into_iter()
                    .map(|s| (*scope, s.to_string())),
            );
        }
    }
    out
}

struct AgyPlugin {
    name: String,
    scope: Scope,
    /// its folder; for one only config.json names, that file
    from: PathBuf,
    version: Option<String>,
    on: bool,
    hidden: bool,
}

fn agy_plugin_list(env: &Env, opts: &Opts, notes: &mut Vec<String>) -> Vec<AgyPlugin> {
    let dirs = agy_dirs(env, opts);
    let hidden = agy_excluded(&dirs, "plugins.json", notes);
    let config = env.gemini.join("config").join("config.json");
    let doc = read_json(&config, notes).unwrap_or(Value::Null);
    let on = |name: &str| {
        doc.get("plugins")
            .and_then(|p| p.get(name))
            .is_none_or(is_on)
    };
    let mut out: Vec<AgyPlugin> = Vec::new();
    for (scope, dir) in &dirs {
        for d in listed(&dir.join("plugins"), Path::is_dir) {
            let manifest = [
                d.join("plugin.json"),
                d.join(".antigravity-plugin").join("plugin.json"),
            ]
            .into_iter()
            .find(|p| p.is_file());
            let Some(manifest) = manifest else {
                continue;
            };
            let name = file_name(&d);
            out.push(AgyPlugin {
                version: read_json(&manifest, notes)
                    .and_then(|m| Some(m.get("version")?.as_str()?.to_string())),
                on: on(&name),
                hidden: hidden.iter().any(|(_, x)| *x == name),
                scope: *scope,
                from: d,
                name,
            });
        }
    }
    // one that comes with Antigravity has no folder there, only its state
    for (name, v) in members(&doc, "plugins") {
        if !out.iter().any(|p| p.name == *name) {
            out.push(AgyPlugin {
                name: name.clone(),
                scope: Scope::User,
                from: config.clone(),
                version: None,
                on: is_on(v),
                hidden: hidden.iter().any(|(_, x)| x == name),
            });
        }
    }
    out
}

fn agy_plugins(env: &Env, opts: &Opts, f: &mut Found) {
    for p in agy_plugin_list(env, opts, &mut f.notes) {
        let mut detail = if p.on { "enabled" } else { "disabled" }.to_string();
        if let Some(v) = &p.version {
            detail.push_str(&format!("; installed {v}"));
        }
        let note = if p.hidden {
            "hidden by exclude in plugins.json"
        } else {
            ""
        };
        let state = if p.on && !p.hidden { IN_EFFECT } else { OFF };
        let mut r = row(&p.name, &detail, p.scope.word(), &p.from, state, note);
        // one that comes with Antigravity has only config.json
        r.folder = p.from.is_dir().then(|| p.from.clone());
        if p.scope == Scope::User && !p.hidden && !switches::own_plugin(&p.name) {
            r = r.switchable("antigravity:plugin", &p.name, p.on);
        }
        f.rows.push(r);
    }
}

fn agy_skills(env: &Env, opts: &Opts, f: &mut Found) {
    let dirs = agy_dirs(env, opts);
    let hidden = agy_excluded(&dirs, "skills.json", &mut f.notes);
    let by = |scope: Scope, folder: &str| hidden.iter().any(|(s, x)| *s == scope && x == folder);
    // (scope, folder, hidden by exclude, one the user's skills.json can hide)
    let mut from: Vec<(&str, PathBuf, bool, bool)> = Vec::new();
    for (scope, dir) in &dirs {
        from.push((
            scope.word(),
            dir.join("skills"),
            true,
            *scope == Scope::User,
        ));
    }
    from.push(("user", env.home.join(".agents").join("skills"), true, true));
    for d in [
        env.gemini.join("antigravity-cli").join("skills"),
        env.gemini.join("skills"),
    ] {
        from.push(("user, CLI only", d, false, false));
    }
    for (scope, dir, hides, may) in from {
        for s in skills_in(&dir, true) {
            let user = hides && by(Scope::User, &s.folder);
            let project = hides && by(Scope::Project, &s.folder);
            let note = match (project, user) {
                (true, _) => "hidden by exclude in the project's skills.json",
                (_, true) => "hidden by exclude in skills.json",
                _ => "",
            };
            let state = if user || project { OFF } else { IN_EFFECT };
            let mut r = row(&s.name, &s.desc, scope, &s.file, state, note);
            if may && !project {
                r = r.switchable("antigravity:skill", &s.folder, !user);
            }
            f.rows.push(r);
        }
    }
    for p in agy_plugin_list(env, opts, &mut f.notes) {
        for s in skills_in(&p.from.join("skills"), true) {
            if p.on && !p.hidden {
                f.rows.push(row(
                    &format!("{}:{}", p.name, s.name),
                    &s.desc,
                    "plugin",
                    &s.file,
                    IN_EFFECT,
                    &format!("plugin {}", p.name),
                ));
            }
        }
    }
}

/// One row per named hook of a hooks.json, as each is switched whole: what it
/// runs at each event.
fn agy_hook_rows(scope: &str, file: &Path, note: &str, f: &mut Found) {
    let Some(doc) = read_json(file, &mut f.notes) else {
        return;
    };
    for (name, group) in doc.as_object().into_iter().flatten() {
        let on = is_on(group);
        let detail = handlers(group)
            .iter()
            .map(|h| format!("{}: {}", h.name(), h.detail()))
            .collect::<Vec<_>>()
            .join("; ");
        let state = if on { IN_EFFECT } else { OFF };
        let mut r = row(name, &detail, scope, file, state, note);
        // chatq's own hook is put and taken out by Chat Manager
        if scope == Scope::User.word() && group.is_object() && !name.starts_with("chatq") {
            r = r.switchable("antigravity:hook", name, on);
        }
        f.rows.push(r);
    }
}

fn agy_hooks(env: &Env, opts: &Opts, f: &mut Found) {
    for (scope, dir) in agy_dirs(env, opts) {
        agy_hook_rows(scope.word(), &dir.join("hooks.json"), "", f);
    }
    for p in agy_plugin_list(env, opts, &mut f.notes) {
        if p.on && !p.hidden {
            let note = format!("plugin {}", p.name);
            agy_hook_rows("plugin", &p.from.join("hooks.json"), &note, f);
        }
    }
}

fn agy_mcp(env: &Env, opts: &Opts, f: &mut Found) {
    let mut seen: Vec<String> = Vec::new();
    for (scope, dir) in agy_dirs(env, opts) {
        let file = dir.join("mcp_config.json");
        let Some(doc) = read_json(&file, &mut f.notes) else {
            continue;
        };
        for (name, server) in members(&doc, "mcpServers") {
            let on = server.get("disabled").and_then(Value::as_bool) != Some(true);
            let note = if seen.contains(name) {
                "the project has one of this name too; which one Antigravity takes is not documented"
            } else {
                ""
            };
            seen.push(name.clone());
            let state = if on { IN_EFFECT } else { OFF };
            let mut r = row(
                name,
                &mcp_detail(name, server),
                scope.word(),
                &file,
                state,
                note,
            );
            if scope == Scope::User && server.is_object() {
                r = r.switchable("antigravity:mcp", name, on);
            }
            f.rows.push(r);
        }
    }
}

fn agy_permissions(env: &Env, f: &mut Found) {
    f.header.push(
        "These are Antigravity CLI's own rules. The app keeps others (Settings > Agent > Permissions), and where is not documented, so they are not listed."
            .into(),
    );
    let file = env.gemini.join("antigravity-cli").join("settings.json");
    let doc = read_json(&file, &mut f.notes).unwrap_or(Value::Null);
    let rules = doc.get("permissions").unwrap_or(&Value::Null);
    let (allow, ask, deny) = (
        strings(rules, "allow"),
        strings(rules, "ask"),
        strings(rules, "deny"),
    );
    for (kind, list) in [("allow", &allow), ("ask", &ask), ("deny", &deny)] {
        for r in list {
            // deny beats ask, which beats allow
            let state = if kind != "deny" && deny.contains(r) {
                DENY_WINS
            } else if kind == "allow" && ask.contains(r) {
                "ask wins"
            } else {
                IN_EFFECT
            };
            f.rows
                .push(row(&scrub(r), kind, "user, CLI only", &file, state, ""));
        }
    }
}

fn agy_files(env: &Env, opts: &Opts, f: &mut Found) {
    for d in levels(env, opts) {
        for name in ["AGENTS.md", "GEMINI.md"] {
            file_row("project", &d.join(name), IN_EFFECT, f);
        }
        for r in ending(&d.join(".agents").join("rules"), ".md") {
            file_row("project", &r, IN_EFFECT, f);
        }
    }
    for name in ["AGENTS.md", "GEMINI.md"] {
        file_row("user", &env.gemini.join(name), IN_EFFECT, f);
    }
    for r in ending(&env.gemini.join("config").join("rules"), ".md") {
        file_row("user", &r, IN_EFFECT, f);
    }
}

// ---- Copilot --------------------------------------------------------------------------

/// Copilot's settings files, highest first: each folder's local and shared
/// ones, then the user's.
fn copilot_layers(env: &Env, opts: &Opts, notes: &mut Vec<String>) -> Vec<Layer> {
    let mut paths = Vec::new();
    for d in levels(env, opts) {
        let dir = d.join(".github").join("copilot");
        paths.push((Scope::Local, dir.join("settings.local.json")));
        paths.push((Scope::Project, dir.join("settings.json")));
    }
    paths.push((Scope::User, env.copilot.join("settings.json")));
    paths
        .into_iter()
        .filter_map(|(scope, path)| {
            Some(Layer {
                scope,
                doc: read_json(&path, notes)?,
                path,
                live: true,
            })
        })
        .collect()
}

/// A plugin of config.json's `installedPlugins`.
struct CopilotPlugin {
    id: String,
    version: String,
    dir: PathBuf,
    on: bool,
}

fn copilot_installed(env: &Env, notes: &mut Vec<String>) -> Vec<CopilotPlugin> {
    let doc = read_json(&env.copilot.join("config.json"), notes).unwrap_or(Value::Null);
    let text = |p: &Value, k: &str| {
        p.get(k)
            .and_then(Value::as_str)
            .unwrap_or_default()
            .to_string()
    };
    doc.get("installedPlugins")
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
        .filter_map(|p| {
            let (name, market) = (text(p, "name"), text(p, "marketplace"));
            if name.is_empty() {
                return None;
            }
            let dir = match text(p, "cache_path") {
                d if !d.is_empty() => PathBuf::from(d),
                _ => env
                    .copilot
                    .join("installed-plugins")
                    .join(&market)
                    .join(&name),
            };
            Some(CopilotPlugin {
                id: if market.is_empty() {
                    name
                } else {
                    format!("{name}@{market}")
                },
                version: text(p, "version"),
                dir,
                on: is_on(p),
            })
        })
        .collect()
}

/// The id and version of each plugin the user has installed, and whether it is
/// on as the user's settings say.
pub fn copilot_list(env: &Env) -> Vec<(String, String, bool)> {
    let mut notes = Vec::new();
    let settings = read_json(&env.copilot.join("settings.json"), &mut notes);
    copilot_installed(env, &mut notes)
        .into_iter()
        .map(|p| {
            let on = settings
                .as_ref()
                .and_then(|s| s.get("enabledPlugins")?.get(&p.id)?.as_bool())
                .unwrap_or(p.on);
            (p.id, p.version, on)
        })
        .collect()
}

/// The installed plugins that are on, as the highest layer that names each says.
fn copilot_enabled(env: &Env, layers: &[Layer], notes: &mut Vec<String>) -> Vec<CopilotPlugin> {
    copilot_installed(env, notes)
        .into_iter()
        .filter(|p| {
            layers
                .iter()
                .find_map(|l| l.doc.get("enabledPlugins")?.get(&p.id)?.as_bool())
                .unwrap_or(p.on)
        })
        .collect()
}

fn copilot_plugins(env: &Env, opts: &Opts, f: &mut Found) {
    let layers = copilot_layers(env, opts, &mut f.notes);
    let installed = copilot_installed(env, &mut f.notes);
    let detail = |id: &str, on: bool| {
        let on = if on { "enabled" } else { "disabled" };
        match installed.iter().find(|p| p.id == id) {
            Some(p) if !p.version.is_empty() => format!("{on}; installed {}", p.version),
            Some(_) => format!("{on}; installed"),
            None => format!("{on}; not installed"),
        }
    };
    let own = |id: &str| installed.iter().any(|p| p.id == id) && !switches::own_plugin(id);
    let folder = |id: &str| {
        let p = installed.iter().find(|p| p.id == id)?;
        p.dir.is_dir().then(|| p.dir.clone())
    };
    let mut top = HashMap::new();
    let mut user: Vec<&str> = Vec::new();
    for l in &layers {
        for (id, v) in members(&l.doc, "enabledPlugins") {
            let on = v.as_bool() == Some(true);
            let state = or_off(layered(&mut top, id, l), on);
            let mut r = row(id, &detail(id, on), l.scope.word(), &l.path, &state, "");
            r.folder = folder(id);
            if l.scope == Scope::User {
                user.push(id);
                if own(id) {
                    r = r.switchable("copilot:plugin", id, on);
                }
            }
            f.rows.push(r);
        }
    }
    // installed, and the user's settings.json does not name it
    for p in installed.iter().filter(|p| !user.contains(&p.id.as_str())) {
        let state = match top.get(&p.id) {
            Some(t) => format!("overridden by {}", t.word()),
            None => or_off(IN_EFFECT.to_string(), p.on),
        };
        let mut r = row(&p.id, &detail(&p.id, p.on), "user", &p.dir, &state, "");
        r.folder = folder(&p.id);
        if own(&p.id) {
            r = r.switchable("copilot:plugin", &p.id, p.on);
        }
        f.rows.push(r);
    }
    for l in &layers {
        for (name, m) in members(&l.doc, "extraKnownMarketplaces") {
            let source = m.get("source").unwrap_or(m);
            let what = ["repo", "url", "path"]
                .iter()
                .find_map(|k| source.get(*k).and_then(Value::as_str))
                .unwrap_or("");
            f.rows.push(row(
                name,
                &format!("marketplace; {}", safe(what)),
                l.scope.word(),
                &l.path,
                IN_EFFECT,
                "",
            ));
        }
    }
}

/// Whether a settings layer's list (`disabledSkills`, `disabledMcpServers`)
/// names it: by the user's file, by a project's.
fn copilot_off(layers: &[Layer], key: &str, name: &str) -> (bool, bool) {
    let by = |user: bool| {
        layers.iter().any(|l| {
            (l.scope == Scope::User) == user && strings(&l.doc, key).into_iter().any(|x| x == name)
        })
    };
    (by(true), by(false))
}

fn copilot_skills(env: &Env, opts: &Opts, f: &mut Found) {
    let layers = copilot_layers(env, opts, &mut f.notes);
    // the first folder that has a skill of a name wins it
    let mut from: Vec<(&str, PathBuf, String, String)> = Vec::new();
    for d in levels(env, opts) {
        for dir in [".github", ".agents", ".claude"] {
            from.push((
                "project",
                d.join(dir).join("skills"),
                String::new(),
                String::new(),
            ));
        }
    }
    let own = [env.copilot.clone(), env.home.join(".agents")];
    for d in own {
        from.push(("user", d.join("skills"), String::new(), String::new()));
    }
    for l in layers.iter().filter(|l| l.scope == Scope::User) {
        for d in strings(&l.doc, "skillDirectories") {
            let dir = match d.strip_prefix('~') {
                Some(rest) => env.home.join(rest.trim_start_matches(['/', '\\'])),
                None => PathBuf::from(d),
            };
            from.push(("user", dir, String::new(), String::new()));
        }
    }
    for p in copilot_enabled(env, &layers, &mut f.notes) {
        from.push((
            "plugin",
            p.dir.join("skills"),
            format!("{}:", plugin_name(&p.id)),
            format!("plugin {}", p.id),
        ));
    }
    let mut top: HashMap<String, &str> = HashMap::new();
    for (scope, dir, prefix, note) in from {
        for s in skills_in(&dir, false) {
            let (user, project) = copilot_off(&layers, "disabledSkills", &s.name);
            let state = match top.get(&s.name) {
                Some(t) => format!("overridden by {t}"),
                None => {
                    top.insert(s.name.clone(), scope);
                    or_off(IN_EFFECT.to_string(), !(user || project))
                }
            };
            let mut r = row(
                &format!("{prefix}{}", s.name),
                &s.desc,
                scope,
                &s.file,
                &state,
                &note,
            );
            // a name is switched off wherever it comes from
            if scope == "user" && !project {
                r = r.switchable("copilot:skill", &s.name, !user);
            }
            f.rows.push(r);
        }
    }
}

fn copilot_hooks(env: &Env, opts: &Opts, f: &mut Found) {
    let layers = copilot_layers(env, opts, &mut f.notes);
    let all_off = layers
        .iter()
        .any(|l| l.doc.get("disableAllHooks").and_then(Value::as_bool) == Some(true));
    if all_off {
        f.header
            .push("disableAllHooks is true in a settings file: Copilot runs no hook.".into());
    }
    let state = if all_off { OFF } else { IN_EFFECT };
    let mut files: Vec<(&str, PathBuf, String)> = Vec::new();
    for d in levels(env, opts) {
        for p in ending(&d.join(".github").join("hooks"), ".json") {
            files.push(("project", p, String::new()));
        }
        let dir = d.join(".claude");
        // Copilot takes the hooks of Claude Code's project settings too
        for (scope, name) in [
            ("local", "settings.local.json"),
            ("project", "settings.json"),
        ] {
            files.push((scope, dir.join(name), String::new()));
        }
    }
    for p in ending(&env.copilot.join("hooks"), ".json") {
        files.push(("user", p, String::new()));
    }
    for p in copilot_enabled(env, &layers, &mut f.notes) {
        let note = format!("plugin {}", p.id);
        for file in [
            p.dir.join("hooks.json"),
            p.dir.join("hooks").join("hooks.json"),
        ] {
            files.push(("plugin", file, note.clone()));
        }
    }
    let mut add = |scope: &str, file: &Path, doc: &Value, note: &str| {
        for h in doc.get("hooks").map(handlers).unwrap_or_default() {
            f.rows
                .push(row(&h.name(), &h.detail(), scope, file, state, note));
        }
    };
    for l in &layers {
        add(l.scope.word(), &l.path, &l.doc, "");
    }
    for (scope, file, note) in files {
        if let Some(doc) = read_json(&file, &mut f.notes) {
            add(scope, &file, &doc, &note);
        }
    }
}

fn copilot_mcp(env: &Env, opts: &Opts, f: &mut Found) {
    let layers = copilot_layers(env, opts, &mut f.notes);
    let mut files = Vec::new();
    for d in levels(env, opts) {
        files.push((Scope::Project, d.join(".mcp.json")));
        files.push((Scope::Project, d.join(".github").join("mcp.json")));
    }
    if !files.is_empty() {
        f.header
            .push("Copilot starts a project's servers only in a folder you have trusted.".into());
    }
    files.push((Scope::User, env.copilot.join("mcp-config.json")));
    let mut top = HashMap::new();
    for (scope, path) in files {
        let Some(doc) = read_json(&path, &mut f.notes) else {
            continue;
        };
        let l = Layer {
            scope,
            path,
            doc,
            live: true,
        };
        for (name, server) in members(&l.doc, "mcpServers") {
            let (user, project) = copilot_off(&layers, "disabledMcpServers", name);
            let state = or_off(layered(&mut top, name, &l), !(user || project));
            let mut r = row(
                name,
                &mcp_detail(name, server),
                scope.word(),
                &l.path,
                &state,
                "",
            );
            if scope == Scope::User && !project {
                r = r.switchable("copilot:mcp", name, !user);
            }
            f.rows.push(r);
        }
    }
}

fn copilot_permissions(env: &Env, opts: &Opts, f: &mut Found) {
    f.header.push(
        "What you allowed for good, by folder. Rules given on Copilot CLI's command line are not kept in a file."
            .into(),
    );
    let file = env.copilot.join("permissions-config.json");
    let doc = read_json(&file, &mut f.notes).unwrap_or(Value::Null);
    let mine: Vec<String> = levels(env, opts)
        .iter()
        .map(|d| path_key(&d.to_string_lossy()))
        .collect();
    for (place, saved) in members(&doc, "locations") {
        if opts.project.is_some() && !mine.contains(&path_key(place)) {
            continue;
        }
        let mut add = |name: &str, detail: &str| {
            f.rows.push(row(
                &scrub(name),
                detail,
                "project",
                &file,
                IN_EFFECT,
                place,
            ));
        };
        for a in saved
            .get("tool_approvals")
            .and_then(Value::as_array)
            .into_iter()
            .flatten()
        {
            let text = |k: &str| a.get(k).and_then(Value::as_str);
            let kind = text("kind").unwrap_or("unknown");
            let commands = strings(a, "commandIdentifiers");
            if !commands.is_empty() {
                commands.iter().for_each(|c| add(c, "allow command"));
                continue;
            }
            let what = match (text("serverName"), text("toolName")) {
                (Some(s), Some(t)) => format!("{s} {t}"),
                (Some(s), None) => format!("{s}, every tool"),
                (None, Some(t)) => t.to_string(),
                _ => text("extensionName")
                    .or(text("operation"))
                    .unwrap_or("all")
                    .to_string(),
            };
            add(&what, &format!("allow {kind}"));
        }
        for d in strings(saved, "allowed_directories") {
            add(d, "allow folder");
        }
    }
}

fn copilot_files(env: &Env, opts: &Opts, f: &mut Found) {
    let end = ".instructions.md";
    for d in levels(env, opts) {
        for name in ["AGENTS.md", "CLAUDE.md", "GEMINI.md"] {
            file_row("project", &d.join(name), IN_EFFECT, f);
        }
        let dir = d.join(".github");
        file_row(
            "project",
            &dir.join("copilot-instructions.md"),
            IN_EFFECT,
            f,
        );
        for p in ending(&dir.join("instructions"), end) {
            file_row("project", &p, IN_EFFECT, f);
        }
    }
    file_row(
        "user",
        &env.copilot.join("copilot-instructions.md"),
        IN_EFFECT,
        f,
    );
    for p in ending(&env.copilot.join("instructions"), end) {
        file_row("user", &p, IN_EFFECT, f);
    }
}

// ---- a plugin's state, for its switch ----------------------------------------------------

// ---- a plugin's details ---------------------------------------------------------------

/// The longest description of one part of a plugin; a skill's can be a page.
const SHORT: usize = 200;

fn short(s: &str) -> String {
    let s = safe(s.trim());
    if s.chars().count() <= SHORT {
        return s;
    }
    format!(
        "{}...",
        s.chars().take(SHORT).collect::<String>().trim_end()
    )
}

/// `rel` of a manifest under the plugin's folder; None for one that leaves it.
fn inside(dir: &Path, rel: &str) -> Option<PathBuf> {
    use std::path::Component::{CurDir, Normal};
    let rel = Path::new(rel);
    rel.components()
        .all(|c| matches!(c, CurDir | Normal(_)))
        .then(|| {
            let parts = rel.components().filter(|c| matches!(c, Normal(_)));
            parts.fold(dir.to_path_buf(), |d, c| d.join(c))
        })
}

/// Where a manifest's `key` says a part is, else the places it is by default.
fn places(dir: &Path, manifest: &Value, key: &str, usual: &[&str]) -> Vec<PathBuf> {
    let named = match manifest.get(key) {
        Some(Value::String(s)) => vec![s.as_str()],
        Some(Value::Array(_)) => strings(manifest, key),
        _ => usual.to_vec(),
    };
    named.into_iter().filter_map(|p| inside(dir, p)).collect()
}

/// The objects of a part: written in the manifest itself, or in the files of
/// [places]; each without the `key` around it, when it has one.
fn objects(
    dir: &Path,
    manifest: &Value,
    key: &str,
    usual: &[&str],
    notes: &mut Vec<String>,
) -> Vec<Value> {
    let mut all: Vec<Value> = match manifest.get(key) {
        Some(v @ Value::Object(_)) => vec![v.clone()],
        Some(Value::Array(a)) => a.iter().filter(|v| v.is_object()).cloned().collect(),
        _ => Vec::new(),
    };
    if all.is_empty() {
        all = places(dir, manifest, key, usual)
            .iter()
            .filter_map(|p| read_json(p, notes))
            .collect();
    }
    all.into_iter()
        .map(|v| match v.get(key) {
            Some(inner @ Value::Object(_)) => inner.clone(),
            _ => v,
        })
        .collect()
}

/// The markdown files that each are one thing (an agent, a command, a rule):
/// its name and description.
fn described(dir: &Path) -> Vec<(String, String)> {
    let mut files = ending(dir, ".md");
    files.extend(
        listed(dir, Path::is_dir)
            .into_iter()
            .map(|d| d.join("agent.md"))
            .filter(|p| p.is_file()),
    );
    files
        .into_iter()
        .map(|p| {
            let (name, desc) = read_text(&p, MAX_TEXT)
                .map(|t| front_matter(&t))
                .unwrap_or((None, None));
            let file = file_name(&p);
            let own = match file.as_str() {
                "agent.md" => p.parent().map(file_name).unwrap_or_default(),
                f => f
                    .trim_end_matches(".md")
                    .trim_end_matches(".agent")
                    .to_string(),
            };
            (name.unwrap_or(own), desc.unwrap_or_default())
        })
        .collect()
}

/// What a plugin of Codex, Antigravity or Copilot is and brings, in the shape
/// of [details](super::details). None of the three has a command that says it,
/// so it is read from the plugin's folder: the manifest, and the parts that
/// AI's docs give a plugin. Nothing in it is run.
///   https://developers.openai.com/plugins/build/plugins
///   https://antigravity.google/docs/build-plugins
///   https://docs.github.com/en/copilot/reference/copilot-cli-reference/cli-plugin-reference
pub fn plugin_details(ai: Ai, name: &str, dir: &Path) -> Value {
    if !dir.is_dir() {
        return out::refused(&format!("{} is not there", dir.display()));
    }
    let manifests: &[&str] = match ai {
        Ai::Codex => &[".codex-plugin/plugin.json"],
        Ai::Antigravity => &[".antigravity-plugin/plugin.json", "plugin.json"],
        _ => &[
            ".plugin/plugin.json",
            "plugin.json",
            ".github/plugin/plugin.json",
            ".claude-plugin/plugin.json",
        ],
    };
    let mut notes = Vec::new();
    let m = manifests
        .iter()
        .find_map(|p| read_json(&dir.join(p), &mut notes))
        .unwrap_or(Value::Null);
    let text = |k: &str| m.get(k).and_then(Value::as_str).unwrap_or("").trim();
    let title = match text("name") {
        "" => plugin_name(name),
        n => n,
    };
    let mut out = vec![safe(format!("{title} {}", text("version")).trim())];
    let by = m.get("author").and_then(|a| a.get("name").or(Some(a)));
    for (label, said) in [
        ("", text("description")),
        ("By ", by.and_then(Value::as_str).unwrap_or("")),
        ("", text("homepage")),
    ] {
        if !said.is_empty() {
            out.push(format!("{label}{}", scrub(said)));
        }
    }

    let mut part = |label: &str, items: Vec<(String, String)>| {
        if items.is_empty() {
            return;
        }
        out.push(String::new());
        out.push(format!("{label} ({})", items.len()));
        for (name, what) in items {
            let name = safe(&name);
            out.push(if what.is_empty() {
                format!("  {name}")
            } else {
                format!("  {name}: {what}")
            });
        }
    };
    let agy = ai == Ai::Antigravity;
    let mut skills = places(dir, &m, "skills", &["skills"]);
    // Antigravity's own folder counts beside those the manifest names
    let own = dir.join("skills");
    if agy && !skills.iter().any(|d| same_file(d, &own)) {
        skills.insert(0, own);
    }
    part(
        "Skills",
        skills
            .iter()
            .flat_map(|d| skills_in(d, agy))
            .map(|s| (s.name, short(&s.desc)))
            .collect(),
    );
    // (the heading, the manifest's key, where it is by default)
    let files: &[(&str, &str, &[&str])] = match ai {
        Ai::Codex => &[],
        Ai::Antigravity => &[("Agents", "", &["agents"]), ("Rules", "", &["rules"])],
        _ => &[
            ("Agents", "agents", &["agents"]),
            ("Commands", "commands", &[]),
        ],
    };
    for (label, key, usual) in files {
        let items = places(dir, &m, key, usual)
            .iter()
            .flat_map(|d| described(d))
            .map(|(n, d)| (n, short(&d)))
            .collect();
        part(label, items);
    }
    let usual: &[&str] = match ai {
        Ai::Codex => &["hooks/hooks.json"],
        Ai::Antigravity => &["hooks.json"],
        _ => &["hooks.json", "hooks/hooks.json"],
    };
    let mut hooks = Vec::new();
    for events in objects(dir, &m, "hooks", usual, &mut notes) {
        // Antigravity's file is an object of named hooks, each with its events
        let sets: Vec<&Value> = match events.as_object() {
            Some(named) if agy => named.values().collect(),
            _ => vec![&events],
        };
        for h in sets.into_iter().flat_map(handlers) {
            hooks.push((h.name(), h.detail()));
        }
    }
    part("Hooks", hooks);
    let usual: &[&str] = match ai {
        Ai::Codex => &[".mcp.json", "mcp.json"],
        Ai::Antigravity => &["mcp_config.json", "mcp.json"],
        _ => &[".mcp.json", ".github/mcp.json", "mcp.json"],
    };
    let mut servers = |key: &str, usual: &[&str]| -> Vec<(String, String)> {
        objects(dir, &m, key, usual, &mut notes)
            .iter()
            .flat_map(|o| o.as_object().into_iter().flatten())
            .filter(|(_, s)| s.is_object())
            .map(|(n, s)| (n.clone(), mcp_detail(n, s)))
            .collect()
    };
    let mcp = servers("mcpServers", usual);
    let (lsp, apps) = match ai {
        Ai::Codex => (Vec::new(), servers("apps", &[".app.json"])),
        Ai::Antigravity => (Vec::new(), Vec::new()),
        _ => (
            servers("lspServers", &["lsp.json", ".github/lsp.json"]),
            Vec::new(),
        ),
    };
    part("MCP servers", mcp);
    part("Language servers", lsp);
    // an app is an account's connection: only its name says anything
    part(
        "Apps",
        apps.into_iter().map(|(n, _)| (n, String::new())).collect(),
    );
    if !notes.is_empty() {
        out.push(String::new());
        out.append(&mut notes);
    }
    json!({"outcome": "details", "name": name, "text": out.join("\n")})
}

/// Whether a plugin of the user's is on; None when it is not installed.
pub fn plugin_on(env: &Env, ai: Ai, id: &str) -> Option<bool> {
    let notes = &mut Vec::new();
    let opts = Opts {
        ai,
        section: String::new(),
        project: None,
        managed: PathBuf::new(),
    };
    if ai == Ai::Antigravity {
        let list = agy_plugin_list(env, &opts, notes);
        return list.iter().find(|p| p.name == id).map(|p| p.on);
    }
    let was = copilot_installed(env, notes)
        .iter()
        .find(|p| p.id == id)?
        .on;
    let said = copilot_layers(env, &opts, notes)
        .iter()
        .find_map(|l| l.doc.get("enabledPlugins")?.get(id)?.as_bool());
    Some(said.unwrap_or(was))
}

// ---- the projects the other AIs know -------------------------------------------------------

/// A `file:///C:/a%20b` uri as a path.
fn uri_path(uri: &str) -> Option<String> {
    let rest = uri.strip_prefix("file:///")?.as_bytes();
    let mut out = Vec::new();
    let mut i = 0;
    while i < rest.len() {
        let hex = (rest[i] == b'%')
            .then(|| rest.get(i + 1..i + 3))
            .flatten()
            .and_then(|h| u8::from_str_radix(std::str::from_utf8(h).ok()?, 16).ok());
        out.push(hex.unwrap_or(rest[i]));
        i += if hex.is_some() { 3 } else { 1 };
    }
    Some(String::from_utf8(out).ok()?.replace('/', "\\"))
}

/// The folders Codex, Antigravity and Copilot have a record of, for the
/// page's Project list: a PC with no Claude Code chats has projects too.
pub(super) fn project_folders(env: &Env) -> Vec<String> {
    fn uris(v: &Value, out: &mut Vec<String>) {
        match v {
            Value::Object(m) => {
                if let Some(p) = m
                    .get("folderUri")
                    .and_then(Value::as_str)
                    .and_then(uri_path)
                {
                    out.push(p);
                }
                m.values().for_each(|x| uris(x, out));
            }
            Value::Array(a) => a.iter().for_each(|x| uris(x, out)),
            _ => {}
        }
    }
    let mut notes = Vec::new();
    let mut out = Vec::new();
    for file in ending(&env.gemini.join("config").join("projects"), ".json") {
        if let Some(doc) = read_json(&file, &mut notes) {
            uris(&doc, &mut out);
        }
    }
    let saved = read_json(&env.copilot.join("permissions-config.json"), &mut notes);
    let config = read_toml(&env.codex.join("config.toml"), &mut notes);
    for (doc, key) in [(&saved, "locations"), (&config, "projects")] {
        if let Some(d) = doc {
            out.extend(members(d, key).map(|(k, _)| k.clone()));
        }
    }
    out
}

#[cfg(test)]
mod tests;
