//! What there is to run: a ROM, in whatever it comes wrapped in, and what
//! can be told about it from what's in it.

use std::io::Read;
use std::path::Path;

/// What's on the cartridge to choose which parts of the ROM are where.
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Mapper {
    /// Nothing: what doesn't fit isn't seen.
    Plain,
    /// Nothing, but 8K of memory at $8000; or at $2000.
    Memory8000,
    Memory2000,
    Sega,
    Codemasters,
    /// One that only changes $8000, by writing to $A000.
    Korean,
    /// 8K at a time, as cartridges for the MSX had; and Nemesis's, which starts from its other end.
    Msx,
    Nemesis,
    /// The Son of the General's: 8K at a time or 16K. (It can also have the bits of a byte the other way round, which isn’t done.)
    Janggun,
}
pub const MAPPERS: [(&str, Mapper); 9] = [
    ("none", Mapper::Plain), ("ram8000", Mapper::Memory8000), ("ram2000", Mapper::Memory2000), ("sega", Mapper::Sega), ("codemasters", Mapper::Codemasters), ("korean", Mapper::Korean), ("msx", Mapper::Msx), ("nemesis", Mapper::Nemesis), ("janggun", Mapper::Janggun),
];

/// Which machine something's for.
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum System {
    Sg1000,
    MasterSystem,
    GameGear,
    /// A Master System game in a Game Gear cartridge, which it runs as if it were one.
    Both,
}
impl System {
    pub fn name(self) -> &'static str {
        match self {
            System::Sg1000 => "SG-1000",
            System::MasterSystem => "Master System",
            System::GameGear => "Game Gear",
            System::Both => "Game Gear, as a Master System",
        }
    }
}

#[derive(Clone)]
pub struct Cart {
    pub rom: Vec<u8>,
    /// How much of that was in the file.
    pub size: usize,
    pub title: String,
    pub author: String,
    pub system: System,
    pub mapper: Mapper,
    /// It saves to a 93C46.
    pub eeprom: bool,
    /// The region it says it's for, if it has Sega's header, and that header's checksum and whether it's right.
    pub region: Option<u8>,
    pub checksum: Option<(u16, bool)>,
    /// It was only sold where televisions are PAL, and it matters.
    pub pal: bool,
    /// It goes wrong if there's an FM chip.
    pub no_fm: bool,
    /// It expects a paddle.
    pub paddle: bool,
    /// It had 512 bytes in front from whatever copied it.
    pub header: bool,
    pub crc: u32,
}

pub const BANK: usize = 0x4000;
const BIGGEST: usize = 4 << 20;

// What can't be told from the ROMs themselves, by their CRCs. (Which these are is from the list in Gearsystem, by
// Ignacio Sanchez, which is under the GPL too: Licences/Gearsystem.txt.)
const EEPROM: [u32; 5] = [0x36EB_CD6D, 0x2DA8_E943, 0x3D8D_0DD6, 0xBB38_CFD7, 0x578A_8A38];
const NO_FM: [u32; 3] = [0x5359_762D, 0x3727_D8B2, 0x3D55_759B];
const PADDLE: [u32; 4] = [0xF9DB_B533, 0xA6FA_42D0, 0x29BC_7FAD, 0x3159_17D4];
const KOREAN: [u32; 4] = [0x89B7_9E77, 0x97D0_3541, 0x9292_22C4, 0x18FB_98A3];
const MSX: [u32; 8] = [0x4455_25E2, 0x83F0_EEDE, 0xA052_58F5, 0x0696_5ED9, 0x77EF_E84A, 0xF89A_F3CC, 0x9195_C34C, 0x0A77_FA5E];
const NEMESIS: u32 = 0xE316_C06D;
const JANGGUN: u32 = 0x1929_49D5;
/// SG-1000 cartridges with memory of their own, at $8000; and adapters with it at $2000.
const MEMORY_8000: [u32; 4] = [0x092F_29D6, 0x2E36_6CCF, 0xAF4F_14BC, 0x1D1A_0CA3];
const MEMORY_2000: [u32; 14] = [
    0x16F2_40D3, 0xCE56_48C3, 0x4041_4556, 0x2233_97A1, 0x281D_2888, 0x2E71_66D5, 0xDF7C_BFA5, 0x306D_5F78, 0x29E0_47CC, 0xE081_6BB7, 0x5CBD_1163, 0xC550_B4F0, 0xFC87_463C, 0x7C55_057C,
];
/// Master System games on Game Gear cartridges.
const BOTH: [u32; 22] = [
    0xC888_222B, 0xAA14_0C9C, 0x76C5_BDFB, 0x6F8E_46CF, 0x5984_0FD6, 0x9942_B69B, 0x44FB_E8F6, 0xA2F9_C7AF, 0x3382_D73F, 0x1D93_246E, 0xF037_EC00, 0x01EA_B89D, 0xE5F7_89B9, 0x311D_2863, 0x45F0_58D6, 0x5620_1996, 0x9C76_FB3A, 0x10DB_BEF4,
    0x7BB8_1E3D, 0xC838_1DEF, 0x0D87_FB56, 0xDA8E_95A9,
];
/// Master System games only sold where televisions are PAL, which go too fast or go wrong on others.
const PAL: [u32; 165] = [
    0x0047_B615, 0x04E9_C089, 0x05CD_C24E, 0x0667_ED9F, 0x0730_6947, 0x0BD8_DA96, 0x0C73_66A0, 0x0CA9_5637, 0x0DF8_597F, 0x0E1C_C1E0, 0x102D_5FEA, 0x11C1_BC8A, 0x13AC_9023, 0x147E_02FA, 0x1566_8CA4, 0x1575_581D, 0x1A39_0B93, 0x1B10_A951, 0x1B1D_8CC2, 0x1CBB_7BF1,
    0x1D62_44EE, 0x1F8E_FA1D, 0x1FDA_E719, 0x205C_AAE8, 0x2316_3A12, 0x24E9_7200, 0x2663_BF18, 0x2968_79DD, 0x2982_2980, 0x2B43_5FD6, 0x2D48_C1D3, 0x2DB2_1448, 0x302D_C686, 0x332A_847D, 0x357D_4F78, 0x3793_C01A, 0x38C5_3916, 0x3932_ADBC, 0x3BE7_F641, 0x3CD8_16C6,
    0x3EC5_E627, 0x406A_A0C2, 0x426E_5C8A, 0x42FC_3A6E, 0x45C5_0294, 0x4634_0C41, 0x4865_1325, 0x4AB3_790F, 0x54F6_8C2A, 0x5A1C_3DDE, 0x5B3B_922C, 0x5C0B_1F0F, 0x5C20_5EE1, 0x5CCC_1A65, 0x64A5_85EB, 0x64D6_AF3B, 0x655F_B1F4, 0x6638_8128, 0x6687_FAB9, 0x695A_9A15,
    0x6A5A_1E39, 0x6C14_33F9, 0x6C69_6221, 0x6E1A_D6FD, 0x6F9A_C98F, 0x71AB_EF27, 0x7242_0F38, 0x7704_287D, 0x7CC3_E837, 0x7D7C_E80B, 0x7E58_39A0, 0x7F30_F793, 0x7F3A_FE58, 0x8212_B754, 0x82EF_2A7D, 0x8370_F6CD, 0x85CF_C9C9, 0x861B_6E79, 0x8813_514B, 0x887D_9F6B,
    0x8AEB_574B, 0x8B43_D21D, 0x8C9D_5BE8, 0x8D23_587F, 0x8DA5_C93F, 0x912D_92AF, 0x9314_1463, 0x93CA_8152, 0x9549_FCE4, 0x95B9_EA95, 0x96B3_F29E, 0x96FB_4D4B, 0x97E5_BB7D, 0x9A8B_28EC, 0x9D9D_0A5F, 0x9F95_1756, 0xA109_A6FE, 0xA171_0F13, 0xA202_90B6, 0xA2A6_0BC8,
    0xA577_CE46, 0xA57C_AD18, 0xA6BF_8F9E, 0xA806_1AEF, 0xA908_CFF5, 0xAC56_104F, 0xAE4A_28D7, 0xB0FC_4577, 0xB154_EC38, 0xB458_4DDE, 0xB52D_60C8, 0xB618_B144, 0xB67C_EB76, 0xB840_A446, 0xB876_FC74, 0xB8F0_915A, 0xB966_4AE1, 0xBE31_D63F, 0xBE57_A9A5, 0xBE9A_7071,
    0xBF6F_3E5F, 0xBF7B_7285, 0xC0E2_5D62, 0xC172_A22C, 0xC194_30CE, 0xC30E_690A, 0xC352_C7EB, 0xC660_FF34, 0xC7A1_FDEF, 0xC871_8D40, 0xC88A_5064, 0xC9A4_49B7, 0xC9DB_F936, 0xCA1D_3752, 0xCA5C_78A5, 0xCAEA_8002, 0xCB09_F355, 0xCDE1_3FFB, 0xD1CC_08EE, 0xD4B8_F66D,
    0xD6F2_BFCA, 0xD6F4_3DDA, 0xD741_6B83, 0xD8F2_F1B9, 0xD919_0956, 0xDD0E_2927, 0xDEF9_B14E, 0xE0B1_AFF8, 0xE416_3163, 0xE537_4022, 0xE5FF_50D8, 0xE890_331D, 0xEBE4_5388, 0xEC2D_A554, 0xEC72_6C0D, 0xEC78_8661, 0xEDC5_C012, 0xF369_B2D8, 0xF42E_145C, 0xF499_034D,
    0xF6AD_7B1D, 0xF6B2_370A, 0xF817_6918, 0xF9B7_D26B, 0xFA8E_4CA0,
];

pub fn crc(b: &[u8]) -> u32 {
    let mut c = flate2::Crc::new();
    c.update(b);
    c.sum()
}
fn name(p: &Path) -> String {
    p.file_name().unwrap_or_default().to_string_lossy().into_owned()
}

impl Cart {
    pub fn open(path: &Path) -> Result<Cart, String> {
        let b = std::fs::read(path).map_err(|e| format!("“{}” can’t be read: {e}.", name(path)))?;
        let mut c = Cart::new(&b, &name(path))?;
        if c.title.is_empty() {
            let n = name(path);
            c.title = n.rsplit_once('.').map_or(&n[..], |x| x.0).trim().to_string();
        }
        Ok(c)
    }

    /// From a file's bytes: a ROM, or a ZIP or gzip with one in. What the file's called says which machine it's for.
    pub fn new(b: &[u8], file: &str) -> Result<Cart, String> {
        let (b, inner) = unwrap(b)?;
        let header = b.len() % BANK == 512 && b.len() > 512;
        let mut rom = if header { b[512..].to_vec() } else { b.to_vec() };
        if rom.len() > BIGGEST {
            return Err("It’s too big to be a cartridge for any of these machines.".into());
        }
        if rom.len() < 512 {
            return Err("It’s too small to be a cartridge.".into());
        }
        // (The CRC's of the whole of it, as it was.)
        let sum = crc(&rom);
        let size = rom.len();
        if size < BANK {
            // What's smaller than a bank fills it by being there more than once.
            let n = size.next_power_of_two();
            rom.resize(n, 0xFF);
            rom = rom.repeat(BANK / n);
        }
        rom.resize(rom.len().next_multiple_of(BANK), 0xFF);

        let sega = [0x7FF0, 0x3FF0, 0x1FF0].into_iter().find(|a| rom.get(*a..a + 8) == Some(b"TMR SEGA"));
        let region = sega.map(|a| rom[a + 15] >> 4);
        let ends = |e: &str| [inner.as_str(), file].iter().any(|n| n.to_lowercase().ends_with(e));
        let system = if ends(".gg") {
            if BOTH.contains(&sum) { System::Both } else { System::GameGear }
        } else if ends(".sg") || ends(".sc") || ends(".mv") {
            System::Sg1000
        } else if ends(".sms") {
            System::MasterSystem
        } else {
            // (Nothing in its name says.)
            match region { Some(5..=7) => System::GameGear, None if size <= 0xC000 && !uses_mode4(&rom) => System::Sg1000, _ => System::MasterSystem }
        };
        let checksum = sega.map(|a| {
            let says = u16::from_le_bytes([rom[a + 10], rom[a + 11]]);
            let sum = |r: &[u8]| r.iter().fold(0u16, |s, b| s.wrapping_add(*b as u16));
            // (Its last digit says how much of the ROM to add up. The header itself never is.)
            let more: usize = match rom[a + 15] & 15 { 0 => 0x4_0000, 1 => 0x8_0000, 2 => 0x10_0000, 0xE => 0x1_0000, 0xF => 0x2_0000, _ => 0 };
            let is = sum(&rom[..a]).wrapping_add(if more > 0x8000 { sum(&rom[0x8000.min(rom.len())..more.min(rom.len())]) } else { 0 });
            (says, says == is)
        });
        let mapper = if system == System::Sg1000 {
            if MEMORY_8000.contains(&sum) { Mapper::Memory8000 } else if MEMORY_2000.contains(&sum) { Mapper::Memory2000 } else { Mapper::Plain }
        } else {
            mapper(&rom, sum, sega.is_some())
        };
        let mut c = Cart {
            size, title: String::new(), author: String::new(), system, mapper, eeprom: EEPROM.contains(&sum), region, checksum, pal: PAL.binary_search(&sum).is_ok() && system == System::MasterSystem, no_fm: NO_FM.contains(&sum), paddle: PADDLE.contains(&sum), header, crc: sum, rom,
        };
        // Homebrew often says what it's called, and who wrote it.
        if c.rom.get(0x7FE0..0x7FE4) == Some(b"SDSC") {
            (c.author, c.title) = (c.string(0x7FEA), c.string(0x7FEC));
        }
        Ok(c)
    }
    /// The text that a word in the ROM points at.
    fn string(&self, at: usize) -> String {
        let from = u16::from_le_bytes([self.rom[at], self.rom[at + 1]]) as usize;
        if from == 0 || from >= 0xFFFF {
            return String::new();
        }
        let b: Vec<u8> = self.rom.iter().skip(from).take(100).take_while(|b| **b != 0).copied().collect();
        String::from_utf8_lossy(&b).trim().into()
    }

    /// How many 16K banks there are.
    pub fn banks(&self) -> usize {
        self.rom.len() / BANK
    }
    pub fn mapper_name(&self) -> &'static str {
        match self.mapper {
            Mapper::Plain => "None",
            Mapper::Memory8000 | Mapper::Memory2000 => "None, with 8K of memory",
            Mapper::Sega if self.rom.len() <= 0xC000 => "None needed",
            Mapper::Sega if self.eeprom => "Sega’s, with a serial memory",
            Mapper::Sega => "Sega’s",
            Mapper::Codemasters => "Codemasters’",
            Mapper::Korean => "Korean",
            Mapper::Msx => "Korean, 8K at a time",
            Mapper::Nemesis => "Korean, 8K at a time from the end",
            Mapper::Janggun => "Korean, 8K at a time or 16K",
        }
    }
    pub fn region_name(&self) -> &'static str {
        match self.region { Some(3) => "Master System, Japan", Some(4) => "Master System, export", Some(5) => "Game Gear, Japan", Some(6) => "Game Gear, export", Some(7) => "Game Gear, anywhere", _ => "" }
    }
}

/// Whether it looks like something that turns on the Master System's own mode: a register 0 with that bit, in a table or a write.
fn uses_mode4(rom: &[u8]) -> bool {
    rom.windows(3).any(|w| w[1] & 0xF4 | 0x24 == w[1] && w[2] == 0x80 && w[1] & 0x80 == 0 || w[0] == 0x80 && w[2] == 0x81 && w[1] & 4 != 0)
}

fn mapper(rom: &[u8], sum: u32, sega: bool) -> Mapper {
    if KOREAN.contains(&sum) {
        return Mapper::Korean;
    } else if MSX.contains(&sum) {
        return Mapper::Msx;
    } else if sum == NEMESIS {
        return Mapper::Nemesis;
    } else if sum == JANGGUN {
        return Mapper::Janggun;
    }
    if rom.len() > 0x8000 {
        // Codemasters' have a checksum of their own, and what's left when it's taken from 65536.
        let w = |a: usize| u16::from_le_bytes([rom[a], rom[a + 1]]);
        if w(0x7FE6) != 0 && w(0x7FE6).wrapping_add(w(0x7FE8)) == 0 {
            return Mapper::Codemasters;
        }
    }
    if rom.len() > 0xC000 && !sega {
        // Without Sega's header, it's by which addresses it writes A to.
        let count = |f: &dyn Fn(u16) -> bool| rom.windows(3).filter(|w| w[0] == 0x32 && f(u16::from_le_bytes([w[1], w[2]]))).count();
        let (s, k, m) = (count(&|a| a >= 0xFFFD), count(&|a| a == 0xA000), count(&|a| a < 4));
        if k > s && k > m {
            return Mapper::Korean;
        } else if m > s && m > 2 {
            return Mapper::Msx;
        }
    }
    Mapper::Sega
}

/// A program that runs before the cartridge does.
#[derive(Clone)]
pub struct Bios {
    pub rom: Vec<u8>,
    pub name: String,
    pub crc: u32,
}
impl Bios {
    pub fn open(path: &Path) -> Result<Bios, String> {
        let b = std::fs::read(path).map_err(|e| format!("“{}” can’t be read: {e}.", name(path)))?;
        let (b, _) = unwrap(&b)?;
        // (The Game Gear's is 1K, and the Master System's are 8K up to 256K with a game in.)
        if !(0x400..=0x8_0000).contains(&b.len()) || !b.len().is_power_of_two() {
            return Err(format!("“{}” isn’t the size any of their BIOSes are.", name(path)));
        }
        let crc = crc(&b);
        let mut rom = b.to_vec();
        if rom.len() < BANK {
            rom = rom.repeat(BANK / rom.len());
        }
        Ok(Bios { rom, name: name(path), crc })
    }
}

fn ends(n: &str, with: &[&str]) -> bool {
    let l = n.to_lowercase();
    with.iter().any(|e| l.ends_with(e))
}
/// Whether a file's name is one a ROM might have.
pub fn is_rom_name(n: &str) -> bool {
    ends(n, &[".sms", ".gg", ".sg", ".sc", ".mv", ".bin", ".rom"])
}

/// What was in a file, and what that was called.
fn unwrap(b: &[u8]) -> Result<(std::borrow::Cow<'_, [u8]>, String), String> {
    if b.starts_with(&[0x1F, 0x8B]) {
        let mut out = vec![];
        flate2::read::GzDecoder::new(b).take(BIGGEST as u64 + 1024).read_to_end(&mut out).map_err(|_| "It’s compressed, but damaged.")?;
        return Ok((out.into(), String::new()));
    }
    if b.starts_with(b"PK\x03\x04") {
        return unzip(b).map(|x| (x.0.into(), x.1));
    }
    if b.starts_with(b"7z\xBC\xAF") {
        return Err("It’s a 7-Zip archive: take the ROM out of it first.".into());
    }
    Ok((b.into(), String::new()))
}

/// The ROM in a ZIP: the first file that's called one, or else the biggest.
fn unzip(b: &[u8]) -> Result<(Vec<u8>, String), String> {
    let bad = || "The ZIP’s damaged.".to_string();
    let le = |at: usize, n: usize| b.get(at..at + n).map(|b| b.iter().rev().fold(0usize, |v, b| v << 8 | *b as usize)).ok_or_else(bad);
    let end = (0..=b.len().saturating_sub(22)).rev().take(70_000).find(|i| b[*i..].starts_with(b"PK\x05\x06")).ok_or_else(bad)?;
    let (n, mut at) = (le(end + 10, 2)?, le(end + 16, 4)?);
    let mut best: Option<(bool, usize, usize, usize, usize, String)> = None;
    for _ in 0..n {
        if b.get(at..at + 4) != Some(b"PK\x01\x02") {
            return Err(bad());
        }
        let (method, packed, size, name, local) = (le(at + 10, 2)?, le(at + 20, 4)?, le(at + 24, 4)?, le(at + 28, 2)?, le(at + 42, 4)?);
        let text = String::from_utf8_lossy(b.get(at + 46..at + 46 + name).ok_or_else(bad)?).to_string();
        at += 46 + name + le(at + 30, 2)? + le(at + 32, 2)?;
        let is = is_rom_name(&text) && !text.starts_with("__MACOSX");
        if !text.ends_with('/') && best.as_ref().is_none_or(|x| (is, size) > (x.0, x.2)) {
            best = Some((is, packed, size, method, local, text));
        }
    }
    let (_, packed, size, method, local, text) = best.ok_or("There’s nothing in the ZIP.")?;
    let from = local + 30 + le(local + 26, 2)? + le(local + 28, 2)?;
    let d = b.get(from..from + packed).ok_or_else(bad)?;
    match method {
        0 => Ok((d.to_vec(), text)),
        8 => {
            let mut v = vec![];
            flate2::read::DeflateDecoder::new(d).take(size.min(BIGGEST + 1024) as u64).read_to_end(&mut v).map_err(|_| bad())?;
            Ok((v, text))
        }
        _ => Err("The ZIP’s compressed in a way that isn’t supported.".into()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn rom(banks: usize) -> Vec<u8> {
        (0..banks * BANK).map(|i| (i / BANK) as u8).collect()
    }

    #[test]
    fn headers() {
        let mut r = rom(8);
        r[0x7FF0..0x7FF8].copy_from_slice(b"TMR SEGA");
        r[0x7FE0..0x7FF0].copy_from_slice(b"SDSC\0\0\0\0\0\0\0\x01\x08\x01\xFF\xFF");
        r[0x100..0x110].copy_from_slice(b"Someone\0A game\0\0");
        r[0x7FFF] = 0x4F;
        let sum = r[..0x7FF0].iter().chain(&r[0x8000..]).fold(0u16, |s, b| s.wrapping_add(*b as u16));
        r[0x7FFA..0x7FFC].copy_from_slice(&sum.to_le_bytes());
        let c = Cart::new(&r, "x.sms").unwrap();
        assert_eq!((c.system, c.mapper, c.region, c.checksum), (System::MasterSystem, Mapper::Sega, Some(4), Some((sum, true))));
        assert_eq!((c.author.as_str(), c.title.as_str()), ("Someone", "A game"));
        assert_eq!(Cart::new(&r, "x.gg").unwrap().system, System::GameGear);
        // With what copiers put in front.
        let c = Cart::new(&[vec![0; 512], r.clone()].concat(), "x.bin").unwrap();
        assert!(c.header && c.rom == r && c.system == System::MasterSystem);
    }

    #[test]
    fn mappers() {
        let mut r = rom(16);
        r[0x7FE6..0x7FEA].copy_from_slice(&[0x34, 0x12, 0xCC, 0xED]);
        assert_eq!(Cart::new(&r, "x.sms").unwrap().mapper, Mapper::Codemasters);
        let mut r = rom(8);
        r[0x100..0x103].copy_from_slice(&[0x32, 0x00, 0xA0]);
        assert_eq!(Cart::new(&r, "x.sms").unwrap().mapper, Mapper::Korean);
        for a in 0..4 {
            r[0x200 + a * 3..][..3].copy_from_slice(&[0x32, a as u8, 0]);
        }
        assert_eq!(Cart::new(&r, "x.sms").unwrap().mapper, Mapper::Msx);
        assert!(Cart::new(&[0; 100], "x.sms").is_err());
        assert_eq!(Cart::new(&rom(1)[..0x2000], "x.sg").unwrap().rom.len(), BANK);
    }
}
