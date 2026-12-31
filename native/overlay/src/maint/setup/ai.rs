// Whose setup the AI setup page shows (docs/maintenance-spec.md 7.2). Copilot
// is one entry for two places: Copilot CLI and Copilot's chats in VS Code read
// the same `~/.copilot`.

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Ai {
    #[default]
    Claude,
    Codex,
    Antigravity,
    Copilot,
}

impl Ai {
    pub const ALL: [Ai; 4] = [Ai::Claude, Ai::Codex, Ai::Antigravity, Ai::Copilot];

    pub fn id(self) -> &'static str {
        match self {
            Ai::Claude => "claude",
            Ai::Codex => "codex",
            Ai::Antigravity => "antigravity",
            Ai::Copilot => "copilot",
        }
    }

    pub fn label(self) -> &'static str {
        match self {
            Ai::Claude => "Claude Code",
            Ai::Codex => "Codex",
            Ai::Antigravity => "Antigravity",
            Ai::Copilot => "Copilot",
        }
    }

    pub fn of(id: &str) -> Option<Ai> {
        Ai::ALL.into_iter().find(|a| a.id() == id)
    }
}
