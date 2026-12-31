// The Mac twin of sound/win.rs: a WAV in memory played by NSSound, which
// plays on its own and keeps a copy of the bytes.

use objc2::AnyThread;
use objc2::rc::Retained;
use objc2_app_kit::NSSound;
use objc2_foundation::NSData;

use crate::selflog;

#[derive(Default)]
pub struct Out {
    /// held while it plays: a sound let go may stop
    playing: Option<Retained<NSSound>>,
    failed: bool,
}

impl Out {
    /// `wav` played, and what played before it stopped.
    pub fn play(&mut self, wav: Vec<u8>) {
        if let Some(old) = self.playing.take() {
            old.stop();
        }
        self.playing = NSSound::initWithData(NSSound::alloc(), &NSData::from_vec(wav));
        // once, not at every sound of a Mac with no sound device
        if !self.playing.as_ref().is_some_and(|s| s.play())
            && !std::mem::replace(&mut self.failed, true)
        {
            selflog::line("sound: macOS did not play it (no sound device?)");
        }
    }
}
