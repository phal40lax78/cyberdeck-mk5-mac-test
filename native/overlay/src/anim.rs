// The mascot's atlas animator, docs/skin-pack.md section 6's second piece:
// the PNG of the mood on show read into packed frames - one face's atlas at
// a time, never all seven, and only while Character view draws it, its clear
// pixels left out (Frames) - and the frame it is on, the one that is a
// picture, stepped by the HUD's timer at the atlas's fps (App::mascot_step).
// `loop` wraps; `pingpong` runs back from the last frame, neither end shown
// twice. A mood switch starts the new atlas at frame 0; a redraw keeps the
// frame. A pack's sheet that fails to decode - the loader read only its
// header - plays the default skin's atlas for that mood, in one log line at
// its first draw. The mood comes from the mood switch (mood.rs,
// App::sync_mood). A pack's swap atlas (moods/swap.*, Skin::swap) is a
// second sheet, decoded when a face switch plays it (Anim::swap) and held
// beside the face's only while it plays (Anim::swap_over): a few tens of ms
// at each switch, against its whole sheet in memory between them. One that
// fails to decode is one log line and no swap for that skin.

use std::cell::OnceCell;
use std::time::Duration;

use slint::{Image, Rgba8Pixel, SharedPixelBuffer};

use crate::hud;
use crate::selflog;
use crate::skin::{self, Atlas, AtlasMeta, Mood, Play, Skin};

/// The frame `step` steps into a mood: `loop` wraps at the last; `pingpong`
/// goes 0 .. frames - 1 and back down to 1, then again from 0.
pub fn frame_at(play: Play, frames: u32, step: u64) -> u32 {
    if frames <= 1 {
        return 0;
    }
    let n = u64::from(frames);
    let i = match play {
        Play::Loop => step % n,
        Play::Pingpong => {
            let period = 2 * (n - 1);
            let p = step % period;
            if p < n { p } else { period - p }
        }
    };
    i as u32
}

/// A sheet's PNG decoded to premultiplied RGBA, held to the decoded budget
/// (skin::MAX_DECODED_BYTES) before a pixel is made, and to the grid its
/// frame data gives (AtlasMeta::sheet): the loader checked the header, but
/// the file can change after it.
pub fn decode(bytes: &[u8], meta: &AtlasMeta) -> Result<SharedPixelBuffer<Rgba8Pixel>, String> {
    let mut out = decode_straight(bytes, meta)?;
    out.make_mut_slice().iter_mut().for_each(premultiply);
    Ok(out)
}

fn premultiply(px: &mut Rgba8Pixel) {
    let pre = |c: u8, a: u8| ((u16::from(c) * u16::from(a) + 127) / 255) as u8;
    if px.a < 255 {
        (px.r, px.g, px.b) = (pre(px.r, px.a), pre(px.g, px.a), pre(px.b, px.a));
    }
}

/// [decode] short of the premultiply: straight RGBA, as the tray's still
/// is cut from (trayicon::still).
pub fn decode_straight(
    bytes: &[u8],
    meta: &AtlasMeta,
) -> Result<SharedPixelBuffer<Rgba8Pixel>, String> {
    let mut r = reader(bytes, meta)?;
    let mut out = SharedPixelBuffer::<Rgba8Pixel>::new(r.info().width, r.info().height);
    match r.output_color_type() {
        (png::ColorType::Rgba, png::BitDepth::Eight) => {
            r.next_frame(out.make_mut_bytes()).map_err(bad)?;
        }
        (png::ColorType::GrayscaleAlpha, png::BitDepth::Eight) => {
            let mut ga = vec![0; r.output_buffer_size().ok_or("too big to decode")?];
            r.next_frame(&mut ga).map_err(bad)?;
            for (px, s) in out.make_mut_slice().iter_mut().zip(ga.as_chunks::<2>().0) {
                *px = Rgba8Pixel::new(s[0], s[0], s[0], s[1]);
            }
        }
        (c, b) => return Err(format!("decodes to {c:?} at {b:?}, not 8-bit RGBA")),
    }
    Ok(out)
}

fn bad(e: png::DecodingError) -> String {
    format!("does not decode: {e}")
}

/// A sheet's PNG open at its first row, held to the budget and the grid
/// ([decode]).
fn reader<'a>(
    bytes: &'a [u8],
    meta: &AtlasMeta,
) -> Result<png::Reader<std::io::Cursor<&'a [u8]>>, String> {
    let mut d = png::Decoder::new(std::io::Cursor::new(bytes));
    d.set_transformations(
        png::Transformations::EXPAND | png::Transformations::STRIP_16 | png::Transformations::ALPHA,
    );
    let r = d.read_info().map_err(bad)?;
    let (w, h) = (r.info().width, r.info().height);
    let size = u64::from(w) * u64::from(h) * 4;
    if size > skin::MAX_DECODED_BYTES {
        return Err(format!(
            "{w}x{h} is {size} bytes decoded, over {}",
            skin::MAX_DECODED_BYTES
        ));
    }
    let (sw, sh) = meta.sheet();
    if (w, h) != (sw, sh) {
        return Err(format!(
            "{w}x{h} is not the {sw}x{sh} sheet its frame data gives"
        ));
    }
    Ok(r)
}

/// One frame of a face's sheet with its clear pixels left out, premultiplied:
/// the runs of the others, each (where it starts, how many) in the frame's
/// pixels row after row, and those pixels.
#[derive(Default)]
struct Packed {
    runs: Vec<(u32, u32)>,
    px: Vec<Rgba8Pixel>,
}

/// A face's sheet as it is held: every frame [Packed]. Three quarters and
/// more of a sheet is clear (of the built-in's and Skippy's alike), so 53 MB
/// of pixels are 13. Deflate would make them 9, for half a second more at
/// each change of face and 2 ms a frame for as long as the face plays; this
/// costs neither.
struct Frames {
    w: u32,
    h: u32,
    cols: u32,
    cells: Vec<Packed>,
}

impl Frames {
    /// A sheet's PNG, read row by row: the sheet itself never exists. The
    /// same checks and words as [decode]; an interlaced PNG, whose rows come
    /// in passes, is decoded whole first.
    fn read(bytes: &[u8], meta: &AtlasMeta) -> Result<Frames, String> {
        let mut out = Frames {
            w: meta.w,
            h: meta.h,
            cols: meta.cols,
            cells: (0..meta.frames).map(|_| Packed::default()).collect(),
        };
        let mut r = reader(bytes, meta)?;
        let (w, h) = (r.info().width, r.info().height);
        if r.info().interlaced {
            drop(r);
            let sheet = decode(bytes, meta)?;
            for (y, row) in (0..).zip(sheet.as_slice().chunks_exact(w as usize)) {
                out.row(y, row);
            }
        } else {
            let grey = match r.output_color_type() {
                (png::ColorType::Rgba, png::BitDepth::Eight) => false,
                (png::ColorType::GrayscaleAlpha, png::BitDepth::Eight) => true,
                (c, b) => return Err(format!("decodes to {c:?} at {b:?}, not 8-bit RGBA")),
            };
            let mut row = Vec::with_capacity(w as usize);
            for y in 0..h {
                let line = r
                    .next_row()
                    .map_err(bad)?
                    .ok_or("does not decode: the rows end early")?;
                row.clear();
                if grey {
                    let ga = line.data().as_chunks::<2>().0;
                    row.extend(ga.iter().map(|s| Rgba8Pixel::new(s[0], s[0], s[0], s[1])));
                } else {
                    let px = line.data().as_chunks::<4>().0;
                    row.extend(px.iter().map(|s| Rgba8Pixel::new(s[0], s[1], s[2], s[3])));
                }
                row.iter_mut().for_each(premultiply);
                out.row(y, &row);
            }
        }
        for f in &mut out.cells {
            f.runs.shrink_to_fit();
            f.px.shrink_to_fit();
        }
        Ok(out)
    }

    /// The sheet's row `y`, premultiplied, dealt out to the frames it crosses.
    fn row(&mut self, y: u32, line: &[Rgba8Pixel]) {
        let first = (y / self.h * self.cols) as usize;
        let base = y % self.h * self.w;
        let cells = self.cells.iter_mut().skip(first);
        for (f, cell) in cells.zip(line.chunks_exact(self.w as usize)) {
            for (i, p) in (base..).zip(cell).filter(|(_, p)| p.a > 0) {
                match f.runs.last_mut() {
                    Some((at, n)) if *at + *n == i => *n += 1,
                    _ => f.runs.push((i, 1)),
                }
                f.px.push(*p);
            }
        }
    }

    /// Frame `i` as a picture of its own.
    fn picture(&self, i: u32) -> Image {
        let mut out = SharedPixelBuffer::<Rgba8Pixel>::new(self.w, self.h);
        let px = out.make_mut_slice();
        if let Some(f) = self.cells.get(i as usize) {
            let mut rest = f.px.as_slice();
            for &(at, n) in &f.runs {
                let (run, left) = rest.split_at(n as usize);
                px[at as usize..][..run.len()].copy_from_slice(run);
                rest = left;
            }
        }
        Image::from_rgba8_premultiplied(out)
    }

    /// The box that holds the art of every frame: [art_box], of the frames.
    fn art(&self) -> Option<[u32; 4]> {
        let mut b: Option<[u32; 4]> = None;
        for f in &self.cells {
            let at = f.runs.iter().flat_map(|&(at, n)| at..at + n);
            for (i, _) in at.zip(&f.px).filter(|(_, p)| p.a >= ART_ALPHA) {
                let (x, y) = (i % self.w, i / self.w);
                b = Some(b.map_or([x, y, x + 1, y + 1], |[l, t, r, bt]| {
                    [l.min(x), t.min(y), r.max(x + 1), bt.max(y + 1)]
                }));
            }
        }
        b
    }

    /// What the frames hold, in bytes.
    fn bytes(&self) -> u64 {
        let of = |f: &Packed| size_of_val(&*f.runs) + size_of_val(&*f.px);
        self.cells.iter().map(|f| of(f) as u64).sum()
    }
}

/// A pixel this opaque, 0 to 255, is the character's art; fainter is the
/// picture's own haze or a stray edge, which the card need not keep off.
const ART_ALPHA: u8 = 16;

/// The first column, in frame px, that holds art in any frame of a sheet
/// of straight RGBA `px` (`sheet_w` wide, cut as `meta` says): the union
/// over the frames, so it is the same whatever the face is doing. None for
/// a sheet with no art in it.
pub fn art_col(px: &[Rgba8Pixel], sheet_w: u32, meta: &AtlasMeta) -> Option<u32> {
    let mut best: Option<u32> = None;
    for i in 0..meta.frames {
        let [cx, cy, w, h] = meta.clip(i);
        // only columns left of the best so far can improve on it
        let upto = best.map_or(w, |b| b.min(w));
        'cols: for x in 0..upto {
            for y in 0..h {
                let at = (cy + y) as usize * sheet_w as usize + (cx + x) as usize;
                if px.get(at).is_some_and(|p| p.a >= ART_ALPHA) {
                    best = Some(x);
                    break 'cols;
                }
            }
        }
    }
    best
}

/// The box, [left, top, right, bottom) in frame px, that holds the art of
/// every frame of a sheet of RGBA `px` (`sheet_w` wide, cut as `meta`
/// says): the union over the frames, so it stands still as the face plays.
/// None for a sheet with no art in it.
pub fn art_box(px: &[Rgba8Pixel], sheet_w: u32, meta: &AtlasMeta) -> Option<[u32; 4]> {
    let mut b: Option<[u32; 4]> = None;
    for i in 0..meta.frames {
        let [cx, cy, w, h] = meta.clip(i);
        for y in 0..h {
            for x in 0..w {
                let at = (cy + y) as usize * sheet_w as usize + (cx + x) as usize;
                if px.get(at).is_some_and(|p| p.a >= ART_ALPHA) {
                    b = Some(b.map_or([x, y, x + 1, y + 1], |[l, t, r, bt]| {
                        [l.min(x), t.min(y), r.max(x + 1), bt.max(y + 1)]
                    }));
                }
            }
        }
    }
    b
}

/// A frame's cell of the sheet, [x, y, w, h], cut to the art's box in it.
pub fn cut(clip: [u32; 4], art: [u32; 4]) -> [u32; 4] {
    let [l, t, r, b] = art;
    [clip[0] + l, clip[1] + t, r - l, b - t]
}

/// Where the skin's art begins on the stage, in units from the stage's
/// left (hud::art_edge): the leftmost column holding art in any frame of
/// any of its moods' atlases, so the card that stands off it does not move
/// as the face changes. The atlases are decoded one at a time and let go.
/// None where none decodes or none has art.
pub fn art_left(skin: &Skin) -> Option<f64> {
    let m = &skin.manifest.mascot;
    let mut frac: Option<f64> = None;
    for mood in skin.moods() {
        let Some(a) = skin.atlas(mood) else {
            continue;
        };
        let Ok(bytes) = a.png.bytes() else {
            continue;
        };
        let Ok(buf) = decode_straight(&bytes, &a.meta) else {
            continue;
        };
        if let Some(col) = art_col(buf.as_slice(), buf.width(), &a.meta) {
            let f = f64::from(col) / f64::from(a.meta.w.max(1));
            frac = Some(frac.map_or(f, |b| b.min(f)));
        }
    }
    frac.map(|f| hud::art_edge(f64::from(m.w), f64::from(m.h), f))
}

/// The mascot on show: the skin's display size in units (skin.json's
/// mascot.w and h), the frame's picture, the whole of it as a cell, and the
/// box the face's art keeps to in every frame ([Frames::art]) - the HUD's
/// character (hud::StageIn), which the stage cuts to that box.
#[derive(Clone, Debug)]
pub struct Mascot {
    pub w: f64,
    pub h: f64,
    pub img: slint::Image,
    pub clip: [u32; 4],
    /// [left, top, right, bottom) in frame px: the whole frame for no art
    pub art: [u32; 4],
}

/// A pack's swap atlas, decoded (Anim::swap): the sheet, its frame data
/// and the box its art keeps to in every frame ([art_box]), the whole frame
/// for none. The stage cuts each frame to that box as it cuts the face's
/// (hud::draw_stage).
#[derive(Clone, Debug)]
pub struct Swap {
    pub img: slint::Image,
    pub meta: AtlasMeta,
    /// [left, top, right, bottom) in frame px
    pub art: [u32; 4],
}

/// The atlas a mood plays: its frame data, its display size, its frames,
/// its art's box ([Frames::art]) and the frame that is a picture now.
struct Face {
    meta: AtlasMeta,
    size: (f64, f64),
    frames: Frames,
    art: Option<[u32; 4]>,
    shown: Option<(u32, Image)>,
}

fn face_of(skin: &Skin, mood: Mood) -> Result<Face, String> {
    let a = skin.atlas_for(mood);
    let frames = a
        .png
        .bytes()
        .map_err(|e| format!("cannot be read: {e}"))
        .and_then(|b| Frames::read(&b, &a.meta))?;
    let m = &skin.manifest.mascot;
    Ok(Face {
        meta: a.meta.clone(),
        size: (f64::from(m.w), f64::from(m.h)),
        art: frames.art(),
        frames,
        shown: None,
    })
}

/// A swap's atlas, decoded whole, as it plays for half a second: its frame
/// data, the image, its decoded bytes and its art's box ([art_box]).
struct Sheet {
    meta: AtlasMeta,
    image: Image,
    bytes: u64,
    art: Option<[u32; 4]>,
}

fn sheet_from(a: &Atlas) -> Result<Sheet, String> {
    let buf = a
        .png
        .bytes()
        .map_err(|e| format!("cannot be read: {e}"))
        .and_then(|b| decode(&b, &a.meta))?;
    Ok(Sheet {
        meta: a.meta.clone(),
        bytes: u64::from(buf.width()) * u64::from(buf.height()) * 4,
        art: art_box(buf.as_slice(), buf.width(), &a.meta),
        image: Image::from_rgba8_premultiplied(buf),
    })
}

/// `mood`'s sheet from `skin`, or, where it fails to decode, the default
/// skin's, with the line that says so.
fn open(skin: &Skin, mood: Mood) -> (Face, Option<String>) {
    match face_of(skin, mood) {
        Ok(s) => (s, None),
        Err(e) => {
            let face = skin.face(mood).as_str();
            let note = format!("skin {}: moods/{face}.png: {e}; using default", skin.id());
            let s = face_of(&Skin::default(), mood)
                .unwrap_or_else(|e| panic!("the built-in {face} atlas: {e}"));
            (s, Some(note))
        }
    }
}

/// The mascot as it plays: the skin, the true mood and the face it wears
/// (Skin::face), the face's frame data, its one sheet - read when the
/// mascot is first drawn (Anim::mascot) and let go with the Panel view
/// (Anim::release), which never draws it - the skin's swap sheet beside it
/// while a swap plays (Anim::swap), and the steps taken since that face
/// came on.
pub struct Anim {
    skin: Skin,
    mood: Mood,
    face: Mood,
    /// the face's frame data: the pack's until the sheet is decoded, the
    /// decode's own after - the default's where the pack's sheet failed
    meta: AtlasMeta,
    /// the mood the face came on for, which the sheet is opened for: the
    /// default's stand-in for a failed sheet is that mood's
    opened_for: Mood,
    sheet: Option<Face>,
    /// the skin's swap sheet, the second one held: decoded as a swap
    /// begins, let go as it ends (swap_over), and by release and set_skin
    swap: Option<Sheet>,
    /// the swap sheet failed to decode: the skin has none from then on
    swap_bad: bool,
    /// the failed sheet's line is said once a face, not at each decode
    noted: bool,
    step: u64,
    /// where the skin's art begins on the stage ([art_left]), found the
    /// first time the card asks and again after a skin change
    art: OnceCell<Option<f64>>,
}

impl Anim {
    /// `skin` playing `mood` from frame 0, its sheet not yet decoded.
    pub fn new(skin: Skin, mood: Mood) -> Anim {
        Anim {
            face: skin.face(mood),
            meta: skin.atlas_for(mood).meta.clone(),
            skin,
            mood,
            opened_for: mood,
            sheet: None,
            swap: None,
            swap_bad: false,
            noted: false,
            step: 0,
            art: OnceCell::new(),
        }
    }

    /// Another mood, as the prototype's draw function: a new face's sheet
    /// from frame 0, decoded at the next draw; the same face - the same
    /// mood, or another that wears it - keeps its frame and its sheet. The
    /// old sheet is let go here, so two are held only while the scene still
    /// draws the old one. True when the face changed: the scene's image is
    /// then the old one until the panel is drawn again.
    pub fn set_mood(&mut self, mood: Mood) -> bool {
        self.mood = mood;
        let face = self.skin.face(mood);
        if face == self.face {
            return false;
        }
        self.face = face;
        self.meta = self.skin.atlas_for(mood).meta.clone();
        self.opened_for = mood;
        self.sheet = None;
        self.noted = false;
        self.step = 0;
        true
    }

    /// Another skin, as a pick in the Skin menu puts it on (App::wear_skin):
    /// the face it gives the mood on now, from frame 0, decoded at the next
    /// draw, the old sheet let go as [Anim::set_mood] lets it go. The true
    /// mood is kept.
    pub fn set_skin(&mut self, skin: Skin) {
        self.face = skin.face(self.mood);
        self.meta = skin.atlas_for(self.mood).meta.clone();
        self.opened_for = self.mood;
        self.skin = skin;
        self.sheet = None;
        self.swap = None;
        self.swap_bad = false;
        self.noted = false;
        self.step = 0;
        self.art = OnceCell::new();
    }

    /// The decoded sheets let go, the swap's with the face's, as the Panel
    /// view leaves them: it never draws the mascot. The next
    /// [Anim::mascot] decodes the face again, the frame kept; the next swap
    /// decodes its sheet again.
    pub fn release(&mut self) {
        self.sheet = None;
        self.swap = None;
    }

    /// No swap is playing: its sheet let go, for the next one to decode.
    pub fn swap_over(&mut self) {
        self.swap = None;
    }

    /// The skin on show.
    pub fn skin(&self) -> &Skin {
        &self.skin
    }

    /// Where the skin's art begins on the stage, units from its left: found
    /// once for the skin worn ([art_left]), None where it cannot be.
    pub fn art_left(&self) -> Option<f64> {
        *self.art.get_or_init(|| art_left(&self.skin))
    }

    /// The true mood, for what says it (the hover card, later).
    pub fn mood(&self) -> Mood {
        self.mood
    }

    /// The face on show: the mood's, or its fallback's.
    pub fn face(&self) -> Mood {
        self.face
    }

    /// One step on, as the timer ticks.
    pub fn advance(&mut self) {
        self.step = self.step.wrapping_add(1);
    }

    pub fn frame(&self) -> u32 {
        let m = &self.meta;
        frame_at(m.play, m.frames, self.step)
    }

    /// More than one frame: something for a timer to step.
    pub fn animates(&self) -> bool {
        self.meta.frames > 1
    }

    /// A frame's time at the atlas's fps.
    pub fn interval(&self) -> Duration {
        Duration::from_secs_f64(1.0 / f64::from(self.meta.fps.max(1)))
    }

    /// What the face's packed sheet holds, in bytes: the one atlas, none
    /// before it is read and after its release. The swap sheet is a second
    /// one held beside it, counted by [Anim::swap_bytes] and not here.
    #[cfg_attr(not(test), allow(dead_code))]
    pub fn bytes(&self) -> u64 {
        self.sheet.as_ref().map_or(0, |s| s.frames.bytes())
    }

    /// What the decoded swap sheet holds, in bytes: none but while a swap
    /// plays.
    #[cfg_attr(not(test), allow(dead_code))]
    pub fn swap_bytes(&self) -> u64 {
        self.swap.as_ref().map_or(0, |s| s.bytes)
    }

    /// How long the skin's swap plays, ms, where it has one that has not
    /// failed to decode (hud::swap_ms): what a face switch lasts in place
    /// of hud::SWAP, and what holds the face at frame 0 meanwhile
    /// (App::mascot_step). Read from the loader's frame data: no decode.
    pub fn swap_len(&self) -> Option<i64> {
        self.skin
            .swap()
            .filter(|_| !self.swap_bad)
            .map(|a| hud::swap_ms(a.meta.frames, a.meta.fps))
    }

    /// The skin's swap atlas, decoded at the first call and held until
    /// [Anim::swap_over], [Anim::release] or [Anim::set_skin]; None for a
    /// skin with none. A sheet that fails to decode is one log line and, from
    /// then on, none: the swap is hud::SWAP's scaling as for any pack without
    /// one.
    pub fn swap(&mut self) -> Option<Swap> {
        let a = self.skin.swap().filter(|_| !self.swap_bad)?;
        if self.swap.is_none() {
            match sheet_from(a) {
                Ok(s) => self.swap = Some(s),
                Err(e) => {
                    selflog::line(&format!(
                        "skin {}: moods/{}.png: {e}; no swap",
                        self.skin.id(),
                        skin::SWAP
                    ));
                    self.swap_bad = true;
                    return None;
                }
            }
        }
        let s = self.swap.as_ref()?;
        Some(Swap {
            img: s.image.clone(),
            meta: s.meta.clone(),
            art: s.art.unwrap_or([0, 0, s.meta.w, s.meta.h]),
        })
    }

    /// The mascot at the frame on now, its sheet read first if it is
    /// not held: on the UI thread, before the frame that shows it. A sheet
    /// that fails to decode is the default's, in one line (see [open]).
    pub fn mascot(&mut self) -> Mascot {
        if self.sheet.is_none() {
            let (sheet, note) = open(&self.skin, self.opened_for);
            if let Some(n) = note
                && !std::mem::replace(&mut self.noted, true)
            {
                selflog::line(&n);
            }
            self.meta = sheet.meta.clone();
            self.sheet = Some(sheet);
        }
        let i = self.frame();
        let s = self.sheet.as_mut().expect("read above");
        let img = match &s.shown {
            Some((at, img)) if *at == i => img.clone(),
            _ => {
                let img = s.frames.picture(i);
                s.shown = Some((i, img.clone()));
                img
            }
        };
        let whole = [0, 0, s.meta.w, s.meta.h];
        Mascot {
            w: s.size.0,
            h: s.size.1,
            img,
            clip: whole,
            art: s.art.unwrap_or(whole),
        }
    }
}

/// What the mascot's timer must do (App::sync_mascot).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Tick {
    Keep,
    /// started, or started again at a new interval
    Start(Duration),
    Stop,
}

/// From the interval the timer runs at (None: stopped) and the one it
/// should (None: it should not run). A face whose atlas has another fps
/// starts it again at its own: a running timer keeps the interval it was
/// started with.
pub fn tick(running: Option<Duration>, want: Option<Duration>) -> Tick {
    match want {
        _ if running == want => Tick::Keep,
        Some(d) => Tick::Start(d),
        None => Tick::Stop,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::{Path, PathBuf};

    fn meta(frames: u32, w: u32, h: u32, cols: u32, play: Play) -> AtlasMeta {
        AtlasMeta {
            frames,
            fps: 15,
            w,
            h,
            cols,
            rows: frames.div_ceil(cols),
            play,
        }
    }

    /// A blank w x h PNG, 1 bit grey, as skin.rs's tests make them: a few
    /// hundred bytes whatever its size decoded.
    fn blank_png(w: u32, h: u32) -> Vec<u8> {
        let mut out = Vec::new();
        {
            let mut e = png::Encoder::new(&mut out, w, h);
            e.set_color(png::ColorType::Grayscale);
            e.set_depth(png::BitDepth::One);
            let mut wr = e.write_header().unwrap();
            wr.write_image_data(&vec![0; w.div_ceil(8) as usize * h as usize])
                .unwrap();
            wr.finish().unwrap();
        }
        out
    }

    /// What a [blank_png] of two 8 x 8 frames holds packed: blank is black
    /// and opaque, so every pixel, and a run a frame.
    const OPAQUE: u64 = 16 * 8 * 4 + 2 * 8;

    /// A folder of its own beside the test exe, emptied first.
    fn scratch(name: &str) -> PathBuf {
        let dir = std::env::current_exe()
            .unwrap()
            .parent()
            .unwrap()
            .join("data")
            .join("anim-test")
            .join(name);
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    fn put(dir: &Path, rel: &str, bytes: &[u8]) {
        let p = dir.join(rel);
        std::fs::create_dir_all(p.parent().unwrap()).unwrap();
        std::fs::write(p, bytes).unwrap();
    }

    fn frames(play: Play, n: u32, steps: u64) -> Vec<u32> {
        (0..steps).map(|s| frame_at(play, n, s)).collect()
    }

    #[test]
    fn a_loop_wraps_at_its_last_frame() {
        assert_eq!(frames(Play::Loop, 4, 9), [0, 1, 2, 3, 0, 1, 2, 3, 0]);
        assert_eq!(frame_at(Play::Loop, 24, 23), 23);
        assert_eq!(frame_at(Play::Loop, 24, 24), 0);
        assert_eq!(frames(Play::Loop, 1, 3), [0, 0, 0]);
        assert_eq!(frame_at(Play::Loop, 24, u64::MAX), (u64::MAX % 24) as u32);
    }

    #[test]
    fn a_pingpong_turns_at_each_end_without_showing_it_twice() {
        assert_eq!(
            frames(Play::Pingpong, 4, 10),
            [0, 1, 2, 3, 2, 1, 0, 1, 2, 3]
        );
        assert_eq!(frames(Play::Pingpong, 2, 4), [0, 1, 0, 1]);
        assert_eq!(frames(Play::Pingpong, 1, 3), [0, 0, 0]);
        // 22 frames: up 0..21, back down to 1, 42 steps a round
        assert_eq!(frame_at(Play::Pingpong, 22, 21), 21);
        assert_eq!(frame_at(Play::Pingpong, 22, 22), 20);
        assert_eq!(frame_at(Play::Pingpong, 22, 41), 1);
        assert_eq!(frame_at(Play::Pingpong, 22, 42), 0);
    }

    /// 4096 x 4096 is 67,108,864 bytes decoded, the budget exactly: it
    /// decodes. A pixel more a side is over it, and refused before a pixel
    /// is made; a sheet not its grid is refused too.
    #[test]
    fn the_decoded_budget_holds_at_its_edge() {
        let at = meta(16, 256, 4096, 16, Play::Loop);
        let buf = decode(&blank_png(4096, 4096), &at).unwrap();
        assert_eq!(
            u64::from(buf.width()) * u64::from(buf.height()) * 4,
            skin::MAX_DECODED_BYTES
        );
        assert_eq!(skin::MAX_DECODED_BYTES, 67_108_864);
        // blank and grey: every pixel black, opaque
        assert!(buf.as_bytes().chunks(4).all(|p| p == [0, 0, 0, 255]));
        let over = meta(16, 256, 4097, 16, Play::Loop);
        assert_eq!(
            decode(&blank_png(4096, 4097), &over).unwrap_err(),
            "4096x4097 is 67125248 bytes decoded, over 67108864"
        );
        let wide = meta(1, 4097, 4096, 1, Play::Loop);
        assert_eq!(
            decode(&blank_png(4097, 4096), &wide).unwrap_err(),
            "4097x4096 is 67125248 bytes decoded, over 67108864"
        );
        assert_eq!(
            decode(&blank_png(512, 512), &at).unwrap_err(),
            "512x512 is not the 4096x4096 sheet its frame data gives"
        );
    }

    /// `held` bytes of a sheet of `whole` decoded: packed, a quarter at most.
    fn packed(held: u64, whole: u64) -> bool {
        held > 0 && held * 4 < whole
    }

    /// The default skin's idle: no sheet held until the mascot is drawn,
    /// then one, packed, frame 0 at the start; stepped, a redraw
    /// keeps the frame; a mood switch starts the new sheet at frame 0 and
    /// still holds one; the same mood keeps its frame.
    #[test]
    fn one_sheet_is_held_and_a_mood_switch_starts_at_frame_0() {
        let mut a = Anim::new(Skin::default(), Mood::Idle);
        assert_eq!(a.bytes(), 0, "nothing decoded before the first draw");
        assert!(a.animates());
        assert_eq!(a.interval(), Duration::from_secs_f64(1.0 / 10.0));
        for _ in 0..9 {
            a.advance();
        }
        assert_eq!(a.frame(), 9);
        let m = a.mascot();
        let held = a.bytes();
        assert!(packed(held, 3840 * 3072 * 4), "{held}");
        assert_eq!((m.w, m.h, m.clip), (160.0, 128.0, [0, 0, 480, 384]));
        assert_eq!(a.mascot().img, m.img, "a redraw keeps the frame");
        a.set_mood(Mood::Idle);
        assert_eq!(a.frame(), 9, "the same mood keeps its frame");
        assert_eq!(a.bytes(), held, "and its sheet");
        a.set_mood(Mood::Ready);
        assert_eq!((a.frame(), a.bytes()), (0, 0), "the old sheet let go");
        assert_ne!(a.mascot().img, m.img);
        assert!(packed(a.bytes(), 3840 * 2688 * 4), "{}", a.bytes());
    }

    /// The frames as they are held against the sheet decoded whole: the
    /// same pixels in each and the same art box, for every sheet of the
    /// built-in, a grey one, and one whose last row of cells is not full.
    #[test]
    fn packed_frames_are_the_sheets_cells_pixel_for_pixel() {
        let same = |png: &[u8], meta: &AtlasMeta, name: &str| {
            let sheet = decode(png, meta).unwrap();
            let f = Frames::read(png, meta).unwrap();
            assert_eq!(f.cells.len() as u32, meta.frames, "{name}");
            assert_eq!(
                f.art(),
                art_box(sheet.as_slice(), sheet.width(), meta),
                "{name}"
            );
            for i in 0..meta.frames {
                let [x, y, w, h] = meta.clip(i).map(|v| v as usize);
                let got = f.picture(i).to_rgba8_premultiplied().unwrap();
                assert_eq!((got.width(), got.height()), (meta.w, meta.h));
                let rows = sheet.as_slice().chunks_exact(sheet.width() as usize);
                let want = rows.skip(y).take(h).flat_map(|r| &r[x..x + w]);
                assert!(got.as_slice().iter().eq(want), "{name}: frame {i}");
            }
        };
        let skin = Skin::default();
        for mood in skin.moods() {
            let a = skin.atlas(mood).unwrap();
            same(&a.png.bytes().unwrap(), &a.meta, mood.as_str());
        }
        same(&blank_png(16, 8), &meta(2, 8, 8, 2, Play::Loop), "grey");
        let odd = rgba_png(24, 16, |x, y| ((x * 31 + y * 17) % 256) as u8);
        same(&odd, &meta(5, 8, 8, 3, Play::Loop), "five of six cells");
    }

    /// A frame drawn from its own picture is, byte for byte, the frame drawn
    /// from its cell of the whole sheet, at every scale a screen has: the
    /// renderer takes each pixel by its place in the cell.
    #[test]
    fn a_frames_picture_draws_as_its_cell_of_the_sheet_at_every_scale() {
        use crate::scene::{self, golden};
        let skin = Skin::default();
        let a = skin.atlas_for(Mood::Idle);
        let png = a.png.bytes().unwrap();
        let sheet = Image::from_rgba8_premultiplied(decode(&png, &a.meta).unwrap());
        let f = Frames::read(&png, &a.meta).unwrap();
        let art = f.art().unwrap();
        let (sc, win) = golden::scene();
        for scale_factor in [1.0_f32, 1.25, 1.5, 1.75, 2.0] {
            win.dispatch_event(slint::platform::WindowEvent::ScaleFactorChanged { scale_factor });
            let side = (600.0 * scale_factor) as u32;
            for i in [0, 7, 63] {
                let draw = |img: &Image, cell: [u32; 4]| {
                    let (w, h) = (f64::from(art[2] - art[0]), f64::from(art[3] - art[1]));
                    let p = scene::image(20.3, 30.7, w * 1.1, h * 1.1, img, cut(cell, art));
                    scene::show(&sc, vec![p]);
                    golden::render(&sc, &win, side, side)
                };
                let want = draw(&sheet, a.meta.clip(i));
                let got = draw(&f.picture(i), [0, 0, a.meta.w, a.meta.h]);
                assert!(want.iter().any(|c| *c > 0), "something is drawn");
                assert!(got == want, "frame {i} at {scale_factor}");
            }
        }
    }

    /// The Panel view lets the sheet go and the next draw decodes it again,
    /// to the same pixels and on the same frame; a mood switch while it is
    /// let go starts the new face at frame 0, the same face keeps its frame.
    #[test]
    fn a_released_sheet_decodes_again_to_the_same_pixels() {
        let mut a = Anim::new(Skin::default(), Mood::Idle);
        a.release();
        assert_eq!(a.bytes(), 0);
        for _ in 0..3 {
            a.advance();
        }
        let m = a.mascot();
        assert!(packed(a.bytes(), 3840 * 3072 * 4), "{}", a.bytes());
        a.release();
        assert_eq!(a.bytes(), 0);
        assert_eq!(a.frame(), 3, "release keeps the frame");
        assert!(!a.set_mood(Mood::Idle));
        assert_eq!(a.frame(), 3, "the same face keeps its frame");
        let again = a.mascot();
        assert_eq!(again.clip, m.clip);
        assert_eq!(
            again.img.to_rgba8().unwrap().as_bytes(),
            m.img.to_rgba8().unwrap().as_bytes()
        );
        a.release();
        assert!(a.set_mood(Mood::Ready));
        assert_eq!((a.face(), a.frame(), a.bytes()), (Mood::Ready, 0, 0));
        a.advance();
        a.release();
        a.mascot();
        assert_eq!(a.frame(), 1);
        assert!(a.set_mood(Mood::Idle));
        assert_eq!((a.frame(), a.bytes()), (0, 0));
        assert_eq!(a.mascot().clip, [0, 0, 480, 384]);
    }

    /// A pack whose idle sheet has a good header and nothing after it:
    /// the loader takes it, the decode fails, and the default skin's idle
    /// plays in its place with one line; its ready decodes as its own.
    #[test]
    fn a_sheet_that_fails_to_decode_plays_the_default_atlas() {
        let data = scratch("broken-sheet");
        let dir = data.join("skins").join("mini");
        let skin_json = r#"{ "format": 1, "id": "mini", "name": "Mini", "voice": "MINI",
            "mascot": { "w": 8, "h": 8, "scale": 1 }, "moods": ["idle", "ready"] }"#;
        put(&dir, "skin.json", skin_json.as_bytes());
        let frames =
            br#"{ "frames": 2, "fps": 10, "w": 8, "h": 8, "cols": 2, "play": "pingpong" }"#;
        put(&dir, "moods/idle.json", frames);
        put(&dir, "moods/ready.json", frames);
        // the signature and IHDR alone: 33 bytes
        put(&dir, "moods/idle.png", &blank_png(16, 8)[..33]);
        put(&dir, "moods/ready.png", &blank_png(16, 8));
        let s = skin::load(&data, "mini").unwrap();
        let (idle, note) = open(&s, Mood::Idle);
        let note = note.unwrap();
        assert!(
            note.starts_with("skin mini: moods/idle.png: does not decode: "),
            "{note}"
        );
        assert!(note.ends_with("; using default"), "{note}");
        assert_eq!((idle.meta.frames, idle.size), (64, (160.0, 128.0)));
        let (ready, note) = open(&s, Mood::Ready);
        assert_eq!(note, None);
        assert_eq!(
            (
                ready.meta.frames,
                ready.meta.play,
                ready.size,
                ready.frames.bytes()
            ),
            (2, Play::Pingpong, (8.0, 8.0), OPAQUE)
        );
        // the pack's frame data stands until the draw finds the sheet bad,
        // then the default's plays; let go and drawn again, still the default's
        let mut a = Anim::new(s, Mood::Idle);
        assert_eq!(
            (a.animates(), a.interval()),
            (true, Duration::from_millis(100))
        );
        assert_eq!(a.mascot().clip, [0, 0, 480, 384]);
        assert_eq!(a.interval(), Duration::from_secs_f64(1.0 / 10.0));
        a.release();
        assert_eq!(a.mascot().clip, [0, 0, 480, 384]);
        assert!(packed(a.bytes(), 47_185_920), "{}", a.bytes());
        let _ = std::fs::remove_dir_all(&data);
    }

    /// A synthetic pack `mini` of 8 x 8 frames, two to a sheet: each
    /// mood listed with its fps, sad falling back to idle.
    fn mini(data: &Path, moods: &[(&str, u32)]) -> PathBuf {
        let dir = data.join("skins").join("mini");
        let list: Vec<String> = moods.iter().map(|(m, _)| format!("\"{m}\"")).collect();
        let skin_json = format!(
            r#"{{ "format": 1, "id": "mini", "name": "Mini", "voice": "MINI",
            "mascot": {{ "w": 8, "h": 8, "scale": 1 }}, "moods": [{}],
            "fallback": {{ "sad": "idle" }} }}"#,
            list.join(", ")
        );
        put(&dir, "skin.json", skin_json.as_bytes());
        for (m, fps) in moods {
            let frames = format!(r#"{{ "frames": 2, "fps": {fps}, "w": 8, "h": 8, "cols": 2 }}"#);
            put(&dir, &format!("moods/{m}.json"), frames.as_bytes());
            put(&dir, &format!("moods/{m}.png"), &blank_png(16, 8));
        }
        dir
    }

    /// Acceptance, "remove one atlas of a loaded pack and Refresh": sad's
    /// sheet gone, the pack loads with one line, and sad wears idle - the
    /// face idle's, the sheet and frame kept, the true mood still sad.
    #[test]
    fn a_removed_atlas_wears_its_fallback_with_one_line() {
        let data = scratch("removed-atlas");
        let dir = mini(&data, &[("idle", 10), ("ready", 10), ("sad", 10)]);
        std::fs::remove_file(dir.join("moods/sad.png")).unwrap();
        let s = skin::load_or_default(&data, "mini");
        assert_eq!(s.id(), "mini");
        assert_eq!(
            s.notes,
            ["skin mini: moods/sad.png: missing; sad wears idle"]
        );
        let mut a = Anim::new(s, Mood::Idle);
        a.advance();
        assert!(!a.set_mood(Mood::Sad), "idle's face: no new sheet");
        assert_eq!((a.mood(), a.face(), a.frame()), (Mood::Sad, Mood::Idle, 1));
        assert!(a.set_mood(Mood::Ready));
        assert_eq!(
            (a.mood(), a.face(), a.frame()),
            (Mood::Ready, Mood::Ready, 0)
        );
        let _ = std::fs::remove_dir_all(&data);
    }

    /// The Skin menu's live switch and a pack deleted while it shows
    /// (App::wear_skin, App::skin_gone): the pack is gone, its load is the
    /// default with one line, and the mascot wears it on the same mood at
    /// frame 0; put back, the pack loads again and is worn again.
    #[test]
    fn a_deleted_pack_shows_the_default_and_comes_back() {
        let data = scratch("deleted-pack");
        let dir = mini(&data, &[("idle", 10), ("ready", 10)]);
        let mut a = Anim::new(skin::load_or_default(&data, "mini"), Mood::Idle);
        a.advance();
        assert_eq!((a.skin().id(), a.frame()), ("mini", 1));
        assert!(!a.skin().gone());
        std::fs::remove_dir_all(&dir).unwrap();
        assert!(a.skin().gone());
        let s = skin::load_or_default(&data, "mini");
        assert_eq!(
            (s.id(), s.notes.as_slice()),
            (
                skin::DEFAULT,
                &["skin mini: skins/mini: not found; using default".to_string()][..]
            )
        );
        a.set_skin(s);
        assert_eq!(
            (a.skin().id(), a.mood(), a.frame()),
            (skin::DEFAULT, Mood::Idle, 0)
        );
        assert!(!a.skin().gone(), "the built-in is never gone");
        assert_eq!(a.bytes(), 0, "set_skin decodes nothing");
        a.mascot();
        assert!(
            packed(a.bytes(), 3840 * 3072 * 4),
            "the default's idle sheet"
        );
        mini(&data, &[("idle", 10), ("ready", 10)]);
        a.advance();
        a.set_skin(skin::load_or_default(&data, "mini"));
        assert_eq!(
            (a.skin().id(), a.mood(), a.frame()),
            ("mini", Mood::Idle, 0)
        );
        a.mascot();
        assert_eq!(a.bytes(), OPAQUE);
        let _ = std::fs::remove_dir_all(&data);
    }

    /// The timer: started at the face's fps while it should run, stopped
    /// when it should not, and started again when a mood switch brings a
    /// face whose atlas has another fps - not when the fps is the same.
    #[test]
    fn the_timer_starts_again_when_the_fps_changes() {
        let (a15, a10) = (
            Duration::from_secs_f64(1.0 / 15.0),
            Duration::from_secs_f64(1.0 / 10.0),
        );
        assert_eq!(tick(None, Some(a15)), Tick::Start(a15));
        assert_eq!(tick(Some(a15), Some(a15)), Tick::Keep);
        assert_eq!(tick(Some(a15), Some(a10)), Tick::Start(a10));
        assert_eq!(tick(Some(a15), None), Tick::Stop);
        assert_eq!(tick(None, None), Tick::Keep);

        let data = scratch("fps");
        mini(&data, &[("idle", 15), ("ready", 10), ("pleased", 15)]);
        let mut a = Anim::new(skin::load(&data, "mini").unwrap(), Mood::Idle);
        let at = a.interval();
        assert_eq!(at, a15);
        assert!(a.set_mood(Mood::Pleased));
        assert_eq!(tick(Some(at), Some(a.interval())), Tick::Keep, "15 to 15");
        assert!(a.set_mood(Mood::Ready));
        assert_eq!(tick(Some(at), Some(a.interval())), Tick::Start(a10));
        let _ = std::fs::remove_dir_all(&data);
    }

    /// An 8-bit RGBA PNG, white where `alpha` says how opaque.
    fn rgba_png(w: u32, h: u32, alpha: impl Fn(u32, u32) -> u8) -> Vec<u8> {
        let mut raw = Vec::new();
        for y in 0..h {
            for x in 0..w {
                raw.extend([255, 255, 255, alpha(x, y)]);
            }
        }
        let mut out = Vec::new();
        {
            let mut e = png::Encoder::new(&mut out, w, h);
            e.set_color(png::ColorType::Rgba);
            e.set_depth(png::BitDepth::Eight);
            let mut wr = e.write_header().unwrap();
            wr.write_image_data(&raw).unwrap();
            wr.finish().unwrap();
        }
        out
    }

    /// A pack `mini` of 8 x 8 frames, two to a sheet, each mood `(name, col)`
    /// with art from column `col` of its first frame and from `col + 1` of
    /// its second, and a haze too faint to count at column 0.
    fn art_pack(data: &Path, moods: &[(&str, u32)]) {
        let dir = mini(
            data,
            &moods.iter().map(|(m, _)| (*m, 10)).collect::<Vec<_>>(),
        );
        for (m, col) in moods {
            let sheet = rgba_png(16, 8, |x, y| match (x, y) {
                (0, 0) => ART_ALPHA - 1,
                (x, 4) if x == *col || x == 8 + col + 1 => 255,
                _ => 0,
            });
            put(&dir, &format!("moods/{m}.png"), &sheet);
        }
    }

    /// The art's left edge: the first column with alpha 16 or more in any
    /// frame (the union over the frames), in frame px.
    #[test]
    fn the_arts_left_edge_is_the_first_column_of_any_frame_with_art() {
        let at = meta(2, 8, 4, 2, Play::Loop);
        let sheet = |f: &dyn Fn(u32, u32) -> u8| {
            let mut px = vec![Rgba8Pixel::new(255, 255, 255, 0); 16 * 4];
            for y in 0..4 {
                for x in 0..16 {
                    px[(y * 16 + x) as usize].a = f(x, y);
                }
            }
            px
        };
        // frame 0 from column 3, frame 1 from column 1 of its own: 1 wins
        let px = sheet(&|x, y| {
            if (x, y) == (3, 2) || (x, y) == (9, 0) {
                255
            } else {
                0
            }
        });
        assert_eq!(art_col(&px, 16, &at), Some(1));
        // 15 is haze, 16 is art; a column of frame 1 is not frame 0's
        let px = sheet(&|x, y| match (x, y) {
            (0, 0) => ART_ALPHA - 1,
            (2, 3) => ART_ALPHA,
            (8, 1) => ART_ALPHA - 1,
            _ => 0,
        });
        assert_eq!(art_col(&px, 16, &at), Some(2));
        // nothing but haze: no art
        let px = sheet(&|_, _| ART_ALPHA - 1);
        assert_eq!(art_col(&px, 16, &at), None);
    }

    /// The edge on the stage: a picture fit in the character's box (hud::CHAR_BOX,
    /// 480 x 384 at x 92), the art's share of its width on from its left.
    #[test]
    fn the_art_edge_is_fit_in_the_character_box() {
        // the default skin's 160 x 128: 3 up, as wide as the box
        assert_eq!(hud::art_edge(160.0, 128.0, 0.25), 92.0 + 120.0);
        // a narrow one, 80 x 160, is 2.4 up, 192 x 384, and sits in the
        // box's middle, 144 from its left: its art from the half is 332 from
        // the stage's
        assert_eq!(
            hud::character_rect(80.0, 160.0),
            [236.0, 22.0 + hud::BAR_STRIP, 192.0, 384.0]
        );
        assert_eq!(hud::art_edge(80.0, 160.0, 0.5), 332.0);
        assert_eq!(hud::art_edge(80.0, 160.0, 0.0), 236.0);
    }

    /// A pack's art edge is the union over every mood's atlas, on the stage
    /// as the stage fits the mascot, and found again after a skin change.
    #[test]
    fn a_skins_art_edge_is_the_union_over_its_moods() {
        let data = scratch("art-edge");
        // 8 x 8 fit at 48 x: 384 wide at x 140; 1/8 of that is 48
        art_pack(&data, &[("idle", 3), ("ready", 1)]);
        let s = skin::load(&data, "mini").unwrap();
        assert_eq!(art_left(&s), Some(140.0 + 48.0));
        let mut a = Anim::new(s, Mood::Idle);
        assert_eq!(a.art_left(), Some(188.0));
        // the same worn mood or not: the pack's, not the face's
        assert!(a.set_mood(Mood::Ready));
        assert_eq!(a.art_left(), Some(188.0));
        // another pack put on: its own edge, from its own atlases
        art_pack(&data, &[("idle", 5), ("ready", 4)]);
        a.set_skin(skin::load(&data, "mini").unwrap());
        assert_eq!(a.art_left(), Some(140.0 + 4.0 * 48.0));
        // art nowhere: none
        let dir = mini(&data, &[("idle", 10), ("ready", 10)]);
        put(&dir, "moods/idle.png", &rgba_png(16, 8, |_, _| 0));
        put(&dir, "moods/ready.png", &rgba_png(16, 8, |_, _| 0));
        assert_eq!(art_left(&skin::load(&data, "mini").unwrap()), None);
        let _ = std::fs::remove_dir_all(&data);
    }

    /// A pack `mini` (idle and ready, 8 x 8 frames) with a swap atlas: 4
    /// frames of 8 x 8 on a 2 x 2 sheet at 20 fps, art in frame 1 at (1, 2)
    /// and in frame 2 at (5, 6), so its art box is [1, 2, 6, 7]. `png` is
    /// the swap sheet's file.
    fn swap_pack(data: &Path, png: &[u8]) -> PathBuf {
        let dir = mini(data, &[("idle", 10), ("ready", 10)]);
        put(
            &dir,
            "moods/swap.json",
            br#"{ "frames": 4, "fps": 20, "w": 8, "h": 8, "cols": 2 }"#,
        );
        put(&dir, "moods/swap.png", png);
        dir
    }

    fn swap_sheet() -> Vec<u8> {
        rgba_png(16, 16, |x, y| match (x, y) {
            (9, 2) | (5, 14) => 255,
            _ => 0,
        })
    }

    /// The swap sheet is decoded when a swap asks, not at the skin's
    /// load nor the face's first draw; it is a second sheet, counted apart
    /// from the face's, with the art box of its frames; a mood switch lets
    /// the face's sheet go and keeps the swap's (which is what plays it), the
    /// new face at frame 0; the swap's end lets its sheet go and keeps the
    /// face's; a release and a skin change let both go; the next swap decodes
    /// it again.
    #[test]
    fn a_swap_sheet_is_held_only_while_it_plays() {
        let data = scratch("swap-sheet");
        swap_pack(&data, &swap_sheet());
        let s = skin::load(&data, "mini").unwrap();
        assert!(s.notes.is_empty(), "{:?}", s.notes);
        let mut a = Anim::new(s.clone(), Mood::Idle);
        assert_eq!(a.swap_len(), Some(200), "4 frames at 20 a second");
        assert_eq!((a.bytes(), a.swap_bytes()), (0, 0), "nothing at the load");
        a.mascot();
        assert_eq!((a.bytes(), a.swap_bytes()), (OPAQUE, 0), "the face alone");
        let sw = a.swap().expect("the swap sheet");
        assert_eq!((sw.meta.frames, sw.meta.fps), (4, 20));
        assert_eq!(sw.art, [1, 2, 6, 7], "the union over its frames");
        assert_eq!(
            (a.bytes(), a.swap_bytes()),
            (OPAQUE, 16 * 16 * 4),
            "a second sheet beside the face's"
        );
        assert_eq!(a.swap().unwrap().img, sw.img, "held, not decoded again");
        // the mood switch that plays it: the face's sheet goes, the swap's stays
        a.advance();
        a.advance();
        assert!(a.set_mood(Mood::Ready));
        assert_eq!((a.bytes(), a.swap_bytes()), (0, 16 * 16 * 4));
        assert_eq!(a.swap().unwrap().img, sw.img);
        assert_eq!(
            (a.frame(), a.mascot().clip),
            (0, [0, 0, 8, 8]),
            "the new face starts at frame 0"
        );
        a.swap_over();
        assert_eq!((a.bytes(), a.swap_bytes()), (OPAQUE, 0), "it is over");
        assert!(a.swap().is_some());
        a.release();
        assert_eq!((a.bytes(), a.swap_bytes()), (0, 0));
        assert!(a.swap().is_some());
        assert_eq!(a.swap_bytes(), 16 * 16 * 4, "decoded again");
        a.set_skin(s);
        assert_eq!((a.bytes(), a.swap_bytes()), (0, 0));
        assert!(a.swap().is_some());
        // a skin with none: no swap, no length, nothing decoded
        let dir = mini(&data, &[("idle", 10), ("ready", 10)]);
        for n in ["moods/swap.json", "moods/swap.png"] {
            std::fs::remove_file(dir.join(n)).unwrap();
        }
        a.set_skin(skin::load(&data, "mini").unwrap());
        assert_eq!((a.swap_len(), a.swap_bytes()), (None, 0));
        assert!(a.swap().is_none());
        // the built-in's own
        let mut d = Anim::new(Skin::default(), Mood::Idle);
        assert_eq!(d.swap_len(), Some(600), "18 frames at 30 a second");
        assert!(d.swap().is_some());
        let _ = std::fs::remove_dir_all(&data);
    }

    /// A swap sheet with a good header and nothing after it: the loader
    /// takes it, the decode fails, and that skin has no swap from then on
    /// (no length, so the pop plays) with the face's own sheet untouched;
    /// a skin worn after it tries again.
    #[test]
    fn a_swap_sheet_that_fails_to_decode_is_no_swap() {
        let data = scratch("swap-broken");
        swap_pack(&data, &blank_png(16, 16)[..33]);
        let s = skin::load(&data, "mini").unwrap();
        assert!(
            s.notes.is_empty() && s.swap().is_some(),
            "the header passes"
        );
        let mut a = Anim::new(s, Mood::Idle);
        assert_eq!(a.swap_len(), Some(200));
        assert!(a.swap().is_none());
        assert_eq!((a.swap_len(), a.swap_bytes()), (None, 0));
        assert!(a.swap().is_none(), "and stays none");
        assert_eq!(a.mascot().clip, [0, 0, 8, 8]);
        assert_eq!(a.bytes(), OPAQUE);
        // another sheet, a good one, worn after: tried again
        swap_pack(&data, &swap_sheet());
        a.set_skin(skin::load(&data, "mini").unwrap());
        assert_eq!(a.swap_len(), Some(200));
        assert!(a.swap().is_some());
        let _ = std::fs::remove_dir_all(&data);
    }

    /// A data folder with no skins/ in it: the default skin, its idle
    /// decoded and playing, no line logged.
    #[test]
    fn the_mascot_plays_with_no_skins_folder() {
        let data = scratch("no-skins");
        assert!(!data.join("skins").exists());
        let s = skin::load_or_default(&data, skin::DEFAULT);
        assert!(s.notes.is_empty(), "{:?}", s.notes);
        let (sheet, note) = open(&s, Mood::Idle);
        assert_eq!(note, None);
        assert!(packed(sheet.frames.bytes(), 47_185_920));
        let mut a = Anim::new(s, Mood::Idle);
        assert!(a.animates());
        assert_eq!(a.mascot().clip, [0, 0, 480, 384]);
        let _ = std::fs::remove_dir_all(&data);
    }

    /// Not a check: what a sheet's first-use decode costs on the UI thread
    /// (file read, PNG decode, premultiply, art box), for a face's sheet and
    /// the swap's, of the private Skippy pack in <repo>/data/skins where it
    /// is. `cargo test -p chatq-overlay --release -- --ignored --nocapture
    /// real_pack_decode_times` prints the milliseconds (debug without
    /// `--release`: the build profile is in the line).
    #[test]
    #[ignore = "reads the private pack at data/skins/skippy and prints times"]
    fn real_pack_decode_times() {
        let data = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../data");
        let Ok(s) = skin::load(&data, "skippy") else {
            println!("no skippy pack under {}", data.display());
            return;
        };
        let profile = if cfg!(debug_assertions) {
            "debug"
        } else {
            "release"
        };
        let mut a = Anim::new(s, Mood::Idle);
        for run in 0..5 {
            a.release();
            let t = std::time::Instant::now();
            a.mascot();
            let face = t.elapsed();
            let t = std::time::Instant::now();
            let sw = a.swap().expect("the pack's swap sheet");
            let swap = t.elapsed();
            let t = std::time::Instant::now();
            for _ in 0..50 {
                a.advance();
                a.mascot();
            }
            let frame = t.elapsed() / 50;
            println!(
                "[{profile}] run {run}: idle sheet {} B in {:.1} ms, a frame in {:.2} ms; swap sheet {} B ({} frames at {} fps) in {:.1} ms",
                a.bytes(),
                face.as_secs_f64() * 1000.0,
                frame.as_secs_f64() * 1000.0,
                a.swap_bytes(),
                sw.meta.frames,
                sw.meta.fps,
                swap.as_secs_f64() * 1000.0
            );
        }
    }
}
