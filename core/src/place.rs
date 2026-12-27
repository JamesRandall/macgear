//! Addresses, as everything that looks at the machine writes them.
//!
//! The processor's are sixteen bits, and what's at most of them changes as
//! the cartridge's banks do. So a place says both: `03:4120` is $4120 when
//! the cartridge's fourth 16K is there, `S0:8000` is in the cartridge's own
//! memory and `BIOS0:0000` is in a BIOS. Memory in the console never moves, so
//! it's just `$C120`.
//!
//! As a number that's where it is among everything there could be, in 24
//! bits; then which eighth of the processor's addresses it was seen in, in
//! three; then a 1 to say that's what it is. Any number that fits in sixteen
//! bits is whatever the processor sees there now.

pub const PLACE: u32 = 1 << 27;

// What there could be.
pub const ROM: u32 = 0;
pub const SAVE: u32 = 0x40_0000;
pub const RAM: u32 = 0x50_0000;
pub const BIOS: u32 = 0x60_0000;
/// Nothing at all; and the ports, for breakpoints on them.
pub const NOTHING: u32 = 0x70_0000;
pub const PORT: u32 = 0x71_0000;

pub fn at(physical: u32, a: u16) -> u32 {
    PLACE | (a as u32 >> 13) << 24 | physical & 0xFF_FFFF
}
/// A place in one of the ROM's 16K banks, at a sixteen-bit address.
pub fn new(bank: u32, a: u16) -> u32 {
    at(bank << 14 | a as u32 & 0x3FFF, a)
}
pub fn physical(a: u32) -> u32 {
    a & 0xFF_FFFF
}
/// Which 16K of whatever it's in.
pub fn bank(a: u32) -> u32 {
    if a & PLACE != 0 && physical(a) < NOTHING { (a & 0x3F_FFFF & if physical(a) < SAVE { !0 } else { 0xF_FFFF }) >> 14 } else { 0 }
}
/// The sixteen bits the processor has for it.
pub fn logical(a: u32) -> u16 {
    if a & PLACE == 0 { a as u16 } else { ((a >> 24 & 7) << 13 | a & 0x1FFF) as u16 }
}
/// Some mappers go by eights, so a bank's half can be where the other should.
fn half(a: u32) -> &'static str {
    match (a >> 13 & 1, logical(a) >> 13 & 1) { (1, 0) => "+", (0, 1) => "-", _ => "" }
}
pub fn text(a: u32) -> String {
    if a & PLACE == 0 {
        return if a < 0x1_0000 { format!("${a:04X}") } else { format!("${a:X}") };
    }
    let (p, l) = (physical(a), logical(a));
    match p {
        0..SAVE => format!("{:02X}{}:{l:04X}", bank(a), half(a)),
        SAVE..RAM => format!("S{:X}{}:{l:04X}", bank(a), half(a)),
        BIOS..NOTHING => format!("BIOS{:X}{}:{l:04X}", bank(a), half(a)),
        PORT.. => format!("port ${:02X}", p & 0xFF),
        _ => format!("${l:04X}"),
    }
}
/// `03:4120`, `S0:8000` or `BIOS0:0000`; dollar signs are allowed.
pub fn parse(s: &str) -> Option<u32> {
    let (b, a) = s.trim().split_once(':')?;
    let hex = |s: &str, max: usize| {
        let s = s.trim().trim_start_matches('$');
        (!s.is_empty() && s.len() <= max).then(|| u32::from_str_radix(s, 16).ok()).flatten()
    };
    let a = hex(a, 4)? as u16;
    let (base, b) = match b.trim().chars().next()? {
        'S' | 's' => (SAVE, &b.trim()[1..]),
        _ if b.trim().len() > 4 && b.trim()[..4].eq_ignore_ascii_case("bios") => (BIOS, &b.trim()[4..]),
        _ => (ROM, b.trim()),
    };
    // (WLA-DX writes four digits.)
    let n = hex(b.trim_end_matches(['+', '-']), 4).filter(|b| *b < 0x100)? << 14 | a as u32 & 0x3FFF;
    let n = if b.ends_with('+') { n | 0x2000 } else if b.ends_with('-') { n & !0x2000 } else { n };
    Some(at(base + n, a))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn there_and_back() {
        for s in ["00:0038", "03:4120", "1F:BFFF", "03+:8000", "02-:A000", "S0:8000", "S1:BFFF", "B0:4000", "BIOS0:0000"] {
            assert_eq!(text(parse(s).unwrap()), s);
        }
        assert_eq!(parse("$3:$4120"), Some(new(3, 0x4120)));
        assert_eq!((bank(new(3, 0x4120)), logical(new(3, 0x4120))), (3, 0x4120));
        assert_eq!(text(at(RAM + 0x123, 0xC123)), "$C123");
        assert_eq!(parse("03:"), None);
    }
}
