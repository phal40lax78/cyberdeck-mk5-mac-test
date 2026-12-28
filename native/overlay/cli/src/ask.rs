//! Keys from the console. No console to read - redirected input, a hidden
//! shell - is never an answer: the question is printed and it means no.

use crate::out;
use std::io::IsTerminal as _;

// Only the Windows console makes keys so far.
#[cfg_attr(not(windows), allow(dead_code))]
#[derive(Debug, PartialEq, Eq)]
pub enum Key {
    Char(char),
    Enter,
    Esc,
    Up,
    Down,
    Left,
    Right,
    CtrlC,
}

#[cfg(windows)]
mod console {
    use super::Key;
    use windows::Win32::Foundation::HANDLE;
    use windows::Win32::System::Console::{
        CONSOLE_MODE, ENABLE_ECHO_INPUT, ENABLE_LINE_INPUT, ENABLE_PROCESSED_INPUT, GetConsoleMode,
        GetStdHandle, INPUT_RECORD, KEY_EVENT, ReadConsoleInputW, STD_INPUT_HANDLE, SetConsoleMode,
    };

    /// The console's input read key by key; its mode is put back on drop.
    pub struct Keys {
        h: HANDLE,
        mode: CONSOLE_MODE,
        high: Option<u16>,
    }

    impl Keys {
        pub fn open() -> Option<Keys> {
            // SAFETY: the standard handle, and a mode written into a local
            unsafe {
                let h = GetStdHandle(STD_INPUT_HANDLE).ok()?;
                let mut mode = CONSOLE_MODE::default();
                GetConsoleMode(h, &mut mode).ok()?;
                // Ctrl+C arrives as a key, so a question ends by its own path
                SetConsoleMode(
                    h,
                    mode & !(ENABLE_LINE_INPUT | ENABLE_ECHO_INPUT | ENABLE_PROCESSED_INPUT),
                )
                .ok()?;
                Some(Keys {
                    h,
                    mode,
                    high: None,
                })
            }
        }

        /// The next key pressed; None where the console went away.
        pub fn next(&mut self) -> Option<Key> {
            loop {
                let mut rec = [INPUT_RECORD::default()];
                let mut n = 0;
                // SAFETY: the console handle and a one-record buffer
                unsafe { ReadConsoleInputW(self.h, &mut rec, &mut n) }.ok()?;
                if n == 0 || u32::from(rec[0].EventType) != KEY_EVENT {
                    continue;
                }
                // SAFETY: a KEY_EVENT record holds a KeyEvent
                let k = unsafe { rec[0].Event.KeyEvent };
                // SAFETY: the wide arm of the union, as the W call fills it
                let unit = unsafe { k.uChar.UnicodeChar };
                // a key pressed - or Alt let go with a character, which is how
                // one with no key of its own is typed (Alt and the keypad, and
                // a console's paste of an emoji)
                if !(k.bKeyDown.as_bool() || k.wVirtualKeyCode == 0x12 && unit != 0) {
                    continue;
                }
                let key = match k.wVirtualKeyCode {
                    0x0D => Key::Enter,
                    0x1B => Key::Esc,
                    0x25 => Key::Left,
                    0x26 => Key::Up,
                    0x27 => Key::Right,
                    0x28 => Key::Down,
                    _ => match unit {
                        0 => continue,
                        3 => Key::CtrlC,
                        0xD800..=0xDBFF => {
                            self.high = Some(unit);
                            continue;
                        }
                        _ => {
                            let units: Vec<u16> =
                                self.high.take().into_iter().chain([unit]).collect();
                            match char::decode_utf16(units).next() {
                                Some(Ok(c)) => Key::Char(c),
                                _ => continue,
                            }
                        }
                    },
                };
                return Some(key);
            }
        }
    }

    impl Drop for Keys {
        fn drop(&mut self) {
            // SAFETY: the mode read in `open`
            let _ = unsafe { SetConsoleMode(self.h, self.mode) };
        }
    }
}

/// Off Windows no key is read yet: every question there reads as "no".
#[cfg(not(windows))]
mod console {
    pub struct Keys;
    impl Keys {
        pub fn open() -> Option<Keys> {
            None
        }
        pub fn next(&mut self) -> Option<super::Key> {
            None
        }
    }
}

pub use console::Keys;

/// `question [y/N]`: y is yes; n, Enter, Esc, Ctrl+C and no console are no.
/// The question goes to stderr, so with that sent away it is not asked: it
/// would wait unseen. `force`: the command has -Force, which the refusal names.
pub fn confirm(question: &str, force: bool) -> bool {
    let keys = std::io::stderr().is_terminal().then(Keys::open).flatten();
    let Some(mut keys) = keys else {
        let way = if force {
            " (-Force does it without asking)"
        } else {
            ""
        };
        out::error(&format!(
            "{question} [y/N] not asked: no console to ask on, so it is no{way}"
        ));
        return false;
    };
    out::prompt(&format!("{question} [y/N] "));
    let yes = loop {
        match keys.next() {
            Some(Key::Char('y' | 'Y')) => break true,
            Some(Key::Char('n' | 'N') | Key::Enter | Key::Esc | Key::CtrlC) | None => break false,
            _ => {}
        }
    };
    out::error(if yes { "y" } else { "n" });
    yes
}
