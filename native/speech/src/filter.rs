//! What is done to the model's sound: the skin's filter, then 24 kHz to the
//! 16 kHz the desk device plays.

use std::f32::consts::{FRAC_1_SQRT_2, PI};

/// The model's rate, and the device's.
pub const FROM: usize = 24_000;
pub const TO: usize = 16_000;

/// Whether `name` is a filter there is. The empty name is none.
pub fn known(name: &str) -> bool {
    matches!(name, "" | "metal")
}

/// `x` without the silence at its ends. The model leaves a quarter of a second
/// before each part of a line and half a second after it, so two in a row stood
/// 0.7 s apart.
pub fn trim(mut x: Vec<f32>) -> Vec<f32> {
    const STEP: usize = FROM / 100;
    let loud: Vec<f32> = x
        .as_chunks::<STEP>()
        .0
        .iter()
        .map(|c| (c.iter().map(|v| v * v).sum::<f32>() / STEP as f32).sqrt())
        .collect();
    let least = 0.015 * loud.iter().copied().fold(0., f32::max);
    let first = loud.iter().position(|v| *v > least);
    let (Some(first), Some(last)) = (first, loud.iter().rposition(|v| *v > least)) else {
        return Vec::new();
    };
    // a little is left at each end: a soft sound begins and dies away there
    x.truncate((last + 5) * STEP);
    x.drain(..first.saturating_sub(2) * STEP);
    x
}

/// "Ha" said `times` times, each a little lower, out of one word `x` that begins
/// with it: up to where the word's last sound shuts the vowel.
pub fn laugh(x: Vec<f32>, times: usize) -> Vec<f32> {
    const STEP: usize = FROM / 100;
    let mut x = trim(x);
    let loud: Vec<f32> = x
        .as_chunks::<STEP>()
        .0
        .iter()
        .map(|c| c.iter().map(|v| v * v).sum())
        .collect();
    let Some(top) = (0..loud.len()).max_by(|a, b| loud[*a].total_cmp(&loud[*b])) else {
        return Vec::new();
    };
    // 9 dB below the loudest
    let shut = loud[top..].iter().position(|v| *v < loud[top] / 8.);
    x.truncate((top + shut.unwrap_or(loud.len() - top)) * STEP);
    let fade = (FROM / 40).min(x.len());
    for (i, v) in x.iter_mut().rev().take(fade).enumerate() {
        *v *= i as f32 / fade as f32;
    }
    let mut out = Vec::new();
    for i in 0..times {
        let pace = 1.04 - 0.1 * i as f32 / times.saturating_sub(1).max(1) as f32;
        let long = (x.len().saturating_sub(1) as f32 / pace) as usize;
        out.extend((0..long).map(|k| {
            let at = k as f32 * pace;
            let (a, b) = (x[at as usize], x[(at as usize + 1).min(x.len() - 1)]);
            a + (b - a) * at.fract()
        }));
        if i + 1 < times {
            out.resize(out.len() + FROM * 11 / 100, 0.);
        }
    }
    out
}

/// The pitch of a cry, "Noooo!": seconds from its start, and Hz. Measured of the
/// one in the game: up past a high F, flat on it, and down at the very end.
const CRY: [(f32, f32); 15] = [
    (0., 173.),
    (0.05, 198.),
    (0.1, 249.),
    (0.15, 287.),
    (0.2, 349.),
    (0.25, 391.),
    (0.3, 383.),
    (0.35, 349.23),
    (2.8, 349.23),
    (2.85, 321.),
    (2.9, 293.),
    (2.95, 293.),
    (3., 265.),
    (3.05, 233.),
    (3.1, 196.),
];

/// The height at `x` of the line through `points`.
fn on(points: &[(f32, f32)], x: f32) -> f32 {
    let i = points.partition_point(|p| p.0 <= x);
    if i == 0 || i == points.len() {
        return points[i.saturating_sub(1)].1;
    }
    let ((x0, y0), (x1, y1)) = (points[i - 1], points[i]);
    y0 + (y1 - y0) * (x - x0) / (x1 - x0)
}

/// How many samples one period of the voice is around `at`, if it is a voice.
fn period(x: &[f32], at: usize) -> Option<usize> {
    const LEAST: usize = FROM / 260;
    const MOST: usize = FROM / 70;
    let from = at.saturating_sub(FROM * 9 / 400);
    let s = &x[from..(at + FROM * 9 / 400).min(x.len())];
    let like = |k: usize| {
        let (a, b) = (&s[..s.len() - k], &s[k..]);
        let sum = |a: &[f32], b: &[f32]| a.iter().zip(b).map(|(a, b)| a * b).sum::<f32>();
        sum(a, b) / (sum(a, a) * sum(b, b)).sqrt().max(1e-9)
    };
    if s.len() < 2 * MOST {
        return None;
    }
    let all: Vec<f32> = (LEAST..=MOST).map(like).collect();
    let top = all.iter().copied().fold(0., f32::max);
    // two periods are as much alike as one: the first that is
    let mut i = all.iter().position(|v| *v > 0.9 * top)?;
    while i + 1 < all.len() && all[i + 1] > all[i] {
        i += 1;
    }
    (top > 0.5).then_some(LEAST + i)
}

/// One sample in each period of the voice in `x`, at its highest point.
fn beats(x: &[f32]) -> Vec<usize> {
    let mut low = x.to_vec();
    for _ in 0..2 {
        pass(&mut low, 500., FRAC_1_SQRT_2, false);
        low.reverse();
    }
    let Some(top) = (0..low.len()).max_by(|a, b| low[*a].abs().total_cmp(&low[*b].abs())) else {
        return Vec::new();
    };
    let side = low[top].signum();
    let highest = |from: usize, to: usize| {
        (from..to).max_by(|a, b| (side * low[*a]).total_cmp(&(side * low[*b])))
    };
    let mut out = vec![top];
    let mut at = top;
    while let Some(k) = period(x, at).filter(|k| at + 2 * k < x.len()) {
        at = highest(at + k - k / 5, at + k + k / 5).unwrap();
        out.push(at);
    }
    at = top;
    while let Some(k) = period(x, at).filter(|k| at > 2 * k) {
        at = highest(at - k - k / 5, at - k + k / 5).unwrap();
        out.push(at);
    }
    out.sort_unstable();
    out
}

/// The plain "no" `x` as a cry on the pitch of [CRY]: the voice's own periods,
/// set as far apart as that pitch wants, those of the "o" many times over.
pub fn cry(x: Vec<f32>) -> Vec<f32> {
    let x = trim(x);
    let beats = beats(&x);
    let [first, .., last] = beats[..] else {
        return x;
    };
    let (first, voiced) = (first as f32, (last - beats[0]) as f32);
    let long = CRY[CRY.len() - 1].0 * FROM as f32;
    // where in `x` the cry is: fast to the "o", slow through it, fast to the end
    let (a, b) = (0.35 * voiced, 0.55 * voiced);
    let way = [
        (0., first),
        (a, first + a),
        (long - (voiced - b), first + b),
        (long, first + voiced),
    ];
    let mut sum = vec![0.; long as usize + FROM / 10];
    let mut weight = sum.clone();
    let mut t = 0.;
    while t < long {
        let from = on(&way, t);
        let i = beats.partition_point(|b| (*b as f32) < from);
        let i = match i {
            0 => 0,
            i if i == beats.len() || from - (beats[i - 1] as f32) < beats[i] as f32 - from => i - 1,
            i => i,
        };
        let (l, r) = (i.saturating_sub(1), (i + 1).min(beats.len() - 1));
        let k = (beats[r] - beats[l]) / (r - l);
        for j in 0..2 * k {
            let (Some(s), Some(o)) = (
                (beats[i] + j).checked_sub(k).and_then(|s| x.get(s)),
                (t as usize + j).checked_sub(k).filter(|o| *o < sum.len()),
            ) else {
                continue;
            };
            let w = 0.5 - 0.5 * (PI * j as f32 / k as f32).cos();
            sum[o] += w * s;
            weight[o] += w;
        }
        t += FROM as f32 / on(&CRY, t / FROM as f32);
    }
    sum.truncate(long as usize);
    for (v, w) in sum.iter_mut().zip(weight) {
        *v /= w.max(0.6);
    }
    let fade = FROM * 9 / 100;
    for (i, v) in sum.iter_mut().rev().take(fade).enumerate() {
        *v *= (0.5 * PI * i as f32 / fade as f32).sin().powi(2);
    }
    sum
}

/// `x` as loud as a small speaker goes, and driven past what it can follow. It
/// is too small for the lowest tones.
fn scream(x: &mut [f32]) {
    /// its level, before the loudest of it is bent
    const LEVEL: f32 = 0.9;
    let side = |v: f32| {
        if v > 0. {
            v.tanh()
        } else {
            0.85 * (1.6 * v).tanh()
        }
    };
    x.iter_mut().for_each(|v| *v = side(3. * *v));
    pass(x, 560., 0.541_2, true);
    pass(x, 560., 1.306_56, true);
    let now = (x.iter().map(|v| v * v).sum::<f32>() / x.len().max(1) as f32).sqrt();
    raise(x, LEVEL / now.max(1e-6));
}

/// `x`, `gain` times as loud, bent so that it never passes full scale.
fn raise(x: &mut [f32], gain: f32) {
    const FULL: f32 = 0.97;
    x.iter_mut()
        .for_each(|v| *v = FULL * (*v * gain / FULL).tanh());
}

/// How a part of a line is said.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Loud {
    /// as any other
    Even,
    /// so many times as loud
    Up(f32),
    /// so many times as loud at its end
    Climb(f32),
    /// a [cry]
    Scream,
}

/// The silence between `part` of a line and the next, as the device plays it.
pub fn pause(part: &str) -> Vec<i16> {
    let ms = if part.ends_with(':') { 70 } else { 150 };
    vec![0; TO * ms / 1000]
}

/// The sound `x` through the filter `name`, as the device plays it.
pub fn finish(x: Vec<f32>, name: &str, loud: Loud) -> Vec<i16> {
    let mut x = if name == "metal" { metal(x) } else { x };
    match loud {
        Loud::Even => {}
        Loud::Up(gain) => raise(&mut x, gain),
        Loud::Climb(gain) => {
            // from a third of the way, where "Increasing volume" is said
            let long = x.len() as f32;
            let way = [(0.35 * long, 1.), (0.9 * long, gain)];
            for (i, v) in x.iter_mut().enumerate() {
                raise(std::slice::from_mut(v), on(&way, i as f32));
            }
        }
        Loud::Scream => scream(&mut x),
    }
    to_device(&x)
        .iter()
        .map(|s| (s.clamp(-1., 1.) * 32_767.) as i16)
        .collect()
}

/// `x` and itself again, `late` samples later and `gain` times as loud.
fn echo(x: &[f32], late: usize, gain: f32) -> Vec<f32> {
    let before = std::iter::repeat_n(&0., late).chain(x);
    x.iter().zip(before).map(|(v, b)| v + gain * b).collect()
}

/// A machine's voice out of a small metal case: 280 to 5,500 Hz, five short
/// echoes for the case, then one at 2.2 ms and one at 18 ms for the machine, and
/// every part about as loud as the next.
fn metal(mut x: Vec<f32>) -> Vec<f32> {
    let long = x.len();
    // forwards, then backwards: no part of the voice comes later than another.
    // The room at the end is for what rings on.
    x.resize(long + FROM / 20, 0.);
    for _ in 0..2 {
        pass(&mut x, 280., FRAC_1_SQRT_2, true);
        // these two are one 4th-order Butterworth
        pass(&mut x, 5_500., 0.541_2, false);
        pass(&mut x, 5_500., 1.306_56, false);
        x.reverse();
    }
    x.truncate(long);

    let mut y = x.clone();
    let mut gain = 0.35;
    for ms in [5, 7, 11, 17, 23] {
        let d = FROM * ms / 1000;
        for i in d..long {
            y[i] += gain * x[i - d];
        }
        gain *= 0.85;
    }
    // 53 samples are 2.2 ms
    let y = echo(&echo(&y, 53, 0.6), FROM * 18 / 1000, 0.35);

    // how loud it is around each sample, over a thirtieth of a second
    let half = FROM / 60;
    let mut sum: f64 = y.iter().take(half).map(|v| f64::from(v * v)).sum();
    let mut out = Vec::with_capacity(long);
    for i in 0..long {
        let loud = (sum.max(0.) / (2 * half) as f64).sqrt() as f32 + 1e-3;
        // a pause stays one: what is this quiet is not raised
        let up = if loud > 0.004 {
            (0.25 / loud).min(10.)
        } else {
            0.
        };
        out.push((y[i] * up * 1.2).tanh() * 0.9);
        if let Some(v) = y.get(i + half) {
            sum += f64::from(v * v);
        }
        if i >= half {
            sum -= f64::from(y[i - half] * y[i - half]);
        }
    }
    out
}

/// One second-order low or high pass over `x`, in place.
fn pass(x: &mut [f32], hz: f32, q: f32, high: bool) {
    let w = 2. * PI * hz / FROM as f32;
    let (sin, cos) = w.sin_cos();
    let alpha = sin / (2. * q);
    let a0 = 1. + alpha;
    let (b1, b0) = if high {
        (-(1. + cos) / a0, (1. + cos) / 2. / a0)
    } else {
        ((1. - cos) / a0, (1. - cos) / 2. / a0)
    };
    let (a1, a2) = (-2. * cos / a0, (1. - alpha) / a0);
    let (mut z1, mut z2) = (0f32, 0f32);
    for s in x {
        let v = *s;
        let y = b0 * v + z1;
        z1 = b1 * v - a1 * y + z2;
        z2 = b0 * v - a2 * y;
        *s = y;
    }
}

/// Two samples for every three, with what 16 kHz cannot hold taken out first.
fn to_device(x: &[f32]) -> Vec<f32> {
    /// samples looked at on each side
    const SIDE: isize = 32;
    let cut = 7_300. / FROM as f32;
    // an output sample falls on an input one, or half way between two
    let taps: Vec<Vec<f32>> = [0., 0.5]
        .iter()
        .map(|off| {
            let mut t: Vec<f32> = (-SIDE..=SIDE)
                .map(|k| {
                    let at = k as f32 - off;
                    let sinc = if at == 0. {
                        2. * cut
                    } else {
                        (2. * PI * cut * at).sin() / (PI * at)
                    };
                    sinc * (0.5 + 0.5 * (PI * at / (SIDE + 1) as f32).cos())
                })
                .collect();
            let sum: f32 = t.iter().sum();
            t.iter_mut().for_each(|v| *v /= sum);
            t
        })
        .collect();
    (0..x.len() * TO / FROM)
        .map(|n| {
            let at = (n * 3 / 2) as isize;
            taps[n % 2]
                .iter()
                .zip(at - SIDE..)
                .filter_map(|(t, i)| Some(t * x.get(usize::try_from(i).ok()?)?))
                .sum()
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tone(hz: f32) -> Vec<f32> {
        (0..FROM)
            .map(|i| 0.5 * (2. * PI * hz * i as f32 / FROM as f32).sin())
            .collect()
    }

    /// The level of the middle of `x`, away from its ends.
    fn level(x: &[f32]) -> f32 {
        let m = &x[x.len() / 4..x.len() * 3 / 4];
        (m.iter().map(|v| v * v).sum::<f32>() / m.len() as f32).sqrt()
    }

    #[test]
    fn the_devices_rate_keeps_a_voice_and_loses_what_would_fold() {
        let kept = to_device(&tone(1_000.));
        assert_eq!(kept.len(), TO);
        assert!((level(&kept) / level(&tone(1_000.)) - 1.).abs() < 0.01);
        // the wave itself, not only its level: the half-way samples are right
        for (i, v) in kept.iter().enumerate().skip(100).take(1_000) {
            let want = 0.5 * (2. * PI * 1_000. * i as f32 / TO as f32).sin();
            assert!((v - want).abs() < 0.01, "sample {i}: {v}, not {want}");
        }
        assert!(level(&to_device(&tone(9_500.))) < 0.005);
    }

    #[test]
    fn the_ends_go_and_what_is_said_stays() {
        // 0.3 s of nothing, 0.4 s of a voice with a gap in it, 0.3 s of nothing
        let mut x = tone(1_000.);
        for (i, v) in x.iter_mut().enumerate() {
            let ms = i * 1000 / FROM;
            if !(300..700).contains(&ms) || (450..550).contains(&ms) {
                *v = 0.;
            }
        }
        let ms = trim(x).len() * 1000 / FROM;
        assert!((400..=480).contains(&ms), "{ms}");
        assert!(trim(vec![0.; FROM]).is_empty());
        assert!(trim(Vec::new()).is_empty());
        assert!(pause("Bugs found:").len() < pause("Done.").len());
    }

    #[test]
    fn a_laugh_is_one_syllable_said_again() {
        // 0.3 s of a vowel, shut for 0.1 s, then a burst
        let mut x = tone(700.);
        for (i, v) in x.iter_mut().enumerate() {
            let ms = i * 1000 / FROM;
            *v *= match ms {
                0..300 => 1.,
                400..430 => 0.5,
                _ => 0.,
            };
        }
        let ms = |n| laugh(x.clone(), n).len() * 1000 / FROM;
        assert!(
            (280..=310).contains(&ms(1)),
            "the burst is left out: {}",
            ms(1)
        );
        assert!((1_080..=1_180).contains(&ms(3)), "{}", ms(3));
        let y = laugh(x.clone(), 2);
        assert!(y[FROM * 32 / 100..FROM * 38 / 100].iter().all(|v| *v == 0.));
        assert!(laugh(vec![0.; FROM], 3).is_empty());
    }

    /// 0.5 s of a voice at 140 Hz, loudest in its middle: a click in each period,
    /// and what rings on.
    fn voice() -> Vec<f32> {
        let mut x = vec![0.; FROM / 2];
        for at in (0..x.len()).step_by(FROM / 140) {
            for i in 0..FROM / 100 {
                let t = i as f32 / FROM as f32;
                if let Some(v) = x.get_mut(at + i) {
                    let loud = 0.5 * (2. * PI * (at + i) as f32 / FROM as f32).sin();
                    *v += loud * (-t * 400.).exp() * (2. * PI * 500. * t).sin();
                }
            }
        }
        x
    }

    #[test]
    fn a_cry_is_flat_on_a_high_f() {
        let y = cry(voice());
        assert_eq!(y.len() * 10 / FROM, 31);
        // 2 s of it against itself, a period later: 349.23 Hz are 68.7 samples
        let m = &y[FROM / 2..FROM * 5 / 2];
        let like = |k: usize| m[k..].iter().zip(m).map(|(a, b)| a * b).sum::<f32>();
        let best = (40..110).max_by(|a, b| like(*a).total_cmp(&like(*b)));
        assert!(matches!(best, Some(68 | 69)), "{best:?}");
        assert!(y.iter().all(|v| v.is_finite()));
        // what is no voice stays what it is, and nothing is nothing
        assert!(cry(vec![0.; FROM]).is_empty());
        assert!(cry(Vec::new()).is_empty());
    }

    #[test]
    fn louder_is_louder_and_never_clips() {
        let x = || tone(1_000.);
        let of = |l| {
            let y = finish(x(), "metal", l);
            let y: Vec<f32> = y.iter().map(|v| f32::from(*v) / 32_767.).collect();
            assert!(y.iter().all(|v| v.abs() < 0.99), "{l:?}");
            y
        };
        let even = level(&of(Loud::Even));
        let (up, scream) = (level(&of(Loud::Up(2.))), level(&of(Loud::Scream)));
        assert!(up > 1.5 * even, "{even} to {up}");
        assert!(scream > 1.5 * even, "{even} to {scream}");
        let y = of(Loud::Climb(2.));
        let (a, b) = (level(&y[..TO / 4]), level(&y[TO * 3 / 4..]));
        assert!(b > 1.4 * a, "{a} to {b}");
    }

    #[test]
    fn metal_is_even_and_never_clips() {
        // a tone ten times quieter in its second half
        let mut x = tone(1_000.);
        x[FROM / 2..].iter_mut().for_each(|v| *v *= 0.1);
        let y = metal(x);
        assert_eq!(y.len(), FROM);
        assert!(y.iter().all(|v| v.abs() <= 0.9));
        let (a, b) = (level(&y[..FROM / 2]), level(&y[FROM / 2..]));
        assert!(a / b < 1.5, "{a} and {b}");
    }

    #[test]
    fn metal_leaves_a_pause_silent() {
        let mut x = tone(1_000.);
        x[FROM / 3..].iter_mut().for_each(|v| *v = 0.);
        assert!(metal(x)[FROM * 2 / 3..].iter().all(|v| *v == 0.));
    }

    #[test]
    fn an_echo_comes_once_and_late() {
        assert_eq!(echo(&[1., 0., 0., 2., 0.], 2, 0.5), [1., 0., 0.5, 2., 0.]);
    }

    #[test]
    fn metal_has_a_band() {
        // -3 dB once is -6 dB both ways, at each end of the band
        for (hz, high) in [(280., true), (5_500., false)] {
            let mut x = tone(hz);
            for _ in 0..2 {
                if high {
                    pass(&mut x, 280., FRAC_1_SQRT_2, true);
                } else {
                    pass(&mut x, 5_500., 0.541_2, false);
                    pass(&mut x, 5_500., 1.306_56, false);
                }
                x.reverse();
            }
            let left = level(&x) / level(&tone(hz));
            assert!((left - 0.5).abs() < 0.01, "{hz} Hz: {left}");
        }
    }

    #[test]
    fn no_sound_is_no_sound() {
        assert!(finish(Vec::new(), "metal", Loud::Even).is_empty());
    }
}
