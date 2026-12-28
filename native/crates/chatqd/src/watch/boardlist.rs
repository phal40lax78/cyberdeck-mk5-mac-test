//! The compose acts that are about the board's own lists: `board`,
//! [Get-ChatqPhoneBoardAnswer](src/phone-board.ps1) out of the running
//! overlay's snapshot, or with none out of the scan the overlay's exe makes
//! ([phoneboard::build]); and `list`,
//! [Get-ChatqPhoneListAnswer](src/phone-board.ps1) out of the chat index
//! ([chatq_core::phonelist]), which the overlay's exe syncs first
//! ([super::panelexe]). The plan and the run of each are here, the
//! [Plan](super::boardact::Plan) arms in [super::boardact].

use super::Ctx;
use super::boardact::{Composed, Done, Plan};
use super::looping::{holds_of, lanes_of, parallel_in_force};
use super::panelexe::{self, End, Homes};
use super::probe;
use super::reply::Poller;
use super::replyact::Phone;
use super::runio::machine_name;
use super::spawn::home;
use chatq_core::askhook::gates;
use chatq_core::askhook::leftovers::{self, alive_by_process};
use chatq_core::config::read_config;
use chatq_core::jobs::get_jobs;
use chatq_core::json::{get, to_ps_string};
use chatq_core::live::procs;
use chatq_core::live::registry::{RegistryCache, live_sessions, read_registry, registry_dir};
use chatq_core::live::types::{Entry, Proc};
use chatq_core::phoneboard::{self, Board, Build, Header, Mark, Source};
use chatq_core::phonelist::{ListIn, Metas, build_list};
use chatq_core::random::random_name;
use chatq_core::replyconfig::{self, ReplyConfig};
use chatq_core::replystate::{self, Error as StateError};
use chatq_core::state::WatchState;
use chatq_core::time::{Instant, Zone};
use chatq_send::SystemEnv;
use chrono::{TimeDelta, Utc};
use serde_json::{Map, Value, json};
use std::cell::{OnceCell, RefCell};
use std::collections::HashMap;
use std::path::{Path, PathBuf};

/// A board judged and not yet sent, with what of the reply config its answer
/// takes.
pub struct Listing {
    from: From,
    new_mode: String,
    compose: bool,
    down_per_day: i32,
    hours: Option<f64>,
}

/// What the board of a [Listing] is made of.
enum From {
    /// the running overlay's snapshot, built already
    Overlay(Box<Board>),
    /// no overlay is running: the exe's scan, made after the save
    Scan { exe: PathBuf, homes: Homes },
}

/// A `list` judged, its sync and its build not yet done, with what of the
/// reply config its answer takes.
pub struct ListPlan {
    /// the exe that syncs the index first; None inside a run, which syncs
    /// nothing
    exe: Option<PathBuf>,
    homes: Homes,
    /// the chats read for the plan, not read again where unchanged
    metas: RefCell<Metas>,
    new_mode: String,
    compose: bool,
    down_per_day: i32,
    hours: Option<f64>,
}

impl Poller {
    /// `list`, judged before the save. None, which hands it over, where a
    /// list outside a run cannot have its index synced here
    /// (`CHATQ_ENGINE_INDEX=ps`, no exe, a sync refused before), where the
    /// list as the index stands now is in doubt, and off Windows. It starts
    /// no program.
    pub(super) fn plan_list(&mut self, ctx: &Ctx, rc: &ReplyConfig, quick: bool) -> Option<Plan> {
        self.planning(ctx)?;
        let decline = |why: &str| {
            ctx.dlog(&format!("list: not built here: {why}"));
            None
        };
        if !cfg!(windows) {
            return decline("not Windows");
        }
        let homes = Homes::read(&self.panel, &ctx.p.root);
        let mut exe = None;
        if !quick {
            if self.panel.says_ps("CHATQ_ENGINE_INDEX") {
                return decline("CHATQ_ENGINE_INDEX=ps");
            }
            let Some(found) = panelexe::exe(&ctx.p) else {
                return decline("the overlay's exe is not there");
            };
            if self.panel.index_refused.get() {
                return decline("its index sync failed before");
            }
            exe = Some(found);
        }
        let mut metas = Metas::default();
        if let Err(why) = list_of(ctx, &homes, &mut metas, true) {
            return decline(&why);
        }
        Some(Plan::List(Box::new(ListPlan {
            exe,
            homes,
            metas: RefCell::new(metas),
            new_mode: rc.new_mode.clone(),
            compose: rc.compose,
            down_per_day: rc.down_per_day,
            hours: rc.hours,
        })))
    }
}

/// The chats open now in `claude_home`, as
/// `Get-ChatqLiveSessions -RegistryOnly` has them; none where the registry or
/// the processes cannot be read.
fn open_sessions(ctx: &Ctx, claude_home: &Path) -> Vec<Entry> {
    let dir = registry_dir(&claude_home.to_string_lossy(), claude_home);
    let Ok(registry) = read_registry(&dir, &mut RegistryCache::default(), ctx.fl) else {
        return Vec::new();
    };
    if registry.is_empty() {
        return Vec::new();
    }
    let seam = ctx.seams.alive.map(|alive| move |_: &Entry| alive);
    let table = procs::table();
    if table.is_none() && seam.is_none() {
        ctx.dlog("list: no process table: no chat is shown open");
        return Vec::new();
    }
    let table = table.unwrap_or_default();
    let table = table.into_iter().map(|p| (p.pid, p)).collect();
    let seam = seam.as_ref().map(|s| s as &dyn Fn(&Entry) -> bool);
    live_sessions(registry, &table, Zone::Local, seam, &machine_name(), ctx.fl)
}

/// [build_list] over the machine as it is now.
fn list_of(ctx: &Ctx, homes: &Homes, metas: &mut Metas, strict: bool) -> Result<Board, String> {
    let live = open_sessions(ctx, &homes.claude);
    let list = ListIn {
        paths: &ctx.p,
        claude_home: &homes.claude,
        user_home: &homes.user,
        gemini_home: &homes.gemini,
        live: &live,
        fl: ctx.fl,
        zone: Zone::Local,
    };
    build_list(&list, metas, strict)
}

impl Poller {
    /// `board`, judged before the save: built out of a fresh snapshot, or
    /// with none left to the exe's scan. None, which hands it over, on a
    /// failed lane scan or something in the files only PowerShell reads as it
    /// does, and with no snapshot off Windows, with no exe or with a scan
    /// refused before. It starts no program.
    pub(super) fn plan_board(&mut self, ctx: &Ctx, now: Instant) -> Option<Plan> {
        let (_, _, env) = self.planning(ctx)?;
        let decline = |why: &str| {
            ctx.dlog(&format!("board: not built here: {why}"));
            None::<Plan>
        };
        let snap = match phoneboard::fresh_overlay(&ctx.p, now, ctx.fl) {
            Ok(snap) => snap,
            Err(why) => return decline(&why),
        };
        let rc: ReplyConfig = replyconfig::read_in(
            &read_config(&ctx.p.config(), ctx.fl),
            now,
            ctx.fl,
            Zone::Local,
        );
        let from = match snap {
            Some(snap) => {
                match board_of(ctx, snap, Source::Overlay, &env.claude_home, rc.links, now) {
                    Ok(board) => From::Overlay(Box::new(board)),
                    Err(why) => return decline(&why),
                }
            }
            None => {
                if !cfg!(windows) {
                    return decline("no fresh overlay, and not Windows");
                }
                let Some(exe) = panelexe::exe(&ctx.p) else {
                    return decline("no fresh overlay, and its exe is not there");
                };
                if self.panel.scan_refused.get() {
                    return decline("its board scan failed before");
                }
                // built of no rows: every doubt of the queue, the lanes, the
                // settings and the tombstones is raised now, before the save
                let empty = json!({"rows": [], "recent": [], "header": {"usage": []},
                    "ui": {"windows": []}});
                let none = Map::new();
                let source = Source::Scan { cut_info: &none };
                if let Err(why) = board_of(ctx, empty, source, &env.claude_home, rc.links, now) {
                    return decline(&why);
                }
                let homes = Homes::read(&self.panel, &ctx.p.root);
                From::Scan { exe, homes }
            }
        };
        Some(Plan::Board(Box::new(Listing {
            from,
            new_mode: rc.new_mode,
            compose: rc.compose,
            down_per_day: rc.down_per_day,
            hours: rc.hours,
        })))
    }
}

/// [phoneboard::build] over `snap`, with the queue and the lanes as they are
/// now. Nothing is written.
fn board_of(
    ctx: &Ctx,
    snap: Value,
    source: Source,
    claude_home: &Path,
    links: bool,
    now: Instant,
) -> Result<Board, String> {
    let (fl, zone) = (ctx.fl, Zone::Local);
    let jobs = get_jobs(&ctx.p.queue_dir(), fl, zone);
    let Some(blocks) = lanes_of(ctx, &jobs, now) else {
        return Err("the lanes cannot be read here".into());
    };
    let (reserve, spare) = holds_of(&ctx.p, &jobs, now, fl);
    let ask_dir = ctx.p.ask_dir();
    let table = OnceCell::new();
    let alive = |r: &Value| {
        gates::alive_by_lock(r, &ask_dir).unwrap_or_else(|| {
            let table = table.get_or_init(|| {
                let all = procs::table().unwrap_or_default();
                all.into_iter()
                    .map(|p| (p.pid, p))
                    .collect::<HashMap<u32, Proc>>()
            });
            alive_by_process(r, table, fl, zone)
        })
    };
    let user_home = home(ctx);
    phoneboard::build(Build {
        paths: &ctx.p,
        snap,
        source,
        jobs: &jobs,
        blocks: &blocks,
        reserve: &reserve,
        spare: &spare,
        slots: parallel_in_force(ctx).0,
        claude_home,
        user_home: Path::new(&user_home),
        links,
        alive: &alive,
        now,
        fl,
        zone,
        culture: &ctx.culture,
    })
}

impl Poller {
    /// `seen` and `unseen`, judged now; None where PowerShell would throw.
    pub(super) fn plan_mark(
        &mut self,
        ctx: &Ctx,
        act: &str,
        payload: &Value,
        now: Instant,
    ) -> Option<Plan> {
        let (st, _, _) = self.planning(ctx)?;
        let h = to_ps_string(get(Some(payload), "h"));
        let pick = st.compose_pick(act, &h, now)?;
        let mark = phoneboard::mark(&ctx.p, act, &pick, now, ctx.fl).ok()?;
        Some(Plan::Mark(Box::new(mark)))
    }
}

impl Phone<'_, '_> {
    /// The verb for the overlay, and the words; only a refusal is pushed.
    pub(super) fn board_mark(&mut self, mark: &Mark) -> Result<Done, String> {
        if let Some(verb) = &mark.verb {
            phoneboard::overlay_command(&self.live.ctx.p, verb, Utc::now())
                .map_err(|e| format!("overlay-cmd: {e}"))?;
        }
        Ok(Done {
            ok: mark.ok,
            say: mark.say.clone(),
            push: None,
            job: None,
        })
    }

    /// The board down under the request's cid: one kept under 10 s ago again,
    /// with no new handles, else one built - out of the snapshot the plan
    /// built from, or of a scan - its handles saved first. No "-> " line and
    /// no ack: the board is the answer.
    pub(super) fn board_list(
        &mut self,
        w: &mut WatchState,
        c: &Composed,
        l: &Listing,
    ) -> Result<(), String> {
        let now = Utc::now();
        let kept = self
            .live
            .board_cache
            .as_ref()
            .filter(|(at, _)| now - *at < TimeDelta::seconds(10));
        let (at, mut body) = match kept {
            Some((at, body)) => (*at, body.clone()),
            None => match self.board_built(l, now) {
                Ok(body) => (now, body),
                Err(e) => {
                    self.log(&format!("board not built: {e}"));
                    let done = Done {
                        ok: false,
                        say: "the PC could not build its board".into(),
                        push: None,
                        job: None,
                    };
                    return self.compose_done(w, &c.cid, &c.act, c.budget, done);
                }
            },
        };
        let head = (l.new_mode.as_str(), l.compose, l.down_per_day);
        self.send_listing(c, &mut body, head)?;
        // the cut is kept with it, as PowerShell's cached body keeps its own
        self.live.board_cache = Some((at, body));
        Ok(())
    }

    /// `list`, saved: the index synced by the overlay's exe (not inside a
    /// run), the list built, its handles saved, and down under the request's
    /// cid. No "-> " line, no ack, and the board kept for a resend stays. A
    /// sync that fails leaves the index as it is.
    pub(super) fn phone_list(
        &mut self,
        w: &mut WatchState,
        c: &Composed,
        l: &ListPlan,
    ) -> Result<(), String> {
        let ctx = self.live.ctx;
        if let Some(exe) = &l.exe {
            let wait = self.live.panel.sync_wait.get();
            let args = panelexe::sync_args(&ctx.p.data, &l.homes);
            let end = panelexe::run(exe, &args, wait);
            // 1 is an index not saved, which the next sync may do. Any other
            // end would come again (3 a row format or a provider it does not
            // have, 64 arguments it does not read, 101 an exe from before the
            // verb, a crash on one transcript), and a hang would hold the
            // next one as long
            if !matches!(end, End::Exit(0 | 1)) {
                self.live.panel.index_refused.set(true);
            }
            if end != End::Exit(0) {
                ctx.dlog(&format!(
                    "list: the index was not synced ({})",
                    end.words(wait)
                ));
            }
        }
        let now = Utc::now();
        let built = list_of(ctx, &l.homes, &mut l.metas.borrow_mut(), false).and_then(|b| {
            self.register_handles(&b, l.hours, &l.homes.claude, now)
                .map_err(|e| e.to_string())
        });
        let mut body = match built {
            Ok(body) => body,
            Err(e) => {
                self.log(&format!("list not built: {e}"));
                let done = Done {
                    ok: false,
                    say: "the PC could not list its chats".into(),
                    push: None,
                    job: None,
                };
                return self.compose_done(w, &c.cid, &c.act, c.budget, done);
            }
        };
        let head = (l.new_mode.as_str(), l.compose, l.down_per_day);
        self.send_listing(c, &mut body, head)
    }

    /// A board's or a list's `body` down under the request's cid, its header
    /// filled in as it goes: `head` is the new chat's mode, whether the phone
    /// may compose, and the day's down messages.
    fn send_listing(
        &mut self,
        c: &Composed,
        body: &mut Value,
        (new_mode, compose, down_per_day): (&str, bool, i32),
    ) -> Result<(), String> {
        let ctx = self.live.ctx;
        let state = replystate::read(&ctx.p.replies(), ctx.fl, Zone::Local).ok();
        let host = machine_name();
        let tag = self.job.as_deref();
        let spent = self.live.sending(tag, None, |sender, carry| {
            sender.compose_body(carry, &c.cid, body, |cfg, body| {
                let head = Header {
                    paths: &ctx.p,
                    cfg,
                    cid: &c.cid,
                    host: &host,
                    new_mode,
                    compose,
                    down_per_day,
                    state: state.as_ref(),
                    now: Utc::now(),
                    fl: ctx.fl,
                    zone: Zone::Local,
                };
                phoneboard::complete_header(body, &head);
            })
        })?;
        if let Some(line) = spent {
            self.log(&line);
        }
        Ok(())
    }

    /// The board of `l` with its handles. A scan's is kept beside it, and one
    /// of the overlay's drops the scan kept.
    fn board_built(&mut self, l: &Listing, now: Instant) -> Result<Value, String> {
        match &l.from {
            From::Overlay(board) => {
                self.live.board_scan = None;
                self.board_handles(board, l.hours, now)
                    .map_err(|e| e.to_string())
            }
            From::Scan { exe, homes } => {
                let kept = self
                    .live
                    .board_scan
                    .take()
                    .filter(|(at, _)| now - *at < TimeDelta::seconds(40));
                let (at, snap) = match kept {
                    Some(kept) => kept,
                    None => (now, self.board_scan_run(exe, homes)?),
                };
                self.live.board_scan = Some((at, snap.clone()));
                let ctx = self.live.ctx;
                let cfg = read_config(&ctx.p.config(), ctx.fl);
                let links = replyconfig::read_in(&cfg, now, ctx.fl, Zone::Local).links;
                let cut_info = snap["cutInfo"].as_object().cloned().unwrap_or_default();
                let source = Source::Scan {
                    cut_info: &cut_info,
                };
                let claude_home = probe::claude_home(ctx);
                let board = board_of(ctx, snap, source, &claude_home, links, now)?;
                self.board_handles(&board, l.hours, now)
                    .map_err(|e| e.to_string())
            }
        }
    }

    /// The exe's `--board-scan`, its file read and removed. Any end but done
    /// and "not written" would come again, and a hang would hold the next one
    /// as long: the next board with no overlay is the step's.
    fn board_scan_run(&mut self, exe: &Path, homes: &Homes) -> Result<Value, String> {
        let ctx = self.live.ctx;
        let data = std::path::absolute(&ctx.p.data).unwrap_or_else(|_| ctx.p.data.clone().into());
        let out = data.join("native").join("board-scan.json");
        // one a watcher killed mid-read left is not this ask's
        let _ = std::fs::remove_file(&out);
        let wait = self.live.panel.scan_wait.get();
        let end = panelexe::run(exe, &panelexe::scan_args(&ctx.p.data, homes, &out), wait);
        if !matches!(end, End::Exit(0 | 1)) {
            self.live.panel.scan_refused.set(true);
        }
        let text = std::fs::read_to_string(&out);
        let _ = std::fs::remove_file(&out);
        if end != End::Exit(0) {
            return Err(format!("the board scan: {}", end.words(wait)));
        }
        text.ok()
            .and_then(|t| serde_json::from_str::<Value>(&t).ok())
            .filter(|s| s["rows"].is_array())
            .ok_or_else(|| "the board scan wrote nothing readable".into())
    }

    /// The tidy of `data/ask/` once a minute, the handles registered
    /// ([Register-ChatqPicks](src/phone-board.ps1)) and put into the body.
    fn board_handles(
        &mut self,
        board: &Board,
        hours: Option<f64>,
        now: Instant,
    ) -> Result<Value, StateError> {
        let ctx = self.live.ctx;
        let (fl, zone) = (ctx.fl, Zone::Local);
        let tidy = self
            .live
            .ask_tidied_at
            .is_none_or(|at| now - at > TimeDelta::seconds(60));
        if tidy {
            self.live.ask_tidied_at = Some(now);
            leftovers::sweep(&ctx.p.ask_dir(), now, fl, zone);
        }
        self.register_handles(board, hours, &probe::claude_home(ctx), now)
    }

    /// The handles of `board` registered
    /// ([Register-ChatqPicks](src/phone-board.ps1)) for `hours` and put into
    /// its body.
    fn register_handles(
        &mut self,
        board: &Board,
        hours: Option<f64>,
        claude_home: &Path,
        now: Instant,
    ) -> Result<Value, StateError> {
        let ctx = self.live.ctx;
        let (fl, zone) = (ctx.fl, Zone::Local);
        let hours = hours.filter(|h| *h != 0.0).unwrap_or(12.0);
        let mut items = board.items.clone();
        for (_, pick) in &mut items {
            replystate::pick_len(pick, claude_home, fl);
        }
        let env = SystemEnv::new(&ctx.p, fl);
        let mut name = || {
            let mut bytes = [0u8; 6];
            chatq_send::Env::random(&env, &mut bytes);
            random_name(&bytes)
        };
        let map = replystate::use_state(&ctx.p, hours, now, fl, zone, |s| {
            s.register_picks(&items, now, hours, &mut name)
        })?;
        let mut body = board.body.clone();
        phoneboard::set_handles(&mut body, &map);
        Ok(body)
    }
}
