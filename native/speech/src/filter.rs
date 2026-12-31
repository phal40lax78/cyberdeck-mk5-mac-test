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

/// The sound `x` through the filter `name`, as the device plays it.
pub fn finish(x: Vec<f32>, name: &str) -> Vec<i16> {
    let x = if name == "metal" { metal(x) } else { x };
    to_device(&x)
        .iter()
        .map(|s| (s.clamp(-1., 1.) * 32_767.) as i16)
        .collect()
}

/// A voice out of a small metal case: 400 to 5,500 Hz, five short echoes, and
/// every part about as loud as the next.
fn metal(mut x: Vec<f32>) -> Vec<f32> {
    let long = x.len();
    // forwards, then backwards: no part of the voice comes later than another.
    // The room at the end is for what rings on.
    x.resize(long + FROM / 20, 0.);
    for _ in 0..2 {
        pass(&mut x, 400., FRAC_1_SQRT_2, true);
        // these two are one 4th-order Butterworth
        pass(&mut x, 5_500., 0.541_2, false);
        pass(&mut x, 5_500., 1.306_56, false);
        x.reverse();
    }
    x.truncate(long);

    let mut y = x.clone();
    let mut gain = 0.55;
    for ms in [5, 7, 11, 17, 23] {
        let d = FROM * ms / 1000;
        for i in d..long {
            y[i] += gain * x[i - d];
        }
        gain *= 0.85;
    }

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
    fn metal_has_a_band() {
        // -3 dB once is -6 dB both ways, at each end of the band
        for (hz, high) in [(400., true), (5_500., false)] {
            let mut x = tone(hz);
            for _ in 0..2 {
                if high {
                    pass(&mut x, 400., FRAC_1_SQRT_2, true);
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
        assert!(finish(Vec::new(), "metal").is_empty());
    }
}
