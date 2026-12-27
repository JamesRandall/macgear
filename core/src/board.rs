//! Everything the processor's plugged into: what's at each address, what's
//! at each port, and how long it all takes. Time's counted in clocks of
//! 10.7 MHz, of which the processor has one in three and the picture's dots
//! one in two.

use crate::cart::{Bios, Cart, Mapper, BANK};
use crate::eeprom::Eeprom;
use crate::pads::{Port, PADDLE, PHASER, RESET, START};
use crate::place::{self, BIOS, NOTHING, RAM, ROM, SAVE};
use crate::sound::Sound;
use crate::state::{State, Sync};
use crate::vdp::{Kind, Vdp};
use crate::z80;
use std::sync::Arc;

pub const NTSC_HZ: u64 = 10_738_635;
pub const PAL_HZ: u64 = 10_640_685;
pub use crate::vdp::LINE;
/// Clocks in one of the processor's.
pub const T: u64 = 3;

/// A stretch of memory the debugger's interested in, or ports from `place::PORT`.
pub struct Watch {
    pub id: u32,
    pub from: u32,
    pub length: u32,
    pub read: bool,
    pub write: bool,
}
/// Something that touched it.
pub struct Seen {
    pub id: u32,
    pub address: u32,
    pub was: u8,
    pub value: u8,
    pub write: bool,
}

/// Which console it is.
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Model {
    Sg1000,
    /// The first Master System, and the second.
    Master1,
    Master2,
    GameGear,
}
impl Model {
    pub fn name(self) -> &'static str {
        match self {
            Model::Sg1000 => "sg1000",
            Model::Master1 => "mastersystem1",
            Model::Master2 => "mastersystem",
            Model::GameGear => "gamegear",
        }
    }
}

pub struct Board {
    pub cart: Arc<Cart>,
    pub bios: Option<Arc<Bios>>,
    pub model: Model,
    /// A Game Gear that's being one, and not a Master System.
    pub gear: bool,
    pub japan: bool,
    pub ram: Box<[u8; 0x2000]>,
    /// The cartridge's own memory, which might be what it saves to.
    pub save: Vec<u8>,
    pub save_used: bool,
    pub eeprom: Eeprom,
    /// The mapper's registers: Sega's four, or as many 8K banks as the others have.
    pub banks: [u8; 6],
    /// What's at each 1K of the processor's addresses.
    map: [u32; 64],

    pub vdp: Vdp,
    pub sound: Sound,
    pub ports: [Port; 2],
    pub now: u64,
    /// What was last written to the ports that say what's plugged in where, and which of the pads' lines the program's driving.
    pub control: u8,
    pub lines: u8,
    /// The Game Gear's link to another, which there never is.
    pub link: [u8; 6],
    nmi: bool,

    // Not the machine's.
    pub watches: Vec<Watch>,
    pub seen: Vec<Seen>,
}

/// How the board's made up.
#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Make {
    pub model: Model,
    pub gear: bool,
    pub japan: bool,
    pub pal: bool,
    pub fm: bool,
}

impl Board {
    pub fn new(cart: Arc<Cart>, bios: Option<Arc<Bios>>, m: Make) -> Board {
        let kind = match m.model { Model::Sg1000 => Kind::Tms9918a, Model::Master1 => Kind::Sega5124, Model::Master2 => Kind::Sega5246, Model::GameGear => Kind::GameGear };
        let size = match cart.mapper { _ if cart.eeprom => 0, Mapper::Sega => 0x8000, Mapper::Codemasters | Mapper::Memory8000 | Mapper::Memory2000 => 0x2000, _ => 0 };
        let hz = if m.pal { PAL_HZ } else { NTSC_HZ };
        let mut b = Board {
            model: m.model, gear: m.gear, japan: m.japan, ram: vec![0; 0x2000].into_boxed_slice().try_into().unwrap(), save: vec![0; size], save_used: false, eeprom: Eeprom::default(),
            banks: match cart.mapper { Mapper::Codemasters => [0, 1, 0, 0, 0, 0], Mapper::Sega | Mapper::Korean => [0, 0, 1, 2, 0, 0], Mapper::Janggun => [2, 3, 4, 5, 0, 0], _ => [0; 6] }, map: [0; 64],
            vdp: Vdp::new(kind, m.pal, m.gear), sound: Sound::new(hz, m.model == Model::Sg1000, m.fm), ports: [Port::new(1), Port::new(1)], now: 0, control: if bios.is_some() { 0xE0 } else { 0xA8 }, lines: 0xFF, link: [0x7F, 0xFF, 0, 0xFF, 0, 0], nmi: false,
            watches: vec![], seen: vec![], cart, bios,
        };
        if b.bios.is_none() && m.model != Model::Sg1000 {
            b.after_bios();
        }
        b.remap();
        b
    }
    /// The machine as its BIOS leaves it, for when there isn't one.
    fn after_bios(&mut self) {
        self.ram[0] = self.control;
        for (r, v) in [0x36, 0xA0, 0xFF, 0xFF, 0xFF, 0xFF, 0xFB, 0x00, 0x00, 0x00, 0xFF].into_iter().enumerate() {
            self.vdp.set(r as u8, v);
        }
        self.vdp.counter = 0xFF;
    }
    pub fn pal(&self) -> bool {
        self.vdp.pal
    }
    pub fn hz(&self) -> u64 {
        if self.pal() { PAL_HZ } else { NTSC_HZ }
    }
    pub fn refresh_rate(&self) -> f64 {
        self.hz() as f64 / LINE as f64 / self.vdp.lines() as f64
    }

    // MARK: Time

    #[inline(always)]
    fn pass(&mut self, t: u64) {
        self.now += t * T;
        if self.now >= self.vdp.event {
            self.vdp.run(self.now);
        }
    }
    /// Brings everything up to now.
    pub fn settle(&mut self) {
        self.vdp.settle(self.now);
        self.sound.run(self.now);
    }

    // MARK: Memory

    /// Works out what's at every address.
    fn remap(&mut self) {
        let n = self.cart.banks() * 2;
        // Where an 8K bank is in the ROM. (Sizes that aren't a power of two repeat as if they'd been padded to one.)
        let rom = |b: usize| {
            let b = b & (n.next_power_of_two() - 1);
            ROM + ((if b < n { b } else { b % n }) << 13) as u32
        };
        let r = self.banks;
        let mut pages = [NOTHING; 8];
        match self.cart.mapper {
            Mapper::Plain | Mapper::Memory8000 | Mapper::Memory2000 => {
                (0..6.min(n)).for_each(|i| pages[i] = rom(i));
                match self.cart.mapper { Mapper::Memory8000 => (pages[4], pages[5]) = (SAVE, SAVE), Mapper::Memory2000 => pages[1] = SAVE, _ => {} }
            }
            Mapper::Sega | Mapper::Korean => {
                // (Two bits can shift all of the banks along, which nothing's known to have used.)
                let along = [0, 24, 16, 8][r[0] as usize & 3];
                for i in 0..6 {
                    pages[i] = rom((r[1 + i / 2] as usize + along) * 2 + (i & 1));
                }
                if r[0] & 8 != 0 && !self.save.is_empty() {
                    let half = (r[0] as u32 >> 2 & 1) << 14;
                    (pages[4], pages[5]) = (SAVE + half, SAVE + half + 0x2000);
                }
            }
            Mapper::Codemasters => {
                (0..6).for_each(|i| pages[i] = rom(r[i / 2] as usize * 2 + (i & 1)));
                if r[3] != 0 {
                    pages[5] = SAVE;
                }
            }
            Mapper::Msx | Mapper::Nemesis => {
                (pages[0], pages[1]) = (rom(0), rom(1));
                if self.cart.mapper == Mapper::Nemesis {
                    pages[0] = rom(n - 1);
                }
                (0..4).for_each(|i| pages[2 + i] = rom(r[i] as usize));
            }
            Mapper::Janggun => {
                (pages[0], pages[1]) = (rom(0), rom(1));
                (0..4).for_each(|i| pages[2 + i] = rom(r[i] as usize));
            }
        }
        // (There's 8K of it, twice.)
        (pages[6], pages[7]) = (RAM, RAM);
        if matches!(self.cart.mapper, Mapper::Sega) && r[0] & 0x10 != 0 && !self.save.is_empty() {
            (pages[6], pages[7]) = (SAVE, SAVE + 0x2000);
        }
        for i in 0..64 {
            self.map[i] = if pages[i >> 3] == NOTHING { NOTHING | (i as u32) << 10 } else { pages[i >> 3] | (i as u32 & 7) << 10 };
        }
        if matches!(self.cart.mapper, Mapper::Sega | Mapper::Korean) {
            // The interrupts' addresses don't move.
            self.map[0] = ROM;
        }
        if self.model == Model::Sg1000 {
            return;
        }
        // Port $3E can leave the cartridge out, and put a BIOS in its place.
        if let Some(b) = &self.bios {
            let on = self.control & 8 == 0;
            let size = b.rom.len() / BANK;
            if self.model == Model::GameGear && size == 1 {
                // (The Game Gear's only covers the first 1K, and the rest is the cartridge.)
                if on {
                    self.map[0] = BIOS;
                }
                return;
            }
            if on {
                for i in 0..48 {
                    let b = if i == 0 { 0 } else { r[1 + i / 16] as usize % size };
                    self.map[i] = BIOS + (b << 14) as u32 + ((i as u32 & 15) << 10);
                }
            } else if self.control & 0x40 != 0 {
                (0..48).for_each(|i| self.map[i] = NOTHING | (i as u32) << 10);
            }
        }
    }

    /// Where an address is among everything there could be: see `place`.
    #[inline(always)]
    pub fn physical(&self, a: u16) -> u32 {
        self.map[a as usize >> 10] | a as u32 & 0x3FF
    }

    #[inline(always)]
    fn load(&self, p: u32) -> u8 {
        let i = p as usize & 0xF_FFFF;
        match p >> 20 {
            0..=3 => self.cart.rom.get(p as usize).copied().unwrap_or(0xFF),
            4 => self.save.get(i).copied().unwrap_or(0xFF),
            5 => self.ram[i & self.ram_mask()],
            6 => self.bios.as_ref().map_or(0xFF, |b| b.rom.get(i).copied().unwrap_or(0xFF)),
            _ => 0xFF,
        }
    }
    /// (An SG-1000 has only 1K.)
    #[inline(always)]
    fn ram_mask(&self) -> usize {
        if self.model == Model::Sg1000 { 0x3FF } else { 0x1FFF }
    }
    #[inline(always)]
    fn eeprom_on(&self) -> bool {
        self.cart.eeprom && self.banks[0] & 8 != 0
    }
    #[inline(always)]
    fn load_at(&self, a: u16) -> u8 {
        if a & 0xC000 == 0x8000 && self.eeprom_on() {
            return self.eeprom.read();
        }
        self.load(self.physical(a))
    }

    #[inline(always)]
    fn store(&mut self, a: u16, v: u8) {
        let p = self.physical(a);
        let i = p as usize & 0xF_FFFF;
        match p >> 20 {
            5 => {
                let i = i & self.ram_mask();
                self.ram[i] = v;
            }
            4 => {
                if let Some(b) = self.save.get_mut(i) {
                    *b = v;
                    self.save_used = true;
                }
            }
            _ if a & 0xC000 == 0x8000 && self.eeprom_on() => self.eeprom.write(v),
            _ => {}
        }
        if a >= 0xFFFC || a < 0xC000 {
            self.map_write(a, v);
        }
    }
    /// The mapper sees every write, whatever's there.
    fn map_write(&mut self, a: u16, v: u8) {
        let set = match (self.cart.mapper, a) {
            (Mapper::Sega | Mapper::Korean, 0xFFFC..) => {
                if a == 0xFFFC && v & 0x80 != 0 && self.cart.eeprom {
                    self.eeprom.reset();
                }
                (a as usize & 3, v)
            }
            (Mapper::Korean, 0xA000) => (3, v),
            (Mapper::Codemasters, 0) => (0, v),
            (Mapper::Codemasters, 0x4000) => {
                self.banks[3] = v >> 7;
                (1, v & 0x7F)
            }
            (Mapper::Codemasters, 0x8000) => (2, v),
            (Mapper::Msx | Mapper::Nemesis, 0..=3) => ([2, 3, 0, 1][a as usize], v),
            (Mapper::Janggun, 0x4000 | 0x6000 | 0x8000 | 0xA000) => ((a as usize >> 13) - 2, v & 0x3F),
            (Mapper::Janggun, 0xFFFE | 0xFFFF) => {
                let i = (a as usize & 1) * 2;
                self.banks[i] = (v & 0x3F) << 1;
                (i + 1, (v & 0x3F) << 1 | 1)
            }
            _ => return,
        };
        self.banks[set.0] = set.1;
        self.remap();
    }

    // MARK: Ports

    fn read_port(&mut self, port: u8) -> u8 {
        match port >> 6 {
            1 if self.model != Model::Sg1000 => {
                if port & 1 == 0 {
                    self.vdp.v()
                } else {
                    self.look_down_the_barrel();
                    self.vdp.h
                }
            }
            2 => if port & 1 == 0 { self.vdp.read_data(self.now) } else { self.vdp.read_status(self.now) },
            3 => {
                self.look_down_the_barrel();
                self.peek_port(port)
            }
            _ => self.peek_port(port),
        }
    }
    /// The ports that can be looked at without anything noticing.
    pub fn peek_port(&self, port: u8) -> u8 {
        match port >> 6 {
            0 if self.gear && port < 7 => match port {
                0 => ((self.ports[0].buttons & START == 0) as u8) << 7 | (!self.japan as u8) << 6 | (self.pal() as u8) << 5,
                6 => 0xFF,
                _ => self.link[port as usize - 1],
            },
            1 if self.model != Model::Sg1000 => if port & 1 == 0 { self.vdp.v() } else { self.vdp.h },
            2 => if port & 1 == 0 { self.vdp.ports.buffer } else { self.vdp.status() },
            3 => {
                if port == 0xF2 && self.sound.fitted {
                    // (Its top bits count lines, which is a way to make random numbers.)
                    return self.sound.heard;
                }
                if self.model != Model::Sg1000 && self.control & 4 != 0 || self.model == Model::GameGear && !matches!(port, 0xC0 | 0xC1 | 0xDC | 0xDD) {
                    return 0xFF;
                }
                self.pads(port & 1)
            }
            _ => 0xFF,
        }
    }
    /// How the program has a pad's last two lines, if it's driving them: TR and TH.
    fn driven(&self, port: usize) -> (Option<bool>, Option<bool>) {
        let l = self.lines >> (port * 2);
        let of = |i: u8| (l >> i & 1 == 0).then_some(self.lines >> (4 + port as u8 * 2 + i) & 1 != 0 && !self.japan);
        if self.model == Model::Sg1000 { (None, None) } else { (of(0), of(1)) }
    }
    fn pads(&self, which: u8) -> u8 {
        let one = |i: usize| {
            let (tr, th) = self.driven(i);
            let l = !self.ports[i].lines(self.now, th) & 0x3F;
            match tr { Some(high) => l & 0x1F | (high as u8) << 5, None => l }
        };
        let two = if self.gear { 0x3F } else { one(1) };
        if which == 0 {
            return one(0) | two << 6;
        }
        let th = |i: usize| self.driven(i).1.unwrap_or(!self.sees_light(i)) as u8;
        let reset = self.ports[0].buttons & RESET == 0 || !matches!(self.model, Model::Master1);
        two >> 2 | (reset as u8) << 4 | 0x20 | th(0) << 6 | th(1) << 7
    }

    /// Which line a Light Phaser last started to see, if the beam's been where it's looking in this picture, and how far across.
    fn light(&self, i: usize) -> Option<(u16, u64, bool)> {
        let p = &self.ports[i];
        let v = &self.vdp;
        const AROUND: i32 = 6;
        if p.kind != PHASER || p.x < 0 || p.y < 0 || self.model == Model::GameGear {
            return None;
        }
        // It sees a circle of the screen, from its left-hand edge; and goes on for a moment, as the screen does.
        for back in 0..=AROUND * 2 {
            let line = v.line as i32 - back;
            let dy = line - p.y as i32;
            if line < 0 || line >= v.height() as i32 || dy.abs() > AROUND {
                continue;
            }
            let across = ((AROUND * AROUND - dy * dy) as f64).sqrt() as i32;
            let from = v.line_start + crate::vdp::LEFT + ((p.x as i32 - across).max(0) as u64) * 2;
            let from = from.wrapping_sub(back as u64 * LINE);
            if self.now >= from && v.bright(line as usize, p.x as usize) {
                return Some((line as u16, from, self.now < from + across as u64 * 4 + 90));
            }
        }
        None
    }
    fn sees_light(&self, i: usize) -> bool {
        self.light(i).is_some_and(|l| l.2)
    }
    /// The picture's place is noted as a Light Phaser sees the beam go by.
    fn look_down_the_barrel(&mut self) {
        if self.ports.iter().all(|p| p.kind != PHASER) {
            return;
        }
        self.vdp.settle(self.now);
        if let Some(l) = (0..2).find_map(|i| self.light(i)) {
            self.vdp.h = crate::vdp::h_at((l.1 + LINE * 64 - self.vdp.line_start) % LINE);
        }
    }

    fn write_port(&mut self, port: u8, v: u8) {
        match port >> 6 {
            0 => {
                if self.gear && port < 7 {
                    match port {
                        6 => self.sound.write_stereo(self.now, v),
                        0 => {}
                        _ => self.link[port as usize - 1] = v,
                    }
                } else if self.model != Model::Sg1000 {
                    if port & 1 == 0 {
                        self.control = v;
                        self.remap();
                    } else {
                        let high = |l: u8, i: u8| l >> (1 + i * 2) & 1 != 0 || l >> (5 + i * 2) & 1 != 0;
                        let was = std::mem::replace(&mut self.lines, v);
                        if (0..2).any(|i| !high(was, i) && high(v, i)) {
                            self.vdp.latch(self.now);
                        }
                    }
                }
            }
            1 => self.sound.write_psg(self.now, v),
            2 => if port & 1 == 0 { self.vdp.write_data(self.now, v) } else { self.vdp.write_control(self.now, v) },
            _ => {
                if self.sound.fitted && (0xF0..=0xF2).contains(&port) {
                    self.sound.write_fm(self.now, port & 3, v);
                }
            }
        }
    }

    /// Buttons, or something else plugged in.
    pub fn plug(&mut self, i: usize, kind: u8, buttons: u16, x: i16, y: i16) {
        let p = &mut self.ports[i];
        if p.kind != kind {
            *p = Port::new(kind);
        }
        let pressed = buttons & !p.buttons;
        p.buttons = buttons;
        if matches!(kind, PHASER | PADDLE) {
            (p.x, p.y) = (x, y);
        }
        // Pause isn't a button the program can look at: it interrupts.
        self.nmi |= pressed & START != 0 && self.model != Model::GameGear;
    }

    // MARK: For debuggers

    /// The one address that everything repeated is known by.
    pub fn canonical(&self, a: u32) -> u32 {
        let p = place::physical(a);
        match p >> 20 {
            5 => RAM | p & self.ram_mask() as u32,
            0..=3 if self.cart.size < BANK => p % self.cart.size.next_power_of_two() as u32,
            _ => p,
        }
    }
    /// (There can be code anywhere there's memory.)
    pub fn is_memory(&self, a: u32) -> bool {
        let p = place::physical(a) as usize;
        let i = p & 0xF_FFFF;
        match p >> 20 {
            0..=3 => p < self.cart.rom.len(),
            4 => i < self.save.len(),
            5 => i < 0x2000,
            6 => self.bios.as_ref().is_some_and(|b| i < b.rom.len()),
            _ => false,
        }
    }
    pub fn is_rom(&self, a: u32) -> bool {
        self.is_memory(a) && !matches!(place::physical(a) >> 20, 4 | 5)
    }
    /// What's somewhere, in a word or two.
    pub fn what(&self, a: u32) -> &'static str {
        match place::physical(a) >> 20 { 0..=3 => "Cartridge", 4 => "Cartridge memory", 5 => "Memory", 6 => "BIOS", _ => "Nothing" }
    }

    /// What's at a place, without anything noticing.
    pub fn peek8(&self, a: u32) -> u8 {
        let p = place::physical(a);
        if p >= place::PORT { self.peek_port(p as u8) } else { self.load(p) }
    }
    /// Puts a byte in memory, or in the ROM for as long as it's in.
    pub fn poke8(&mut self, a: u32, v: u8) -> bool {
        if !self.is_memory(a) {
            return false;
        }
        let p = self.canonical(a) as usize;
        let i = p & 0xF_FFFF;
        match p >> 20 {
            4 => (self.save[i], self.save_used) = (v, true),
            5 => {
                self.ram[i] = v;
                if place::logical(a) >= 0xFFFC {
                    self.map_write(place::logical(a), v);
                }
            }
            6 => return false,
            _ => {
                let r = &mut Arc::make_mut(&mut self.cart);
                let step = r.size.next_power_of_two();
                if step < BANK { (p..BANK).step_by(step).for_each(|i| r.rom[i] = v) } else { r.rom[p] = v }
            }
        }
        true
    }

    /// Tells the debugger about an access to something it's watching. Writes come here before they happen.
    #[cold]
    fn watch(&mut self, a: u32, v: u8, write: bool) {
        let a = self.canonical(a);
        for n in 0..self.watches.len() {
            let w = &self.watches[n];
            if (if write { w.write } else { w.read }) && a.wrapping_sub(w.from) < w.length {
                let was = if a >= place::PORT { v } else { self.peek8(a) };
                self.seen.push(Seen { id: w.id, address: a, was, value: v, write });
            }
        }
    }

    // MARK: Saved games

    /// What there is to keep of the cartridge's memory: nothing if it's never been written to.
    pub fn saved(&self) -> Vec<u8> {
        if self.cart.eeprom {
            return if self.eeprom.changed { self.eeprom.words.iter().flat_map(|w| w.to_le_bytes()).collect() } else { vec![] };
        }
        if !self.save_used {
            return vec![];
        }
        // (Nearly all of them only had 8K, and a file of that size suits everything else that reads them.)
        let used = self.save.iter().rposition(|b| *b != 0).map_or(0, |i| i + 1);
        self.save[..used.next_multiple_of(0x2000).clamp(0x2000, self.save.len())].to_vec()
    }
    pub fn load_saved(&mut self, d: &[u8]) -> bool {
        if d.is_empty() || self.save.is_empty() && !self.cart.eeprom {
            return false;
        }
        if self.cart.eeprom {
            self.eeprom.words.iter_mut().zip(d.chunks_exact(2)).for_each(|(w, b)| *w = u16::from_le_bytes([b[0], b[1]]));
            self.eeprom.changed = true;
        } else {
            let n = d.len().min(self.save.len());
            self.save[..n].copy_from_slice(&d[..n]);
            self.save_used = true;
        }
        true
    }
}

impl z80::Bus for Board {
    #[inline(always)]
    fn fetch(&mut self, a: u16) -> u8 {
        self.pass(4);
        self.load_at(a)
    }
    #[inline(always)]
    fn read(&mut self, a: u16) -> u8 {
        self.pass(3);
        let v = self.load_at(a);
        if !self.watches.is_empty() {
            self.watch(self.physical(a), v, false);
        }
        v
    }
    #[inline(always)]
    fn write(&mut self, a: u16, v: u8) {
        self.pass(3);
        if !self.watches.is_empty() {
            self.watch(self.physical(a), v, true);
        }
        self.store(a, v);
    }
    fn input(&mut self, port: u16) -> u8 {
        self.pass(4);
        let v = self.read_port(port as u8);
        if !self.watches.is_empty() {
            self.watch(place::PORT | port as u32 & 0xFF, v, false);
        }
        v
    }
    fn output(&mut self, port: u16, v: u8) {
        self.pass(4);
        if !self.watches.is_empty() {
            self.watch(place::PORT | port as u32 & 0xFF, v, true);
        }
        self.write_port(port as u8, v);
    }
    fn acknowledge(&mut self) -> u8 {
        self.pass(7);
        0xFF
    }
    #[inline(always)]
    fn idle(&mut self, t: u32) {
        self.pass(t as u64);
    }
    #[inline(always)]
    fn interrupting(&self) -> bool {
        self.vdp.irq()
    }
    #[inline(always)]
    fn nmi(&mut self) -> bool {
        std::mem::take(&mut self.nmi)
    }
}

impl Sync for Board {
    fn sync(&mut self, s: &mut State) {
        s.bytes(&mut self.ram[..]);
        s.bytes(&mut self.save);
        self.save_used.sync(s);
        self.eeprom.sync(s);
        self.banks.sync(s);
        self.vdp.sync(s);
        self.sound.sync(s);
        self.ports.sync(s);
        self.now.sync(s);
        self.control.sync(s);
        self.lines.sync(s);
        self.link.sync(s);
        self.nmi.sync(s);
        if s.loading() {
            self.remap();
        }
    }
}
