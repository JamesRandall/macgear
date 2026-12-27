//! The video chip: Sega's, in the three forms it came in, and the TMS9918A
//! it grew out of. This has the beam, the interrupts and the ports, and what
//! Sega added; what was there already is in `tms9918`.
//!
//! Nothing's drawn until something's about to change what would be: then
//! everything up to where the beam has got is. So a program that changes a
//! colour or turns the picture off partway along a line gets what it should.

use crate::state::{State, Sync};
use crate::tms9918::{self as tms, Mode, Ports, Vram, COLLISION, TOO_MANY, VBLANK};

/// Clocks in a line: there are two to a dot, three to one of the processor's.
pub const LINE: u64 = 684;
pub const WIDTH: usize = 256;
/// The tallest the picture gets.
pub const ROWS: usize = 240;

/// When things happen along a line, in clocks from its start; the first five are in the border before the picture.
/// (In order: the scroll's taken, the frame's interrupt goes, the line's counted, the flags show, and the line's interrupt goes.
/// They're as FluBBa's test for them has them.)
const MOMENTS: [u64; 5] = [42, 44, 45, 46, 48];
/// How far apart the processor’s clock and the line’s are, going by which numbers it can see the H counter at.
const PHASE: u64 = 2;
/// And where the picture starts.
pub const LEFT: u64 = 114;

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Kind {
    Tms9918a,
    /// The first Master System's.
    Sega5124,
    /// The second's, which has taller pictures, and all its sprites can be doubled.
    Sega5246,
    /// The Game Gear's: like the second, with more colours and a window on it.
    GameGear,
}
impl Kind {
    pub fn name(self) -> &'static str {
        match self {
            Kind::Tms9918a => "TMS9918A",
            Kind::Sega5124 => "315-5124",
            Kind::Sega5246 => "315-5246",
            Kind::GameGear => "315-5378",
        }
    }
}

/// What a Sega chip has for the old modes' colours: 2 bits of each.
const OLD: [u8; 16] = [0x00, 0x00, 0x08, 0x0C, 0x10, 0x30, 0x01, 0x3C, 0x02, 0x03, 0x05, 0x0F, 0x04, 0x33, 0x15, 0x3F];

pub fn rgb6(c: u8) -> u32 {
    let level = |v: u8| (v as u32 & 3) * 85;
    0xFF00_0000 | level(c >> 4) << 16 | level(c >> 2) << 8 | level(c)
}
pub fn rgb12(c: u16) -> u32 {
    let level = |v: u16| (v as u32 & 15) * 17;
    0xFF00_0000 | level(c >> 8) << 16 | level(c >> 4) << 8 | level(c)
}

#[derive(Clone, Default)]
pub struct Frame {
    pub width: usize,
    pub height: usize,
    /// RGBA, red first in memory.
    pub pixels: Vec<u32>,
}

/// A write to the chip, for the picture log: registers from `MEMORY` are video memory and the colours.
#[derive(Clone, Copy)]
pub struct Change {
    pub line: u16,
    pub dot: u16,
    pub register: u16,
    pub address: u16,
    pub value: u16,
}
pub const MEMORY: u16 = 0x20;
pub const COLOUR: u16 = 0x21;
/// The most there's room for in a frame's log.
const MOST: usize = 40_000;

#[derive(Clone)]
pub struct Vdp {
    pub kind: Kind,
    pub pal: bool,
    /// Only the middle of the picture's seen, as it is on a Game Gear.
    pub window: bool,
    pub vram: Box<Vram>,
    /// Colours: a byte for each of 32, or on a Game Gear two.
    pub cram: [u8; 64],
    /// The first of a Game Gear colour's two bytes, which waits for the second.
    half: u8,
    pub regs: [u8; 16],
    pub ports: Ports,
    pub flags: u8,
    /// Whether the frame's interrupt and the line's are waiting to be heard.
    frame_irq: bool,
    line_irq: bool,
    pub counter: u8,
    pub scroll_x: u8,
    pub scroll_y: u8,
    /// The H counter's as it was when a light gun last saw something.
    pub h: u8,

    pub line: u16,
    pub line_start: u64,
    /// The line it says it's on, which changes just before the line does.
    counted: u16,
    now: u64,
    /// When something next happens that a program could notice.
    pub event: u64,
    moment: u8,
    /// How far along the line's been drawn.
    drawn: u16,
    /// The picture's been on for all of this line so far.
    lit: bool,
    /// The sprites' dots on this line, and where two of them are in the same place.
    row: [u8; WIDTH],
    bumps: [u64; 4],
    any: bool,

    colours: [u32; 32],
    rows: Vec<u32>,
    pub frame: Frame,
    pub frame_number: u64,
    pub frame_ready: bool,

    // Not the machine's.
    /// Bit 0 the background, bit 1 the sprites.
    pub hidden: u8,
    pub log_changes: bool,
    changes: Vec<Change>,
    pub last_changes: Vec<Change>,
}

/// What the H counter says, so many clocks into a line.
pub fn h_at(clocks: u64) -> u8 {
    ((clocks as i64 - 92) >> 2) as u8
}

/// What a line of a background's made of, in Sega's mode.
#[derive(Clone, Copy)]
pub struct Tile {
    pub number: u16,
    pub flip_x: bool,
    pub flip_y: bool,
    pub palette: u8,
    pub front: bool,
}
impl Tile {
    pub fn of(e: u16) -> Tile {
        Tile { number: e & 0x1FF, flip_x: e & 0x200 != 0, flip_y: e & 0x400 != 0, palette: (e >> 11 & 1) as u8, front: e & 0x1000 != 0 }
    }
}

/// One dot of eight from a character's four bytes, counted from the left.
#[inline]
pub fn planes(b: &[u8], x: usize) -> u8 {
    let s = 7 - x;
    b[0] >> s & 1 | (b[1] >> s & 1) << 1 | (b[2] >> s & 1) << 2 | (b[3] >> s & 1) << 3
}

impl Vdp {
    pub fn new(kind: Kind, pal: bool, window: bool) -> Vdp {
        let mut v = Vdp {
            kind, pal, window, vram: vec![0; tms::SIZE].into_boxed_slice().try_into().unwrap(), cram: [0; 64], half: 0, regs: [0; 16], ports: Ports::default(), flags: 0, frame_irq: false, line_irq: false, counter: 0, scroll_x: 0, scroll_y: 0, h: 0,
            line: 0, line_start: PHASE, counted: 0, now: 0, event: PHASE + MOMENTS[0], moment: 0, drawn: 0, lit: false, row: [0; WIDTH], bumps: [0; 4], any: false,
            colours: [0; 32], rows: vec![0xFF00_0000; WIDTH * ROWS], frame: Frame::default(), frame_number: 0, frame_ready: false, hidden: 0, log_changes: false, changes: vec![], last_changes: vec![],
        };
        v.colour_all();
        v.show();
        v
    }

    // MARK: What it's set to

    /// It's in Sega's own mode.
    pub fn mode4(&self) -> bool {
        self.kind != Kind::Tms9918a && self.regs[0] & 4 != 0
    }
    pub fn mode_name(&self) -> &'static str {
        if self.mode4() { "Mode 4" } else { Mode::of(&self.regs).name() }
    }
    /// How many lines the picture is.
    pub fn height(&self) -> u16 {
        if self.mode4() && self.kind != Kind::Sega5124 && self.regs[0] & 2 != 0 {
            match self.regs[1] & 0x18 { 0x10 => 224, 0x08 => 240, _ => 192 }
        } else {
            192
        }
    }
    pub fn lines(&self) -> u16 {
        if self.pal { 313 } else { 262 }
    }
    pub fn on(&self) -> bool {
        self.regs[1] & 0x40 != 0
    }
    pub fn vblank(&self) -> bool {
        self.line >= self.height()
    }
    /// Where the table of characters is, in Sega's mode.
    pub fn names(&self) -> usize {
        if self.height() == 192 { (self.regs[2] as usize & 14) << 10 } else { (self.regs[2] as usize & 12) << 10 | 0x700 }
    }
    pub fn name_rows(&self) -> usize {
        if self.height() == 192 { 28 } else { 32 }
    }
    pub fn attributes(&self) -> usize {
        (self.regs[5] as usize & 0x7E) << 7
    }
    pub fn tile(&self, row: usize, column: usize) -> Tile {
        let mut at = self.names() + row * 64 + column * 2;
        if self.kind == Kind::Sega5124 && self.regs[2] & 1 == 0 {
            // (The first of them ANDs that bit with an address line.)
            at &= !0x400;
        }
        Tile::of(self.vram[at] as u16 | (self.vram[at + 1] as u16) << 8)
    }
    pub fn backdrop(&self) -> usize {
        if self.mode4() { 16 | self.regs[7] as usize & 15 } else { self.regs[7] as usize & 15 }
    }

    // MARK: Time

    pub fn irq(&self) -> bool {
        self.frame_irq && self.regs[1] & 0x20 != 0 || self.line_irq && self.regs[0] & 0x10 != 0
    }
    pub fn waiting(&self) -> (bool, bool) {
        (self.frame_irq, self.line_irq)
    }

    /// Goes past whatever's happened by a moment.
    pub fn run(&mut self, now: u64) {
        self.now = now;
        while self.event <= now {
            match self.moment {
                0 => {
                    self.scroll_x = self.regs[8];
                    if self.line == 0 {
                        self.scroll_y = self.regs[9];
                    }
                }
                1 => self.frame_irq |= self.line == self.height() + 1,
                2 => self.counted = self.line,
                3 => {
                    if self.line == self.height() + 1 {
                        self.flags |= VBLANK;
                    }
                    self.find_sprites();
                    self.lit = self.on();
                }
                4 => {
                    // (The first after the picture counts as well.)
                    if self.line > self.height() {
                        self.counter = self.regs[10];
                    } else if self.counter == 0 {
                        self.counter = self.regs[10];
                        self.line_irq = true;
                    } else {
                        self.counter -= 1;
                    }
                }
                _ => {
                    self.draw(WIDTH);
                    self.end_line();
                }
            }
            self.moment = if self.moment == 5 { 0 } else { self.moment + 1 };
            self.event = self.line_start + MOMENTS.get(self.moment as usize).copied().unwrap_or(LINE);
        }
    }
    /// Draws as far as the beam's got as well, before something changes or someone looks.
    pub fn settle(&mut self, now: u64) {
        self.run(now);
        if self.moment == 5 {
            self.draw((now.saturating_sub(self.line_start + LEFT) / 2).min(WIDTH as u64) as usize);
        }
    }

    fn end_line(&mut self) {
        self.line_start += LINE;
        self.line += 1;
        self.drawn = 0;
        if self.line == self.height() {
            self.frame_number += 1;
            self.frame_ready = true;
            self.show();
            self.last_changes = std::mem::take(&mut self.changes);
        } else if self.line >= self.lines() {
            self.line = 0;
        }
    }

    // MARK: Counters

    /// What the V counter says: it goes back a bit partway, to fit a frame in a byte.
    pub fn v(&self) -> u8 {
        let l = self.counted;
        let (last, back) = match (self.pal, self.height()) {
            (false, 192) => (0xDA, 6),
            (false, 224) => (0xEA, 6),
            (false, _) => (0x1FF, 0),
            (true, 192) => (0xF2, 57),
            (true, 224) => (0x102, 57),
            (true, _) => (0x10A, 57),
        };
        (if l > last { l - back } else { l }) as u8
    }
    /// Which line has a V counter like this: the first, if two do.
    pub fn line_of(&self, v: u16) -> u16 {
        v % self.lines()
    }
    /// The H counter as it is, which is something only a light gun can stop to look at.
    pub fn latch(&mut self, now: u64) {
        self.run(now);
        self.h = h_at(now.saturating_sub(self.line_start));
    }
    /// Whether a dot that's been drawn is light enough for a light gun to see.
    pub fn bright(&self, line: usize, x: usize) -> bool {
        self.rows.get(line * WIDTH + x.min(WIDTH - 1)).is_some_and(|c| (c & 0xFF) * 3 + (c >> 8 & 0xFF) * 6 + (c >> 16 & 0xFF) > 700)
    }

    // MARK: Sprites

    /// Finds the sprites on the line that's about to be drawn, and puts their dots in a row.
    fn find_sprites(&mut self) {
        if std::mem::take(&mut self.any) {
            self.row.fill(0);
        }
        self.bumps = [0; 4];
        if self.mode4() {
            self.find_sega();
        } else if self.line < 192 && self.on() && self.regs[1] & 0x10 == 0 {
            self.find_old();
        }
    }
    fn find_old(&mut self) {
        let mut found = [tms::Sprite::default(); tms::MOST];
        let (n, s) = tms::look(&self.vram, &self.regs, self.line as usize, &mut found);
        // (Once it's said which one was too many, it goes on saying so.)
        if self.flags & TOO_MANY == 0 {
            self.flags = self.flags & 0xE0 | s;
        }
        let twice = self.regs[1] & 1 != 0;
        for x in 0..if n == 0 { 0 } else { WIDTH } {
            let (c, bump) = tms::dot(&found[..n], twice, x as i16);
            self.row[x] = c;
            self.bumps[x >> 6] |= (bump as u64) << (x & 63);
        }
        self.any = n > 0;
    }
    fn find_sega(&mut self) {
        let first = self.kind == Kind::Sega5124;
        let line = if self.line == self.lines() { 0 } else { self.line };
        let (tall, twice) = (self.regs[1] >> 1 & 1, self.regs[1] & 1);
        let height = 8u8 << tall << twice;
        let table = self.attributes();
        let (mask, name_mask) = if first { (if self.regs[5] & 1 != 0 { 0xFF } else { 0x7F }, (self.regs[6] & 3) << 6 | 0x3F) } else { (0xFF, 0xFF) };
        let ends = self.height() == 192;
        let mut n = 0;
        for i in 0..64 {
            let y = self.vram[table + i];
            if y == 0xD0 && ends {
                break;
            }
            let dy = (line as u8).wrapping_sub(y).wrapping_sub(1);
            if dy >= height {
                continue;
            }
            if n == 8 {
                if self.line < self.height() {
                    self.flags |= TOO_MANY;
                }
                break;
            }
            // The first of them only had room to double four of them across.
            let twice_x = twice != 0 && !(first && n >= 4);
            n += 1;
            let at = 0x80 + i * 2;
            let (x, name) = (self.vram[table + (at & mask)] as i16, self.vram[table + ((at + 1) & mask)] & name_mask & if tall != 0 { 0xFE } else { 0xFF });
            let x = x - (self.regs[0] & 8) as i16;
            let from = (self.regs[6] as usize & 4) << 11 | (name as usize) << 5 | ((dy >> twice) as usize) << 2;
            let p: [u8; 4] = self.vram[from & 0x3FFC..][..4].try_into().unwrap();
            if p == [0; 4] {
                continue;
            }
            for dx in 0..8usize << twice_x as u8 {
                let c = planes(&p, dx >> twice_x as u8);
                let x = x + dx as i16;
                if c == 0 || !(0..WIDTH as i16).contains(&x) {
                    continue;
                }
                let x = x as usize;
                if self.row[x] != 0 {
                    self.bumps[x >> 6] |= 1 << (x & 63);
                } else {
                    self.row[x] = c;
                }
            }
            self.any = true;
        }
    }
    /// How much border's drawn below the picture and above it: sprites can meet there, though nobody sees.
    fn in_border(&self) -> bool {
        let (below, above) = match (self.pal, self.height()) { (false, 192) => (24, 27), (false, 224) => (8, 11), (false, _) => (0, 0), (true, 192) => (48, 54), (true, 224) => (32, 38), (true, _) => (24, 30) };
        self.line < self.height() + below || self.line >= self.lines() - above
    }

    // MARK: Drawing

    /// Draws the line up to a dot.
    fn draw(&mut self, to: usize) {
        let from = self.drawn as usize;
        if to <= from {
            return;
        }
        self.drawn = to as u16;
        let shown = self.line < self.height();
        let on = self.lit && self.on();
        if on && self.any && (shown || self.mode4() && self.in_border()) && self.flags & COLLISION == 0 {
            let hit = (from..to).any(|x| self.bumps[x >> 6] >> (x & 63) & 1 != 0);
            self.flags |= (hit as u8) * COLLISION;
        }
        if !shown {
            return;
        }
        let mut out = std::mem::take(&mut self.rows);
        let row = &mut out[self.line as usize * WIDTH..][..WIDTH];
        let back = self.colours[self.backdrop()];
        if !on {
            row[from..to].fill(back);
        } else if self.mode4() {
            self.draw_sega(&mut row[..to], from, back);
        } else {
            let sprites = self.hidden & 2 == 0;
            let mut x = from;
            while x < to {
                let c = if self.hidden & 1 == 0 { tms::cell(&self.vram, &self.regs, self.line as usize, x >> 3) } else { [0; 8] };
                let end = ((x | 7) + 1).min(to);
                for x in x..end {
                    let i = if sprites && self.row[x] != 0 { self.row[x] } else { c[x & 7] };
                    row[x] = if i == 0 { back } else { self.old(i) };
                }
                x = end;
            }
        }
        self.rows = out;
    }
    fn old(&self, i: u8) -> u32 {
        if self.kind == Kind::Tms9918a { tms::COLOURS[i as usize & 15] } else { rgb6(OLD[i as usize & 15]) }
    }

    fn draw_sega(&self, row: &mut [u32], from: usize, back: u32) {
        let line = self.line as usize;
        // The top two rows can be kept from going sideways, and the right-hand eight columns from going up and down.
        let scroll = if self.regs[0] & 0x40 != 0 && line < 16 { 0 } else { self.scroll_x as usize };
        let (fine, start) = (scroll & 7, 32 - (scroll >> 3));
        let sprites = self.any && self.hidden & 2 == 0;
        let blank = if self.regs[0] & 0x20 != 0 { 8 } else { 0 };
        let around = self.name_rows() * 8;
        let to = row.len();
        let mut x = from;
        while x < to {
            // (There's nothing where the first character's been pushed along from.)
            let column = if x < fine { usize::MAX } else { (x - fine) >> 3 };
            let end = if x < fine { fine } else { fine + (column + 1) * 8 }.min(to);
            let (mut tile, mut p) = (Tile::of(0), [0; 4]);
            if column < 32 && self.hidden & 1 == 0 {
                let y = (line + if self.regs[0] & 0x80 != 0 && column >= 24 { 0 } else { self.scroll_y as usize }) % around;
                tile = self.tile(y >> 3, (start + column) & 31);
                let dy = if tile.flip_y { !y & 7 } else { y & 7 };
                p = self.vram[(tile.number as usize) << 5 | dy << 2..][..4].try_into().unwrap();
            }
            for x in x..end {
                let mut c = 0;
                if column < 32 && p != [0; 4] {
                    let dx = (x - fine) & 7;
                    c = planes(&p, if tile.flip_x { 7 - dx } else { dx });
                }
                let s = if sprites { self.row[x] } else { 0 };
                row[x] = if x < blank {
                    back
                } else if s != 0 && !(tile.front && c != 0) {
                    self.colours[16 | s as usize]
                } else if column < 32 {
                    self.colours[(tile.palette << 4 | c) as usize]
                } else {
                    back
                };
            }
            x = end;
        }
    }

    fn colour_all(&mut self) {
        (0..32).for_each(|i| self.colour(i));
    }
    /// Works out what a colour looks like.
    fn colour(&mut self, i: usize) {
        self.colours[i] = match self.kind {
            Kind::Tms9918a => tms::COLOURS[i & 15],
            _ if !self.mode4() => rgb6(OLD[i & 15]),
            Kind::GameGear if self.window => rgb12(self.cram[i * 2] as u16 | (self.cram[i * 2 + 1] as u16) << 8),
            _ => rgb6(self.cram[i]),
        };
    }
    pub fn seen(&self, i: usize) -> u32 {
        self.colours[i & 31]
    }

    /// Which part of the picture's seen: how far in it starts, and its size.
    pub fn part(&self) -> (usize, usize, usize, usize) {
        let h = self.height() as usize;
        if self.window { (48, (h - 144) / 2, 160, 144) } else { (0, 0, WIDTH, h) }
    }
    /// Makes the picture of whatever's been drawn.
    fn show(&mut self) {
        let (x, y, w, h) = self.part();
        let f = &mut self.frame;
        (f.width, f.height) = (w, h);
        f.pixels.clear();
        for r in y..y + h {
            f.pixels.extend_from_slice(&self.rows[r * WIDTH + x..][..w]);
        }
    }
    /// The picture as it is this moment, with what's left of the last one under it.
    pub fn compose(&mut self) {
        self.settle(self.now);
        self.show();
    }
    pub fn dot(&self, now: u64) -> u16 {
        (now.saturating_sub(self.line_start).min(LINE - 1) / 2) as u16
    }
    /// Where on the last picture a dot of a line was: outside it, for ones that aren't seen.
    pub fn on_picture(&self, line: u16, dot: u16) -> (i32, i32) {
        let (x, y, ..) = self.part();
        (dot as i32 - LEFT as i32 / 2 - x as i32, line as i32 - y as i32)
    }
    fn log(&mut self, register: u16, address: u16, value: u16) {
        if self.log_changes && self.changes.len() < MOST {
            self.changes.push(Change { line: self.line, dot: self.dot(self.now), register, address, value });
        }
    }

    // MARK: The processor's side

    pub fn read_data(&mut self, now: u64) -> u8 {
        self.run(now);
        self.ports.read(&self.vram)
    }
    pub fn write_data(&mut self, now: u64, v: u8) {
        self.settle(now);
        self.ports.half = false;
        self.ports.buffer = v;
        let a = self.ports.address;
        if self.ports.code == 3 && self.kind != Kind::Tms9918a {
            self.write_colour(a as usize, v);
            self.log(COLOUR, if self.window { a & 63 } else { a & 31 }, v as u16);
        } else {
            self.vram[a as usize] = v;
            self.log(MEMORY, a, v as u16);
        }
        self.ports.step();
    }
    fn write_colour(&mut self, a: usize, v: u8) {
        if !self.window {
            self.cram[a & 31] = v & 0x3F;
            self.colour(a & 31);
        } else if a & 1 == 0 {
            self.half = v;
        } else {
            let i = a >> 1 & 31;
            (self.cram[i * 2], self.cram[i * 2 + 1]) = (self.half, v & 15);
            self.colour(i);
        }
    }
    pub fn write_control(&mut self, now: u64, v: u8) {
        self.settle(now);
        if let Some((r, v)) = self.ports.control(&self.vram, v) {
            self.set(r, v);
        }
    }
    /// Sets a register.
    pub fn set(&mut self, r: u8, v: u8) {
        let r = if self.kind == Kind::Tms9918a { r & 7 } else { r } as usize;
        self.log(r as u16, 0, v as u16);
        let was = self.mode4();
        self.regs[r] = v;
        // (Turned off and on again partway along a line, there's nothing more on it.)
        self.lit &= self.on();
        if self.mode4() != was {
            self.colour_all();
        }
    }
    pub fn status(&self) -> u8 {
        if self.mode4() { self.flags | 0x1F } else { self.flags }
    }
    pub fn read_status(&mut self, now: u64) -> u8 {
        self.settle(now);
        let v = self.status();
        self.ports.half = false;
        self.flags &= 0x1F;
        (self.frame_irq, self.line_irq) = (false, false);
        v
    }
    /// Changes a byte of the colours, for a debugger.
    pub fn poke_colour(&mut self, a: usize, v: u8) {
        self.cram[a & 63] = v;
        self.colour(if self.window { a >> 1 } else { a } & 31);
    }
    pub fn colour_bytes(&self) -> usize {
        match self.kind { Kind::Tms9918a => 0, _ if self.window => 64, _ => 32 }
    }
}

impl Sync for Vdp {
    fn sync(&mut self, s: &mut State) {
        s.bytes(&mut self.vram[..]);
        self.cram.sync(s);
        self.half.sync(s);
        self.regs.sync(s);
        self.ports.sync(s);
        self.flags.sync(s);
        self.frame_irq.sync(s);
        self.line_irq.sync(s);
        self.counter.sync(s);
        self.scroll_x.sync(s);
        self.scroll_y.sync(s);
        self.h.sync(s);
        self.line.sync(s);
        self.line_start.sync(s);
        self.counted.sync(s);
        self.now.sync(s);
        self.event.sync(s);
        self.moment.sync(s);
        self.drawn.sync(s);
        self.lit.sync(s);
        self.row.sync(s);
        self.bumps.sync(s);
        self.any.sync(s);
        self.frame_number.sync(s);
        self.frame_ready.sync(s);
        if s.loading() {
            if self.line >= 313 || self.moment > 5 || self.drawn > 256 || self.ports.address > 0x3FFF || self.row.iter().any(|c| *c > 15) {
                s.fail();
                (self.line, self.moment, self.drawn, self.ports.address) = (0, 0, 0, 0);
                self.row = [0; WIDTH];
            }
            self.colour_all();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn vdp(kind: Kind, pal: bool) -> Vdp {
        let mut v = Vdp::new(kind, pal, kind == Kind::GameGear);
        for (r, x) in [0x04, 0x40, 0xFF, 0xFF, 0xFF, 0xFF, 0xFB, 0, 0, 0, 0xFF].into_iter().enumerate() {
            v.set(r as u8, x);
        }
        v
    }
    fn write(v: &mut Vdp, a: u16, d: &[u8]) {
        let now = v.now;
        v.write_control(now, a as u8);
        v.write_control(now, (a >> 8) as u8);
        d.iter().for_each(|b| v.write_data(now, *b));
    }
    fn at(v: &Vdp, x: usize, y: usize) -> u32 {
        v.frame.pixels[y * v.frame.width + x]
    }

    #[test]
    fn counts_lines() {
        for (pal, second, last, back) in [(false, 0, 0xDA, 0xD5), (true, 0, 0xF2, 0xBA), (false, 0x10, 0xEA, 0xE5), (true, 0x10, 0x02, 0xCA), (true, 0x08, 0x0A, 0xD2)] {
            let mut v = vdp(Kind::Sega5246, pal);
            v.set(0, 6);
            v.set(1, 0x40 | second);
            let n = v.lines() as u64;
            let l: Vec<u8> = (0..n).map(|i| { v.run(i * LINE + 100); v.v() }).collect();
            assert_eq!(l.last(), Some(&0xFF));
            assert!(l.windows(2).any(|w| w == [last, back]), "{pal} {second:X}");
            assert_eq!(l.windows(2).filter(|w| w[1] != w[0].wrapping_add(1)).count(), 1);
        }
    }

    #[test]
    fn interrupts() {
        let mut v = vdp(Kind::Sega5246, false);
        v.set(0, 0x14);
        v.set(1, 0x60);
        v.set(10, 9);
        v.counter = 9;
        // Every ten lines, and then the end of the picture.
        let mut lines = vec![];
        for t in (0..262 * LINE).step_by(4) {
            v.run(t);
            if v.irq() {
                v.read_status(t);
                lines.push(v.line);
            }
        }
assert_eq!(lines, (1..20).map(|i| i * 10 - 1).chain([193]).collect::<Vec<_>>());
    }

    #[test]
    fn draws_a_character() {
        for kind in [Kind::Sega5246, Kind::GameGear] {
            let mut v = vdp(kind, false);
            // A solid character in colour 1, eight across and four down; the third row down's flipped over.
            write(&mut v, 0x4000 | 32, &[0xF0, 0, 0, 0].repeat(8));
            write(&mut v, 0x7800 + 64 * 4 + 16, &[1, 0, 1, 2]);
            if kind == Kind::GameGear { write(&mut v, 0xC002, &[0x0F, 0]) } else { write(&mut v, 0xC001, &[3]) }
            v.run(262 * LINE);
            let (x, y) = if kind == Kind::GameGear { (48, 24) } else { (0, 0) };
            let red = 0xFF00_00FF;
            assert_eq!((at(&v, 64 - x, 32 - y), at(&v, 67 - x, 32 - y), at(&v, 68 - x, 32 - y), at(&v, 76 - x, 39 - y)), (red, red, 0xFF00_0000, red));
            assert_eq!((v.frame.width, v.frame.height), if x > 0 { (160, 144) } else { (256, 192) });
        }
    }

    #[test]
    fn sprites_meet() {
        let mut v = vdp(Kind::Sega5246, false);
        write(&mut v, 0x4000 | 32, &[0xFF; 32]);
        write(&mut v, 0x7F00, &[49, 50, 0xD0]);
        write(&mut v, 0x7F80, &[100, 1, 104, 1]);
        write(&mut v, 0xC01F, &[0x3F]);
        v.set(6, 0xFB);
        v.run(51 * LINE + LEFT + 200);
        assert_eq!(v.read_status(51 * LINE + LEFT + 200) & COLLISION, 0);
        assert_eq!(v.read_status(51 * LINE + LEFT + 230) & COLLISION, COLLISION);
        v.run(262 * LINE);
        assert_eq!((at(&v, 100, 50), at(&v, 111, 57), at(&v, 111, 50)), (0xFFFF_FFFF, 0xFFFF_FFFF, 0xFF00_0000));
    }
}
