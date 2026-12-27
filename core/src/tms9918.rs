//! What Texas Instruments' TMS9918A draws: its four modes, its sprites and
//! its sixteen colours. The Master System's chip does all of this as well as
//! its own mode, the SG-1000 has the thing itself, and so had the MSX.
//!
//! This is all worked out from the registers and video memory a line at a
//! time, and keeps nothing: when it happens is up to whoever has the beam.
//! So it knows nothing of the rest of this machine, and could be lifted out
//! along with [`Ports`] for another.

use crate::sync_fields;

pub const SIZE: usize = 0x4000;
pub type Vram = [u8; SIZE];

// What's in the status register.
pub const VBLANK: u8 = 0x80;
/// More sprites on a line than it can show: the low five bits say which was the first left out.
pub const TOO_MANY: u8 = 0x40;
pub const COLLISION: u8 = 0x20;

/// The colours, as an actual TMS9918A's come out: RGBA, red first in memory.
pub const COLOURS: [u32; 16] = {
    const RGB: [u32; 16] = [
        0x000000, 0x000000, 0x21C842, 0x5EDC78, 0x5455ED, 0x7D76FC, 0xD4524D, 0x42EBF5, 0xFC5554, 0xFF7978, 0xD4C154, 0xE6CE80, 0x21B03B, 0xC95BBA, 0xCCCCCC, 0xFFFFFF,
    ];
    let mut out = [0; 16];
    let mut i = 0;
    while i < 16 {
        out[i] = 0xFF00_0000 | (RGB[i] & 0xFF) << 16 | RGB[i] & 0xFF00 | RGB[i] >> 16;
        i += 1;
    }
    out
};

/// The two ports a processor has for getting at video memory and the registers.
#[derive(Clone, Default)]
pub struct Ports {
    pub address: u16,
    /// What the last two bits said the address was for: 0 to read, 1 to write, 2 a register, 3 the Master System's colours.
    pub code: u8,
    /// A byte's read ahead of being asked for.
    pub buffer: u8,
    /// The first of two bytes has been written to the control port.
    pub half: bool,
}
sync_fields!(Ports { address, code, buffer, half });

impl Ports {
    pub fn step(&mut self) {
        self.address = (self.address + 1) & (SIZE as u16 - 1);
    }
    pub fn read(&mut self, vram: &Vram) -> u8 {
        self.half = false;
        let v = std::mem::replace(&mut self.buffer, vram[self.address as usize]);
        self.step();
        v
    }
    /// A byte written to the control port. The register it sets, if it set one, and to what.
    pub fn control(&mut self, vram: &Vram, v: u8) -> Option<(u8, u8)> {
        self.half = !self.half;
        if self.half {
            self.address = self.address & 0x3F00 | v as u16;
            return None;
        }
        self.address = (v as u16 & 0x3F) << 8 | self.address & 0xFF;
        self.code = v >> 6;
        match self.code {
            0 => {
                self.buffer = vram[self.address as usize];
                self.step();
                None
            }
            2 => Some((v & 15, self.address as u8)),
            _ => None,
        }
    }
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Mode {
    Graphics1,
    Graphics2,
    Multicolour,
    Text,
    /// Two at once, which nobody meant: stripes.
    Nonsense,
}
impl Mode {
    pub fn of(r: &[u8]) -> Mode {
        match (r[0] >> 1 & 1, r[1] >> 3 & 3) {
            (0, 0) => Mode::Graphics1,
            (1, 0) => Mode::Graphics2,
            (0, 1) => Mode::Multicolour,
            (0, 2) => Mode::Text,
            _ => Mode::Nonsense,
        }
    }
    pub fn name(self) -> &'static str {
        match self {
            Mode::Graphics1 => "Graphics I",
            Mode::Graphics2 => "Graphics II",
            Mode::Multicolour => "Multicolour",
            Mode::Text => "Text",
            Mode::Nonsense => "Two modes at once",
        }
    }
}

/// Where its tables are.
pub fn names(r: &[u8]) -> usize {
    (r[2] as usize & 15) << 10
}
pub fn attributes(r: &[u8]) -> usize {
    (r[5] as usize & 0x7F) << 7
}
pub fn sprite_patterns(r: &[u8]) -> usize {
    (r[6] as usize & 7) << 11
}

/// Eight dots of the background: a character, or eight dots of text (whose characters are six across).
/// Each is a colour, or 0 for what's behind.
pub fn cell(vram: &Vram, r: &[u8], line: usize, column: usize) -> [u8; 8] {
    let (row, dy) = (line / 8, line & 7);
    let mode = Mode::of(r);
    let name = |i: usize| vram[(names(r) + i) & (SIZE - 1)] as usize;
    let pair = |c: u8, pattern: u8| std::array::from_fn(|i| if pattern << i & 0x80 != 0 { c >> 4 } else { c & 15 });
    match mode {
        Mode::Graphics1 => {
            let n = name(row * 32 + column);
            pair(vram[(r[3] as usize) << 6 | n >> 3], vram[(r[4] as usize & 7) << 11 | n << 3 | dy])
        }
        Mode::Graphics2 => {
            // (Each third of the screen has its own, or not: the registers' low bits are ANDed with where they'd be.)
            let n = name(row * 32 + column) | (row / 8) << 8;
            let colours = (r[3] as usize & 0x80) << 6 | (n << 3 | dy) & ((r[3] as usize & 0x7F) << 6 | 0x3F);
            let patterns = (r[4] as usize & 4) << 11 | (n << 3 | dy) & ((r[4] as usize & 3) << 11 | 0x7FF);
            pair(vram[colours], vram[patterns])
        }
        Mode::Multicolour => {
            let n = name(row * 32 + column);
            pair(vram[(r[4] as usize & 7) << 11 | n << 3 | (row & 3) << 1 | dy >> 2], 0xF0)
        }
        Mode::Text => std::array::from_fn(|i| {
            let x = column * 8 + i;
            // (There's a border either side: forty sixes don't fill it.)
            if !(8..248).contains(&x) {
                return r[7] & 15;
            }
            let (across, dx) = ((x - 8) / 6, (x - 8) % 6);
            let p = vram[(r[4] as usize & 7) << 11 | name(row * 40 + across) << 3 | dy];
            if p << dx & 0x80 != 0 { r[7] >> 4 } else { r[7] & 15 }
        }),
        Mode::Nonsense => pair(r[7], if column < 32 { 0xF0 } else { 0 }),
    }
}

/// A sprite that's on a line: where it starts, and its dots on that line.
#[derive(Clone, Copy, Default)]
pub struct Sprite {
    pub x: i16,
    pub colour: u8,
    /// Its dots, from the top bit down.
    pub dots: u16,
    pub number: u8,
}
sync_fields!(Sprite { x, colour, dots, number });

/// The most there can be on a line.
pub const MOST: usize = 4;

/// Finds what sprites are on a line. How many it found, and what the status register's low bits say: with `TOO_MANY` if there were.
pub fn look(vram: &Vram, r: &[u8], line: usize, out: &mut [Sprite; MOST]) -> (usize, u8) {
    let (large, twice) = (r[1] >> 1 & 1, r[1] & 1);
    let height = 8usize << large << twice;
    let mut n = 0;
    for i in 0..32 {
        let at = attributes(r) + i * 4;
        let y = vram[at];
        // (This says there aren't any more.)
        if y == 0xD0 {
            return (n, i as u8);
        }
        let dy = (line as u8).wrapping_sub(y).wrapping_sub(1) as usize;
        if dy >= height {
            continue;
        }
        if n == MOST {
            return (n, i as u8 | TOO_MANY);
        }
        let (x, name, c) = (vram[at + 1], vram[at + 2] as usize, vram[at + 3]);
        let dy = dy >> twice;
        let from = sprite_patterns(r) | if large != 0 { name & 0xFC } else { name } << 3;
        let byte = |o: usize| vram[(from + o) & (SIZE - 1)] as u16;
        let dots = byte(dy) << 8 | if large != 0 { byte(dy + 16) } else { 0 };
        out[n] = Sprite { x: x as i16 - ((c & 0x80) >> 2) as i16, colour: c & 15, dots, number: i as u8 };
        n += 1;
    }
    (n, 31)
}

/// What the sprites found have at a dot: which colour, if any of them do, and whether two of them do.
#[inline]
pub fn dot(found: &[Sprite], twice: bool, x: i16) -> (u8, bool) {
    let (mut colour, mut n) = (0, 0);
    for s in found {
        let dx = (x - s.x) >> twice as u8;
        if (0..16).contains(&dx) && s.dots << dx & 0x8000 != 0 {
            n += 1;
            // (One that's see-through can still bump into another, but it doesn't hide it.)
            if colour == 0 {
                colour = s.colour;
            }
        }
    }
    (colour, n > 1)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ports() {
        let mut v = [0u8; SIZE];
        (v[0x1234], v[0x1235]) = (7, 8);
        let mut p = Ports::default();
        assert_eq!(p.control(&v, 0x34), None);
        assert_eq!(p.control(&v, 0x12), None);
        assert_eq!((p.read(&v), p.read(&v), p.address), (7, 8, 0x1237));
        p.control(&v, 0xF0);
        assert_eq!(p.control(&v, 0x87), Some((7, 0xF0)));
        // Reading forgets that there was half of one.
        p.control(&v, 0x35);
        p.read(&v);
        assert!(!p.half);
    }

    #[test]
    fn pictures() {
        let mut v = [0u8; SIZE];
        let mut r = [0u8, 0x40, 0x0E, 0x80, 0, 0x76, 3, 0xF4];
        // A name table at $3800, colours at $2000, patterns at 0.
        v[0x3800 + 33] = 65;
        v[65 * 8 + 2] = 0xA0;
        v[0x2000 + 65 / 8] = 0x5E;
        assert_eq!(cell(&v, &r, 10, 1), [5, 14, 5, 14, 14, 14, 14, 14]);
        r[0] = 2;
        (r[3], r[4]) = (0xFF, 3);
        v[0x3800 + 8 * 32] = 1;
        v[0x800 + 8] = 0xF0;
        v[0x2000 + 0x800 + 8] = 0x12;
        assert_eq!(Mode::of(&r), Mode::Graphics2);
        assert_eq!(cell(&v, &r, 64, 0), [1, 1, 1, 1, 2, 2, 2, 2]);
        r[0] = 0;
        r[1] = 0x50;
        (r[4], v[0x3800]) = (0, 65);
        assert_eq!(cell(&v, &r, 2, 1), [15, 4, 15, 4, 4, 4, 4, 4]);
        assert_eq!(cell(&v, &r, 2, 0), [4; 8]);
    }

    #[test]
    fn sprites() {
        let mut v = [0u8; SIZE];
        let r = [0u8, 0x40, 0x0E, 0x80, 0, 0x76, 3, 0xF4];
        v[0x1800..0x1808].fill(0xFF);
        for i in 0..6 {
            let at = 0x3B00 + i * 4;
            v[at..at + 4].copy_from_slice(&[9, (i * 8) as u8, 0, i as u8 + 1]);
        }
        v[0x3B00 + 5] = 4;
        let mut found = [Sprite::default(); MOST];
        assert_eq!(look(&v, &r, 10, &mut found), (4, 4 | TOO_MANY));
        assert_eq!((dot(&found, false, 3), dot(&found, false, 5), dot(&found, false, 9)), ((1, false), (1, true), (2, false)));
        v[0x3B00 + 8] = 0xD0;
        assert_eq!(look(&v, &r, 9, &mut found).0, 0);
        assert_eq!(look(&v, &r, 17, &mut found), (2, 2));
    }
}
