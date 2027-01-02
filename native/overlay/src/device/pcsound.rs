// The lines said aloud on this PC instead of on the device
// (docs/desk-device-spec.md 9.5, "On the PC"): what Windows plays sound on
// now, and the player. Which of the two it is, is the link's to say
// (link::Ctx::respeak); what is played and when, the speaker's (speaker.rs).

use chatq_core::time::Flavour;
use chatq_overlay_collect::paths::OverlayPaths;

/// What the system plays sound on by default.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Output {
    /// nothing is there to play on
    None,
    /// headphones, earbuds or a headset
    Worn,
    Other,
}

/// Plays a line's sound as it comes: 16 kHz, 16 bits, one channel.
pub trait Player {
    /// `pcm` after what came before it.
    fn play(&mut self, pcm: &[u8]);
    /// What has not been heard yet is dropped, and the output let go.
    fn stop(&mut self);
}

/// This PC's sound, as the link uses it; a test's makes none.
pub struct Pc {
    pub output: Box<dyn Fn() -> Output + Send>,
    pub player: Box<dyn Fn() -> Box<dyn Player> + Send>,
}

/// The real one. A Mac has no device link, so nothing is played there.
pub fn real(paths: &OverlayPaths, fl: Flavour) -> Pc {
    let config = paths.core.config();
    #[cfg(windows)]
    {
        Pc {
            output: Box::new(win::output),
            player: Box::new(move || {
                let config = config.clone();
                Box::new(win::WaveOut::new(move || {
                    volume(chatq_core::fsx::read_json(&config, fl).as_ref())
                }))
            }),
        }
    }
    #[cfg(not(windows))]
    {
        struct Nothing;
        impl Player for Nothing {
            fn play(&mut self, _: &[u8]) {}
            fn stop(&mut self) {}
        }
        let _ = (config, fl);
        Pc {
            output: Box::new(|| Output::None),
            player: Box::new(|| Box::new(Nothing)),
        }
    }
}

/// The overlay's own sound volume (config.json's `overlay.soundVolume`), 0 to 1.
#[cfg_attr(not(windows), allow(dead_code))]
fn volume(config: Option<&serde_json::Value>) -> f32 {
    let percent = config.and_then(|c| c["overlay"]["soundVolume"].as_i64());
    percent.unwrap_or(50).clamp(5, 100) as f32 / 100.0
}

/// `pcm` at `volume`.
#[cfg_attr(not(windows), allow(dead_code))]
fn scaled(pcm: &[u8], volume: f32) -> Vec<u8> {
    let samples = pcm.as_chunks::<2>().0.iter();
    samples
        .flat_map(|b| ((f32::from(i16::from_le_bytes(*b)) * volume) as i16).to_le_bytes())
        .collect()
}

#[cfg(windows)]
mod win {
    use std::collections::VecDeque;

    use windows::Win32::Media::Audio::{
        CALLBACK_NULL, HWAVEOUT, Headphones, Headset, IMMDeviceEnumerator, MMDeviceEnumerator,
        PKEY_AudioEndpoint_FormFactor, WAVE_FORMAT_PCM, WAVE_MAPPER, WAVEFORMATEX, WAVEHDR,
        WHDR_DONE, eConsole, eRender, waveOutClose, waveOutOpen, waveOutPrepareHeader,
        waveOutReset, waveOutUnprepareHeader, waveOutWrite,
    };
    use windows::Win32::System::Com::{
        CLSCTX_INPROC_SERVER, COINIT_MULTITHREADED, CoCreateInstance, CoInitializeEx,
        CoUninitialize, STGM_READ,
    };
    use windows::core::PSTR;

    use super::{Output, Player, scaled};
    use crate::selflog;

    /// The default output by its form factor, which its driver sets: for
    /// Bluetooth earbuds it is headphones or a headset.
    pub fn output() -> Output {
        // SAFETY: plain COM calls on this thread. CoUninitialize balances a
        // CoInitializeEx that worked, after `kind` has let its objects go
        unsafe {
            let com = CoInitializeEx(None, COINIT_MULTITHREADED).is_ok();
            let got = kind();
            if com {
                CoUninitialize();
            }
            got
        }
    }

    unsafe fn kind() -> Output {
        // SAFETY: as in `output`, its one caller
        unsafe {
            let all: IMMDeviceEnumerator =
                match CoCreateInstance(&MMDeviceEnumerator, None, CLSCTX_INPROC_SERVER) {
                    Ok(all) => all,
                    Err(_) => return Output::None,
                };
            let Ok(one) = all.GetDefaultAudioEndpoint(eRender, eConsole) else {
                return Output::None;
            };
            let form = one
                .OpenPropertyStore(STGM_READ)
                .and_then(|p| p.GetValue(&PKEY_AudioEndpoint_FormFactor))
                .and_then(|v| u32::try_from(&v));
            match form {
                Ok(f) if f == Headphones.0 as u32 || f == Headset.0 as u32 => Output::Worn,
                _ => Output::Other,
            }
        }
    }

    /// A piece handed to Windows, which reads both until it is done.
    struct Piece {
        head: Box<WAVEHDR>,
        _pcm: Vec<u8>,
    }

    const HEAD: u32 = size_of::<WAVEHDR>() as u32;

    /// waveOut on the default output, which Windows moves it along with. Open
    /// only from a line's first piece until `stop`.
    pub struct WaveOut<V> {
        volume: V,
        /// as it was when the line began
        now: f32,
        out: Option<HWAVEOUT>,
        pieces: VecDeque<Piece>,
        failed: bool,
    }

    impl<V: Fn() -> f32> WaveOut<V> {
        pub fn new(volume: V) -> WaveOut<V> {
            WaveOut {
                volume,
                now: 0.0,
                out: None,
                pieces: VecDeque::new(),
                failed: false,
            }
        }

        fn open(&mut self) -> Option<HWAVEOUT> {
            if self.out.is_none() {
                let format = WAVEFORMATEX {
                    wFormatTag: WAVE_FORMAT_PCM as u16,
                    nChannels: 1,
                    nSamplesPerSec: 16_000,
                    nAvgBytesPerSec: 32_000,
                    nBlockAlign: 2,
                    wBitsPerSample: 16,
                    cbSize: 0,
                };
                let mut out = HWAVEOUT::default();
                // SAFETY: both pointers are to locals that outlive the call
                let err = unsafe {
                    waveOutOpen(
                        Some(&mut out),
                        WAVE_MAPPER,
                        &format,
                        None,
                        None,
                        CALLBACK_NULL,
                    )
                };
                if err == 0 {
                    self.out = Some(out);
                    self.now = (self.volume)();
                } else if !std::mem::replace(&mut self.failed, true) {
                    // once, not at every line
                    selflog::line(&format!(
                        "device: this PC did not play a line: waveOut {err}"
                    ));
                }
            }
            self.out
        }
    }

    /// Windows is through with `p`, or never had it.
    fn free(out: HWAVEOUT, mut p: Piece) {
        // SAFETY: the header is the one prepared, still where it was
        unsafe { waveOutUnprepareHeader(out, &mut *p.head, HEAD) };
    }

    impl<V> WaveOut<V> {
        fn close(&mut self) {
            let Some(out) = self.out.take() else { return };
            // SAFETY: the handle is the open one. Reset gives every piece back
            // before it returns, so they can go, and then the handle
            unsafe { waveOutReset(out) };
            for p in self.pieces.drain(..) {
                free(out, p);
            }
            // SAFETY: as above
            unsafe { waveOutClose(out) };
        }
    }

    impl<V: Fn() -> f32> Player for WaveOut<V> {
        fn play(&mut self, pcm: &[u8]) {
            let Some(out) = self.open() else { return };
            // SAFETY: Windows sets the flag from another thread, so it is read
            // as volatile; the field's address is taken without a reference, as
            // the struct is packed
            while let Some(p) = self.pieces.pop_front_if(|p| unsafe {
                (&raw const p.head.dwFlags).read_unaligned() & WHDR_DONE != 0
            }) {
                free(out, p);
            }
            let mut pcm = scaled(pcm, self.now);
            let mut head = Box::new(WAVEHDR {
                lpData: PSTR(pcm.as_mut_ptr()),
                dwBufferLength: pcm.len() as u32,
                ..WAVEHDR::default()
            });
            // SAFETY: the header and its bytes are on the heap and stay there,
            // in `pieces`, until Windows is done with them or `stop` took them back
            let ok = unsafe {
                waveOutPrepareHeader(out, &mut *head, HEAD) == 0
                    && waveOutWrite(out, &mut *head, HEAD) == 0
            };
            let piece = Piece { head, _pcm: pcm };
            if ok {
                self.pieces.push_back(piece);
            } else {
                free(out, piece);
            }
        }

        fn stop(&mut self) {
            self.close();
        }
    }

    impl<V> Drop for WaveOut<V> {
        fn drop(&mut self) {
            self.close();
        }
    }
}

/// A player that keeps what it was given, and the output a test sets.
#[cfg(test)]
pub mod fake {
    use std::sync::{Arc, Mutex};

    use super::{Output, Pc, Player};

    pub struct Heard {
        pub output: Output,
        /// bytes played, and times stopped with some of them played since
        pub bytes: usize,
        pub stops: usize,
    }

    #[derive(Clone)]
    pub struct FakePc(pub Arc<Mutex<Heard>>);

    impl FakePc {
        pub fn new(output: Output) -> FakePc {
            FakePc(Arc::new(Mutex::new(Heard {
                output,
                bytes: 0,
                stops: 0,
            })))
        }

        pub fn set(&self, output: Output) {
            self.0.lock().unwrap().output = output;
        }

        pub fn bytes(&self) -> usize {
            self.0.lock().unwrap().bytes
        }

        pub fn stops(&self) -> usize {
            self.0.lock().unwrap().stops
        }

        pub fn player(&self) -> Box<dyn Player> {
            Box::new(FakePlayer(self.clone(), false))
        }

        pub fn pc(&self) -> Pc {
            let (a, b) = (self.clone(), self.clone());
            Pc {
                output: Box::new(move || a.0.lock().unwrap().output),
                player: Box::new(move || b.player()),
            }
        }
    }

    struct FakePlayer(FakePc, bool);

    impl Player for FakePlayer {
        fn play(&mut self, pcm: &[u8]) {
            self.0.0.lock().unwrap().bytes += pcm.len();
            self.1 = true;
        }

        fn stop(&mut self) {
            if std::mem::take(&mut self.1) {
                self.0.0.lock().unwrap().stops += 1;
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn the_volume_is_the_overlays_own() {
        let v = |c: serde_json::Value| volume(Some(&c));
        assert_eq!(volume(None), 0.5);
        assert_eq!(v(json!({"overlay": {"soundVolume": 80}})), 0.8);
        assert_eq!(v(json!({"overlay": {"soundVolume": 900}})), 1.0);
        assert_eq!(v(json!({"overlay": {"soundVolume": 0}})), 0.05);
        let pcm: Vec<u8> = [1000i16, -32768].map(i16::to_le_bytes).concat();
        let half: Vec<u8> = [500i16, -16384].map(i16::to_le_bytes).concat();
        assert_eq!(scaled(&pcm, 0.5), half);
    }

    /// What this PC plays on, and a second of a soft tone on it.
    #[test]
    #[cfg(windows)]
    #[ignore = "makes a sound on this PC"]
    fn the_real_output_plays() {
        let pc = real(&OverlayPaths::from_data("nowhere"), Flavour::Desktop);
        println!("{:?}", (pc.output)());
        let tone: Vec<u8> = (0..16_000)
            .flat_map(|i| (((i as f32 * 0.17).sin() * 3000.0) as i16).to_le_bytes())
            .collect();
        let mut p = (pc.player)();
        for piece in tone.chunks(4096) {
            p.play(piece);
        }
        std::thread::sleep(std::time::Duration::from_millis(1300));
        p.stop();
    }
}
