// The Setup page, **AI setup** in the Settings window (docs/maintenance-spec.md
// 3.4.2 and 7.2), pure like the pages beside it: the setup of Claude Code,
// Codex, Antigravity or Copilot one section at a time (plugins, skills,
// hooks, MCP servers, permissions, VS Code, files), each row with its scope,
// its state and the file it comes from (its tooltip), for no project or for one
// of the folders the chats name. A child of pages.rs, like check.rs.
//
// The AI, the section, the project and the token saver (Claude Code's alone) are
// dropdowns on top; a section is also reached by its deep word
// (`setup:<section>`). A plugin's row of Claude Code has a **Details** icon (`claude plugin details`, its text shown in place of
// the rows until Back), a file's an **Open** one (VS Code, else the shell).
// The page writes two things: the token saver's dropdown (spec 3.4.2), whose
// job `hook saver <mode>` writes the choice and puts the plugin as it says,
// and a tick on a user plugin, MCP server or hook (spec 12.7, step 7.2), which
// asks for the switch's plan first. **Save** in the footer runs that plan and no
// other: its tooltip says what it writes, and a command it runs is on the page
// too. While a write runs both are grey like any writing button.
// The view's other rows write nothing.
//
// The view is asked for when the page is first shown, and again when the AI, the
// section or the project changes or the **Read again** icon is pressed; an answer is
// the page's only when it is for the AI, section and project now asked, so a quick
// click through two sections never shows the first one's rows under the second.

use std::path::{Path, PathBuf};

use serde_json::Value;

use super::{Choice, Effect, Event, Job, Kind, Pick, Row, Tag, Tone, list, n, s};
use crate::maint::hook::saver;
use crate::maint::setup::ai::Ai;
use crate::maint::setup::view;

/// What the Show dropdown's label says of the page.
pub const LINE: &str = "What this AI has set up on this PC. A row's tooltip says where it comes from; one with a tick can be switched.";
/// What the sections that have switches say of them.
pub const SWITCH_LINE: &str =
    "Ticked is on. Save writes a change: for new chats, and open ones after Reload Window.";
/// The same for the AIs whose open chats a Reload Window does not bring it to.
pub const SWITCH_LINE_OTHERS: &str =
    "Ticked is on. Save writes a change: for new chats, and open ones once restarted.";
/// The token saver's dropdown: a hook of Claude Code's, so only that AI's page
/// has it.
pub const SAVER_LABEL: &str = "Token saver";
/// What the token saver's dropdown says of itself.
pub const SAVER_LINE: &str = "Steers every wait a chat would make into a background one.";
/// The Project dropdown's first choice, and what a page without a project shows.
pub const NO_PROJECT: &str = "None";
pub const NO_PROJECT_TIP: &str = "User and managed settings only";
/// The same for the AIs whose managed settings the view does not read.
pub const NO_PROJECT_TIP_OTHERS: &str = "User settings only";

/// Each section's id, as the setup view names it, and its name on the page.
pub const SECTIONS: [(&str, &str); 7] = [
    ("plugins", "Plugins"),
    ("skills", "Skills"),
    ("hooks", "Hooks"),
    ("mcp", "MCP servers"),
    ("permissions", "Permissions"),
    ("vscode", "VS Code"),
    ("files", "Files"),
];

/// A switch the user ticked: what was picked, its plan once it has come, and
/// whether that plan was told to run.
#[derive(Debug)]
pub struct Switching {
    pub pick: Pick,
    pub plan: Option<Value>,
    running: bool,
}

impl Switching {
    /// Whether it is of the row whose `switch` this is.
    fn is_of(&self, sw: &Value) -> bool {
        self.pick.kind == s(sw, "kind") && self.pick.name == s(sw, "name")
    }
}

/// The text `claude plugin details` gave for a plugin, or for another AI's
/// [view::plugin_details].
#[derive(Debug)]
pub struct Details {
    pub name: String,
    pub text: String,
}

#[derive(Debug)]
pub struct Setup {
    pub ai: Ai,
    pub section: &'static str,
    pub project: Option<PathBuf>,
    /// the project folders the chats name, once asked for
    pub projects: Vec<String>,
    projects_asked: bool,
    /// the list has come, so an empty one says there is none
    projects_listed: bool,
    /// the view of the section and project now asked, when it has come
    pub shown: Option<Value>,
    /// views asked for and not answered yet
    out: u32,
    pub error: Option<String>,
    /// a details or an open that did not work
    pub said: Option<String>,
    pub details: Option<Details>,
    /// the plugin whose details were asked for
    detailing: Option<String>,
    /// the file asked to open, which the window opens itself when `code` is not found
    opening: Option<PathBuf>,
    managed: PathBuf,
    /// the token saver's mode as the choices say it: off, warn or deny
    pub saver: String,
    /// why the token saver's last pick was refused
    saver_said: Option<String>,
    /// the switch ticked, being planned, shown or run
    pub switching: Option<Switching>,
    /// plans asked for and not answered yet
    plans_out: u32,
    /// why the last switch was refused
    switch_said: Option<String>,
    /// what the last Save said, for the status line once the view read again
    /// has come
    saved: Option<String>,
}

impl Setup {
    /// `managed` is where the managed policy files are read from.
    pub fn new(managed: PathBuf, saver: &str) -> Setup {
        Setup {
            ai: Ai::Claude,
            section: SECTIONS[0].0,
            project: None,
            projects: Vec::new(),
            projects_asked: false,
            projects_listed: false,
            shown: None,
            out: 0,
            error: None,
            said: None,
            details: None,
            detailing: None,
            opening: None,
            managed,
            saver: mode_of(saver).to_string(),
            saver_said: None,
            switching: None,
            plans_out: 0,
            switch_said: None,
            saved: None,
        }
    }

    /// The first showing of the page asks for what it holds; later ones only
    /// what was dropped.
    pub fn want(&mut self) -> Vec<Effect> {
        let mut fx = Vec::new();
        if !self.projects_asked {
            self.projects_asked = true;
            fx.push(Effect::Job(Job::SetupProjects));
        }
        if self.shown.is_none() && self.error.is_none() && self.out == 0 {
            fx.push(self.ask());
        }
        fx
    }

    fn ask(&mut self) -> Effect {
        self.out += 1;
        Effect::Job(Job::SetupView(view::Opts {
            ai: self.ai,
            section: self.section.to_string(),
            project: self.project.clone(),
            managed: self.managed.clone(),
        }))
    }

    /// What was shown is dropped, and the view asked for again.
    fn again(&mut self) -> Vec<Effect> {
        self.shown = None;
        self.error = None;
        self.said = None;
        self.details = None;
        // a details answer still on its way is for a page that is gone
        self.detailing = None;
        // a switch that runs is answered whatever the page shows meanwhile
        if !self.switching.as_ref().is_some_and(|w| w.running) {
            self.switching = None;
            self.switch_said = None;
        }
        vec![self.ask()]
    }

    /// Shows a section; an id that is none is nothing. The same section shown again keeps what it has.
    pub fn section(&mut self, id: &str) -> Vec<Effect> {
        let Some(&(sec, _)) = SECTIONS.iter().find(|(i, _)| *i == id) else {
            return Vec::new();
        };
        if sec == self.section {
            self.details = None;
            self.detailing = None;
            return self.want();
        }
        self.section = sec;
        self.again()
    }

    // ---- what the user does ----------------------------------------------

    /// A press of this page's buttons, icons and dropdown picks; None for an
    /// id that is not its own.
    /// `status` is the window's status line.
    pub fn press(&mut self, id: &str, writing: bool, status: &mut String) -> Option<Vec<Effect>> {
        let id = id.strip_prefix("su-")?;
        Some(match id {
            "sw-run" => {
                let Some(w) = self.switching.as_mut() else {
                    return Some(Vec::new());
                };
                let Some(plan) = w.plan.as_ref().filter(|p| n(p, "writes") > 0) else {
                    return Some(Vec::new());
                };
                if writing || w.running {
                    return Some(Vec::new());
                }
                let plan_id = s(plan, "planId").to_string();
                w.running = true;
                *status = "Saving...".into();
                vec![Effect::Job(Job::SwitchRun {
                    pick: w.pick.clone(),
                    plan_id,
                })]
            }
            "sw-cancel" => {
                if !self.switching.as_ref().is_some_and(|w| w.running) {
                    self.switching = None;
                    self.switch_said = None;
                }
                Vec::new()
            }
            "again" => {
                self.projects_asked = true;
                let mut fx = vec![Effect::Job(Job::SetupProjects)];
                fx.extend(self.again());
                fx
            }
            "back" => {
                self.details = None;
                Vec::new()
            }
            _ => {
                if let Some(ai) = id.strip_prefix("ai:") {
                    // the section stays: the same one of another AI
                    match Ai::of(ai) {
                        Some(ai) if ai != self.ai => {
                            self.ai = ai;
                            self.again()
                        }
                        _ => Vec::new(),
                    }
                } else if let Some(section) = id.strip_prefix("sec:") {
                    self.section(section)
                } else if let Some(mode) = id.strip_prefix("saver:") {
                    // a write: dropped while one runs
                    if writing || !saver::CHOICES.iter().any(|(k, _, _)| *k == mode) {
                        return Some(Vec::new());
                    }
                    self.saver_said = None;
                    vec![Effect::Job(Job::Saver(mode.to_string()))]
                } else if let Some(path) = id.strip_prefix("proj:") {
                    self.project = (!path.is_empty()).then(|| PathBuf::from(path));
                    self.again()
                } else if let Some(key) = id.strip_prefix("details:") {
                    // only a plugin the view shows, and one ask at a time: the
                    // answer is the one asked for
                    let claude = self.ai == Ai::Claude;
                    let shown = self.shown.as_ref().filter(|_| self.section == "plugins");
                    let name = shown
                        .into_iter()
                        .flat_map(|v| list(v, "rows"))
                        .find(|r| s(r, if claude { "name" } else { "folder" }) == key)
                        .map(|r| s(r, "name").to_string());
                    let Some(name) = name.filter(|_| self.detailing.is_none()) else {
                        return Some(Vec::new());
                    };
                    self.said = None;
                    self.detailing = Some(name.clone());
                    *status = "Looking...".into();
                    let from = (!claude).then(|| (self.ai, PathBuf::from(key)));
                    vec![Effect::Job(Job::SetupDetails(name, from))]
                } else if let Some(file) = id.strip_prefix("open:") {
                    // only a file the view shows
                    if !self.rows_of("files", |r| s(r, "from") == file) {
                        return Some(Vec::new());
                    }
                    self.said = None;
                    self.opening = Some(PathBuf::from(file));
                    vec![Effect::Job(Job::OpenFile(PathBuf::from(file)))]
                } else {
                    Vec::new()
                }
            }
        })
    }

    /// A tick of a row that can be switched; None for an id that is not its
    /// own.
    pub fn tick(&mut self, id: &str, on: bool, writing: bool) -> Option<Vec<Effect>> {
        let at = id.strip_prefix("su-sw:")?;
        Some(self.ticked(at, on, writing))
    }

    /// A tick of a row that can be switched (`su-sw:<its place in the view>`):
    /// its plan is asked for, nothing is written, and its box shows what was
    /// picked; ticked back, the plan goes. Dropped while a write runs, while a
    /// plan is run or another row's is being made, and for a row the view in
    /// hand does not show or one that is in the state ticked already.
    fn ticked(&mut self, at: &str, on: bool, writing: bool) -> Vec<Effect> {
        if writing || self.switching.as_ref().is_some_and(|w| w.running) {
            return Vec::new();
        }
        let Some(row) = at
            .parse::<usize>()
            .ok()
            .and_then(|i| self.shown.as_ref().and_then(|v| list(v, "rows").get(i)))
        else {
            return Vec::new();
        };
        let Some(sw) = row.get("switch") else {
            return Vec::new();
        };
        if let Some(w) = &self.switching {
            if w.is_of(sw) && w.pick.on != on {
                self.switching = None;
                return Vec::new();
            }
            if w.plan.is_none() {
                return Vec::new();
            }
        }
        let (kind, name) = (s(sw, "kind"), s(sw, "name"));
        if kind.is_empty() || name.is_empty() || sw["on"].as_bool() == Some(on) {
            return Vec::new();
        }
        let pick = Pick {
            kind: kind.to_string(),
            name: name.to_string(),
            on,
        };
        self.switch_said = None;
        self.plans_out += 1;
        self.switching = Some(Switching {
            pick: pick.clone(),
            plan: None,
            running: false,
        });
        vec![Effect::Job(Job::SwitchPlan(pick))]
    }

    /// Whether the view shown is `section`'s and one of its rows is as `is`.
    fn rows_of(&self, section: &str, is: impl Fn(&Value) -> bool) -> bool {
        self.shown
            .as_ref()
            .is_some_and(|v| s(v, "section") == section && list(v, "rows").iter().any(is))
    }

    // ---- what the worker says --------------------------------------------

    pub fn on_event(&mut self, ev: &Event, status: &mut String) -> Vec<Effect> {
        let line = &ev.line;
        let outcome = s(line, "outcome");
        let error = s(line, "error").to_string();
        let mut fx = Vec::new();
        match ev.tag {
            Tag::SetupProjects => {
                if outcome == "projects" {
                    self.projects_listed = true;
                    self.projects = list(line, "list")
                        .iter()
                        .filter_map(Value::as_str)
                        .map(String::from)
                        .collect();
                }
            }
            Tag::SetupView => {
                self.out = self.out.saturating_sub(1);
                let project = line.get("project").and_then(Value::as_str);
                let mine = s(line, "ai") == self.ai.id()
                    && s(line, "section") == self.section
                    && project == self.project.as_ref().and_then(|p| p.to_str());
                match outcome {
                    "view" if mine => {
                        self.shown = Some(line.clone());
                        self.error = None;
                        if let Some(say) = self.saved.take() {
                            *status = say;
                        }
                    }
                    "view" => {}
                    // a refusal says no section: it is the page's only when the
                    // last one asked for has come
                    _ if self.out == 0 => {
                        self.shown = None;
                        self.error = Some(error);
                    }
                    _ => {}
                }
            }
            Tag::SetupDetails => {
                // an answer the page no longer waits for (the section or the
                // project changed, or Read again was pressed) is dropped
                let Some(name) = self.detailing.take() else {
                    return fx;
                };
                if outcome == "details" {
                    self.details = Some(Details {
                        name,
                        text: s(line, "text").to_string(),
                    });
                    self.said = None;
                } else {
                    self.said = Some(error);
                }
            }
            Tag::SetupOpen => match outcome {
                // VS Code comes up with it
                "opened" => {}
                // no `code` to take it: the shell's own open
                "shell" => {
                    if let Some(f) = self.opening.take() {
                        fx.push(Effect::OpenFile(f));
                    }
                }
                _ => {
                    self.opening = None;
                    self.said = Some(error);
                }
            },
            Tag::Saver => {
                // the choice is kept in a refusal that names the mode: only the
                // plugin step failed
                if let Some(m) = line.get("mode").and_then(Value::as_str) {
                    self.saver = mode_of(m).to_string();
                }
                if outcome == "saver" {
                    self.saver_said = None;
                    *status = saver::reach(line).into();
                } else {
                    self.saver_said = Some(saver::words(line));
                }
            }
            Tag::SwitchPlan => {
                self.plans_out = self.plans_out.saturating_sub(1);
                // an answer for a page that has moved on, or one a newer ask follows
                if self.plans_out > 0 {
                    return fx;
                }
                let Some(w) = self
                    .switching
                    .as_mut()
                    .filter(|w| w.plan.is_none() && !w.running)
                else {
                    return fx;
                };
                if outcome == "plan" {
                    w.plan = Some(line.clone());
                } else {
                    self.switching = None;
                    self.switch_said = Some(error);
                }
            }
            Tag::SwitchRun => {
                let Some(w) = self.switching.take() else {
                    return fx;
                };
                match outcome {
                    "switched" => {
                        // what the page shows is not what is now; the tick
                        // says the state, the status line when chats have it
                        fx.extend(self.again());
                        *status = s(line, "say").to_string();
                        self.saved = Some(status.clone());
                    }
                    "changed" => {
                        // what was shown is not what would be done: look again
                        self.plans_out += 1;
                        fx.push(Effect::Job(Job::SwitchPlan(w.pick.clone())));
                        self.switch_said = Some(error);
                        self.switching = Some(Switching {
                            plan: None,
                            running: false,
                            ..w
                        });
                    }
                    _ => {
                        fx.extend(self.again());
                        self.switch_said = Some(error);
                    }
                }
            }
            _ => {}
        }
        fx
    }

    // ---- the page's rows ---------------------------------------------------

    pub fn rows(&self) -> Vec<Row> {
        if let Some(d) = &self.details {
            let mut r = details_rows(d);
            r.extend(self.save_row());
            return r;
        }
        let label = SECTIONS
            .iter()
            .find(|(i, _)| *i == self.section)
            .map_or("", |(_, l)| l);
        let mut r = vec![self.ai_row(), self.show_row(), self.project_row()];
        if self.ai == Ai::Claude {
            r.push(self.saver_row());
            if let Some(why) = &self.saver_said {
                r.push(Row::text(why).tone(Tone::Error));
            }
        }
        r.push(Row::gap());
        let mut tip = Vec::new();
        if self.switches() {
            tip.push(if self.ai == Ai::Claude {
                SWITCH_LINE
            } else {
                SWITCH_LINE_OTHERS
            });
        }
        // what is not listed, once the list is there
        let header = self.shown.iter().flat_map(|v| list(v, "header"));
        tip.extend(header.filter_map(Value::as_str).filter(|h| aside(h)));
        r.push(Row::head(label).tip(&tip.join("\n")).with_act(
            "su-again",
            "refresh",
            "Read again",
            self.out == 0,
        ));
        if let Some(plan) = self.switching.as_ref().and_then(|w| w.plan.as_ref()) {
            r.extend(command_rows(plan));
        }
        if let Some(why) = &self.switch_said {
            r.push(Row::text(why).tone(Tone::Error));
        }
        match (&self.shown, &self.error) {
            (_, Some(e)) => r.push(Row::text(e).tone(Tone::Error)),
            (None, None) => r.push(Row::dim("Looking...")),
            (Some(v), None) => r.extend(view_rows(v, self.switching.as_ref())),
        }
        if let Some(said) = &self.said {
            r.push(Row::text(said).tone(Tone::Error));
        }
        r.extend(self.save_row());
        r
    }

    /// Whether the section shown has rows that can be switched.
    fn switches(&self) -> bool {
        match self.section {
            "plugins" | "mcp" => true,
            "hooks" => matches!(self.ai, Ai::Claude | Ai::Antigravity),
            "skills" => self.ai != Ai::Claude,
            _ => false,
        }
    }

    /// The footer's Save, on once a tick's plan has come: its tooltip is what
    /// that plan does. None for a section with nothing to switch.
    fn save_row(&self) -> Option<Row> {
        let w = self.switching.as_ref();
        if !self.switches() && w.is_none() {
            return None;
        }
        let plan = w.and_then(|w| w.plan.as_ref());
        let running = w.is_some_and(|w| w.running);
        let mut tip = vec!["Save".to_string()];
        for i in plan.into_iter().flat_map(|p| list(p, "rows")) {
            let (what, target) = (s(i, "what"), s(i, "target"));
            tip.push(match s(i, "action") {
                "run" => format!("runs: {what}"),
                "write" => format!("writes {target}: {what}"),
                "edit" => format!("edits {target}: {what}"),
                "copy" => format!("copies {target} into {}", s(i, "to")),
                _ => format!("nothing to do: {what}"),
            });
        }
        tip.extend(plan.map(|p| s(p, "say").to_string()));
        let ready = plan.is_some_and(|p| n(p, "writes") > 0) && !running;
        let row = Row::writer("su-sw-run", "Save", ready)
            .icon("save")
            .tip(&tip.join("\n"))
            .main();
        Some(match w {
            Some(_) => row.with_act("su-sw-cancel", "close", "Cancel", !running),
            None => row,
        })
    }

    fn ai_row(&self) -> Row {
        let choices = Ai::ALL
            .into_iter()
            .map(|ai| Choice {
                id: format!("su-ai:{}", ai.id()),
                text: ai.label().to_string(),
                on: ai == self.ai,
                ..Choice::default()
            })
            .collect();
        dropdown("su-ai", "AI", choices)
    }

    fn show_row(&self) -> Row {
        let choices = SECTIONS
            .iter()
            .map(|(id, label)| Choice {
                id: format!("su-sec:{id}"),
                text: label.to_string(),
                on: *id == self.section,
                ..Choice::default()
            })
            .collect();
        dropdown("su-sec", "Show", choices).tip(LINE)
    }

    /// No project first, then the folders the chats name; the one in use stays
    /// listed while the folders are still on their way.
    fn project_row(&self) -> Row {
        let on = self
            .project
            .as_ref()
            .map(|p| p.to_string_lossy().into_owned());
        let of = |path: &str, words: String| Choice {
            id: format!("su-proj:{path}"),
            text: words,
            tip: path.to_string(),
            on: on.as_deref().unwrap_or("") == path,
            ..Choice::default()
        };
        // a folder's name first, which is what tells two of them apart
        let named = |p: &str| {
            let words = match Path::new(p).file_name() {
                Some(name) => format!("{}  {p}", name.to_string_lossy()),
                None => p.to_string(),
            };
            of(p, words)
        };
        let mut choices = vec![Choice {
            tip: match self.ai {
                Ai::Claude => NO_PROJECT_TIP,
                _ => NO_PROJECT_TIP_OTHERS,
            }
            .to_string(),
            ..of("", NO_PROJECT.to_string())
        }];
        choices.extend(self.projects.iter().map(|p| named(p)));
        if let Some(p) = on
            .as_deref()
            .filter(|p| !self.projects.iter().any(|x| x == p))
        {
            choices.push(named(p));
        }
        let mut row = dropdown("su-proj", "Project", choices);
        row.wide = true;
        if self.projects_listed && self.projects.is_empty() {
            row = row.tip("No AI has named a project folder that is still there.");
        }
        row
    }

    fn saver_row(&self) -> Row {
        let choices = saver::CHOICES
            .iter()
            .map(|(key, label, tip)| Choice {
                id: format!("su-saver:{key}"),
                text: label.to_string(),
                tip: tip.to_string(),
                on: *key == self.saver,
                ..Choice::default()
            })
            .collect();
        Row {
            write: true,
            ..dropdown("su-saver", SAVER_LABEL, choices).tip(SAVER_LINE)
        }
    }
}

fn dropdown(id: &str, label: &str, choices: Vec<Choice>) -> Row {
    Row {
        id: id.to_string(),
        choices,
        ..Row::new(Kind::Choice, label)
    }
}

/// What of a switch's plan stays on the page: a command it runs, and why there
/// is nothing to save. The rest is Save's tooltip.
fn command_rows(plan: &Value) -> Vec<Row> {
    list(plan, "rows")
        .iter()
        .filter_map(|i| match s(i, "action") {
            "run" => Some(
                Row::text(s(i, "what"))
                    .icon("run")
                    .icon_tip("Save runs this"),
            ),
            "write" | "edit" | "copy" => None,
            _ => Some(Row::dim(&format!("Nothing to do: {}", s(i, "what")))),
        })
        .collect()
}

/// A line of the view's header that only says what is never listed: it is the
/// heading's tooltip. Any other (a policy that silences hooks, an AI with no
/// setup here) stays on the page.
fn aside(line: &str) -> bool {
    line.starts_with("No project is picked:") || line == view::NO_ADMIN
}

/// The mode a choices file's word means: anything but warn and deny is off.
fn mode_of(word: &str) -> &'static str {
    match word {
        "warn" => "warn",
        "deny" => "deny",
        _ => "off",
    }
}

/// The way back, on view however long the text is, and a plugin's details: a
/// counted part is a heading, and what one of its lines says after the name is
/// that line's tooltip.
fn details_rows(d: &Details) -> Vec<Row> {
    let mut r = vec![
        Row::button("su-back", "Back", true).icon("back"),
        Row::head(&d.name),
    ];
    for line in d.text.lines() {
        let part = |l: &str| {
            let n = l.strip_suffix(')').and_then(|l| l.rsplit_once(" ("));
            n.is_some_and(|(_, n)| !n.is_empty() && n.bytes().all(|b| b.is_ascii_digit()))
        };
        r.push(if line.trim().is_empty() {
            Row::gap()
        } else if let Some(item) = line.strip_prefix("  ") {
            match item.split_once(": ") {
                Some((name, what)) => Row::text(name).tip(what),
                None => Row::text(item),
            }
        } else if part(line) {
            Row::head(line)
        } else {
            Row::text(line)
        });
    }
    r
}

/// The tone of a row's state: what is in effect reads as text, what a rule
/// beats or a policy silences as a warning or dim.
fn tone_of(state: &str) -> Tone {
    match state {
        "in effect" => Tone::Normal,
        "deny wins" => Tone::Warn,
        _ => Tone::Dim,
    }
}

/// A plugin's detail with what the page shows already left out: the tick, or
/// the word *off*, says whether it is enabled, and a version is a version.
fn plugin_words(detail: &str, ticked: bool) -> String {
    let words = detail.split("; ").filter_map(|w| match w {
        "enabled" | "installed" => None,
        "disabled" => (!ticked).then_some("off"),
        _ => Some(w.strip_prefix("installed ").unwrap_or(w)),
    });
    words.collect::<Vec<_>>().join(", ")
}

/// A section's rows: what the view said of the whole (header), the files it
/// could not read (notes), then each row, its tooltip saying where it comes
/// from. The box of the row being switched shows what was picked.
fn view_rows(v: &Value, switching: Option<&Switching>) -> Vec<Row> {
    let mut r = Vec::new();
    for h in list(v, "header").iter().filter_map(Value::as_str) {
        if !aside(h) {
            r.push(Row::dim(h));
        }
    }
    for n in list(v, "notes") {
        r.push(Row::text(n.as_str().unwrap_or("")).tone(Tone::Warn));
    }
    let rows = list(v, "rows");
    if rows.is_empty() {
        r.push(Row::dim("None."));
        return r;
    }
    let section = s(v, "section");
    let claude = s(v, "ai") == Ai::Claude.id();
    for (at, i) in rows.iter().enumerate() {
        let (name, detail) = (s(i, "name"), s(i, "detail"));
        let (from, note) = (s(i, "from"), s(i, "note"));
        let state = s(i, "state");
        let switch = i.get("switch");
        // what tells one row from the next is on it; what describes it is in
        // its tooltip, before where it comes from
        let (mut text, mut words, mut tip) = (name.to_string(), Vec::new(), Vec::new());
        match section {
            "plugins" => words.push(plugin_words(detail, switch.is_some())),
            "permissions" | "files" => words.push(detail.to_string()),
            "skills" | "mcp" => tip.push(detail),
            _ if !detail.is_empty() => text = format!("{name}  -  {detail}"),
            _ => {}
        }
        // the user's own and in effect is what a row is unless it says
        // otherwise, and a tick says off
        let scope = s(i, "scope");
        if scope != "user" {
            words.push(scope.to_string());
        }
        if state != "in effect" && !(state == "off" && switch.is_some()) {
            words.push(state.to_string());
        }
        words.retain(|w| !w.is_empty());
        words.dedup();
        tip.push(note);
        tip.push(from);
        tip.retain(|t| !t.is_empty());
        // a row that can be switched is a tick: on when it is, its place in the
        // view what the tick names
        let mut row = match switch {
            Some(sw) => Row {
                write: true,
                ..Row::tick(
                    &format!("su-sw:{at}"),
                    &text,
                    switching
                        .filter(|w| w.is_of(sw))
                        .map_or(sw["on"].as_bool() == Some(true), |w| w.pick.on),
                )
            },
            None => Row::text(&text).tone(tone_of(state)),
        }
        .tip(&tip.join("\n"))
        .detail(&words.join(", "));
        // a plugin that is in effect has its details; a marketplace has none.
        // Another AI's are read from its folder, so one that is off has them too
        let key = match s(i, "folder") {
            "" if claude && state == "in effect" && !detail.starts_with("marketplace;") => name,
            folder if state == "in effect" || state == "off" => folder,
            _ => "",
        };
        if section == "plugins" && !key.is_empty() {
            let id = format!("su-details:{key}");
            row = row.with_act(&id, "info", "Details", true);
        }
        if section == "files" && !from.is_empty() {
            let id = format!("su-open:{from}");
            row = row.with_act(&id, "open", "Open in VS Code", true);
        }
        r.push(row);
    }
    r
}
