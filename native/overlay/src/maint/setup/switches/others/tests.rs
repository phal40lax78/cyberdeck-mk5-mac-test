use std::cell::RefCell;

use super::*;
use crate::maint::out::Collect;
use crate::maint::scratch;

fn pc(name: &str) -> Env {
    let d = scratch("switches-others", name);
    Env::under(&d.join("home"), &d.join("root"))
}

fn put(path: &Path, text: &str) {
    fs::create_dir_all(path.parent().unwrap()).unwrap();
    fs::write(path, text).unwrap();
}

fn read(path: &Path) -> String {
    fs::read_to_string(path).unwrap()
}

/// A program that does what it is told to a file, or nothing, and ends well.
#[derive(Default)]
struct Cli {
    writes: Option<(PathBuf, &'static str)>,
    calls: RefCell<Vec<String>>,
    missing: bool,
}

impl Runner for Cli {
    fn find(&self, p: &str) -> Option<PathBuf> {
        (!self.missing).then(|| PathBuf::from(p))
    }
    fn run(&self, c: &Cmd) -> io::Result<Ran> {
        self.calls.borrow_mut().push(c.args.join(" "));
        if let Some((path, text)) = &self.writes {
            put(path, text);
        }
        Ok(Ran {
            code: Some(0),
            ..Ran::default()
        })
    }
}

fn once(env: &Env, runner: &dyn Runner, want: &Want, mode: Mode, n: u32) -> Value {
    let stamp = Stamp {
        made: format!("2026-12-30T10:15:{n:02}Z"),
        unix: 1_798_000_000 + i64::from(n),
        machine: "PC".into(),
    };
    let mut c = Collect::default();
    switch(env, runner, &stamp, want, mode, &mut c);
    c.outcome().unwrap().clone()
}

/// The plan, then its run; the last outcome, the plan when it is a refusal.
fn go(env: &Env, runner: &dyn Runner, kind: &str, name: &str, on: bool) -> Value {
    thread_local!(static N: std::cell::Cell<u32> = const { std::cell::Cell::new(0) });
    let n = N.with(|c| {
        c.set(c.get() + 1);
        c.get()
    });
    let want = Want { kind, name, on };
    let plan = once(env, runner, &want, Mode::Plan, n);
    let Some(id) = plan["planId"].as_str() else {
        return plan;
    };
    assert_eq!(plan["say"], SAY);
    once(env, runner, &want, Mode::Run(id), n)
}

fn ok(env: &Env, kind: &str, name: &str, on: bool) -> Value {
    let done = go(env, &Cli::default(), kind, name, on);
    assert_eq!(done["outcome"], "switched", "{kind} {name}: {done}");
    done
}

fn refused(v: &Value, word: &str) {
    assert_eq!(v["outcome"], "refused", "{v}");
    assert!(v["error"].as_str().unwrap().contains(word), "{v}");
}

#[test]
fn codex_edits_one_word_of_its_config_and_keeps_every_other_byte() {
    let env = pc("codex");
    let path = env.codex.join("config.toml");
    let text = "\u{feff}# mine\r\nmodel = \"x\"   # keep\r\n\r\n[plugins.\"a@m\"]\r\nenabled = true # why\r\n\r\n\
                [mcp_servers.s]\r\ncommand = 'c:\\s.exe'\r\n\r\n[mcp_servers.s.env]\r\nK = \"v\"\r\n";
    put(&path, text);
    let done = ok(&env, "codex:plugin", "a@m", false);
    assert_eq!(
        read(&path),
        text.replace("enabled = true # why", "enabled = false # why")
    );
    // the file as it was is in the backup folder
    let copy = Path::new(done["backup"].as_str().unwrap()).join("files/home/.codex/config.toml");
    assert_eq!(read(&copy), text);
    ok(&env, "codex:plugin", "a@m", true);
    assert_eq!(read(&path), text);
    // so already
    assert_eq!(ok(&env, "codex:plugin", "a@m", true)["changed"], false);
    // a server with no `enabled` gets one
    ok(&env, "codex:mcp", "s", false);
    assert_eq!(
        read(&path),
        text.replace("s.exe'\r\n", "s.exe'\r\nenabled = false\r\n")
    );
    let cli = Cli::default();
    refused(&go(&env, &cli, "codex:mcp", "gone", false), "not in");
    refused(
        &go(&env, &cli, "codex:plugin", "chatq-ask@chatq-local", false),
        "Chat Manager's own",
    );
    refused(&go(&env, &cli, "codex:hook", "x", false), "not something");
}

#[test]
fn a_codex_plugin_of_the_catalog_gets_an_entry_when_it_is_switched() {
    let env = pc("codex-account");
    let path = env.codex.join("config.toml");
    let vis = env.codex.join("plugins/cache/far/vis");
    put(&vis.join("1.1/.codex-plugin/plugin.json"), "{}");
    put(&vis.join(".codex-remote-plugin-install.json"), "{}");
    let id = "vis@far";
    for text in [
        "",
        "# mine\r\nmodel = \"x\"\r\n\r\n[plugins.\"a@m\"]\r\nenabled = true\r\n",
    ] {
        put(&path, text);
        // on with no entry: nothing to do
        assert_eq!(ok(&env, "codex:plugin", id, true)["changed"], false);
        ok(&env, "codex:plugin", id, false);
        let now = read(&path);
        assert!(now.starts_with(text), "{now}");
        let entry = "[plugins.\"vis@far\"]\nenabled = false\n";
        assert!(now.replace("\r\n", "\n").ends_with(entry), "{now}");
        ok(&env, "codex:plugin", id, true);
        assert_eq!(
            read(&path),
            now.replace("enabled = false", "enabled = true")
        );
    }
    // no config.toml yet
    fs::remove_file(&path).unwrap();
    ok(&env, "codex:plugin", id, false);
    assert!(read(&path).contains("enabled = false"));
    // a plugin that is neither named nor the account's
    let cli = Cli::default();
    refused(&go(&env, &cli, "codex:plugin", "gone@far", false), "not in");
}

#[test]
fn a_codex_skill_goes_off_by_its_path_and_on_again() {
    let env = pc("codex-skill");
    let config = env.codex.join("config.toml");
    let file = env.home.join(".agents/skills/one/SKILL.md");
    put(&file, "---\nname: One\n---\n");
    let name = view_name(&env, &file);
    let off = |env: &Env| {
        let v = view::toml_value(&read(&config)).unwrap();
        let list = view::codex_skill_config(&v);
        (
            !view::codex_skill_on(&list, Path::new(&name), "One"),
            list.len(),
            env.codex.is_dir(),
        )
    };
    // no config.toml yet: one is made
    let done = ok(&env, "codex:skill", &name, false);
    assert!(done["backup"].is_string());
    assert_eq!(off(&env), (true, 1, true));
    ok(&env, "codex:skill", &name, true);
    assert_eq!(off(&env), (false, 1, true), "the same entry, turned");
    // a later entry by name wins, so one of its own goes after it
    let text =
        "model = \"x\"\n\n[[skills.config]]\nname = \"One\"\nenabled = false\n\n[tui]\na = 1\n";
    put(&config, text);
    ok(&env, "codex:skill", &name, true);
    assert_eq!(off(&env), (false, 2, true));
    assert!(read(&config).contains("[tui]\na = 1\n"));
    // written on one line
    put(
        &config,
        "skills.config = [{ name = \"other\", enabled = false }]\n",
    );
    ok(&env, "codex:skill", &name, false);
    assert_eq!(off(&env), (true, 2, true));
    // a file that is not one of the user's skills
    let other = env.home.join("x").join("SKILL.md");
    put(&other, "x");
    let v = go(
        &env,
        &Cli::default(),
        "codex:skill",
        &other.to_string_lossy(),
        false,
    );
    refused(&v, "not a skill");
}

/// The name the view gives the skill's switch: its SKILL.md's path as the
/// folder listing spells it.
fn view_name(env: &Env, file: &Path) -> String {
    assert!(view::codex_skill_name(env, file).is_some());
    file.to_string_lossy().into_owned()
}

#[test]
fn antigravity_switches_a_skill_a_hook_and_a_server_in_its_own_files() {
    let env = pc("agy");
    let dir = env.gemini.join("config");
    // skills.json is made when there is none
    ok(&env, "antigravity:skill", "a", false);
    let skills = dir.join("skills.json");
    let v: Value = serde_json::from_str(&read(&skills)).unwrap();
    assert_eq!(v, json!({"exclude": ["a"]}));
    put(
        &skills,
        "{\n  // mine\n  \"exclude\": [\"b\", \"a\", \"a\"]\n}\n",
    );
    ok(&env, "antigravity:skill", "a", true);
    assert_eq!(read(&skills), "{\n  // mine\n  \"exclude\": [\"b\"]\n}\n");

    let hooks = dir.join("hooks.json");
    put(&hooks, "{\n  \"h\": {\n    \"Stop\": []\n  }\n}\n");
    ok(&env, "antigravity:hook", "h", false);
    assert_eq!(
        read(&hooks),
        "{\n  \"h\": {\n    \"Stop\": [],\n    \"enabled\": false\n  }\n}\n"
    );
    ok(&env, "antigravity:hook", "h", true);
    assert!(read(&hooks).contains("\"enabled\": true"));
    let cli = Cli::default();
    refused(&go(&env, &cli, "antigravity:hook", "gone", false), "not in");

    let mcp = dir.join("mcp_config.json");
    put(&mcp, r#"{"mcpServers": {"s": {"command": "x"}}}"#);
    ok(&env, "antigravity:mcp", "s", false);
    let v: Value = serde_json::from_str(&read(&mcp)).unwrap();
    assert_eq!(v["mcpServers"]["s"]["disabled"], true);
    ok(&env, "antigravity:mcp", "s", true);
    let v: Value = serde_json::from_str(&read(&mcp)).unwrap();
    assert_eq!(v["mcpServers"]["s"]["disabled"], false);
}

#[test]
fn copilot_lists_what_is_off_in_its_settings() {
    let env = pc("copilot");
    let path = env.copilot.join("settings.json");
    put(&path, "{\"model\": \"x\"}");
    ok(&env, "copilot:skill", "s", false);
    ok(&env, "copilot:mcp", "m", false);
    let v: Value = serde_json::from_str(&read(&path)).unwrap();
    assert_eq!(
        v,
        json!({"model": "x", "disabledSkills": ["s"], "disabledMcpServers": ["m"]})
    );
    ok(&env, "copilot:skill", "s", true);
    let v: Value = serde_json::from_str(&read(&path)).unwrap();
    assert_eq!(v["disabledSkills"], json!([]));
    // not JSON, or not a list: refused, and the file stays
    let cli = Cli::default();
    for (text, word) in [
        ("{", "not valid JSON"),
        ("{\"disabledSkills\": 1}", "not a list"),
    ] {
        put(&path, text);
        refused(&go(&env, &cli, "copilot:skill", "s", false), word);
        assert_eq!(read(&path), text);
    }
}

#[test]
fn a_plugin_is_switched_by_its_ais_own_program_and_looked_at_after() {
    let env = pc("plugin");
    let config = env.copilot.join("config.json");
    let on = r#"{"installedPlugins": [{"name": "a", "marketplace": "m", "enabled": true}]}"#;
    let off = r#"{"installedPlugins": [{"name": "a", "marketplace": "m", "enabled": false}]}"#;
    put(&config, on);
    let cli = Cli {
        writes: Some((config.clone(), off)),
        ..Cli::default()
    };
    let done = go(&env, &cli, "copilot:plugin", "a@m", false);
    assert_eq!(
        (&done["outcome"], &done["changed"]),
        (&json!("switched"), &json!(true))
    );
    assert_eq!(cli.calls.borrow()[..], ["plugin disable a@m"]);
    // it ended well and did nothing: that is said
    put(&config, on);
    let idle = Cli::default();
    refused(&go(&env, &idle, "copilot:plugin", "a@m", false), "on still");
    let none = Cli {
        missing: true,
        ..Cli::default()
    };
    refused(
        &go(&env, &none, "copilot:plugin", "a@m", false),
        "Copilot CLI was not found",
    );
    refused(
        &go(&env, &idle, "copilot:plugin", "b@m", false),
        "not an installed plugin",
    );

    let config = env.gemini.join("config");
    put(&config.join("plugins/t/plugin.json"), "{}");
    let cli = Cli {
        writes: Some((
            config.join("config.json"),
            r#"{"plugins": {"t": {"enabled": false}}}"#,
        )),
        ..Cli::default()
    };
    let done = go(&env, &cli, "antigravity:plugin", "t", false);
    assert_eq!(done["outcome"], "switched", "{done}");
    assert_eq!(cli.calls.borrow()[..], ["plugin disable t"]);
}

#[test]
fn a_file_changed_since_the_plan_is_not_written() {
    let env = pc("changed");
    let path = env.copilot.join("settings.json");
    put(&path, "{}");
    let cli = Cli::default();
    let want = Want {
        kind: "copilot:mcp",
        name: "m",
        on: false,
    };
    let plan = once(&env, &cli, &want, Mode::Plan, 1);
    put(&path, "{\"model\": \"x\"}");
    let id = plan["planId"].as_str().unwrap();
    let done = once(&env, &cli, &want, Mode::Run(id), 1);
    assert_eq!(done["outcome"], "changed");
    assert_eq!(read(&path), "{\"model\": \"x\"}");
}
