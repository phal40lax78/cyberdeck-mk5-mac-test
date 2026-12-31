use std::fs;

use super::*;
use crate::maint::out::Collect;
use crate::maint::run::Fake;
use crate::maint::scratch;

struct Fx {
    env: Env,
    project: PathBuf,
}

/// A PC with the three AIs' folders, and a project that is a repository.
fn fx(name: &str) -> Fx {
    let d = scratch("view-others", name);
    let f = Fx {
        env: Env::under(&d.join("home"), &d.join("root")),
        project: d.join("proj"),
    };
    for dir in [&f.env.codex, &f.env.gemini, &f.env.copilot] {
        fs::create_dir_all(dir).unwrap();
    }
    fs::create_dir_all(f.project.join(".git")).unwrap();
    f
}

fn put(path: &Path, text: &str) {
    fs::create_dir_all(path.parent().unwrap()).unwrap();
    fs::write(path, text).unwrap();
}

impl Fx {
    fn view(&self, ai: Ai, section: &str, project: Option<&Path>) -> Value {
        let mut c = Collect::default();
        let opts = Opts {
            ai,
            section: section.into(),
            project: project.map(Path::to_path_buf),
            managed: self.env.managed.clone(),
        };
        let runner = Fake::new(&[]);
        run(&self.env, &runner, &opts, &mut c);
        assert!(runner.calls.borrow().is_empty(), "a program was run");
        c.outcome().expect("an outcome").clone()
    }

    fn here(&self, ai: Ai, section: &str) -> Value {
        self.view(ai, section, Some(&self.project))
    }

    /// `config.toml` of the user, with the project trusted.
    fn codex(&self, text: &str) {
        let p = self.project.to_string_lossy();
        let trust = format!("\n[projects.'{p}']\ntrust_level = \"trusted\"\n");
        put(
            &self.env.codex.join("config.toml"),
            &format!("{text}{trust}"),
        );
    }
}

fn skill(dir: &Path, folder: &str, name: &str) {
    let text = format!("---\nname: {name}\ndescription: does {name}\n---\nbody\n");
    put(&dir.join(folder).join("SKILL.md"), &text);
}

/// `name|scope|state` of each row, and `+on` or `+off` when it has a switch.
fn brief(v: &Value) -> Vec<String> {
    v["rows"]
        .as_array()
        .unwrap()
        .iter()
        .map(|r| {
            let sw = match r["switch"]["on"].as_bool() {
                Some(true) => "+on",
                Some(false) => "+off",
                None => "",
            };
            let t = |k: &str| r[k].as_str().unwrap().to_string();
            format!("{}|{}|{}{sw}", t("name"), t("scope"), t("state"))
        })
        .collect()
}

fn details(v: &Value) -> Vec<&str> {
    let rows = v["rows"].as_array().unwrap().iter();
    rows.map(|r| r["detail"].as_str().unwrap()).collect()
}

fn header(v: &Value) -> String {
    v["header"].to_string()
}

#[test]
fn every_section_of_every_ai_answers_on_a_bare_pc_and_says_what_is_missing() {
    let d = scratch("view-others", "bare");
    let f = Fx {
        env: Env::under(&d.join("home"), &d.join("root")),
        project: d.join("proj"),
    };
    for ai in [Ai::Codex, Ai::Antigravity, Ai::Copilot] {
        for section in SECTIONS {
            let v = f.view(ai, section, None);
            assert_eq!(v["ai"], ai.id());
            assert_eq!(v["rows"], json!([]), "{ai:?} {section}");
            assert_eq!(v["notes"], json!([]), "{ai:?} {section}");
            assert!(header(&v).contains("has no setup on this PC"), "{v}");
            assert!(header(&v).contains("No project is picked"), "{v}");
        }
    }
}

// ---- Codex ------------------------------------------------------------------

#[test]
fn codex_plugins_say_their_state_and_a_projects_file_counts_once_trusted() {
    let f = fx("codex-plugins");
    let user = "[plugins.\"a@m\"]\nenabled = true\n[plugins.\"b@m\"]\nenabled = false\n\
                [plugins.\"chatq-ask@chatq-local\"]\nenabled = true\n\
                [marketplaces.m]\nsource = \"o/r\"\n";
    put(
        &f.env
            .codex
            .join("plugins/cache/m/a/1.2/.codex-plugin/plugin.json"),
        "{}",
    );
    put(
        &f.project.join(".codex").join("config.toml"),
        "[plugins.\"a@m\"]\nenabled = false\n",
    );
    put(&f.env.codex.join("config.toml"), user);
    let v = f.here(Ai::Codex, "plugins");
    assert_eq!(
        brief(&v),
        [
            "a@m|project|not trusted",
            "a@m|user|in effect+on",
            "b@m|user|off+off",
            "chatq-ask@chatq-local|user|in effect",
            "m|user|in effect",
        ]
    );
    assert_eq!(details(&v)[1], "enabled; installed 1.2");
    f.codex(user);
    assert_eq!(
        brief(&f.here(Ai::Codex, "plugins"))[..2],
        ["a@m|project|off", "a@m|user|overridden by project+on"]
    );
}

#[test]
fn codex_plugins_of_the_catalog_are_listed_with_no_entry_and_run_unless_one_says_no() {
    let f = fx("codex-catalog");
    let cache = f.env.codex.join("plugins/cache");
    let vis = cache.join("far/vis");
    put(&vis.join("1.1/.codex-plugin/plugin.json"), "{}");
    put(&vis.join(".codex-remote-plugin-install.json"), "{}");
    skill(&vis.join("1.1/skills"), "draw", "draw");
    // a copy that Codex did not get from its catalog: only an entry runs it
    put(&cache.join("m/old/1/.codex-plugin/plugin.json"), "{}");
    let skills = |f: &Fx| {
        brief(&f.here(Ai::Codex, "skills"))
            .iter()
            .any(|r| r.contains("vis:draw"))
    };

    let v = f.here(Ai::Codex, "plugins");
    assert_eq!(brief(&v), ["vis@far|user|in effect+on"]);
    assert_eq!(details(&v), ["enabled; installed 1.1"]);
    assert_eq!(v["rows"][0]["note"], "from Codex's online catalog");
    assert!(skills(&f));

    f.codex("[plugins.\"vis@far\"]\nenabled = false\n");
    let v = f.here(Ai::Codex, "plugins");
    assert_eq!(brief(&v), ["vis@far|user|off+off"]);
    assert_eq!(v["rows"][0]["note"], "from Codex's online catalog");
    assert!(!skills(&f));

    // what holds for each plugin with no entry of its own
    f.codex("[plugins._default]\nenabled = false\n");
    let v = f.here(Ai::Codex, "plugins");
    assert_eq!(brief(&v)[1], "vis@far|user|off+off");
    assert!(!skills(&f));
}

#[test]
fn a_first_switch_does_not_move_a_plugins_row() {
    let f = fx("codex-order");
    let cache = f.env.codex.join("plugins/cache");
    for p in ["far/art", "far/vis"] {
        put(&cache.join(p).join("1/.codex-plugin/plugin.json"), "{}");
        put(
            &cache.join(p).join(".codex-remote-plugin-install.json"),
            "{}",
        );
    }
    let names = |f: &Fx| -> Vec<String> {
        let v = f.here(Ai::Codex, "plugins");
        let rows = v["rows"].as_array().unwrap();
        rows.iter()
            .map(|r| r["name"].as_str().unwrap().to_string())
            .collect()
    };
    let own = "[plugins.\"git@m\"]\nenabled = true\n[marketplaces.a]\nsource = \"o/r\"\n";
    f.codex(own);
    let before = names(&f);
    assert_eq!(before, ["art@far", "git@m", "vis@far", "a"]);
    f.codex(&format!("{own}[plugins.\"vis@far\"]\nenabled = false\n"));
    assert_eq!(names(&f), before);
    f.codex(&format!("{own}[plugins.\"art@far\"]\nenabled = true\n"));
    assert_eq!(names(&f), before);
}

#[test]
fn codex_skills_come_from_each_folder_and_the_last_entry_that_names_one_counts() {
    let f = fx("codex-skills");
    let agents = f.env.home.join(".agents").join("skills");
    let own = f.env.codex.join("skills");
    skill(&f.project.join(".agents").join("skills"), "p", "p");
    skill(&agents, "one", "one");
    skill(&agents, "two", "two");
    skill(&own, "old", "old");
    skill(&own.join(".system"), "sys", "sys");
    let two = agents.join("two").join("SKILL.md");
    f.codex(&format!(
        "[[skills.config]]\nname = \"one\"\nenabled = false\n\
         [[skills.config]]\npath = '{0}'\nenabled = false\n\
         [[skills.config]]\npath = '{0}'\nenabled = true\n",
        two.display()
    ));
    let v = f.here(Ai::Codex, "skills");
    assert_eq!(
        brief(&v),
        [
            "p|project|in effect",
            "one|user|off+off",
            "two|user|in effect+on",
            "old|user|in effect+on",
            "sys|system|in effect+on",
        ]
    );
    assert_eq!(details(&v)[1], "does one");
    f.codex("[skills.bundled]\nenabled = false\n");
    let all = brief(&f.here(Ai::Codex, "skills"));
    assert_eq!(all.last().unwrap(), "sys|system|off");
}

#[test]
fn codex_hooks_show_what_slash_hooks_turned_off_and_have_no_switch() {
    let f = fx("codex-hooks");
    let file = f.env.codex.join("hooks.json");
    put(
        &file,
        r#"{"hooks": {"PostToolUse": [{"matcher": "Bash", "hooks": [
            {"type": "command", "command": "a.exe --token hunter2", "timeout": 5},
            {"type": "command", "command": "b.exe"}]}]}}"#,
    );
    f.codex(&format!(
        "[hooks.state.'{}:post_tool_use:0:1']\nenabled = false\ntrusted_hash = \"x\"\n",
        file.display()
    ));
    let v = f.here(Ai::Codex, "hooks");
    assert_eq!(
        brief(&v),
        [
            "PostToolUse Bash|user|in effect",
            "PostToolUse Bash|user|off"
        ]
    );
    assert!(!v.to_string().contains("hunter2"), "{v}");
    assert!(header(&v).contains("/hooks"));
    f.codex("[features]\nhooks = false\n");
    let v = f.here(Ai::Codex, "hooks");
    assert!(brief(&v).iter().all(|r| r.ends_with("|off")), "{v}");
}

#[test]
fn codex_servers_hide_secrets_and_say_which_scope_wins() {
    let f = fx("codex-mcp");
    f.codex(
        "[mcp_servers.s]\ncommand = \"npx\"\nargs = [\"-y\", \"srv\"]\n\
         [mcp_servers.s.env]\nAPI_KEY = \"hunter2\"\n\
         [mcp_servers.web]\nurl = \"https://x.test/mcp\"\nenabled = false\n",
    );
    put(
        &f.project.join(".codex").join("config.toml"),
        "[mcp_servers.s]\ncommand = \"other\"\n",
    );
    let v = f.here(Ai::Codex, "mcp");
    assert_eq!(
        brief(&v),
        [
            "s|project|in effect",
            "s|user|overridden by project+on",
            "web|user|off+off",
        ]
    );
    assert_eq!(details(&v)[1..], ["npx -y srv", "https://x.test/mcp"]);
    assert!(!v.to_string().contains("hunter2"), "{v}");
}

#[test]
fn codex_permissions_are_its_policy_and_its_rules() {
    let f = fx("codex-perm");
    f.codex("approval_policy = \"on-request\"\nsandbox_mode = \"workspace-write\"\n");
    put(
        &f.env.codex.join("rules").join("default.rules"),
        "# prefix_rule(pattern=[\"no\"])\nprefix_rule(\n    pattern = [\"git\", [\"push\", \"pull\"]],\n    \
         decision = \"prompt\",\n    justification = \"a ) in words\",\n)\nprefix_rule(pattern=[\"ls\"])\n",
    );
    let v = f.here(Ai::Codex, "permissions");
    assert_eq!(
        brief(&v),
        [
            "approval_policy|user|in effect",
            "sandbox_mode|user|in effect",
            "[\"git\", [\"push\", \"pull\"]]|user|in effect",
            "[\"ls\"]|user|in effect",
        ]
    );
    assert_eq!(
        details(&v),
        ["on-request", "workspace-write", "prompt", "allow"]
    );
}

#[test]
fn a_config_that_is_not_toml_is_said_not_read() {
    let f = fx("codex-bad");
    put(&f.env.codex.join("config.toml"), "a = = 1\n");
    let v = f.view(Ai::Codex, "mcp", None);
    assert!(v["notes"][0].as_str().unwrap().contains("not valid TOML"));
}

// ---- Antigravity ------------------------------------------------------------

#[test]
fn antigravity_plugins_and_skills_follow_config_json_and_exclude() {
    let f = fx("agy-plugins");
    let config = f.env.gemini.join("config");
    put(
        &config.join("plugins/tool/plugin.json"),
        r#"{"version": "2.0"}"#,
    );
    skill(&config.join("plugins/tool/skills"), "in", "in");
    put(
        &config.join("config.json"),
        r#"{"plugins": {"builtin": {"enabled": false}}}"#,
    );
    skill(&config.join("skills"), "a", "Skill A");
    skill(&config.join("skills/pack"), "1.0", "packed");
    skill(&f.project.join(".agents").join("skills"), "p", "p");
    skill(&f.env.gemini.join("skills"), "cli", "cli");
    put(&config.join("skills.json"), r#"{"exclude": ["a"]}"#);
    let v = f.here(Ai::Antigravity, "plugins");
    assert_eq!(
        brief(&v),
        ["builtin|user|off+off", "tool|user|in effect+on"]
    );
    assert_eq!(details(&v), ["disabled", "enabled; installed 2.0"]);
    let v = f.here(Ai::Antigravity, "skills");
    assert_eq!(
        brief(&v),
        [
            "p|project|in effect",
            "Skill A|user|off+off",
            "packed|user|in effect+on",
            "cli|user, CLI only|in effect",
            "tool:in|plugin|in effect",
        ]
    );
    // the switch names the folder, which is what exclude takes
    assert_eq!(v["rows"][1]["switch"]["name"], "a");
}

#[test]
fn antigravity_hooks_are_a_row_a_name_and_servers_have_disabled() {
    let f = fx("agy-hooks");
    let config = f.env.gemini.join("config");
    put(
        &config.join("hooks.json"),
        r#"{"lint": {"PreToolUse": [{"matcher": "run_command", "hooks": [{"type": "command", "command": "lint.exe"}]}],
                     "Stop": [{"type": "command", "command": "end.exe", "timeout": 3}]},
            "off": {"enabled": false, "Stop": []},
            "chatq-live": {"Stop": [{"type": "command", "command": "c.exe"}]}}"#,
    );
    let v = f.here(Ai::Antigravity, "hooks");
    assert_eq!(
        brief(&v),
        [
            "lint|user|in effect+on",
            "off|user|off+off",
            "chatq-live|user|in effect"
        ]
    );
    assert_eq!(
        details(&v)[0],
        "PreToolUse run_command: lint.exe; Stop: end.exe (timeout 3 s)"
    );
    // Antigravity makes the file empty
    put(&config.join("mcp_config.json"), "");
    let v = f.here(Ai::Antigravity, "mcp");
    assert_eq!((brief(&v).len(), v["notes"].clone()), (0, json!([])));
    put(
        &config.join("mcp_config.json"),
        r#"{"mcpServers": {"w": {"serverUrl": "https://x.test/m", "disabled": true}, "c": {"command": "srv"}}}"#,
    );
    let v = f.here(Ai::Antigravity, "mcp");
    assert_eq!(brief(&v), ["w|user|off+off", "c|user|in effect+on"]);
    assert_eq!(details(&v)[0], "https://x.test/m");
}

#[test]
fn antigravity_permissions_are_the_clis_and_the_page_says_so() {
    let f = fx("agy-perm");
    put(
        &f.env.gemini.join("antigravity-cli").join("settings.json"),
        r#"{"permissions": {"allow": ["command(ls)", "command(rm)", "command(git)"],
            "ask": ["command(git)"], "deny": ["command(rm)"]}}"#,
    );
    let v = f.here(Ai::Antigravity, "permissions");
    assert_eq!(
        brief(&v),
        [
            "command(ls)|user, CLI only|in effect",
            "command(rm)|user, CLI only|deny wins",
            "command(git)|user, CLI only|ask wins",
            "command(git)|user, CLI only|in effect",
            "command(rm)|user, CLI only|in effect",
        ]
    );
    assert!(header(&v).contains("not documented"));
}

// ---- Copilot ----------------------------------------------------------------

#[test]
fn copilot_plugins_merge_the_installed_list_with_each_settings_file() {
    let f = fx("copilot-plugins");
    put(
        &f.env.copilot.join("config.json"),
        r#"// written by Copilot
        {"installedPlugins": [
            {"name": "a", "marketplace": "m", "version": "1.0", "enabled": true},
            {"name": "b", "marketplace": "m", "enabled": false}]}"#,
    );
    put(
        &f.project.join(".github/copilot/settings.json"),
        r#"{"enabledPlugins": {"a@m": false, "c@m": true}}"#,
    );
    let v = f.here(Ai::Copilot, "plugins");
    assert_eq!(
        brief(&v),
        [
            "a@m|project|off",
            "a@m|user|overridden by project+on",
            "b@m|user|off+off",
            "c@m|project|in effect",
        ]
    );
    assert_eq!(details(&v)[3], "enabled; not installed");
}

#[test]
fn copilot_skills_and_servers_go_off_by_the_lists_in_settings() {
    let f = fx("copilot-skills");
    skill(&f.project.join(".github").join("skills"), "s", "s");
    skill(&f.env.copilot.join("skills"), "s", "s");
    skill(&f.env.copilot.join("skills"), "t", "t");
    skill(&f.env.home.join(".agents").join("skills"), "u", "u");
    put(
        &f.env.copilot.join("settings.json"),
        r#"{"disabledSkills": ["t"], "disabledMcpServers": ["y"]}"#,
    );
    assert_eq!(
        brief(&f.here(Ai::Copilot, "skills")),
        [
            "s|project|in effect",
            "s|user|overridden by project+on",
            "t|user|off+off",
            "u|user|in effect+on",
        ]
    );
    put(
        &f.env.copilot.join("mcp-config.json"),
        r#"{"mcpServers": {"x": {"command": "x"}, "y": {"command": "y"}}}"#,
    );
    put(
        &f.project.join(".mcp.json"),
        r#"{"mcpServers": {"x": {"command": "z"}}}"#,
    );
    assert_eq!(
        brief(&f.here(Ai::Copilot, "mcp")),
        [
            "x|project|in effect",
            "x|user|overridden by project+on",
            "y|user|off+off",
        ]
    );
}

#[test]
fn copilot_hooks_read_its_own_keys_and_approvals_are_by_folder() {
    let f = fx("copilot-hooks");
    put(
        &f.env.copilot.join("hooks").join("h.json"),
        r#"{"version": 1, "hooks": {
            "preToolUse": [{"type": "command", "powershell": "a.ps1", "timeoutSec": 9}],
            "postToolUse": [{"type": "command", "exec": "b.exe", "args": ["--x"]}]}}"#,
    );
    let v = f.here(Ai::Copilot, "hooks");
    assert_eq!(
        brief(&v),
        ["preToolUse|user|in effect", "postToolUse|user|in effect"]
    );
    assert_eq!(details(&v), ["a.ps1 (timeout 9 s)", "b.exe --x"]);
    put(
        &f.env.copilot.join("settings.json"),
        r#"{"disableAllHooks": true}"#,
    );
    let v = f.here(Ai::Copilot, "hooks");
    assert!(brief(&v).iter().all(|r| r.ends_with("|off")), "{v}");

    let here = f.project.to_string_lossy().into_owned();
    let doc = json!({"locations": {
        here: {"tool_approvals": [
                {"kind": "commands", "commandIdentifiers": ["git status", "ls"]},
                {"kind": "mcp", "serverName": "s", "toolName": null},
                {"kind": "write"}],
            "allowed_directories": ["D:\\x"]},
        "C:\\elsewhere": {"tool_approvals": [{"kind": "write"}]}}});
    put(
        &f.env.copilot.join("permissions-config.json"),
        &doc.to_string(),
    );
    let v = f.here(Ai::Copilot, "permissions");
    assert_eq!(
        brief(&v),
        [
            "git status|project|in effect",
            "ls|project|in effect",
            "s, every tool|project|in effect",
            "all|project|in effect",
            "D:\\x|project|in effect",
        ]
    );
    // with no project picked every folder's are shown
    let all = f.view(Ai::Copilot, "permissions", None);
    assert_eq!(brief(&all).len(), 6);
}

// ---- all three --------------------------------------------------------------

#[test]
fn vs_code_shows_each_ais_own_keys_and_files_their_instructions() {
    let f = fx("vscode");
    put(
        &f.env.vscode_user.join("settings.json"),
        r#"{"chatgpt.a": 1, "antigravity.b": 2, "github.copilot.c": 3, "chat.d": 4,
            "claudeCode.e": 5, "chatManager.f": 6}"#,
    );
    let keys = |ai| {
        let v = f.here(ai, "vscode");
        let rows = v["rows"].as_array().unwrap().clone();
        rows.iter()
            .map(|r| r["name"].as_str().unwrap().to_string())
            .collect::<Vec<_>>()
    };
    assert_eq!(keys(Ai::Codex), ["chatgpt.a"]);
    assert_eq!(keys(Ai::Antigravity), ["antigravity.b"]);
    assert_eq!(keys(Ai::Copilot), ["github.copilot.c", "chat.d"]);

    put(&f.project.join("AGENTS.md"), "a\nb\n");
    put(&f.env.codex.join("AGENTS.md"), "a\n");
    put(&f.env.gemini.join("GEMINI.md"), "a\n");
    put(&f.env.copilot.join("copilot-instructions.md"), "a\n");
    for (ai, user) in [
        (Ai::Codex, "AGENTS.md"),
        (Ai::Antigravity, "GEMINI.md"),
        (Ai::Copilot, "copilot-instructions.md"),
    ] {
        let v = f.here(ai, "files");
        let want = [
            "AGENTS.md|project|in effect".to_string(),
            format!("{user}|user|in effect"),
        ];
        assert_eq!(brief(&v), want, "{ai:?}");
        assert_eq!(details(&v)[0], "2 lines");
    }
}

#[test]
fn a_project_reads_its_parents_up_to_the_repository_and_never_the_home() {
    let f = fx("levels");
    let sub = f.project.join("a").join("b");
    fs::create_dir_all(&sub).unwrap();
    put(&f.project.join("AGENTS.md"), "x\n");
    put(&f.project.parent().unwrap().join("AGENTS.md"), "above\n");
    let v = f.view(Ai::Codex, "files", Some(&sub));
    assert_eq!(brief(&v), ["AGENTS.md|project|in effect"]);
    // the home picked as a project: what is there is the user's, once
    skill(&f.env.home.join(".agents").join("skills"), "one", "one");
    let v = f.view(Ai::Codex, "skills", Some(&f.env.home));
    assert_eq!(brief(&v), ["one|user|in effect+on"]);
}

#[test]
fn the_picker_lists_the_folders_every_ai_knows_once_each() {
    let f = fx("picker");
    let d = f.project.parent().unwrap();
    let (one, two) = (d.join("one 1"), d.join("two"));
    fs::create_dir_all(&one).unwrap();
    fs::create_dir_all(&two).unwrap();
    f.codex("[projects.'C:\\gone\\for\\good']\ntrust_level = \"trusted\"\n");
    let uri = one.to_string_lossy().replace('\\', "/").replace(' ', "%20");
    put(
        &f.env.gemini.join("config/projects/p.json"),
        &json!({"resources": [{"folderUri": format!("file:///{uri}")}]}).to_string(),
    );
    // the home, a folder twice in another case, and a new one
    let upper = f.project.to_string_lossy().to_uppercase();
    let home = f.env.home.to_string_lossy().into_owned();
    put(
        &f.env.copilot.join("permissions-config.json"),
        &json!({"locations": {upper: {}, home: {}, two.to_string_lossy(): {}}}).to_string(),
    );
    let mut c = Collect::default();
    projects(&f.env, &mut c);
    let list: Vec<String> = c.outcome().unwrap()["list"]
        .as_array()
        .unwrap()
        .iter()
        .map(|p| path_key(p.as_str().unwrap()))
        .collect();
    let want = [&one, &f.project, &two].map(|p| path_key(&p.to_string_lossy()));
    assert_eq!(list, want);
}

// ---- details ----------------------------------------------------------------

/// The lines of a plugin's Details.
fn told(ai: Ai, name: &str, dir: &Path) -> Vec<String> {
    let v = plugin_details(ai, name, dir);
    assert_eq!(
        (&v["outcome"], &v["name"]),
        (&json!("details"), &json!(name))
    );
    let text = v["text"].as_str().unwrap();
    text.lines().map(str::to_string).collect()
}

#[test]
fn a_codex_plugins_details_are_its_manifest_and_its_parts() {
    let f = fx("details-codex");
    let dir = f.env.codex.join("plugins/cache/m/a/1.2");
    put(
        &dir.join(".codex-plugin/plugin.json"),
        r#"{"name": "a", "version": "1.2.0", "description": "Does a.", "author": {"name": "Ann"},
            "homepage": "https://a.test/", "skills": "./skills/", "mcpServers": "./.mcp.json",
            "apps": "./.app.json"}"#,
    );
    skill(&dir.join("skills"), "one", "one");
    let command = r#"{"hooks": {"PreToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": "x --token abc"}]}]}}"#;
    put(&dir.join("hooks/hooks.json"), command);
    put(
        &dir.join(".mcp.json"),
        r#"{"mcpServers": {"s": {"command": "srv", "env": {"API_KEY": "hush"}}}}"#,
    );
    put(
        &dir.join(".app.json"),
        r#"{"apps": {"hub": {"id": "connector_1"}}}"#,
    );
    put(
        &f.env.codex.join("config.toml"),
        "[plugins.\"a@m\"]\nenabled = false\n",
    );
    // the row names the folder, off too
    let v = f.view(Ai::Codex, "plugins", None);
    assert!(same_file(
        Path::new(v["rows"][0]["folder"].as_str().unwrap()),
        &dir
    ));
    let t = told(Ai::Codex, "a@m", &dir);
    assert_eq!(
        t[..12],
        [
            "a 1.2.0",
            "Does a.",
            "By Ann",
            "https://a.test/",
            "",
            "Skills (1)",
            "  one: does one",
            "",
            "Hooks (1)",
            &format!("  PreToolUse Bash: x --token {}", secrets::MARK),
            "",
            "MCP servers (1)",
        ]
    );
    assert!(t[12].starts_with("  s: srv"), "{t:?}");
    assert_eq!(t[13..], ["", "Apps (1)", "  hub"]);
    assert!(!t.join("\n").contains("hush"));
}

#[test]
fn an_antigravity_plugins_details_have_its_agents_rules_and_named_hooks() {
    let f = fx("details-agy");
    let dir = f.env.gemini.join("config/plugins/tool");
    put(&dir.join("plugin.json"), r#"{"skills": ["more"]}"#);
    skill(&dir.join("skills"), "in", "in");
    skill(&dir.join("more"), "extra", "extra");
    put(
        &dir.join("agents/a.md"),
        "---\nname: ann\ndescription: helps\n---\n",
    );
    put(&dir.join("agents/bob/agent.md"), "no front matter");
    put(&dir.join("rules/style.md"), "x");
    put(
        &dir.join("hooks.json"),
        r#"{"lint": {"Stop": [{"type": "command", "command": "end.exe"}]}}"#,
    );
    put(
        &dir.join("mcp_config.json"),
        r#"{"mcpServers": {"w": {"serverUrl": "https://x.test/m"}}}"#,
    );
    assert_eq!(
        told(Ai::Antigravity, "tool", &dir),
        [
            "tool",
            "",
            "Skills (2)",
            "  in: does in",
            "  extra: does extra",
            "",
            "Agents (2)",
            "  ann: helps",
            "  bob",
            "",
            "Rules (1)",
            "  style",
            "",
            "Hooks (1)",
            "  Stop: end.exe",
            "",
            "MCP servers (1)",
            "  w: https://x.test/m",
        ]
    );
    // one that comes with Antigravity has no folder to read
    put(
        &f.env.gemini.join("config/config.json"),
        r#"{"plugins": {"builtin": {"enabled": true}}}"#,
    );
    let v = f.view(Ai::Antigravity, "plugins", None);
    assert!(v["rows"][0].get("folder").is_none());
    assert!(same_file(
        Path::new(v["rows"][1]["folder"].as_str().unwrap()),
        &dir
    ));
}

#[test]
fn a_copilot_plugins_details_stay_in_its_folder() {
    let f = fx("details-copilot");
    let dir = f.env.copilot.join("installed-plugins/m/a");
    put(
        &dir.join("plugin.json"),
        r#"{"name": "a", "skills": ["./skills/", "../b/skills"], "commands": "cmds",
            "lspServers": "./lsp.json", "hooks": {"stop": [{"type": "command", "powershell": "p.ps1"}]}}"#,
    );
    skill(&dir.join("skills"), "one", "one");
    skill(&dir.join("../b/skills"), "other", "other");
    put(&dir.join("cmds/go.md"), "---\ndescription: goes\n---\n");
    put(&dir.join("agents/x.agent.md"), "x");
    put(
        &dir.join("lsp.json"),
        r#"{"lspServers": {"cs": {"command": "dnx", "args": ["ls"]}}}"#,
    );
    put(
        &f.env.copilot.join("config.json"),
        r#"{"installedPlugins": [{"name": "a", "marketplace": "m", "enabled": true},
                                  {"name": "gone", "marketplace": "m", "enabled": true}]}"#,
    );
    let v = f.view(Ai::Copilot, "plugins", None);
    assert!(same_file(
        Path::new(v["rows"][0]["folder"].as_str().unwrap()),
        &dir
    ));
    assert!(v["rows"][1].get("folder").is_none());
    assert_eq!(
        told(Ai::Copilot, "a@m", &dir),
        [
            "a",
            "",
            "Skills (1)",
            "  one: does one",
            "",
            "Agents (1)",
            "  x",
            "",
            "Commands (1)",
            "  go: goes",
            "",
            "Hooks (1)",
            "  stop: p.ps1",
            "",
            "Language servers (1)",
            "  cs: dnx ls",
        ]
    );
    let gone = plugin_details(Ai::Copilot, "gone@m", &dir.with_file_name("gone"));
    assert_eq!(gone["outcome"], "refused");
}
