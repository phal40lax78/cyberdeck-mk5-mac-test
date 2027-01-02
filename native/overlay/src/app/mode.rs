// How much of Character view's HUD is up beside the character: the mode key
// at the work area's bottom right (modekey.rs) goes through Show, Mini and
// Hide, and the bar's Collapse puts all of it away for Panel view's strip,
// which then stands beside the character in a window of its own. The mode
// and the fold last in overlay-state.json (Place). The projects folded in the
// quest list are here too.

use super::{App, COUNT, MODE, STRIP, pulse_at, rect_of};
use crate::modekey::{self, HudMode};
use crate::model::{self, Rect, eq};
use crate::{chip, panel, scene, ui, win32};
use slint::ComponentHandle;

/// The strip in from the character's art, units.
const STRIP_GAP: f64 = 10.0;

impl App {
    /// Character view's HUD is up: neither collapsed nor hidden by the mode
    /// key. The character and its speech box stand without it.
    pub(super) fn hud_up(&self) -> bool {
        !self.st.collapsed && self.st.mode != HudMode::Hide
    }

    /// The mode key drawn and put at the work area's bottom right. True while
    /// it shows: Character view, the overlay shown, no view switch under way.
    pub(super) fn mode_layout(&mut self, to: &mut [(i32, i32); COUNT]) -> bool {
        if !self.shown || self.fx.is_some() || !self.hud_shown {
            return false;
        }
        let k = modekey::build(
            &modekey::In {
                mode: self.st.mode,
                lone: !self.hud_up(),
                over: self.mode_over,
                opacity: self.opacity(),
            },
            &self.m,
        );
        self.size_units(MODE, k.w, modekey::H);
        self.region(MODE, &[k.on]);
        scene::show(&self.scenes[MODE], k.prims);
        let sc = f64::from(self.scenes[MODE].window().scale_factor());
        to[MODE] = modekey::corner(rect_of(self.work), self.sizes[MODE], sc);
        true
    }

    /// The mode key lets clicks through until the pointer has rested on it as
    /// long as a hover card takes (App::delay); then it takes them till the
    /// pointer leaves, and the words of one with nothing up come. A click
    /// meant for the window under it starts the rest anew. By the pointer's
    /// place, not the key's own enter and leave, which a window that lets
    /// clicks through never gets.
    pub(super) fn mode_check(&mut self, at: Option<(i32, i32)>) {
        let here = self.popup.is_none()
            && self.drag.is_none()
            && at.is_some_and(|at| self.visible[MODE] && self.on_region(MODE, at));
        let now = self.ms();
        if !here {
            self.mode_at = None;
        } else if !self.mode_over && self.drive.is_none() && win32::buttons() != (false, false) {
            self.mode_at = Some(now);
        }
        let on = here
            && (self.mode_over || (now - *self.mode_at.get_or_insert(now)) as f64 >= self.delay());
        // asked again while on it, as App::title_check
        if on || self.mode_over {
            win32::take_pointer(self.h(MODE), on);
        }
        if on != self.mode_over {
            self.mode_over = on;
            self.layout(self.pos[super::PANEL]);
        }
    }

    /// The mode key's: a click goes to the next mode, a right click is the
    /// menu's, as elsewhere.
    pub(super) fn mode_hit(&mut self, kind: &str) {
        match kind {
            "right" => self.open_menu(false),
            "up" if self.cursor().is_some_and(|at| self.on_region(MODE, at)) => self.mode_click(),
            _ => {}
        }
    }

    /// The next mode; collapsed, the HUD back in the mode it had.
    fn mode_click(&mut self) {
        if self.st.collapsed {
            self.set_collapsed(false);
            return;
        }
        self.st.mode = self.st.mode.next();
        (self.gauges_open, self.quests_open) = (false, false);
        self.hide_chip();
        self.save_place();
        self.redraw();
    }

    /// A project of the quest list (a `hud::new_key`) folded to its title, or
    /// opened again.
    pub(super) fn fold_project(&mut self, key: &str) {
        if !self.st.folded.remove(key) {
            self.st.folded.insert(key.to_string());
        }
        self.hide_chip();
        self.save_place();
        self.redraw();
    }

    /// Mini mode's clocks: the whole quest list in their place while the
    /// pointer is on them, then while it is on the list, or a card a row of
    /// it brought is up (the way to the card included, the chip's grace). A
    /// change draws the window anew. The menu open, it stays as it is.
    pub(super) fn quests_check(&mut self, at: Option<(i32, i32)>) {
        if at.is_some() && self.popup.is_some() {
            return;
        }
        let open = self.hud_shown
            && self.st.mode == HudMode::Mini
            && self.visible[super::QUESTS]
            && self.drag.is_none()
            && at.is_some_and(|at| {
                self.win_rect(super::QUESTS).holds(at.0, at.1)
                    || self.chip.entry.as_ref().is_some_and(|e| self.in_quests(e))
            });
        if open != self.quests_open {
            self.quests_open = open;
            if self.hud_shown {
                self.redraw();
            }
        }
    }

    /// Panel view's strip in Character view, while the HUD is collapsed: at
    /// the right of the character's art, level with its top, or at its left
    /// where the screen ends first. True while it shows.
    pub(super) fn strip_layout(&mut self, to: &mut [(i32, i32); COUNT]) -> bool {
        self.strip_items.clear();
        if !self.shown || self.fx.is_some() || !self.hud_shown || !self.st.collapsed {
            return false;
        }
        let b = panel::build(
            &panel::Input {
                snap: &self.snap,
                look: self.look(),
                collapsed: true,
                max_rows: 0,
                recent: 0,
                cap: None,
                now_ms: ui::epoch_ms(),
                opacity: self.opacity(),
                pulse: pulse_at(self.spinning(), self.ms()),
                still: !self.motion,
                swipe: None,
                opening: None,
                pull: None,
                over: None,
            },
            &self.m,
        );
        self.size_units(STRIP, b.width, b.height);
        self.region(STRIP, &[[0.0, 0.0, b.width, b.height]]);
        scene::show(&self.scenes[STRIP], b.prims);
        let (w, h) = self.sizes[STRIP];
        let sc = f64::from(self.scenes[STRIP].window().scale_factor());
        let gap = (STRIP_GAP * sc).round() as i32;
        let work = rect_of(self.work);
        to[STRIP] = beside(self.art_px(), (w, h), gap, work);
        self.strip_items = b.items;
        true
    }

    /// A rect of the strip's window's units, in screen pixels.
    pub(super) fn strip_rect(&self, q: [f64; 4]) -> Rect {
        let (sx, sy) = self.pos[STRIP];
        let sc = f64::from(self.scenes[STRIP].window().scale_factor());
        let r = |v: f64| (v * sc).round() as i32;
        Rect::new(sx + r(q[0]), sy + r(q[1]), r(q[2]), r(q[3]))
    }

    /// The chip's entry is a gauge of the strip beside the character, by key
    /// and rect.
    pub(super) fn in_strip(&self, e: &chip::Entry) -> bool {
        self.hud_shown
            && self.visible[STRIP]
            && self
                .strip_items
                .iter()
                .any(|it| eq(&it.key, &e.key) && self.strip_rect(it.rect) == e.rect)
    }
}

/// Where a window `w` by `h` stands beside `art`: `gap` off its right, its
/// top the art's, or off its left where `work` ends first; inside `work`.
fn beside(art: Rect, (w, h): (i32, i32), gap: i32, work: Rect) -> (i32, i32) {
    let right = art.right() + gap;
    let x = if right + w > work.right() {
        art.x - gap - w
    } else {
        right
    };
    model::inside(x, art.y, w, h, work)
}

#[cfg(test)]
mod tests {
    use super::super::{CARD, DONE, FLAT, GAUGE, LOAD, LOG, PANEL, QUESTS, SAY, read_place};
    use super::*;
    use crate::hud;
    use serde_json::json;

    /// Character view on a 1920x1040 work area, the stage at (700, 400), a
    /// gauge and three chats in two projects, laid out but never shown.
    fn mode_app(name: &str) -> App {
        let mut a = super::super::test_app(name);
        (a.started, a.shown, a.placed) = (true, true, true);
        a.cloak = true;
        a.hud_shown = true;
        a.st.disguise = None;
        a.drive = Some(a.data.join("drive"));
        let screen = |bottom| crate::win32::RECT {
            left: 0,
            top: 0,
            right: 1920,
            bottom,
        };
        (a.monitor, a.work) = (screen(1080), screen(1040));
        a.pos[PANEL] = (700, 400);
        let chat = |key: &str, status: &str, cwd: &str| {
            json!({ "key": key, "kind": "session", "provider": "claude", "status": status,
                "cwd": cwd, "title": key })
        };
        let usage = json!([{ "provider": "claude", "status": "2m ago", "windows": [
            { "label": "5h", "percent": 30, "severity": "normal" }] },
            { "provider": "codex", "status": "2m ago", "spentAt": ui::epoch_ms(), "windows": [
            { "label": "5h", "percent": 10, "severity": "normal" }] }]);
        a.snap = json!({ "schema": 1, "header": { "usage": usage }, "rows": [
            chat("a", "idle", "C:/w/atlas"),
            chat("b", "busy", "C:/w/forge"),
            chat("c", "waiting", "C:/w/forge"),
        ] })
        .into();
        draw(&mut a);
        a
    }

    /// App::redraw draws nothing before a snapshot was taken: by hand.
    fn draw(a: &mut App) {
        a.redraw_hud(ui::epoch_ms());
        a.layout(a.pos[PANEL]);
    }

    /// The middle of a window.
    fn middle(a: &App, i: usize) -> (i32, i32) {
        let r = a.win_rect(i);
        (r.x + r.w / 2, r.y + r.h / 2)
    }

    /// The pointer at `at` on the key, there long enough to be taken.
    fn rest(a: &mut App, at: (i32, i32)) {
        a.mode_check(Some(at));
        a.mode_at = a.mode_at.map(|t| t - a.delay() as i64);
        a.mode_check(Some(at));
    }

    /// A click on the mode key, the pointer on its disc.
    fn click(a: &mut App) {
        let r = a.win_rect(MODE);
        a.fake = Some((r.right() - r.h / 2, r.y + r.h / 2));
        a.hit(MODE, "mode", "down");
        a.hit(MODE, "mode", "up");
        draw(a);
    }

    /// The key goes Show, Mini, Hide and round again, and the state on disk
    /// goes with it. Hide leaves the character and its speech box alone.
    #[test]
    fn the_key_goes_through_the_modes() {
        let mut a = mode_app("mode-round");
        assert!(a.visible[MODE] && a.visible[GAUGE] && a.visible[QUESTS]);
        assert_eq!(a.quest_items.len(), 3);
        for mode in [HudMode::Mini, HudMode::Hide, HudMode::Show] {
            click(&mut a);
            assert_eq!(a.st.mode, mode);
            let kept = super::super::read_json(&a.data.join("overlay-state.json"));
            assert_eq!(read_place(&kept).mode, mode);
            let up = mode != HudMode::Hide;
            assert_eq!((a.visible[GAUGE], a.visible[QUESTS]), (up, up), "{mode:?}");
            assert!(a.visible[MODE] && !a.visible[STRIP] && a.hud_on());
        }
        // let go off it, it is no click
        a.fake = Some((10, 10));
        a.hit(MODE, "mode", "up");
        assert_eq!(a.st.mode, HudMode::Show);
    }

    /// Collapsed, the HUD is away in any mode and the strip stands right of
    /// the character, its gauges the chip's; the key brings the HUD back in
    /// the mode it had. Panel view has neither window.
    #[test]
    fn collapse_leaves_the_character_and_the_strip() {
        for mode in [HudMode::Show, HudMode::Mini, HudMode::Hide] {
            let mut a = mode_app("mode-collapse");
            a.st.mode = mode;
            a.set_collapsed(true);
            draw(&mut a);
            assert!(a.visible[STRIP] && a.visible[MODE], "{mode:?}");
            for i in [GAUGE, QUESTS, DONE, LOG, FLAT, LOAD] {
                assert!(!a.visible[i], "{mode:?}: {i}");
            }
            let (art, strip) = (a.art_px(), a.win_rect(STRIP));
            assert_eq!((strip.x, strip.y), (art.right() + 10, art.y));
            let es = a.entries();
            assert!(!es.is_empty() && es.iter().all(|e| a.in_strip(e)));
            assert!(es.iter().all(|e| a.entry_frame(e) == strip));
            click(&mut a);
            assert!(!a.st.collapsed && !a.visible[STRIP]);
            assert_eq!(a.st.mode, mode);
            a.set_collapsed(true);
            draw(&mut a);
            a.hud_shown = false;
            a.layout(a.pos[PANEL]);
            assert!(!a.visible[STRIP] && !a.visible[MODE], "Panel view");
            assert!(a.entries().iter().all(|e| !a.in_strip(e)));
        }
    }

    /// The strip takes a press as Panel view's does: let go unmoved on a
    /// gauge it asks for usage, and a drag of it moves the character.
    #[test]
    fn the_strip_works_as_panel_views_does() {
        let mut a = mode_app("mode-strip");
        a.set_collapsed(true);
        draw(&mut a);
        let e = a.entries().remove(0);
        a.fake = Some((e.rect.x + 2, e.rect.y + 2));
        a.hit(STRIP, &e.key, "down");
        assert!(a.drag.is_some(), "a press may become the stage's move");
        a.end_drag();
        assert!(a.spinning(), "unmoved: usage asked for");
    }

    /// The strip keeps to the work area: left of the art where the screen
    /// ends first, and never past its top or foot.
    #[test]
    fn the_strip_stays_on_the_screen() {
        let work = Rect::new(0, 0, 1000, 800);
        let at = |x, y| beside(Rect::new(x, y, 100, 120), (136, 100), 10, work);
        assert_eq!(at(300, 200), (410, 200));
        assert_eq!(at(800, 200), (654, 200), "at its left");
        assert_eq!(at(300, 750), (410, 700), "up from the foot");
        assert_eq!(at(300, -40), (410, 0));
    }

    /// The words of a key with nothing up come and go with the pointer.
    #[test]
    fn a_lone_keys_words_come_under_the_pointer() {
        let mut a = mode_app("mode-words");
        a.st.mode = HudMode::Hide;
        draw(&mut a);
        let words = |a: &App| {
            use slint::Model;
            a.scenes[MODE].get_prims().iter().any(|p| p.kind == 1)
        };
        assert!(!words(&a));
        let r = a.win_rect(MODE);
        // where the words will be, nothing takes the pointer yet
        rest(&mut a, (r.x + 4, r.y + r.h / 2));
        assert!(!words(&a));
        rest(&mut a, (r.right() - r.h / 2, r.y + r.h / 2));
        assert!(words(&a));
        a.mode_check(Some((r.x + 4, r.y + r.h / 2)));
        assert!(words(&a), "and stay over the words");
        a.mode_check(None);
        assert!(!words(&a));
    }

    /// A click goes through the key to what is under it until the pointer has
    /// rested there, in every mode, and again once it has left.
    #[test]
    fn the_key_lets_clicks_through_until_a_rest() {
        let mut a = mode_app("mode-through");
        for mode in [HudMode::Show, HudMode::Mini, HudMode::Hide] {
            a.st.mode = mode;
            draw(&mut a);
            let r = a.win_rect(MODE);
            let at = (r.right() - r.h / 2, r.y + r.h / 2);
            a.mode_check(Some(at));
            assert!(!a.mode_over, "{mode:?}: just come");
            rest(&mut a, at);
            assert!(a.mode_over, "{mode:?}: rested");
            a.mode_check(Some((10, 10)));
            assert!(!a.mode_over, "{mode:?}: left");
            a.mode_check(Some(at));
            assert!(!a.mode_over, "{mode:?}: the next rest is its own");
            a.mode_check(None);
        }
    }

    /// Mini mode: one small gauge and the clocks, no rows to find; the
    /// pointer on either brings that one whole, and off it they go back.
    #[test]
    fn mini_opens_under_the_pointer() {
        let mut a = mode_app("mode-mini");
        a.st.mode = HudMode::Mini;
        draw(&mut a);
        let shut = |a: &App| {
            assert!(a.quest_items.is_empty() && a.visible[QUESTS]);
            assert_eq!(a.gauge_items.len(), 1);
            assert!(!a.quests_open && !a.gauges_open);
        };
        shut(&a);
        let small = a.win_rect(QUESTS);
        let on = middle(&a, QUESTS);
        a.quests_check(Some(on));
        draw(&mut a);
        assert_eq!(a.quest_items.len(), 3);
        assert!(a.gauge_items.len() == 1, "the gauge stays small");
        let whole = a.win_rect(QUESTS);
        assert!(whole.w > small.w && whole.h >= small.h);
        // the visor bends each by its own size, a pixel apart
        assert_eq!(whole.right(), small.right());
        assert!((whole.y - small.y).abs() <= 1);
        // off the list, the card of one of its rows holds it
        let e = a.entries().into_iter().find(|e| e.quest).unwrap();
        a.chip.entry = Some(e);
        a.quests_check(Some((10, 900)));
        assert!(a.quests_open);
        a.chip.entry = None;
        a.quests_check(Some((10, 900)));
        draw(&mut a);
        shut(&a);
        // the gauges: anywhere on the small one, corners too, brings both
        let r = a.gauge_rect(a.gauge_items[0].rect);
        for at in [
            middle(&a, GAUGE),
            (r.x, r.y),
            (r.right() - 1, r.bottom() - 1),
        ] {
            a.gauges_check(Some(at));
            draw(&mut a);
            assert_eq!(a.gauge_items.len(), 2);
            a.gauges_check(Some(at));
            assert!(a.gauges_open, "it does not flicker at {at:?}");
            a.gauges_check(None);
            draw(&mut a);
            shut(&a);
        }
    }

    /// The chevron: the pointer on a title brings it, a click on it folds
    /// that project alone, another opens it again, and the state keeps it.
    #[test]
    fn the_chevron_folds_one_project() {
        let mut a = mode_app("mode-fold");
        assert!(a.quest_folds.is_empty(), "none at rest");
        let title = |a: &App, cwd: &str| {
            let of = |k: &str| {
                hud::folder_groups(&a.snap)
                    .iter()
                    .any(|g| g.key == k && g.cwd == cwd)
            };
            let spot = a
                .quest_spots
                .iter()
                .find(|(k, sp, _)| *sp == crate::card::Spot::Top && of(k));
            let r = a.quest_rect(spot.expect("its title").2);
            (r.x + 20, r.y + r.h / 2)
        };
        let press = |a: &mut App| {
            let at = title(a, "C:/w/forge");
            a.quest_new_check(Some(at));
            draw(a);
            let (key, r) = a.quest_folds[0].clone();
            let r = a.quest_rect(r);
            a.fake = Some((r.x + r.w / 2, r.y + r.h / 2));
            a.title_check(a.fake);
            assert!(a.title_over, "the window takes the click there");
            let id = format!("fold:{key}");
            a.hit(QUESTS, &id, "down");
            a.hit(QUESTS, &id, "up");
            draw(a);
        };
        press(&mut a);
        let keys = |a: &App| -> Vec<String> {
            let rows = a.quest_items.iter().filter(|i| !i.key.starts_with("new:"));
            rows.map(|i| i.key.clone()).collect()
        };
        assert_eq!(keys(&a), ["a"], "forge's two rows are folded away");
        let kept = super::super::read_json(&a.data.join("overlay-state.json"));
        assert_eq!(read_place(&kept).folded, a.st.folded);
        assert_eq!(a.st.folded.len(), 1);
        press(&mut a);
        assert_eq!(keys(&a).len(), 3);
        assert!(a.st.folded.is_empty());
    }

    /// With the HUD away nothing of it plays: a banner on waits, one that
    /// comes waits its turn, and both go on once it is back. The speech box
    /// has no part in it.
    #[test]
    fn a_banner_waits_for_the_hud() {
        let mut a = mode_app("mode-banner");
        let now = ui::epoch_ms();
        a.done_start("a");
        a.redraw_hud(now + 500);
        a.st.mode = HudMode::Hide;
        a.failed_start("b");
        a.redraw_hud(now + 1000);
        a.layout(a.pos[PANEL]);
        assert!(!a.visible[DONE] && a.banner.is_some());
        a.redraw_hud(now + 600_000);
        assert_eq!(a.banner_held, Some(now + 1000), "held from the first");
        a.st.mode = HudMode::Show;
        a.redraw_hud(now + 600_100);
        a.layout(a.pos[PANEL]);
        assert!(a.visible[DONE] && a.banner_held.is_none());
        assert_eq!(a.banner.as_ref().unwrap().1, "a", "the first goes on");
        assert_eq!(a.banners.len(), 1, "the other after it");
    }

    /// The mode and the folds of a state that has none, or words that are
    /// none, are the whole HUD with nothing folded.
    #[test]
    fn an_old_state_shows_the_whole_hud() {
        for v in [json!({}), json!({ "mode": "minimize", "folded": 7 })] {
            let st = read_place(&v);
            assert!(st.mode == HudMode::Show && st.folded.is_empty(), "{v}");
        }
        let st = read_place(&json!({ "mode": "mini", "folded": ["new:1", 7] }));
        assert_eq!(st.mode, HudMode::Mini);
        assert_eq!(st.folded.into_iter().collect::<Vec<_>>(), ["new:1"]);
    }

    /// The key's window is under the card and the speech box, whose rows may
    /// reach it, and the quest list ends over it.
    #[test]
    fn the_list_ends_over_the_key() {
        let order = super::super::stack_order(true);
        let at = |i: usize| order.iter().position(|&w| w == i).unwrap();
        assert!(at(CARD) < at(MODE) && at(SAY) < at(MODE));
        let mut a = mode_app("mode-room");
        let chat = |i: usize| {
            json!({ "key": format!("s{i}"), "kind": "session", "provider": "claude",
                "status": "idle", "cwd": "C:/w/atlas", "title": format!("chat {i}") })
        };
        a.snap = json!({ "schema": 1, "rows": (0..80).map(chat).collect::<Vec<_>>() }).into();
        for mode in [HudMode::Show, HudMode::Mini] {
            a.st.mode = mode;
            draw(&mut a);
            let (list, key) = (a.win_rect(QUESTS), a.win_rect(MODE));
            assert!(list.bottom() <= key.y, "{mode:?}: {list:?} {key:?}");
            assert!(list.h > 600, "{mode:?}: and fills the room it has");
        }
    }
}
