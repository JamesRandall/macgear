//! What's plugged into the two ports at the front: pads, the Light Phaser
//! and the paddle. A Game Gear has the first pad built in, and no ports.

use crate::sync_fields;

/// In the order of the bits in `Port::buttons`. Start is the Game Gear's, and Pause on a Master System or an SG-1000; reset's on the front of a Master System.
pub const BUTTONS: [&str; 8] = ["up", "down", "left", "right", "1", "2", "start", "reset"];
pub const START: u16 = 1 << 6;
pub const RESET: u16 = 1 << 7;
/// `Port::kind`s.
pub const PORTS: [&str; 4] = ["none", "pad", "phaser", "paddle"];
pub const PAD: u8 = 1;
pub const PHASER: u8 = 2;
pub const PADDLE: u8 = 3;
/// How far across a paddle goes.
pub const TURN: i16 = 255;

#[derive(Clone, Default)]
pub struct Port {
    pub kind: u8,
    pub buttons: u16,
    /// Where in the picture a Light Phaser's pointing, or −1 for off it; or in `x`, how far round a paddle is.
    pub x: i16,
    pub y: i16,
}
sync_fields!(Port { kind, buttons, x, y });

/// How often the paddle's own clock changes which half of its position it's showing, in clocks: about 8 kHz.
const TICK: u64 = 1300;

impl Port {
    pub fn new(kind: u8) -> Port {
        let (x, y) = match kind { PHASER => (-1, -1), PADDLE => (TURN / 2, 0), _ => (0, 0) };
        Port { kind, x, y, ..Default::default() }
    }
    /// The six lines it's holding low: up, down, left, right, 1 and 2. `th` is how the console has its last line, if it's driving it.
    pub fn lines(&self, now: u64, th: Option<bool>) -> u8 {
        let b = self.buttons as u8;
        match self.kind {
            PAD => {
                // (Its pad can't be pushed both ways at once.)
                let mut b = b & 0x3F;
                for both in [3, 12] {
                    if b & both == both {
                        b &= !both;
                    }
                }
                b
            }
            PHASER => b & 0x10,
            PADDLE => {
                // Japan's turns itself over, and the others' does as it's told.
                let high = th.unwrap_or(now / TICK & 1 != 0);
                let v = self.x.clamp(0, TURN) as u8;
                let half = if high { v >> 4 } else { v & 15 };
                !half & 15 | b & 0x10 | if high { 0 } else { 0x20 }
            }
            _ => 0,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_pad_and_a_paddle() {
        let mut p = Port::new(PAD);
        p.buttons = 0b110101;
        assert_eq!(p.lines(0, None), 0b110101);
        p.buttons = 0b111;
        assert_eq!(p.lines(0, None), 0b100);
        let mut p = Port::new(PADDLE);
        (p.x, p.buttons) = (0xA7, 0x10);
        let v = |l: u8| (!l & 15, l & 0x20 == 0);
        let (a, b) = (v(p.lines(0, None)), v(p.lines(TICK, None)));
        assert_eq!((a, b), ((7, false), (0xA, true)));
        assert_eq!(v(p.lines(0, Some(true))), (0xA, true));
    }
}
