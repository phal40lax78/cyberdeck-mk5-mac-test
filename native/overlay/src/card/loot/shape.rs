// The one place the item screens' shapes are: their sizes, in the PC card's
// units, their colours and their fixed words. The PC's card draws from these
// (loot.rs); the desk device and the phone's page draw the same parts from
// what the test below writes of them - device/src/ui/loot_shape.h, and two
// blocks of docs/reply.html - and it fails where one of those is not what is
// here. To change a part, change it here and run the test with
// CHATQ_GOLDENS=write.

/// Consts, and a list of them by name.
macro_rules! table {
    ($list:ident: $of:ty; $($(#[$doc:meta])* $name:ident = $v:expr;)*) => {
        $($(#[$doc])* pub const $name: $of = $v;)*
        #[cfg(test)]
        pub const $list: &[(&str, $of)] = &[$((stringify!($name), $name)),*];
    };
}

table! { SIZES: f64;
    /// The card, and its words' inset.
    CARD_W = crate::model::CARD_WIDTH;
    PAD = 12.0;

    // ---- a gauge's card: a weapon's stats, from the card's top left
    BAND_H = 30.0;
    CUT_TOP = 9.0;
    CUT_FOOT = 11.0;
    /// The strip down the left, under the band.
    STRIP = 6.0;
    /// The band's faint grid: a step across, and down.
    GRID_X = 22.0;
    GRID_Y = 13.0;
    /// The stats' inset from the card's sides.
    STAT_IN = 18.0;
    TITLE_Y = 21.0;
    TITLE_SIZE = 15.0;
    USAGE_Y = 46.0;
    USAGE_SIZE = 12.0;
    AGE_SIZE = 11.0;
    /// The first row's baseline, and from one to the next.
    STAT_Y = 66.0;
    STAT_PITCH = 25.0;
    STAT_SIZE = 12.0;
    PCT_SIZE = 13.0;
    /// Its bar under the baseline, in parts.
    BAR_Y = 5.0;
    BAR_H = 4.0;
    BAR_PARTS = 5.0;
    BAR_GAP = 2.0;
    /// From the last row's baseline to the rule, and on to the reset's.
    RULE_Y = 17.0;
    RESET_Y = 18.0;
    RESET_SIZE = 13.0;
    /// Under the last words, to the card's foot; with no reset the bar's.
    STAT_FOOT = 11.0;
    BAR_FOOT = 19.0;

    // ---- a chat's tier line and its ammo counter
    TIER_SIZE = 13.5;
    TIER_H = 18.0;
    AMMO_H = 32.0;
    AMMO_BIG = 27.0;
    AMMO_SMALL = 19.0;
    AMMO_CAP = 7.0;
    /// The figures' baselines from its top, and the gap between them.
    AMMO_Y = 28.0;
    AMMO_GAP = 7.0;
    AMMO_CELLS = 40.0;

    // ---- a container's contents
    HEAD_H = 21.0;
    HEAD_SIZE = 12.0;
    ROW_H = 23.0;
    ROW_GAP = 4.0;
    ROW_CUT = 8.0;
    ROW_SIZE = 13.0;
    END_SIZE = 12.0;
    TAB = 5.0;

    // ---- the quick slot and its count
    SLOT_W = 25.0;
    COUNT_W = 12.0;
    COUNT_H = 14.0;
}

table! { INKS: u32;
    /// Words at their ease, as the screens have them: no colour of a state.
    PLAIN = 0xFFD8D2C8;
    LABEL = 0xFFC9C1B8;
    BAR_OFF = 0xFF2C2A30;
    /// A row's ground, near black.
    GROUND = 0xFF0B0B14;
    /// The tab of a file's row; a waiting message's is cyan.
    TAB_FILE = 0xFFF2C14E;
    CYAN = super::super::KEY_CYAN;
    ON_CYAN = super::super::KEY_INK;
    RED = super::super::QUEST_RED;
}

table! { WORDS: &str;
    USAGE = "USAGE";
    CONTEXT = "CONTEXT: MAIN";
    CONTEXT_FULL = "CONTEXT: NEARLY FULL";
    FILES = "FILES";
    QUEUED = "QUEUED";
    /// Before a reset's time; in small letters after a window's name.
    RESETS = "Resets";
}

/// The next reset's line: whose it is, but for the 5 hours', and when; a time
/// with a day before it says itself.
pub fn resets(name: &str, when: &str) -> String {
    let whose = if name.eq_ignore_ascii_case("5h") {
        RESETS.to_string()
    } else {
        format!("{} {}", name.to_uppercase(), RESETS.to_lowercase())
    };
    let at = if when.contains(' ') { "" } else { "at " };
    format!("{whose} {at}{when}")
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fmt::Write;

    /// The look's colours the parts take, by the names they have there.
    const LOOK: [(&str, &str); 8] = [
        ("FRAME", "frame"),
        ("TRIM", "trim"),
        ("EDGE", "edge"),
        ("AMBER", "warning"),
        ("BAD", "critical"),
        ("TEXT", "text"),
        ("DIM", "dim"),
        ("FAINT", "faint"),
    ];

    fn inks() -> Vec<(&'static str, u32)> {
        let look = crate::look::hud_card();
        let own = INKS.iter().copied();
        own.chain(LOOK.map(|(n, c)| (n, look.argb(c)))).collect()
    }

    /// BAR_PARTS as the device's constants are named: kBarParts.
    fn camel(name: &str) -> String {
        let part = |p: &str| p[..1].to_string() + &p[1..].to_lowercase();
        format!("k{}", name.split('_').map(part).collect::<String>())
    }

    fn header() -> String {
        let mut t = String::from(
            "// Written by native/overlay/src/card/loot/shape.rs, its test run with\n\
             // CHATQ_GOLDENS=write: change the shapes there, not here. Sizes are the PC\n\
             // card's units, colours 0xRRGGBB.\n\
             #pragma once\n\n#include <stdint.h>\n\nnamespace loot {\n\n",
        );
        for (n, v) in SIZES {
            writeln!(t, "constexpr float {} = {v:?}f;", camel(n)).unwrap();
        }
        t.push('\n');
        for (n, c) in inks() {
            let c = c & 0xFF_FFFF;
            writeln!(t, "constexpr uint32_t {}Rgb = 0x{c:06X};", camel(n)).unwrap();
        }
        t.push('\n');
        for (n, w) in WORDS {
            writeln!(t, "constexpr char {}Word[] = {w:?};", camel(n)).unwrap();
        }
        t.push_str("\n}  // namespace loot\n");
        t
    }

    fn css() -> String {
        let name = |n: &str| n.to_lowercase().replace('_', "-");
        let sizes = SIZES.iter().map(|(n, v)| format!("--l-{}: {v};", name(n)));
        let inks = inks()
            .into_iter()
            .map(|(n, c)| format!("--l-{}: #{:06x};", name(n), c & 0xFF_FFFF));
        let all: Vec<String> = sizes.chain(inks).collect();
        let lines: Vec<String> = all
            .chunks(6)
            .map(|l| format!("    {}", l.join(" ")))
            .collect();
        format!(":root {{\n{}\n}}\n", lines.join("\n"))
    }

    fn js() -> String {
        let all: Vec<String> = WORDS.iter().map(|(n, w)| format!("{n}: {w:?}")).collect();
        format!("var LOOT = {{ {} }};\n", all.join(", "))
    }

    /// `page` with what stands between `mark`'s two lines made `part`.
    fn put(page: &str, mark: &str, part: &str) -> String {
        let (from, to) = (format!("/* {mark}"), format!("/* /{mark} */"));
        let at = page.find(&from).expect(mark);
        let at = at + page[at..].find('\n').unwrap() + 1;
        let end = at + page[at..].find(&to).expect(mark);
        let end = page[..end].rfind('\n').unwrap() + 1;
        format!("{}{part}{}", &page[..at], &page[end..])
    }

    /// The device's header and the phone page's two blocks are these tables.
    #[test]
    fn the_device_and_the_phone_have_the_pcs_shapes() {
        let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
        let read = |p: &str| {
            let t = std::fs::read_to_string(root.join(p)).unwrap_or_default();
            t.replace("\r\n", "\n")
        };
        let page = read("docs/reply.html");
        let page_now = put(&put(&page, "loot-shape", &css()), "loot-words", &js());
        let h = "device/src/ui/loot_shape.h";
        let write = std::env::var("CHATQ_GOLDENS").is_ok_and(|v| v == "write");
        for (p, was, now) in [(h, read(h), header()), ("docs/reply.html", page, page_now)] {
            if write && was != now {
                std::fs::write(root.join(p), &now).unwrap();
            } else {
                assert!(
                    was == now,
                    "{p} is not card/loot/shape.rs: run with CHATQ_GOLDENS=write"
                );
            }
        }
    }

    #[test]
    fn a_reset_says_whose_it_is_but_for_the_5_hours() {
        assert_eq!(resets("5h", "10:53"), "Resets at 10:53");
        assert_eq!(resets("week", "Sat 10:53"), "WEEK resets Sat 10:53");
    }
}
