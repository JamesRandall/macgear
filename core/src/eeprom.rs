//! The 93C46, which a few Game Gear baseball games save to: 64 words, got at
//! a bit at a time through one byte's worth of lines.

use crate::sync_fields;

// The lines, as bits of what's written.
const DATA: u8 = 1;
const CLOCK: u8 = 2;
const SELECT: u8 = 4;

const WAITING: u8 = 0;
/// It's had the 1 that starts it, and is taking the two bits of what to do and the six of where.
const COMMAND: u8 = 1;
const WRITING: u8 = 2;
const READING: u8 = 3;

#[derive(Clone)]
pub struct Eeprom {
    pub words: [u16; 64],
    lines: u8,
    stage: u8,
    shift: u16,
    bits: u8,
    at: u8,
    /// Writing one word, or all of them.
    all: bool,
    unlocked: bool,
    out: bool,
    /// Something's been written since it was last asked.
    pub changed: bool,
}
sync_fields!(Eeprom { words, lines, stage, shift, bits, at, all, unlocked, out, changed });

impl Default for Eeprom {
    fn default() -> Self {
        Eeprom { words: [0xFFFF; 64], lines: 0, stage: WAITING, shift: 0, bits: 0, at: 0, all: false, unlocked: false, out: true, changed: false }
    }
}

impl Eeprom {
    /// What's read back: the lines as they are, and what it's saying.
    pub fn read(&self) -> u8 {
        self.lines & (CLOCK | SELECT) | if self.lines & SELECT != 0 && self.out { DATA } else { 0 }
    }
    pub fn reset(&mut self) {
        *self = Eeprom { words: self.words, changed: self.changed, ..Default::default() };
    }

    pub fn write(&mut self, v: u8) {
        let was = std::mem::replace(&mut self.lines, v);
        if v & SELECT == 0 {
            // (Let go of, it forgets what it was doing.)
            (self.stage, self.out) = (WAITING, true);
            return;
        }
        if v & CLOCK == 0 || was & CLOCK != 0 {
            return;
        }
        let bit = (v & DATA) as u16;
        match self.stage {
            WAITING => {
                if bit != 0 {
                    (self.stage, self.bits, self.shift) = (COMMAND, 0, 0);
                }
            }
            COMMAND => {
                self.shift = self.shift << 1 | bit;
                self.bits += 1;
                if self.bits == 8 {
                    self.command();
                }
            }
            WRITING => {
                self.shift = self.shift << 1 | bit;
                self.bits += 1;
                if self.bits == 16 {
                    if self.unlocked {
                        if self.all { self.words = [self.shift; 64] } else { self.words[self.at as usize] = self.shift }
                        self.changed = true;
                    }
                    // (It's ready at once.)
                    (self.stage, self.out) = (WAITING, true);
                }
            }
            _ => {
                self.out = self.shift & 0x8000 != 0;
                self.shift <<= 1;
                self.bits += 1;
                if self.bits == 16 {
                    // It goes on to the next, for as long as it's clocked.
                    self.at = (self.at + 1) & 63;
                    (self.shift, self.bits) = (self.words[self.at as usize], 0);
                }
            }
        }
    }

    fn command(&mut self) {
        self.at = self.shift as u8 & 63;
        self.bits = 0;
        let (op, how) = (self.shift >> 6, self.at >> 4);
        self.shift = 0;
        self.stage = WAITING;
        match (op, how) {
            (2, _) => {
                // (There's a 0 first.)
                (self.stage, self.shift, self.out) = (READING, self.words[self.at as usize], false);
            }
            (1, _) | (0, 1) => (self.stage, self.all) = (WRITING, op == 0),
            (3, _) if self.unlocked => {
                self.words[self.at as usize] = 0xFFFF;
                self.changed = true;
            }
            (0, 2) if self.unlocked => {
                self.words = [0xFFFF; 64];
                self.changed = true;
            }
            (0, 3) => self.unlocked = true,
            (0, 0) => self.unlocked = false,
            _ => {}
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn send(e: &mut Eeprom, bits: u32, n: u32) {
        for i in (0..n).rev() {
            let d = (bits >> i & 1) as u8;
            e.write(SELECT | d);
            e.write(SELECT | CLOCK | d);
        }
    }
    fn read(e: &mut Eeprom, at: u32) -> u16 {
        send(e, 0x180 | at, 9);
        assert_eq!(e.read() & 1, 0);
        let v = (0..16).fold(0, |v, _| {
            send(e, 0, 1);
            v << 1 | (e.read() & 1) as u16
        });
        e.write(0);
        v
    }

    #[test]
    fn keeps_words() {
        let mut e = Eeprom::default();
        let put = |e: &mut Eeprom, at: u32, v: u32| {
            send(e, 0x140 | at, 9);
            send(e, v, 16);
            e.write(0);
        };
        // Nothing changes until it's been told it may.
        put(&mut e, 5, 0x1234);
        assert_eq!(read(&mut e, 5), 0xFFFF);
        send(&mut e, 0x130, 9);
        e.write(0);
        put(&mut e, 5, 0x1234);
        assert_eq!((read(&mut e, 5), read(&mut e, 6)), (0x1234, 0xFFFF));
        send(&mut e, 0x1C5, 9);
        e.write(0);
        assert_eq!(read(&mut e, 5), 0xFFFF);
    }
}
