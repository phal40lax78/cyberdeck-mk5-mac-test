// The README's and the Marketplace page's frames of the overlay, drawn off
// screen from made-up chats by the code that draws the real one:
//
//   docs/demo-overlay.png     Panel view, a chat's card beside it
//   docs/demo-themes.png      the panel in each of THEMES, side by side
//   docs/demo-adapts.png      demo-overlay.png going through THEMES (animated)
//   docs/demo-character.png   Character view, in the pack CHATQ_FRAME_SKIN
//                             names, else the built-in character
//   docs/demo-console.png     the console (console/view.rs `readme_picture`)
//
// Panel view and the console wear VS Code's own default theme, as they do
// for most people: the overlay's default is to follow VS Code's theme.
//
// The frame_ tests write them and are ignored, so a picture is drawn again
// only when someone asks (TESTING.md "The demo frames"). The test
// `old_readme_pictures_are_named` runs with all the others and only says which
// are old: it never fails and never writes.
//
//   cargo test --manifest-path native/overlay/Cargo.toml frame_ -- --ignored

use chatq_core::askhook::questions::Question;
use serde_json::{Value, json};

use crate::hud::{self, Colours};
use crate::look::{Look, look};
use crate::scene::{self, Measure, Prim};
use crate::{card, fade, panel, vstheme};

const NOW: i64 = 1_760_000_000_000;
const MIN: i64 = 60_000;
/// The ground a frame stands on, a dark wallpaper's.
const GROUND: u32 = 0xFF1B_2029;

/// Themes VS Code ships, its default first: the name in its theme list, and
/// what the extension writes for it (extension/theme.js `readTheme` and
/// `resolve` over the theme's own file, VS Code of December 2026).
const THEMES: [(&str, &str); 6] = [
    (
        "Dark 2026",
        r##"{"kind":"dark","colors":{"background":"#121314","foreground":"#BBBEBF","surface":"#202122","border":"#2A2B2C","accent":"#3994BCB3","hover":"#FFFFFF14","input":"#191A1B"}}"##,
    ),
    (
        "Light 2026",
        r##"{"kind":"light","colors":{"background":"#FFFFFF","foreground":"#202020","surface":"#FAFAFD","border":"#E2E2E5","accent":"#0069CC","hover":"#00000014","input":"#FFFFFF"}}"##,
    ),
    (
        "Monokai",
        r##"{"kind":"dark","colors":{"background":"#272822","foreground":"#f8f8f2","surface":"#1e1f1c","border":"#414339","accent":"#99947c","hover":"#3e3d32","input":"#414339"}}"##,
    ),
    (
        "Solarized Dark",
        r##"{"kind":"dark","colors":{"background":"#002B36","foreground":"#839496","surface":"#00212B","border":"#2b2b4a","accent":"#2AA19899","hover":"#004454AA","input":"#003847"}}"##,
    ),
    (
        "Solarized Light",
        r##"{"kind":"light","colors":{"background":"#FDF6E3","foreground":"#657B83","surface":"#EEE8D5","border":"#DDD6C1","accent":"#b49471","hover":"#DFCA8844","input":"#DDD6C1"}}"##,
    ),
    (
        "Dark High Contrast",
        r##"{"kind":"hc-dark","colors":{"background":"#000000","foreground":"#FFFFFF","surface":"#0C141F","contrastBorder":"#6FC3DF","border":"#6FC3DF","accent":"#F38518","hover":"#FFFFFF1A","input":"#000000"}}"##,
    ),
];

/// The look in VS Code's default theme.
pub(crate) fn default_look() -> &'static Look {
    vstheme::tests::made(THEMES[0].1).look
}

fn utc(ms: i64) -> chrono::NaiveDateTime {
    chrono::DateTime::<chrono::Utc>::from_timestamp_millis(ms)
        .unwrap()
        .naive_utc()
}

fn chat(key: &str, provider: &str, status: &str, project: &str, title: &str, ago: i64) -> Value {
    json!({ "key": key, "kind": "session", "provider": provider, "status": status,
        "where": "vscode", "project": project, "cwd": format!("C:/w/{project}"),
        "title": title, "since": NOW - ago })
}

/// The chats of all the frames: two agents, one of each state.
fn snap() -> Value {
    let mut cut = chat(
        "d",
        "claude",
        "cutoff",
        "Website",
        "Move the docs to the new theme",
        0,
    );
    cut["kind"] = json!("cutoff");
    cut["resetsAt"] = json!(NOW + 48 * MIN);
    let mut waits = chat(
        "a",
        "claude",
        "waiting",
        "Webshop",
        "Fix the checkout rounding bug",
        3 * MIN,
    );
    waits["unread"] = json!(true);
    waits["sessionId"] = json!("s-1");
    json!({
        "schema": 1, "at": NOW, "config": { "theme": "vscode", "opacity": 1.0 },
        "header": { "usage": [
            { "provider": "claude", "status": "1m ago", "windows": [
                { "label": "5h", "percent": 62, "severity": "normal", "resetsAt": NOW + 108 * MIN },
                { "label": "week", "percent": 38, "severity": "normal", "resetsAt": NOW + 4300 * MIN }] },
            { "provider": "codex", "status": "1m ago", "windows": [
                { "label": "5h", "percent": 24, "severity": "normal", "resetsAt": NOW + 190 * MIN },
                { "label": "week", "percent": 51, "severity": "normal", "resetsAt": NOW + 5200 * MIN }] }
        ] },
        "rows": [
            waits,
            chat("b", "claude", "busy", "Webshop", "Add retry to the billing API", 12 * MIN),
            chat("c", "codex", "busy", "Parser", "Port the tokenizer to Rust", 41 * MIN),
            cut,
            chat("e", "claude", "idle", "Parser", "Write the release notes", 95 * MIN),
        ]
    })
}

/// A picture for docs/<name>.png: its size in units, and its frames' pixels
/// at twice that.
struct Picture {
    name: &'static str,
    w: u32,
    h: u32,
    frames: Vec<Vec<u8>>,
}

impl Picture {
    fn write(&self) {
        scene::golden::write_doc(self.name, self.w * 2, self.h * 2, &self.frames);
    }

    fn old(&self) -> bool {
        !scene::golden::doc_shows(self.name, self.w * 2, self.h * 2, &self.frames)
    }
}

/// `layers` over the ground, each at its corner.
fn draw(
    sc: &scene::Scene,
    win: &slint::platform::software_renderer::MinimalSoftwareWindow,
    (w, h): (f64, f64),
    ground: u32,
    layers: &[(&[Prim], f64, f64)],
) -> Vec<u8> {
    let mut prims = vec![scene::rect(0.0, 0.0, w, h, 0.0, ground, 0, 0.0)];
    for (p, x, y) in layers {
        prims.extend(fade::layer(p, 1.0, (*x, *y)));
    }
    scene::show(sc, prims);
    scene::golden::frame(sc, win, w as u32, h as u32)
}

/// The panel at rest, every chat on it.
fn board(s: &Value, look: &'static Look, m: &dyn Measure) -> panel::Built {
    panel::build(
        &panel::Input {
            snap: s,
            look,
            collapsed: false,
            max_rows: 8,
            recent: 0,
            cap: None,
            now_ms: NOW,
            opacity: 1.0,
            pulse: 1.0,
            still: true,
            swipe: None,
            opening: None,
            pull: None,
            over: None,
        },
        m,
    )
}

/// The panel and the card of its chat that waits, in VS Code's theme `file`:
/// on a dark wallpaper, or, with `name`, on the theme's own editor ground with
/// the name under the panel.
fn panel_and_card(file: &str, name: Option<&str>) -> (u32, u32, Vec<u8>) {
    let (sc, win) = scene::golden::scene();
    let m = scene::Measurer::new(&sc);
    let s = snap();
    let theme = vstheme::tests::made(file);
    let look = theme.look;
    let b = board(&s, look, &m);
    let model = json!({ "Project": "Webshop", "Title": "Fix the checkout rounding bug",
        "Label": "WAITS", "Tone": "waiting", "Tool": "Asks", "What": "Where should it round?",
        "From": null, "At": "", "Steps": [], "Tasks": "3 of 4 \u{00B7} Update the tests",
        "Turns": [
            { "Who": "YOU", "At": "14:02", "Text": "The total is a cent off on some orders. Find out why and fix it." },
            { "Who": "CLAUDE", "At": "14:03", "Text": "I can reproduce it: three lines at 0.335 add up to 1.02, not 1.01. Looking at the order total now." },
            { "Who": "CALL", "At": "14:05", "Tool": "Read", "What": "src/cart/total.ts" },
            { "Who": "YOU", "At": "14:06", "Text": "Add a test for it too." },
            { "Who": "CLAUDE", "At": "14:09", "Text": "Each line is rounded before the sum, so the cents drift." }] });
    let option = |label: &str, about: &str| (label.to_string(), about.to_string());
    let question = Question {
        t: "Where should it round?".into(),
        h: "Rounding".into(),
        m: false,
        o: vec![
            option("Once, at the total", "Matches what the card is charged"),
            option("On each line", "Matches the printed invoice"),
        ],
    };
    let tile = b.items.iter().find(|i| i.key == "a").unwrap().rect;
    let size = (b.width, b.height);
    let (card, at, card_size) =
        crate::app::frames::card(&s, &s["rows"][0], &model, vec![question], theme, size, tile);
    let pad = 28.0;
    let (px, py) = (pad - at.0, pad - at.1.min(0.0));
    let w = (px + b.width + pad).ceil();
    let h = ((py + b.height).max(py + at.1 + card_size.1) + pad).ceil();
    let mut label = Vec::new();
    if let Some(name) = name {
        let (y, font) = (py + b.height + 10.0, scene::Font::new(13.0));
        let ink = look.argb("text");
        label.push(scene::text(
            px, y, b.width, 20.0, name, ink, font, false, 1, 1,
        ));
    }
    let ground = name.map_or(GROUND, |_| look.argb("window"));
    let layers: [(&[Prim], f64, f64); 3] = [
        (&card, pad, py + at.1),
        (&b.prims, px, py),
        (&label, 0.0, 0.0),
    ];
    let rgb = draw(&sc, &win, (w, h), ground, &layers);
    (w as u32, h as u32, rgb)
}

fn overlay() -> Picture {
    let (w, h, rgb) = panel_and_card(THEMES[0].1, None);
    Picture {
        name: "demo-overlay",
        w,
        h,
        frames: vec![rgb],
    }
}

fn adapts() -> Picture {
    let (mut w, mut h, mut frames) = (0, 0, Vec::new());
    for (name, file) in THEMES {
        let one = panel_and_card(file, Some(name));
        assert!(frames.is_empty() || (one.0, one.1) == (w, h), "{name}");
        (w, h) = (one.0, one.1);
        frames.push(one.2);
    }
    Picture {
        name: "demo-adapts",
        w,
        h,
        frames,
    }
}

fn console() -> Picture {
    let (w, h, rgb) = crate::console::view::tests::readme_picture();
    Picture {
        name: "demo-console",
        w,
        h,
        frames: vec![rgb],
    }
}

/// The same panel in each theme, on that theme's editor ground, its name
/// under it.
fn themes() -> Picture {
    let (sc, win) = scene::golden::scene();
    let m = scene::Measurer::new(&sc);
    let s = snap();
    let pad = 18.0;
    let name_h = 20.0;
    let w = panel::width() + 2.0 * pad;
    let mut h: f64 = 0.0;
    let mut columns = Vec::new();
    for (name, file) in THEMES {
        let look = vstheme::tests::made(file).look;
        let b = board(&s, look, &m);
        h = b.height + 2.0 * pad + name_h + 8.0;
        let mut prims = vec![scene::rect(
            0.0,
            0.0,
            w,
            h,
            0.0,
            look.argb("window"),
            0,
            0.0,
        )];
        prims.extend(fade::layer(&b.prims, 1.0, (pad, pad)));
        let y = pad + b.height + 8.0;
        let font = scene::Font::new(13.0);
        prims.push(scene::text(
            0.0,
            y,
            w,
            name_h,
            name,
            look.argb("text"),
            font,
            false,
            1,
            1,
        ));
        columns.push(prims);
    }
    let layers: Vec<(&[Prim], f64, f64)> = columns
        .iter()
        .enumerate()
        .map(|(i, p)| (p.as_slice(), i as f64 * w, 0.0))
        .collect();
    let size = ((w * THEMES.len() as f64).ceil(), h.ceil());
    Picture {
        name: "demo-themes",
        w: size.0 as u32,
        h: size.1 as u32,
        frames: vec![draw(&sc, &win, size, GROUND, &layers)],
    }
}

fn character() -> Picture {
    let (sc, win) = scene::golden::scene();
    let m = scene::Measurer::new(&sc);
    // CHATQ_FRAME_SKIN: the id of a pack in the repo's data/skins to wear
    let sk = match std::env::var("CHATQ_FRAME_SKIN") {
        Ok(id) => {
            let data = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../data");
            crate::skin::load(&data, &id).expect("the pack CHATQ_FRAME_SKIN names")
        }
        Err(_) => crate::skin::Skin::default(),
    };
    let c = Colours::of(look("dark"), &sk.manifest.colours);
    let s = snap();
    let wall = |ms| utc(ms);
    let g = hud::gauges(
        &hud::GaugesIn {
            snap: &s,
            c: &c,
            now_ms: NOW,
            wall: &wall,
            opacity: 1.0,
            fx: &crate::bars::Fx::default(),
            scale: 1.0,
            open: false,
        },
        &m,
    );
    let q = card::quest_list(
        &card::QuestsIn {
            snap: &s,
            now_ms: NOW,
            opacity: 1.0,
            scale: 1.0,
            cap_h: 10_000.0,
            signs: &Default::default(),
            called: None,
            still: true,
            new_at: None,
            opening: None,
            folded: &Default::default(),
        },
        &m,
    );
    let mut anim = crate::anim::Anim::new(sk.clone(), crate::skin::Mood::Idle);
    for _ in 0..7 {
        anim.advance();
    }
    let mascot = anim.mascot();
    let mk = &sk.manifest.mascot;
    let st = hud::stage(
        &hud::StageIn {
            c: &c,
            now_ms: NOW,
            mascot: Some(&mascot),
            mouth: (
                mk.anchor[0] as f64 / f64::from(mk.w),
                mk.anchor[1] as f64 / f64::from(mk.h),
            ),
            moving: false,
            still: true,
            boot: None,
            loading: None,
            glitch: None,
            swap: None,
            swap_atlas: None,
            opacity: 1.0,
        },
        &m,
    );
    let reply = |id: &str, label: &str, primary| hud::Reply {
        id: id.into(),
        label: label.into(),
        primary,
    };
    let picker = hud::Picker {
        rows: vec![
            reply("total", "Round once, at the total", true),
            reply("line", "Keep the line rounding", false),
        ],
        ..Default::default()
    };
    let say_in = hud::SayIn {
        c: &c,
        face: hud::face(&m),
        label: String::new(),
        status: false,
        text: "Round once at the total, or keep the line rounding?".into(),
        warn: false,
        picker: Some(&picker),
        timer: None,
        motion: hud::Motion::STILL,
        scale: 1.0,
    };
    let laid = hud::say_laid(&say_in, &m);
    let say = hud::say(&say_in, &laid, &m);
    // the gauges top left and the quests right, as on a screen; the
    // character between them, its box under it
    let (w, h) = (1280.0, 640.0);
    let sx = (w - st.w) / 2.0 - 60.0;
    let sy = 10.0;
    let bx = (w - laid.box_w) / 2.0 - 60.0 - say.box_at.0;
    let by = sy + st.h + 4.0 - say.box_at.1;
    let rgb = draw(
        &sc,
        &win,
        (w, h),
        GROUND,
        &[
            (&g.prims, 27.0, 31.0),
            (&q.prims, w - q.w - 24.0, 60.0),
            (&st.prims, sx, sy),
            (&say.prims, bx, by),
        ],
    );
    Picture {
        name: "demo-character",
        w: w as u32,
        h: h as u32,
        frames: vec![rgb],
    }
}

#[test]
#[ignore = "writes docs/demo-overlay.png"]
fn frame_panel() {
    overlay().write();
}

#[test]
#[ignore = "writes docs/demo-adapts.png"]
fn frame_adapts() {
    adapts().write();
}

#[test]
#[ignore = "writes docs/demo-themes.png"]
fn frame_themes() {
    themes().write();
}

#[test]
#[ignore = "writes docs/demo-console.png"]
fn frame_console() {
    console().write();
}

#[test]
#[ignore = "writes docs/demo-character.png"]
fn frame_character() {
    character().write();
}

/// Names each picture in docs/ that is not what the code draws now. It only
/// says so: whether to draw it again is the maintainer's pick. Straight to
/// stderr, as cargo keeps a passing test's prints to itself, and on GitHub as
/// a warning on the run. Windows alone: the pictures have its faces.
#[cfg(windows)]
#[test]
fn old_readme_pictures_are_named() {
    use std::io::Write;
    type Make = fn() -> Picture;
    let all: [(&str, Make); 5] = [
        ("frame_panel", overlay),
        ("frame_adapts", adapts),
        ("frame_themes", themes),
        ("frame_console", console),
        ("frame_character", character),
    ];
    let mark = if std::env::var_os("GITHUB_ACTIONS").is_some() {
        "::warning::"
    } else {
        "warning: "
    };
    for (test, make) in all {
        let p = make();
        if p.old() {
            let _ = writeln!(
                std::io::stderr(),
                "\n{mark}README picture is old: docs/{}.png is not what the app draws now. \
                 To draw it again: cargo test --manifest-path native/overlay/Cargo.toml \
                 -p chatq-overlay --bin chatq-overlay {test} -- --ignored",
                p.name
            );
        }
    }
}
