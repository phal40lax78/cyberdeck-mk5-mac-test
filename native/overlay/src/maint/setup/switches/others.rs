// The switches of Codex, Antigravity and Copilot (docs/maintenance-spec.md
// 12.7), a child of switches.rs: the same plan first, the same `planId`, the
// same backup before an edit. A kind here names its AI, `codex:mcp`. Each one
// is an off switch that AI's own docs name, and nothing is kept in a file of
// ours: the entry stays where it is, marked off.
//
//   codex:plugin       config.toml, `plugins."<id>".enabled`
//   codex:mcp          config.toml, `mcp_servers.<name>.enabled`
//   codex:skill        config.toml, a `[[skills.config]]` with the SKILL.md's
//                      path and `enabled`; the last entry that names it wins
//   antigravity:plugin `agy plugin enable|disable <name>`
//   antigravity:skill  config/skills.json, `exclude`
//   antigravity:hook   config/hooks.json, the named hook's `enabled`
//   antigravity:mcp    config/mcp_config.json, the server's `disabled`
//   copilot:plugin     `copilot plugin enable|disable <id>`
//   copilot:skill      settings.json, `disabledSkills`
//   copilot:mcp        settings.json, `disabledMcpServers`
//
// Not switched, as no document names a switch for one of them alone: a hook of
// Codex (its /hooks does it, in state of its own) and of Copilot.
// Deferred: DEFERRED.md "AI setup: what the other AIs cannot do there"

use toml_edit::{ArrayOfTables, DocumentMut, InlineTable, Item, Table};

use super::*;
use crate::maint::setup::ai::Ai;
use crate::maint::setup::view::others as view;

/// When a switch of these reaches chats: each reads its setup as it starts.
pub const SAY: &str = "New chats have it; restart chats open now.";

const KINDS: [(&str, Ai); 10] = [
    ("codex:plugin", Ai::Codex),
    ("codex:mcp", Ai::Codex),
    ("codex:skill", Ai::Codex),
    ("antigravity:plugin", Ai::Antigravity),
    ("antigravity:skill", Ai::Antigravity),
    ("antigravity:hook", Ai::Antigravity),
    ("antigravity:mcp", Ai::Antigravity),
    ("copilot:plugin", Ai::Copilot),
    ("copilot:skill", Ai::Copilot),
    ("copilot:mcp", Ai::Copilot),
];

/// Whether `kind` is one of these.
pub fn is(kind: &str) -> bool {
    kind.contains(':')
}

pub(super) fn plan_of(
    env: &Env,
    runner: &dyn Runner,
    stamp: &Stamp,
    want: &Want,
) -> Result<Planned, String> {
    let (kind, ai) = KINDS
        .into_iter()
        .find(|(k, _)| *k == want.kind)
        .ok_or_else(|| format!("\"{}\" is not something to switch.", want.kind))?;
    let name = want.name;
    if name.is_empty() || name.starts_with('-') {
        return Err("that is not a name".into());
    }
    let p = Plan {
        env,
        stamp,
        kind,
        name,
        on: want.on,
    };
    let gemini = env.gemini.join("config");
    match kind {
        "codex:plugin" => p.codex("plugins"),
        "codex:mcp" => p.codex("mcp_servers"),
        "codex:skill" => p.codex_skill(),
        "antigravity:plugin" | "copilot:plugin" => p.plugin(ai, runner),
        "antigravity:skill" => p.listed(gemini.join("skills.json"), "exclude"),
        "antigravity:hook" => p.member(gemini.join("hooks.json"), &[], "enabled", true),
        "antigravity:mcp" => p.member(
            gemini.join("mcp_config.json"),
            &["mcpServers"],
            "disabled",
            false,
        ),
        "copilot:skill" => p.listed(env.copilot.join("settings.json"), "disabledSkills"),
        _ => p.listed(env.copilot.join("settings.json"), "disabledMcpServers"),
    }
}

/// A settings file as it is: its text (None when it is not there).
fn text_of(path: &Path) -> Result<Option<String>, String> {
    match fs::read(path) {
        Ok(b) => String::from_utf8(b)
            .map(Some)
            .map_err(|_| format!("{} is not text, so it is not edited.", path.display())),
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(None),
        Err(e) => Err(format!("{} could not be read: {e}", path.display())),
    }
}

fn unsafe_edit(path: &Path) -> String {
    format!(
        "The edit could not be made safely, so {} was not changed.",
        path.display()
    )
}

struct Plan<'a> {
    env: &'a Env,
    stamp: &'a Stamp,
    kind: &'static str,
    name: &'a str,
    on: bool,
}

impl Plan<'_> {
    fn planned(&self, label: &str, act: Act, rows: Vec<Value>, now: Value) -> Planned {
        Planned {
            kind: self.kind,
            name: self.name.to_string(),
            label: label.to_string(),
            on: self.on,
            act,
            rows,
            now,
        }
    }

    fn nothing(&self, label: &str, now: Value) -> Planned {
        let word = state_word(self.on);
        self.planned(
            label,
            Act::Nothing(format!("{label} is {word} already.")),
            vec![json!({"action": "nothing to do", "what": format!("it is {word} already")})],
            now,
        )
    }

    /// The edit of one settings file, its copy first.
    fn edit(&self, label: &str, path: PathBuf, old: Option<String>, new: String) -> Planned {
        let backup = self.env.backups_dir().join(format!(
            "settings-{}",
            backups::stamp_name(&self.stamp.made)
        ));
        let target = path.to_string_lossy().into_owned();
        let mut rows = Vec::new();
        if old.is_some() {
            rows.push(json!({"action": "copy", "target": target, "to": backup.to_string_lossy()}));
        }
        rows.push(json!({"action": "edit", "target": target,
                         "what": format!("switches {label} {}", state_word(self.on))}));
        let now = json!({"file": State::of(&path).map(|s| s.json())});
        self.planned(label, Act::Edit(Put { path, old, new }), rows, now)
    }

    // ---- a program does it -------------------------------------------------

    fn plugin(&self, ai: Ai, runner: &dyn Runner) -> Result<Planned, String> {
        let name = self.name;
        if own_plugin(name) {
            return Err(format!(
                "{name} is Chat Manager's own: it is not switched here."
            ));
        }
        let was = view::plugin_on(self.env, ai, name)
            .ok_or_else(|| format!("{name} is not an installed plugin of the user's"))?;
        let now = json!({"enabled": was});
        if was == self.on {
            return Ok(self.nothing(name, now));
        }
        // agy's installer does not put it on PATH
        let program = match ai {
            Ai::Antigravity => self
                .env
                .home
                .join(".gemini")
                .join("bin")
                .join("agy.exe")
                .to_string_lossy()
                .into_owned(),
            _ => "copilot".to_string(),
        };
        if runner.find(&program).is_none() {
            return Err(format!(
                "{} CLI was not found, and it is what switches a plugin.",
                ai.label()
            ));
        }
        let verb = if self.on { "enable" } else { "disable" };
        let cmd = Cmd::new(&program, &["plugin", verb, name]).timeout(Duration::from_secs(60));
        let rows = vec![row_run(&cmd)];
        Ok(self.planned(name, Act::Run(ai, cmd), rows, now))
    }

    // ---- JSON files ----------------------------------------------------------

    /// The file's text and value; one that is not there, or is empty, is `{}`.
    fn json(&self, path: &Path) -> Result<(Option<String>, String, Value), String> {
        let old = text_of(path)?;
        let text = match &old {
            Some(t) if !t.trim_start_matches('\u{feff}').trim().is_empty() => t.clone(),
            _ => "{}".to_string(),
        };
        let v = jsonc::parse_value(&text)
            .filter(Value::is_object)
            .ok_or_else(|| {
                format!(
                    "{} is not valid JSON, so it is not edited. Repair it, then try again.",
                    path.display()
                )
            })?;
        Ok((old, text, v))
    }

    /// `text` with `op` made on it, and `v` with it; [edited], comments allowed.
    fn step(path: &Path, text: &mut String, v: &mut Value, op: &Op) -> Result<(), String> {
        let new = edit_text(text, op).ok_or_else(|| unsafe_edit(path))?;
        apply_value(v, op).ok_or_else(|| unsafe_edit(path))?;
        if jsonc::parse_value(&new).as_ref() != Some(v) {
            return Err(unsafe_edit(path));
        }
        *text = new;
        Ok(())
    }

    /// A list of the names that are off: on is out of it, off is in it.
    fn listed(&self, path: PathBuf, list: &str) -> Result<Planned, String> {
        let (old, mut text, mut v) = self.json(&path)?;
        if v.get(list).is_some_and(|l| !l.is_array()) {
            return Err(format!(
                "{}'s {list} is not a list, so it is not edited.",
                path.display()
            ));
        }
        let place = |v: &Value| {
            v.get(list)
                .and_then(Value::as_array)
                .and_then(|a| a.iter().position(|x| x.as_str() == Some(self.name)))
        };
        if place(&v).is_none() == self.on {
            let now = json!({"file": State::of(&path).map(|s| s.json())});
            return Ok(self.nothing(self.name, now));
        }
        if self.on {
            while let Some(i) = place(&v) {
                let op = Op::Remove(vec![key(list), Seg::Idx(i)]);
                Self::step(&path, &mut text, &mut v, &op)?;
            }
        } else {
            let op = match v.get(list) {
                None => Op::Insert {
                    into: vec![],
                    key: Some(list.to_string()),
                    value: json!([self.name]),
                },
                Some(_) => Op::Insert {
                    into: vec![key(list)],
                    key: None,
                    value: json!(self.name),
                },
            };
            Self::step(&path, &mut text, &mut v, &op)?;
        }
        Ok(self.edit(self.name, path, old, text))
    }

    /// A flag of the entry `name` under `into`: `flag` is `on_is` when the
    /// entry is on, and so it is when the entry has none.
    fn member(
        &self,
        path: PathBuf,
        into: &[&str],
        flag: &str,
        on_is: bool,
    ) -> Result<Planned, String> {
        let (old, mut text, mut v) = self.json(&path)?;
        let mut trail: Vec<Seg> = into.iter().map(|k| key(k)).collect();
        trail.push(key(self.name));
        let entry = value_at_mut(&mut v, &trail)
            .filter(|e| e.is_object())
            .ok_or_else(|| format!("{} is not in {} any more.", self.name, path.display()))?;
        let has = entry.get(flag).cloned();
        let was = has.as_ref().and_then(Value::as_bool).unwrap_or(on_is) == on_is;
        if was == self.on {
            let now = json!({"file": State::of(&path).map(|s| s.json())});
            return Ok(self.nothing(self.name, now));
        }
        let to = json!(self.on == on_is);
        let op = if has.is_some() {
            trail.push(key(flag));
            Op::Set(trail, to)
        } else {
            Op::Insert {
                into: trail,
                key: Some(flag.to_string()),
                value: to,
            }
        };
        Self::step(&path, &mut text, &mut v, &op)?;
        Ok(self.edit(self.name, path, old, text))
    }

    // ---- Codex's config.toml -------------------------------------------------

    fn toml(&self) -> Result<(PathBuf, Option<String>, Value), String> {
        let path = self.env.codex.join("config.toml");
        let old = text_of(&path)?;
        let v = view::toml_value(old.as_deref().unwrap_or("")).ok_or_else(|| {
            format!(
                "{} is not valid TOML, so it is not edited. Repair it, then try again.",
                path.display()
            )
        })?;
        Ok((path, old, v))
    }

    /// `<table>.<name>.enabled`. A plugin of Codex's online catalog runs
    /// with no entry, so it gets one.
    fn codex(&self, table: &str) -> Result<Planned, String> {
        if table == "plugins" && own_plugin(self.name) {
            return Err(format!(
                "{} is Chat Manager's own: it is not switched here.",
                self.name
            ));
        }
        let (path, old, mut v) = self.toml()?;
        if table == "plugins"
            && v.get(table).and_then(|t| t.get(self.name)).is_none()
            && view::codex_catalog_plugins(self.env).contains(&self.name.to_string())
        {
            let on = view::codex_plugin_default(&v);
            if !v[table].is_object() {
                v[table] = json!({});
            }
            v[table][self.name] = json!({"enabled": on});
        }
        let entry = v
            .get_mut(table)
            .and_then(|t| t.get_mut(self.name))
            .filter(|e| e.is_object())
            .ok_or_else(|| format!("{} is not in {} any more.", self.name, path.display()))?;
        if (entry.get("enabled").and_then(Value::as_bool) != Some(false)) == self.on {
            let now = json!({"file": State::of(&path).map(|s| s.json())});
            return Ok(self.nothing(self.name, now));
        }
        entry["enabled"] = json!(self.on);
        let new = toml_edited(old.as_deref().unwrap_or(""), &v, |doc| {
            let mut none = Table::new();
            none.set_implicit(true);
            let entry = doc
                .entry(table)
                .or_insert(Item::Table(none))
                .as_table_like_mut()?
                .entry(self.name)
                .or_insert(Item::Table(Table::new()))
                .as_table_like_mut()?;
            set_enabled(entry, self.on);
            Some(())
        })
        .ok_or_else(|| unsafe_edit(&path))?;
        Ok(self.edit(self.name, path, old, new))
    }

    /// `skills.config`: the last entry that names the skill is the one that
    /// counts, so it is changed when it names this file, and else one is added.
    fn codex_skill(&self) -> Result<Planned, String> {
        let file = Path::new(self.name);
        let label = view::codex_skill_name(self.env, file)
            .ok_or_else(|| format!("{} is not a skill of the user's.", self.name))?;
        let (path, old, mut v) = self.toml()?;
        let config = view::codex_skill_config(&v);
        if view::codex_skill_on(&config, file, &label) == self.on {
            let now = json!({"file": State::of(&path).map(|s| s.json())});
            return Ok(self.nothing(&label, now));
        }
        let at = view::codex_skill_at(&config, file, &label)
            .filter(|i| config[*i].get("path").is_some());
        // what the file must read as after it
        if !v["skills"].is_object() {
            v["skills"] = json!({});
        }
        if !v["skills"]["config"].is_array() {
            v["skills"]["config"] = json!([]);
        }
        match at {
            Some(i) => v["skills"]["config"][i]["enabled"] = json!(self.on),
            None => {
                if let Some(a) = v["skills"]["config"].as_array_mut() {
                    a.push(json!({"path": self.name, "enabled": self.on}));
                }
            }
        }
        let new = toml_edited(old.as_deref().unwrap_or(""), &v, |doc| {
            let mut none = Table::new();
            none.set_implicit(true);
            let skills = doc
                .entry("skills")
                .or_insert(Item::Table(none))
                .as_table_like_mut()?;
            let config = skills
                .entry("config")
                .or_insert(Item::ArrayOfTables(ArrayOfTables::new()));
            match (config, at) {
                (Item::ArrayOfTables(a), Some(i)) => set_enabled(a.get_mut(i)?, self.on),
                (Item::ArrayOfTables(a), None) => {
                    let mut t = Table::new();
                    t.insert("path", toml_edit::value(self.name));
                    t.insert("enabled", toml_edit::value(self.on));
                    a.push(t);
                }
                (Item::Value(toml_edit::Value::Array(a)), Some(i)) => {
                    set_enabled(a.get_mut(i)?.as_inline_table_mut()?, self.on);
                }
                (Item::Value(toml_edit::Value::Array(a)), None) => {
                    let mut t = InlineTable::new();
                    t.insert("path", self.name.into());
                    t.insert("enabled", self.on.into());
                    a.push(t);
                }
                _ => return None,
            }
            Some(())
        })
        .ok_or_else(|| unsafe_edit(&path))?;
        Ok(self.edit(&label, path, old, new))
    }
}

/// `enabled` put in a table, or changed there with the space and the comment
/// around it kept.
fn set_enabled(t: &mut dyn toml_edit::TableLike, on: bool) {
    match t.get_mut("enabled").and_then(Item::as_value_mut) {
        Some(v) => {
            let around = v.decor().clone();
            *v = on.into();
            *v.decor_mut() = around;
        }
        None => {
            t.insert("enabled", toml_edit::value(on));
        }
    }
}

/// TOML text with a change made on it, its BOM and line ends kept; None unless
/// the result reads as `expect`.
fn toml_edited(
    text: &str,
    expect: &Value,
    change: impl FnOnce(&mut DocumentMut) -> Option<()>,
) -> Option<String> {
    let (bom, body) = match text.strip_prefix('\u{feff}') {
        Some(t) => ("\u{feff}", t),
        None => ("", text),
    };
    let mut doc: DocumentMut = body.parse().ok()?;
    change(&mut doc)?;
    let mut new = doc.to_string();
    if body.contains("\r\n") {
        new = new.replace("\r\n", "\n").replace('\n', "\r\n");
    }
    (view::toml_value(&new)? == *expect).then(|| format!("{bom}{new}"))
}

// ---- the run -------------------------------------------------------------------

/// `<program> plugin enable|disable`, then a look at whether it did.
pub(super) fn run_cmd(env: &Env, runner: &dyn Runner, p: &Planned, ai: Ai, cmd: &Cmd) -> Value {
    let why = match runner.run(cmd) {
        Ok(r) if r.ok() => match view::plugin_on(env, ai, &p.name) {
            Some(now) if now != p.on => format!(
                "{} CLI ended without an error, and the plugin is {} still",
                ai.label(),
                state_word(now)
            ),
            _ => return switched(p, true, SAY),
        },
        Ok(r) => said_of(&r),
        Err(e) => format!("{} CLI could not be run: {e}", ai.label()),
    };
    not_switched(p, &why)
}

/// One settings file written, copied into a backup folder first.
pub(super) fn run_edit(env: &Env, stamp: &Stamp, p: &Planned, put: &Put) -> Value {
    if link_in_way(&env.home, &put.path) {
        let why = format!(
            "{} is a link, or in one; it is not written through",
            put.path.display()
        );
        return not_switched(p, &why);
    }
    let made = Backup::begin_kind(
        env,
        stamp,
        "settings",
        &format!("switch {} {}", p.kind, p.label),
    )
    .and_then(|b| match put.old {
        Some(_) => b.keep(&put.path).map(|c| (b, Some(c))),
        None => Ok((b, None)),
    });
    let (mut b, copy) = match made {
        Ok(b) => b,
        Err(e) => {
            return out::refused(&format!(
                "The backup folder could not be made, so nothing was switched: {e}"
            ));
        }
    };
    if let Err(e) = write_settings(put) {
        let why = format!("{} could not be written ({e})", put.path.display());
        return not_switched(p, &why);
    }
    let was = if copy.is_some() {
        Was::Replace
    } else {
        Was::New
    };
    b.record(&put.path, was, copy);
    let mut v = switched(p, true, SAY);
    v["backup"] = json!(b.dir.to_string_lossy());
    if let Err(e) = b.write() {
        v["note"] = json!(format!("backup.json could not be written: {e}"));
    }
    v
}

#[cfg(test)]
mod tests;
