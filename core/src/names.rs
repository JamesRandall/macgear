//! What the hardware's ports and registers are called.

use crate::place;

/// The ports, by the numbers they're usually written with: for programs, and for whoever's reading them.
pub const PORTS: [(u8, &str); 18] = [
    (0x3E, "MEMORY_CONTROL"), (0x3F, "IO_CONTROL"), (0x7E, "V_COUNTER"), (0x7F, "PSG"), (0xBE, "VDP_DATA"), (0xBF, "VDP_CONTROL"), (0xDC, "PAD_1"), (0xDD, "PAD_2"), (0xF0, "FM_ADDRESS"), (0xF1, "FM_DATA"), (0xF2, "FM_CONTROL"),
    (0x00, "GG_START"), (0x01, "GG_LINK_DATA"), (0x02, "GG_LINK_DIRECTION"), (0x03, "GG_LINK_SEND"), (0x04, "GG_LINK_RECEIVE"), (0x05, "GG_LINK_CONTROL"), (0x06, "GG_STEREO"),
];
/// Where Sega's mapper listens.
pub const MAPPER: [&str; 4] = ["MAPPER_CONTROL", "MAPPER_SLOT_0", "MAPPER_SLOT_1", "MAPPER_SLOT_2"];

/// What a port's called, whichever of the numbers for it is used.
pub fn port(p: u8, gear: bool) -> String {
    let as_written = match p {
        0..=6 if gear => p,
        0..=0x3F => 0x3E | p & 1,
        // (The H counter's read where the sound's written.)
        0x40..=0x7F => 0x7E | p & 1,
        0x80..=0xBF => 0xBE | p & 1,
        0xF0..=0xF2 => p,
        _ => 0xDC | p & 1,
    };
    PORTS.iter().find(|x| x.0 == as_written).map_or(String::new(), |x| x.1.into())
}

/// A register's name, for an address it's at.
pub fn hardware(a: u32) -> Option<String> {
    let l = place::logical(a);
    (l >= 0xFFFC && (a & place::PLACE == 0 || place::physical(a) >> 20 == 5)).then(|| MAPPER[l as usize & 3].into())
}
pub fn address(n: &str) -> Option<u32> {
    all().find(|r| r.0.eq_ignore_ascii_case(n)).map(|r| r.1).or_else(|| PORTS.iter().find(|p| p.1.eq_ignore_ascii_case(n)).map(|p| p.0 as u32))
}
pub fn all() -> impl Iterator<Item = (String, u32)> {
    MAPPER.iter().enumerate().map(|(i, n)| (n.to_string(), 0xFFFC + i as u32))
}

/// The video chip's registers.
pub const VDP: [&str; 11] = ["Mode 1", "Mode 2", "Names address", "Colours address", "Patterns address", "Sprites address", "Sprite patterns", "Backdrop", "Scroll across", "Scroll down", "Line interrupt"];
