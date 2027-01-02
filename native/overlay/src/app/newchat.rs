//! Whose new chat: the "+" and the "(new chat)" row open the AI opened last,
//! and the card a rest on them brings (card/newchat.rs) has every AI
//! installed here, each in VS Code or in a terminal as it was last set. Both
//! are kept in overlay-state.json (Place).

use std::time::{Duration, Instant};

use chatq_core::provider::Cli;
use chatq_overlay_collect::new_ai::{self, NewAi};
use serde_json::json;

use super::App;
use crate::card::newchat::{AI, IN_CODE, IN_TERMINAL, View};
use crate::model::{self, Rect};
use crate::sound::Slot;
use crate::{chip, hud};

/// How long what is installed is taken to stand.
const LOOKED: Duration = Duration::from_secs(60);

/// The AIs installed, and when they were looked for.
#[derive(Default)]
pub(super) struct NewAis {
    found: Vec<NewAi>,
    at: Option<Instant>,
}

impl App {
    /// What is installed looked for, unless it was just now.
    pub(super) fn new_look(&mut self) {
        if self.new_ais.at.is_none_or(|t| t.elapsed() >= LOOKED) {
            self.new_ais = NewAis {
                found: installed(),
                at: Some(Instant::now()),
            };
        }
    }

    /// The AI a click on the "+" opens: the one opened last, while it is
    /// installed, else the card's first. Claude with none known.
    pub(super) fn new_last(&self) -> Cli {
        let found = &self.new_ais.found;
        self.st
            .new_ai
            .filter(|c| found.is_empty() || found.iter().any(|a| a.cli == *c))
            .or(found.first().map(|a| a.cli))
            .unwrap_or(Cli::Claude)
    }

    /// Whether `cli`'s new chat opens in a terminal: as it was set, where it
    /// is installed there; the other place where it is not.
    pub(super) fn new_terminal(&self, cli: Cli) -> bool {
        let set = self.st.new_terminal.contains(&cli);
        match self.new_ais.found.iter().find(|a| a.cli == cli) {
            Some(a) if set => a.terminal,
            Some(a) => !a.code,
            None => set,
        }
    }

    /// The card's.
    pub(super) fn new_view(&self) -> View {
        let last = self.new_last();
        let at = self.card.new_at.unwrap_or(last);
        View {
            ais: self.new_ais.found.clone(),
            last,
            at,
            terminal: self.new_terminal(at),
        }
    }

    /// The F key's name by a "(new chat)" row.
    pub(super) fn new_key_name(&self) -> &'static str {
        match self.new_last() {
            Cli::Claude => "New Claude chat",
            Cli::Codex => "New Codex chat",
            Cli::Antigravity => "New Antigravity chat",
            Cli::CopilotCli => "New Copilot chat",
        }
    }

    /// The row whose new-chat card is up: its key and folder.
    pub(super) fn new_card(&self) -> Option<(String, String)> {
        let e = self.chip.entry.as_ref()?;
        (model::row_new(&e.row) && !self.chip.key().is_empty())
            .then(|| (e.key.clone(), model::s(&e.row, "cwd")))
    }

    /// The pointer come onto one of the card's parts: an AI's button has the
    /// foot say that AI's place, which stays as the pointer goes on to it.
    pub(super) fn new_over(&mut self, id: &str) {
        let Some(cli) = id.strip_prefix(AI).and_then(Cli::named) else {
            return;
        };
        if self.card.new_at != Some(cli) {
            self.sound(Slot::Hover);
            self.card.new_at = Some(cli);
            self.layout(self.pos[super::PANEL]);
        }
    }

    /// A part of it clicked (or the drive's `click <id>`): a place is set for
    /// the AI the foot names and the card stays; an AI is opened in its
    /// place, and is the "+"'s from now.
    pub(super) fn new_click(&mut self, id: &str) {
        let Some((key, cwd)) = self.new_card() else {
            return;
        };
        if let Some(cli) = id.strip_prefix(AI).and_then(Cli::named) {
            if cwd.trim().is_empty() {
                return;
            }
            self.sound(Slot::Press);
            if self.opening.is_none() && self.st.new_ai != Some(cli) {
                self.st.new_ai = Some(cli);
                self.save_place();
            }
            self.new_chat_by(&cwd, &key, cli);
            self.pull_opening(&key);
            self.new_opened(&key);
            return;
        }
        let terminal = match id {
            IN_TERMINAL => true,
            IN_CODE => false,
            _ => return,
        };
        let at = self.card.new_at.unwrap_or(self.new_last());
        self.sound(Slot::Press);
        self.st.new_terminal.retain(|c| *c != at);
        if terminal {
            self.st.new_terminal.push(at);
        }
        self.save_place();
        self.layout(self.pos[super::PANEL]);
    }

    /// The card gone once the chat asked of `key` is opening, its "+" a
    /// wheel; kept where another open was running.
    pub(super) fn new_opened(&mut self, key: &str) {
        if self.wheel() == Some(key) {
            self.hide_chip();
        }
    }

    /// The "+" on show in Panel view as the chip's rows, so that a rest on
    /// one brings the card: a divider's, and the slot's held open.
    pub(super) fn plus_entries(&self, keep: &dyn Fn(&Rect) -> bool) -> Vec<chip::Entry> {
        if self.hud_shown {
            return Vec::new();
        }
        let held = self.pull_open.as_ref().map(|o| o.group.as_str());
        self.panel_prims()
            .iter()
            .filter(|p| p.kind == 3)
            .filter_map(|p| {
                let id: &str = &p.id;
                let group = id
                    .strip_prefix("plus:")
                    .or_else(|| held.filter(|g| *g == id))?;
                let rect = self.prim_rect(p);
                if !keep(&rect) {
                    return None;
                }
                let g = hud::folder_groups(&self.snap)
                    .into_iter()
                    .find(|g| hud::new_key(&g.key) == group)
                    .filter(|g| !g.cwd.trim().is_empty())?;
                Some(chip::Entry {
                    key: group.to_string(),
                    row: json!({
                        "key": group, "kind": "newchat", "cwd": g.cwd, "project": g.name,
                    }),
                    rect,
                    tile: None,
                    quest: false,
                })
            })
            .collect()
    }
}

#[cfg(not(test))]
fn installed() -> Vec<NewAi> {
    new_ai::installed()
}

/// All four, each in both places: a test's card is not this PC's.
#[cfg(test)]
fn installed() -> Vec<NewAi> {
    let all = new_ai::ALL.into_iter();
    all.map(|cli| NewAi {
        cli,
        code: true,
        terminal: true,
    })
    .collect()
}
