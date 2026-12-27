//! The sound: the SN76489 inside the video chip, the YM2413 if there is one,
//! and the two of them mixed.

use crate::state::{State, Sync};
use crate::sync_fields;
use crate::ym2413::{self, Ym2413};
use std::sync::OnceLock;

/// Samples a second, as heard.
pub const RATE: u64 = 48_000;
/// Clocks in one of the FM chip's samples, and in one of the PSG's steps.
const FM: u64 = 216;
const STEP: u64 = 48;

/// The PSG's voices, the FM chip's, and its drums.
pub const VOICES: [&str; 18] = ["Square 1", "Square 2", "Square 3", "Noise", "FM 1", "FM 2", "FM 3", "FM 4", "FM 5", "FM 6", "FM 7", "FM 8", "FM 9", ym2413::DRUMS[0], ym2413::DRUMS[1], ym2413::DRUMS[2], ym2413::DRUMS[3], ym2413::DRUMS[4]];

#[derive(Clone)]
pub struct Psg {
    pub periods: [u16; 3],
    pub noise: u8,
    /// 15 is silent.
    pub quiet: [u8; 4],
    counters: [u16; 4],
    high: [bool; 4],
    pub shift: u16,
    latch: u8,
    /// It's Texas Instruments' own, whose noise is shorter, and not Sega's.
    pub original: bool,
}
sync_fields!(Psg { periods, noise, quiet, counters, high, shift, latch });

/// Two decibels a step.
const LOUD: [i32; 16] = [1000, 794, 631, 501, 398, 316, 251, 200, 158, 126, 100, 79, 63, 50, 40, 0];

impl Psg {
    pub fn new(original: bool) -> Psg {
        Psg { periods: [0; 3], noise: 0, quiet: [15; 4], counters: [0; 4], high: [false; 4], shift: if original { 0x4000 } else { 0x8000 }, latch: 0, original }
    }
    pub fn write(&mut self, v: u8) {
        if v & 0x80 != 0 {
            self.latch = v >> 4 & 7;
        }
        let i = (self.latch >> 1) as usize;
        if self.latch & 1 != 0 {
            self.quiet[i] = v & 15;
        } else if i == 3 {
            self.noise = v & 7;
            self.shift = if self.original { 0x4000 } else { 0x8000 };
        } else if v & 0x80 != 0 {
            self.periods[i] = self.periods[i] & 0x3F0 | v as u16 & 15;
        } else {
            self.periods[i] = self.periods[i] & 15 | (v as u16 & 0x3F) << 4;
        }
    }
    /// (None at all is the longest there is on the original, and the shortest on Sega's.)
    fn period(&self, i: usize) -> u16 {
        match self.periods[i] { 0 if self.original => 0x400, n => n }
    }

    /// Sixteen of the processor's clocks.
    fn step(&mut self) {
        for i in 0..3 {
            self.counters[i] = self.counters[i].saturating_sub(1);
            if self.counters[i] == 0 {
                self.counters[i] = self.period(i);
                // (Too fast to hear, it's just on. Programs play samples that way.)
                self.high[i] = self.counters[i] < 2 || !self.high[i];
            }
        }
        self.counters[3] = self.counters[3].saturating_sub(1);
        if self.counters[3] == 0 {
            self.counters[3] = match self.noise & 3 { 3 => self.period(2).max(1), n => 0x10 << n };
            self.high[3] = !self.high[3];
            if self.high[3] {
                let (tap, top) = if self.original { (1, 14) } else { (3, 15) };
                let into = if self.noise & 4 != 0 { (self.shift ^ self.shift >> tap) & 1 } else { self.shift & 1 };
                self.shift = self.shift >> 1 | into << top;
            }
        }
    }
    /// How loud it is on a side, which only hears the voices it has bits for.
    fn level(&self, heard: u8) -> i32 {
        (0..4).filter(|i| heard >> i & 1 != 0 && if *i == 3 { self.shift & 1 != 0 } else { self.high[*i] }).map(|i| LOUD[self.quiet[i] as usize]).sum()
    }
    /// What a voice plays, in hertz.
    pub fn hz(&self, i: usize, clock: f64) -> f64 {
        let n = if i < 3 { self.period(i) } else { match self.noise & 3 { 3 => self.period(2), n => 0x10 << n } };
        clock / 3.0 / 32.0 / n.max(1) as f64 / if i == 3 { 16.0 } else { 1.0 }
    }
}

const TAPS: usize = 24;
const PHASES: usize = 128;
type Filter = [[i32; TAPS]; PHASES];

/// A short filter for each place between two samples, to go from the FM chip's rate to ours without what's too high for it folding back.
fn filter() -> &'static Filter {
    static F: OnceLock<Box<Filter>> = OnceLock::new();
    F.get_or_init(|| {
        let mut f = Box::new([[0; TAPS]; PHASES]);
        for (p, row) in f.iter_mut().enumerate() {
            let at = |i: usize| i as f64 - (TAPS / 2 - 1) as f64 - p as f64 / PHASES as f64;
            let one = |i: usize| {
                let x = at(i);
                let cut = 0.82;
                let s = if x.abs() < 1e-9 { cut } else { (std::f64::consts::PI * x * cut).sin() / (std::f64::consts::PI * x) };
                let w = std::f64::consts::PI * x / (TAPS as f64 / 2.0);
                s * (0.42 + 0.5 * w.cos() + 0.08 * (2.0 * w).cos())
            };
            let total: f64 = (0..TAPS).map(one).sum();
            for (i, v) in row.iter_mut().enumerate() {
                *v = (one(i) / total * 32768.0).round() as i32;
            }
        }
        f
    })
}

#[derive(Clone)]
pub struct Sound {
    pub psg: Psg,
    /// There's an FM chip, and which of the two is heard: bit 0 it, and bit 1 not the PSG.
    pub fitted: bool,
    pub fm: Ym2413,
    pub heard: u8,
    /// Which voices a Game Gear's left ear hears, in the high half, and its right ear in the low.
    pub stereo: u8,
    hz: u64,
    /// When the next sample is, and the next of the PSG's steps.
    next: u64,
    step: u64,
    recent: [(i32, i32); TAPS],
    at: u8,
    between: u64,
    /// What's left after taking out how far from the middle it all sits.
    held: (i64, i64),

    // Not the machine's.
    pub muted: u32,
    /// Stereo, at `RATE`.
    pub output: Vec<i16>,
}

impl Sound {
    pub fn new(hz: u64, original: bool, fitted: bool) -> Sound {
        Sound { psg: Psg::new(original), fitted, fm: Ym2413::default(), heard: 0, stereo: 0xFF, hz, next: FM, step: STEP, recent: [(0, 0); TAPS], at: 0, between: 0, held: (0, 0), muted: 0, output: vec![] }
    }
    /// Whether the PSG's heard, and the FM chip: a program can have either, both or neither.
    pub fn hears(&self) -> (bool, bool) {
        if self.fitted { (matches!(self.heard & 3, 0 | 3), self.heard & 1 != 0) } else { (true, false) }
    }

    /// Plays everything up to a moment.
    pub fn run(&mut self, now: u64) {
        while self.next <= now {
            let (from, to) = (self.next - FM, self.next);
            let on = !(self.muted as u8) & if self.hears().0 { 15 } else { 0 };
            let (left, right) = (self.stereo >> 4 & on, self.stereo & on);
            // The PSG's averaged over the sample.
            let mut sums = (0, 0);
            let mut t = from;
            while t < to {
                let end = self.step.min(to);
                let l = self.psg.level(left) as i64 * (end - t) as i64;
                sums.0 += l;
                sums.1 += if left == right { l } else { self.psg.level(right) as i64 * (end - t) as i64 };
                t = end;
                if self.step == end {
                    self.psg.step();
                    self.step += STEP;
                }
            }
            let mut fm = 0;
            if self.fitted {
                self.fm.sample();
                if self.hears().1 {
                    fm = self.fm.mix(self.muted >> 4);
                }
            }
            // (About as loud as each is on the machine itself.)
            let i = self.at as usize;
            let psg = |s: i64| (s / FM as i64) as i32 * 5;
            self.recent[i] = (psg(sums.0) + fm * 14, psg(sums.1) + fm * 14);
            self.at = ((i + 1) % TAPS) as u8;
            self.next += FM;
            self.between += RATE * FM;
            if self.between >= self.hz {
                self.between -= self.hz;
                self.put();
            }
        }
    }

    fn put(&mut self) {
        // (How long ago it was, as part of a sample: so how far on from the one before last.)
        let late = (self.between * PHASES as u64 / (RATE * FM)) as usize;
        let row = &filter()[PHASES - 1 - late.min(PHASES - 1)];
        let (mut l, mut r) = (0i64, 0i64);
        for (i, k) in row.iter().enumerate() {
            let (a, b) = self.recent[(self.at as usize + i) % TAPS];
            l += a as i64 * *k as i64;
            r += b as i64 * *k as i64;
        }
        let level = |v: i64, held: &mut i64| {
            // The output has a capacitor in the way, which lets only changes through.
            *held += (v - *held) >> 11;
            ((v - *held) >> 15).clamp(-32768, 32767) as i16
        };
        let out = [level(l, &mut self.held.0), level(r, &mut self.held.1)];
        if self.output.len() < RATE as usize * 8 {
            self.output.extend(out);
        }
    }

    pub fn write_psg(&mut self, now: u64, v: u8) {
        self.run(now);
        self.psg.write(v);
    }
    pub fn write_stereo(&mut self, now: u64, v: u8) {
        self.run(now);
        self.stereo = v;
    }
    /// The FM chip's two ports, and the one that says who's heard.
    pub fn write_fm(&mut self, now: u64, port: u8, v: u8) {
        self.run(now);
        match port {
            0 => self.fm.address = v,
            1 => self.fm.write(v),
            _ => self.heard = v & 3,
        }
    }
}

impl Sync for Sound {
    fn sync(&mut self, s: &mut State) {
        self.psg.sync(s);
        self.fm.sync(s);
        self.heard.sync(s);
        self.stereo.sync(s);
        self.next.sync(s);
        self.step.sync(s);
        self.recent.sync(s);
        self.at.sync(s);
        self.between.sync(s);
        self.held.sync(s);
        if s.loading() && self.at as usize >= TAPS {
            s.fail();
            self.at = 0;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_square() {
        let mut s = Sound::new(crate::board::NTSC_HZ, false, false);
        // An A, as near as it gets, and only on the left.
        for v in [0x8E, 0x0F, 0x90] {
            s.write_psg(0, v);
        }
        s.write_stereo(0, 0x10);
        assert!((s.psg.hz(0, crate::board::NTSC_HZ as f64) - 440.4).abs() < 0.1);
        s.run(crate::board::NTSC_HZ);
        let l: Vec<i16> = s.output.iter().step_by(2).copied().collect();
        assert!((47_990..48_010).contains(&l.len()), "{}", l.len());
        // (Once it's settled around the middle.)
        let ups = l[24_000..].windows(2).filter(|w| w[0] < 0 && w[1] >= 0).count();
        assert!((219..222).contains(&ups), "{ups}");
        assert!(s.output.iter().skip(20_001).step_by(2).all(|v| v.abs() < 4));
    }

    #[test]
    fn noise() {
        let run = |original| {
            let mut p = Psg::new(original);
            p.write(0xE4);
            let start = p.shift;
            // (A step of the noise is thirty-two of the chip's.)
            let mut n = 0;
            loop {
                (0..32).for_each(|_| p.step());
                n += 1;
                if p.shift == start {
                    break n;
                }
            }
        };
        // (Sega's isn't as long as sixteen bits could be, and the original's is.)
        assert_eq!((run(false), run(true)), (57_337, 32_767));
    }
}
