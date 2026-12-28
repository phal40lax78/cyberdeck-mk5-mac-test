//! Writing: WriteConsoleW to a console, so Korean shows whatever the code
//! page, and UTF-8 with no mark into a pipe or a file. Colour only on a
//! console that takes VT sequences. No code page is changed.

use std::io::Write as _;

/// The colours the PowerShell's Write-Host calls used.
#[derive(Clone, Copy)]
pub enum Colour {
    Plain,
    DarkGray,
    Gray,
    Yellow,
    DarkYellow,
    Cyan,
    DarkCyan,
    Red,
    Green,
    Blue,
    Magenta,
    /// no colour, but VT on for the sequences in the text ([screen])
    Screen,
}

impl Colour {
    fn sgr(self) -> Option<&'static str> {
        match self {
            Colour::Plain => None,
            Colour::DarkGray => Some("90"),
            Colour::Gray => Some("37"),
            Colour::Yellow => Some("93"),
            Colour::DarkYellow => Some("33"),
            Colour::Cyan => Some("96"),
            Colour::DarkCyan => Some("36"),
            Colour::Red => Some("91"),
            Colour::Green => Some("92"),
            Colour::Blue => Some("94"),
            Colour::Magenta => Some("95"),
            Colour::Screen => Some("0"),
        }
    }
}

#[derive(Clone, Copy, PartialEq)]
enum To {
    Out,
    Err,
}

#[cfg(windows)]
mod console {
    use super::To;
    use windows::Win32::Foundation::HANDLE;
    use windows::Win32::System::Console::{
        CONSOLE_MODE, ENABLE_PROCESSED_OUTPUT, ENABLE_VIRTUAL_TERMINAL_PROCESSING, GetConsoleMode,
        GetStdHandle, STD_ERROR_HANDLE, STD_OUTPUT_HANDLE, SetConsoleMode, WriteConsoleW,
    };

    fn handle(to: To) -> Option<(HANDLE, CONSOLE_MODE)> {
        let which = match to {
            To::Out => STD_OUTPUT_HANDLE,
            To::Err => STD_ERROR_HANDLE,
        };
        // SAFETY: a standard handle, and a mode written into a local
        unsafe {
            let h = GetStdHandle(which).ok()?;
            let mut mode = CONSOLE_MODE::default();
            GetConsoleMode(h, &mut mode).ok()?;
            Some((h, mode))
        }
    }

    /// False where `to` is no console. `sgr` colours the line where the
    /// console takes VT; its mode is put back after.
    pub fn write(to: To, text: &str, sgr: Option<&str>, newline: bool) -> bool {
        let Some((h, mode)) = handle(to) else {
            return false;
        };
        let vt = sgr.is_some()
            // SAFETY: the console handle just read
            && unsafe {
                SetConsoleMode(
                    h,
                    mode | ENABLE_PROCESSED_OUTPUT | ENABLE_VIRTUAL_TERMINAL_PROCESSING,
                )
            }
            .is_ok();
        let mut all = match sgr {
            Some(s) if vt => format!("\x1b[{s}m{text}\x1b[0m"),
            _ => text.to_string(),
        };
        if newline {
            all.push_str("\r\n");
        }
        let wide: Vec<u16> = all.encode_utf16().collect();
        for piece in wide.chunks(8192) {
            // SAFETY: the console handle and a slice of this call
            if unsafe { WriteConsoleW(h, piece, None, None) }.is_err() {
                break;
            }
        }
        if vt {
            // SAFETY: the mode read above
            let _ = unsafe { SetConsoleMode(h, mode) };
        }
        true
    }
}

#[cfg(windows)]
fn write(to: To, text: &str, colour: Colour, newline: bool) {
    if !console::write(to, text, colour.sgr(), newline) {
        plain(to, text, newline);
    }
}

#[cfg(not(windows))]
fn write(to: To, text: &str, colour: Colour, newline: bool) {
    use std::io::IsTerminal as _;
    let tty = match to {
        To::Out => std::io::stdout().is_terminal(),
        To::Err => std::io::stderr().is_terminal(),
    };
    match colour.sgr() {
        Some(s) if tty => plain(to, &format!("\x1b[{s}m{text}\x1b[0m"), newline),
        _ => plain(to, text, newline),
    }
}

fn plain(to: To, text: &str, newline: bool) {
    let end = if newline { "\n" } else { "" };
    let _ = match to {
        To::Out => write!(std::io::stdout(), "{text}{end}"),
        To::Err => write!(std::io::stderr(), "{text}{end}"),
    };
}

/// A result's line.
pub fn line(text: &str) {
    write(To::Out, text, Colour::Plain, true);
}

pub fn say(text: &str, colour: Colour) {
    write(To::Out, text, colour, true);
}

/// A piece of a line in its colour, no newline after it.
pub fn part(text: &str, colour: Colour) {
    write(To::Out, text, colour, false);
}

/// Another program's output, as it stands.
pub fn raw(text: &str) {
    write(To::Out, text, Colour::Plain, false);
}

/// A warning or a refusal: stderr, never among the results.
pub fn error(text: &str) {
    write(To::Err, text, Colour::Yellow, true);
}

/// A question, no newline after it.
pub fn prompt(text: &str) {
    write(To::Err, text, Colour::Plain, false);
    let _ = std::io::stderr().flush();
}

/// A picker's lines, redrawn in place by the VT sequences in `text`.
pub fn screen(text: &str) {
    write(To::Err, text, Colour::Screen, false);
    let _ = std::io::stderr().flush();
}

/// The console's width in cells, 80 where it cannot be told.
pub fn width() -> usize {
    #[cfg(windows)]
    {
        use windows::Win32::System::Console::{
            CONSOLE_SCREEN_BUFFER_INFO, GetConsoleScreenBufferInfo, GetStdHandle, STD_ERROR_HANDLE,
        };
        // SAFETY: a standard handle, and the info written into a local
        unsafe {
            let mut info = CONSOLE_SCREEN_BUFFER_INFO::default();
            if GetStdHandle(STD_ERROR_HANDLE)
                .is_ok_and(|h| GetConsoleScreenBufferInfo(h, &mut info).is_ok())
            {
                let w = i32::from(info.srWindow.Right) - i32::from(info.srWindow.Left) + 1;
                return usize::try_from(w).unwrap_or(80).max(20);
            }
        }
    }
    80
}

pub fn flush() {
    let _ = std::io::stdout().flush();
}

/// [Get-ChatCells](src/discoverability.ps1): console cells, Hangul and CJK
/// taking two. Per UTF-16 unit, as the PowerShell counts.
pub fn cells(text: &str) -> usize {
    text.encode_utf16()
        .map(|u| match u {
            0x1100..=0x115F
            | 0x2E80..=0x303E
            | 0x3041..=0x33FF
            | 0x3400..=0x4DBF
            | 0x4E00..=0x9FFF
            | 0xA000..=0xA4CF
            | 0xAC00..=0xD7A3
            | 0xF900..=0xFAFF
            | 0xFE30..=0xFE6F
            | 0xFF00..=0xFF60
            | 0xFFE0..=0xFFE6 => 2,
            _ => 1,
        })
        .sum()
}

/// [Format-ChatCell](src/discoverability.ps1): clipped or padded to `width`
/// cells, three dots where it was clipped.
pub fn cell(text: &str, width: usize) -> String {
    let w = cells(text);
    if w <= width {
        return format!("{text}{}", " ".repeat(width - w));
    }
    if width <= 3 {
        return ".".repeat(width);
    }
    let mut kept = String::new();
    let mut used = 0;
    for c in text.chars() {
        let cw = cells(c.encode_utf8(&mut [0; 4]));
        if used + cw > width - 3 {
            break;
        }
        used += cw;
        kept.push(c);
    }
    kept.push_str("...");
    used += 3;
    kept.push_str(&" ".repeat(width.saturating_sub(used)));
    kept
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_korean_cell_is_measured_in_cells() {
        let han = "\u{d55c}";
        assert_eq!(cells("a\u{d55c}"), 3);
        assert_eq!(cell("ab", 4), "ab  ");
        assert_eq!(cell(&han.repeat(3), 6), han.repeat(3));
        // one Hangul, the dots, and a cell no second Hangul fits
        assert_eq!(cell(&han.repeat(4), 6), format!("{han}... "));
        assert_eq!(cell("abcdef", 3), "...");
    }
}
