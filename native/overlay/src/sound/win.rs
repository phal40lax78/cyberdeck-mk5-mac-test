// A WAV in memory played by PlaySoundW, from a thread of its own: opening
// the sound device can take a while, and the panel must not wait for it.

use std::sync::mpsc::{Receiver, Sender, channel};

use windows::Win32::Media::Audio::{PlaySoundW, SND_ASYNC, SND_FLAGS, SND_MEMORY, SND_NODEFAULT};
use windows::core::PCWSTR;

use crate::selflog;

#[derive(Default)]
pub struct Out {
    /// the thread's queue; it starts at the first sound and ends, its sound
    /// stopped, when this is dropped
    queue: Option<Sender<Vec<u8>>>,
}

impl Out {
    /// `wav` played, and what played before it stopped.
    pub fn play(&mut self, wav: Vec<u8>) {
        let queue = self.queue.get_or_insert_with(|| {
            let (tx, rx) = channel();
            std::thread::spawn(move || run(&rx));
            tx
        });
        let _ = queue.send(wav);
    }
}

fn run(queue: &Receiver<Vec<u8>>) {
    let mut failed = false;
    // SND_ASYNC reads the buffer until the sound has ended, so the one that
    // plays is held here and let go only after a stop
    let mut playing: Vec<u8>;
    while let Ok(mut wav) = queue.recv() {
        // several came while the device opened: the newest is the one to hear
        while let Ok(newer) = queue.try_recv() {
            wav = newer;
        }
        stop();
        playing = wav;
        // SAFETY: with SND_MEMORY the pointer is a WAV's bytes, whole, which
        // `playing` holds until `stop` has returned
        let ok = unsafe {
            PlaySoundW(
                PCWSTR(playing.as_ptr().cast()),
                None,
                SND_MEMORY | SND_ASYNC | SND_NODEFAULT,
            )
        };
        // once, not at every sound of a PC with no sound device
        if !ok.as_bool() && !std::mem::replace(&mut failed, true) {
            selflog::line("sound: Windows did not play it (no sound device?)");
        }
    }
    stop();
}

/// Stops the sound that plays; its buffer is free once this returns.
fn stop() {
    // SAFETY: no sound named, no buffer handed over
    let _ = unsafe { PlaySoundW(PCWSTR::null(), None, SND_FLAGS(0)) };
}
