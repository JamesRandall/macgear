//! The whole machine.

use crate::board::{Board, Make, Model};
use crate::cart::{Bios, Cart, Mapper, System};
use crate::pads::BUTTONS;
use crate::place;
use crate::state::{State, Sync};
use crate::z80::Z80;
use std::sync::Arc;

/// Why the machine stopped running.
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Stop {
    /// It ran as long as it was asked to.
    Done,
    /// A frame finished.
    Frame,
    /// The debugger stopped it.
    Debugger,
}

/// Where the console was sold, which programs can tell.
#[derive(Clone, Copy, PartialEq, Debug, Default)]
pub enum Region {
    /// Wherever suits the cartridge.
    #[default]
    Auto,
    America,
    Europe,
    Japan,
}
pub const REGIONS: [(&str, Region); 4] = [("auto", Region::Auto), ("america", Region::America), ("europe", Region::Europe), ("japan", Region::Japan)];
impl Region {
    pub fn name(self) -> &'static str {
        REGIONS.iter().find(|r| r.1 == self).unwrap().0
    }
}

pub const MODELS: [(&str, Option<Model>); 5] = [("auto", None), ("gamegear", Some(Model::GameGear)), ("mastersystem", Some(Model::Master2)), ("mastersystem1", Some(Model::Master1)), ("sg1000", Some(Model::Sg1000))];

/// How the console's set up.
#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Setup {
    pub region: Region,
    /// Which console, or whichever the cartridge is for.
    pub model: Option<Model>,
    /// A Master System has the FM sound unit.
    pub fm: bool,
    /// What's on the cartridge, if it's been said.
    pub mapper: Option<Mapper>,
}
impl Default for Setup {
    fn default() -> Setup {
        Setup { region: Region::Auto, model: None, fm: true, mapper: None }
    }
}

pub struct Console {
    pub cpu: Z80,
    pub board: Board,
    pub setup: Setup,
    /// Where it turned out to be from.
    pub region: Region,
}

const MAGIC: &[u8; 8] = b"MACGEAR\x01";
/// The magic, what it was running, and what sort of console it was.
const HEAD: usize = 8 + 4 + 4 + 1;

impl Console {
    pub fn new(cart: Arc<Cart>, bios: Option<Arc<Bios>>, setup: Setup) -> Console {
        let cart = match setup.mapper {
            Some(m) if m != cart.mapper => Arc::new(Cart { mapper: m, ..(*cart).clone() }),
            _ => cart,
        };
        let (board, region) = Self::board(&cart, &bios, setup);
        let mut c = Console { cpu: Z80::default(), board, setup, region };
        c.start();
        c
    }
    /// Which console it'll be: the one that was asked for, or the one the cartridge is for.
    pub fn model(cart: &Cart, s: Setup) -> Model {
        s.model.unwrap_or(match cart.system { System::Sg1000 => Model::Sg1000, System::MasterSystem => Model::Master2, _ => Model::GameGear })
    }
    fn board(cart: &Arc<Cart>, bios: &Option<Arc<Bios>>, s: Setup) -> (Board, Region) {
        let model = Self::model(cart, s);
        let region = match s.region {
            Region::Auto if cart.pal => Region::Europe,
            Region::Auto if matches!(cart.region, Some(3 | 5)) || cart.paddle || model == Model::Sg1000 => Region::Japan,
            Region::Auto => Region::America,
            r => r,
        };
        let master = matches!(model, Model::Master1 | Model::Master2);
        let make = Make {
            model,
            // (On a Game Gear, a cartridge with a Master System game on turns it into one.)
            gear: model == Model::GameGear && !matches!(cart.system, System::Both | System::MasterSystem),
            japan: region == Region::Japan,
            pal: region == Region::Europe && model != Model::GameGear,
            fm: s.fm && master && !cart.no_fm,
        };
        let bios = bios.clone().filter(|_| model != Model::Sg1000);
        let mut b = Board::new(cart.clone(), bios, make);
        if cart.paddle && !b.gear {
            b.ports[0] = crate::pads::Port::new(crate::pads::PADDLE);
        }
        (b, region)
    }
    /// Sets the processor going, as a BIOS would have left it if there isn't one.
    fn start(&mut self) {
        self.cpu.reset();
        if self.board.bios.is_none() {
            self.cpu.sp = if self.board.model == Model::Sg1000 { 0xFFFF } else { 0xDFF0 };
            self.cpu.im = if self.board.model == Model::Sg1000 { 0 } else { 1 };
        }
    }

    /// Off and on again. Saved games stay, and so do the controllers.
    pub fn power_cycle(&mut self) {
        let (mut b, region) = Self::board(&self.board.cart, &self.board.bios, self.setup);
        let old = &mut self.board;
        b.save = std::mem::take(&mut old.save);
        b.save_used = old.save_used;
        (b.eeprom.words, b.eeprom.changed) = (old.eeprom.words, old.eeprom.changed);
        b.ports = old.ports.clone();
        b.sound.muted = old.sound.muted;
        b.vdp.hidden = old.vdp.hidden;
        b.vdp.log_changes = old.vdp.log_changes;
        self.board = b;
        self.region = region;
        self.start();
    }

    /// What its reset button does on the first Master System, for those that take notice of it; but this always starts the program again. Memory keeps what it had.
    pub fn reset(&mut self) {
        let ram = self.board.ram.clone();
        self.power_cycle();
        self.board.ram = ram;
        if self.board.model != Model::Sg1000 {
            self.board.ram[0] = self.board.control;
        }
    }

    pub fn hz(&self) -> u64 {
        self.board.hz()
    }
    pub fn seconds(&self) -> f64 {
        self.board.now as f64 / self.hz() as f64
    }
    /// It's stopped for good, or gone where there's no program to run.
    pub fn crashed(&self) -> bool {
        self.cpu.halted && !self.cpu.iff1 || !self.board.is_memory(self.pc())
    }

    // MARK: Running

    /// One instruction, or an interrupt.
    #[inline(always)]
    pub fn step(&mut self) {
        self.cpu.step(&mut self.board);
    }

    /// Runs until `target`, in clocks since it was switched on, or until a frame finishes.
    pub fn run(&mut self, target: u64) -> Stop {
        while self.board.now < target {
            self.step();
            if self.board.vdp.frame_ready {
                self.board.vdp.frame_ready = false;
                return Stop::Frame;
            }
        }
        Stop::Done
    }

    /// Brings everything up to now, so the sound's all there to be taken.
    pub fn settle(&mut self) {
        self.board.settle();
    }
    /// Makes the picture be as it is this moment, for when it's stopped partway down one.
    pub fn compose(&mut self) {
        self.board.settle();
        self.board.vdp.compose();
    }
    pub fn take_audio(&mut self, into: &mut Vec<i16>) {
        into.append(&mut self.board.sound.output);
    }

    // MARK: Addresses

    /// Where an address is, whichever way it's been written: see `place`.
    pub fn physical(&self, a: u32) -> u32 {
        if a & place::PLACE == 0 && a < 0x1_0000 { self.board.physical(a as u16) } else { place::physical(a) }
    }
    /// Something the processor sees at an address now, by where it really is.
    pub fn place(&self, a: u16) -> u32 {
        place::at(self.board.physical(a), a)
    }
    /// Somewhere in memory, as the processor would find it: where it is now, or else where it'd be likely to go.
    pub fn locate(&self, p: u32) -> u32 {
        let p = place::physical(p);
        let a = (0..8u32).map(|i| (i << 13 | p & 0x1FFF) as u16).find(|a| self.board.physical(*a) == p);
        place::at(p, a.unwrap_or(match p >> 20 {
            0..=3 if p < 0xC000 => p as u16,
            5 => 0xC000 | p as u16 & 0x1FFF,
            6 => p as u16 & 0x3FFF,
            _ => 0x8000 | p as u16 & 0x3FFF,
        }))
    }
    pub fn pc(&self) -> u32 {
        self.place(self.cpu.pc)
    }

    // MARK: Save states

    fn sync(&mut self, s: &mut State) {
        self.cpu.sync(s);
        self.board.sync(s);
    }
    fn bios(&self) -> u32 {
        self.board.bios.as_ref().map_or(0, |b| b.crc)
    }

    /// Everything but what's on the cartridge.
    pub fn save_state(&mut self) -> Vec<u8> {
        let mut s = State::saver();
        s.bytes(&mut MAGIC.clone());
        let mut ids = [self.board.cart.crc, self.bios()];
        ids.sync(&mut s);
        self.shape().sync(&mut s);
        self.sync(&mut s);
        s.finish()
    }
    /// What sort of console it is, which a state only fits if it was the same.
    fn shape(&self) -> u8 {
        let b = &self.board;
        b.model as u8 | (b.gear as u8) << 2 | (b.pal() as u8) << 3 | (b.sound.fitted as u8) << 4
    }

    /// Goes back to a saved state. If it can't, the machine's as it was.
    pub fn load_state(&mut self, data: &[u8]) -> Result<(), String> {
        let mut magic = [0u8; 8];
        let mut ids = [0u32; 2];
        let mut shape = 0u8;
        let mut s = State::loader(data);
        s.bytes(&mut magic);
        ids.sync(&mut s);
        shape.sync(&mut s);
        if &magic != MAGIC {
            return Err(if magic[..7] == MAGIC[..7] { "This state is from a different version of MacGear.".into() } else { "This isn’t a MacGear state.".into() });
        }
        if ids[0] != self.board.cart.crc {
            return Err("This state was saved with a different game.".into());
        }
        if ids[1] != self.bios() {
            return Err("This state was saved with a different BIOS.".into());
        }
        if shape != self.shape() {
            return Err("This state was saved with a different console: check which one’s chosen, where it’s from, and whether it has FM sound.".into());
        }
        let before = self.save_state();
        self.sync(&mut s);
        if !s.complete() {
            let mut b = State::loader(&before[HEAD..]);
            self.sync(&mut b);
            return Err("This state is damaged.".into());
        }
        Ok(())
    }
}

/// Buttons' names as bits.
pub fn buttons(names: &[&str]) -> Result<u16, String> {
    names.iter().try_fold(0, |v, n| {
        // (On a Master System it's called something else, but it's the same one.)
        let n = if n.eq_ignore_ascii_case("pause") { "start" } else { n };
        BUTTONS.iter().position(|b| b.eq_ignore_ascii_case(n)).map(|i| v | 1 << i).ok_or(format!("“{n}” isn’t a button. They’re: {}.", BUTTONS.join(", ")))
    })
}
