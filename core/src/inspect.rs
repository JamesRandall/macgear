//! The machine described as JSON, for the debugger and for agents; and its video memory as pictures.

use crate::board::Model;
use crate::cart::Cart;
use crate::console::Console;
use crate::pads::{BUTTONS, PORTS};
use crate::sound::VOICES;
use crate::tms9918::{self as tms, Mode, COLLISION, TOO_MANY, VBLANK};
use crate::vdp::{self, planes, Vdp, WIDTH};
use crate::{names, place, ym2413};
use serde_json::{json, Value};

pub fn flags(f: u8) -> String {
    "sz5h3pnc".chars().enumerate().map(|(i, c)| if f << i & 0x80 != 0 { c.to_ascii_uppercase() } else { c }).collect()
}

pub fn registers(c: &Console) -> Value {
    let z = &c.cpu;
    let r = |n: &str, v: u32, bits: u32| json!({"name": n, "value": v, "bits": bits});
    let pair = |s: &[u8; 8], h: usize, l: usize| (s[h] as u32) << 8 | s[l] as u32;
    let four = |s: &[u8; 8], q: &str| [("AF", 7, 6), ("BC", 0, 1), ("DE", 2, 3), ("HL", 4, 5)].map(|(n, h, l)| r(&format!("{n}{q}"), pair(s, h, l), 16));
    let mut main = four(&z.r, "").to_vec();
    main.extend([r("IX", z.ix as u32, 16), r("IY", z.iy as u32, 16), r("SP", z.sp as u32, 16), r("PC", z.pc as u32, 16)]);
    json!({
        "pc": c.pc(), "flags": flags(z.r[crate::z80::F]), "iff": z.iff1, "im": z.im, "halted": z.halted, "instructions": z.instructions, "interrupts": z.interrupts,
        "main": main, "alternate": four(&z.alt, "'"), "more": [r("I", z.i as u32, 8), r("R", z.refresh as u32, 8)], "banks": banks(c),
    })
}
/// What's in each part of what the processor sees: 16K at a time, if that's how it's divided.
pub fn banks(c: &Console) -> Vec<Value> {
    let at = |a: u32| c.place(a as u16);
    let whole = (0..4).all(|i| i == 3 || place::physical(at(i * 0x4000 + 0x2000)) == place::physical(at(i * 0x4000 + 0x1000)) + 0x1000);
    let size = if whole { 0x4000u32 } else { 0x2000 };
    // (The first 1K never moves on some, so it's what comes after that says what's there.)
    (0..0x1_0000 / size).map(|i| {
        let from = i * size;
        let p = at(from + 0x400);
        let name = place::text(p);
        let short = if name.starts_with('$') { String::new() } else { name.split(':').next().unwrap_or("").into() };
        json!({"name": format!("${from:04X}"), "from": from, "size": size, "value": place::bank(p), "text": short, "what": c.board.what(p)})
    }).collect()
}

fn chip(v: &Vdp, mode4: bool) -> Value {
    let r = &v.regs;
    let sega = v.kind != vdp::Kind::Tms9918a;
    let (patterns, colours) = if v.regs[0] & 2 != 0 { ((r[4] as usize & 4) << 11, (r[3] as usize & 0x80) << 6) } else { ((r[4] as usize & 7) << 11, (r[3] as usize) << 6) };
    json!({
        "name": v.kind.name(), "mode": v.mode_name(), "mode4": mode4, "on": v.on(), "scroll": [v.scroll_x, v.scroll_y],
        "names": if mode4 { v.names() } else { tms::names(r) }, "patterns": if mode4 { 0 } else { patterns }, "colours": if mode4 { Value::Null } else { json!(colours) },
        "sprites": if mode4 { v.attributes() } else { tms::attributes(r) }, "spritePatterns": if mode4 { (r[6] as usize & 4) << 11 } else { tms::sprite_patterns(r) },
        "spriteSize": [if mode4 { 8 } else { 8 << (r[1] >> 1 & 1) }, 8 << (r[1] >> 1 & 1)], "spritesDoubled": r[1] & 1 != 0, "backdrop": v.backdrop(),
        "topStays": mode4 && r[0] & 0x40 != 0, "rightStays": mode4 && r[0] & 0x80 != 0, "leftHidden": mode4 && r[0] & 0x20 != 0, "spritesMoved": mode4 && r[0] & 8 != 0,
        "status": {"vblank": v.flags & VBLANK != 0, "overflow": v.flags & TOO_MANY != 0, "collision": v.flags & COLLISION != 0},
        "port": {"address": v.ports.address, "for": (["reading", "writing", "a register", "colours"][v.ports.code as usize & 3]), "buffer": v.ports.buffer, "half": v.ports.half},
        "counters": {"v": v.v(), "h": v.h, "line": v.counter}, "hidden": v.hidden,
        "registers": (0..if sega { 11 } else { 8 }).map(|i| json!({"register": i, "name": names::VDP[i], "value": r[i]})).collect::<Vec<_>>(),
    })
}

pub fn hardware(c: &Console) -> Value {
    let b = &c.board;
    let v = &b.vdp;
    let (frame, line) = v.waiting();
    let picture = json!({
        "width": v.frame.width, "height": v.frame.height, "line": v.line, "lines": v.lines(), "dot": v.dot(b.now), "frame": v.frame_number, "vblank": v.vblank(), "refresh": b.refresh_rate(), "pal": b.pal(), "window": v.window,
    });
    let pads: Vec<Value> = b.ports.iter().map(|p| {
        json!({"kind": PORTS[p.kind as usize & 3], "buttons": BUTTONS.iter().enumerate().filter(|(i, _)| p.buttons >> i & 1 != 0).map(|x| *x.1).collect::<Vec<_>>(), "x": p.x, "y": p.y})
    }).collect();
    let s = &b.sound;
    let hz = b.hz() as f64;
    let muted = |i: usize| s.muted >> i & 1 != 0;
    let hears = s.hears();
    let mut voices: Vec<Value> = (0..4).map(|i| {
        let loud = 15 - s.psg.quiet[i];
        let side = |k: u8| if s.stereo >> k >> i & 1 != 0 { loud as u32 * 127 / 15 } else { 0 };
        let kind = if i == 3 { if s.psg.noise & 4 != 0 { "noise" } else { "buzz" } } else { "square" };
        json!({"voice": i, "name": VOICES[i], "kind": kind, "phase": if loud > 0 { "on" } else { "off" }, "level": loud as u32 * 1023 / 15, "volume": [side(4), side(0)], "hz": s.psg.hz(i, hz), "muted": muted(i), "heard": hears.0, "period": if i < 3 { s.psg.periods[i] } else { s.psg.noise as u16 }})
    }).collect();
    if s.fitted {
        let drums = s.fm.drums();
        for i in 0..if drums { 6 } else { ym2413::VOICES } {
            let (instrument, loud, level, on, pitch) = s.fm.voice(i, hz / 216.0);
            voices.push(json!({"voice": 4 + i, "name": VOICES[4 + i], "kind": ym2413::NAMES[instrument as usize], "phase": if on { "on" } else { "off" }, "level": level as u32 * loud as u32 * 1023 / 1905, "volume": [loud as u32 * 127 / 15, loud as u32 * 127 / 15], "hz": pitch, "muted": muted(4 + i), "heard": hears.1}));
        }
        for d in 0..if drums { 5 } else { 0 } {
            let (level, loud) = s.fm.drum(d);
            voices.push(json!({"voice": 13 + d, "name": VOICES[13 + d], "kind": "drum", "phase": if level > 3 { "on" } else { "off" }, "level": level as u32 * loud as u32 * 1023 / 1905, "volume": [loud as u32 * 127 / 15, loud as u32 * 127 / 15], "hz": 0.0, "muted": muted(13 + d), "heard": hears.1}));
        }
    }
    json!({
        "picture": picture, "chip": chip(v, v.mode4()),
        "interrupts": {"on": c.cpu.iff1, "mode": c.cpu.im, "list": ([("Frame", "The end of the picture", frame, v.regs[1] & 0x20 != 0), ("Line", "Every so many lines", line, v.regs[0] & 0x10 != 0)].map(|(n, w, asking, on)| json!({"name": n, "what": w, "asking": asking, "enabled": on})))},
        "mapper": {"name": b.cart.mapper_name(), "registers": b.banks, "banks": banks(c), "control": b.control},
        "pads": pads, "sound": {"voices": voices, "stereo": s.stereo, "psg": hears.0, "fm": hears.1, "fmFitted": s.fitted, "drums": s.fitted && s.fm.drums()},
    })
}

pub fn cart(c: &Cart) -> Value {
    json!({
        "title": c.title, "author": c.author, "system": c.system.name(), "kind": match c.system { crate::cart::System::Sg1000 => "sg1000", crate::cart::System::MasterSystem => "mastersystem", _ => "gamegear" }, "mapper": c.mapper_name(), "layout": c.mapper_name(), "size": c.size, "header": c.header, "region": c.region_name(),
        "pal": c.pal, "crc": format!("{:08x}", c.crc), "id": format!("{:08x}", c.crc), "checksum": c.checksum.map_or(Value::Null, |(says, right)| json!({"says": says, "right": right})), "battery": c.eeprom || matches!(c.mapper, crate::cart::Mapper::Sega | crate::cart::Mapper::Codemasters), "paddle": c.paddle, "fm": !c.no_fm,
    })
}

pub fn sprites(c: &Console) -> Value {
    let v = &c.board.vdp;
    let r = &v.regs;
    let (tall, twice) = (r[1] >> 1 & 1, r[1] & 1);
    let (left, top, w, h) = v.part();
    let mut over = false;
    if !v.mode4() {
        let size = 8i32 << tall << twice;
        return (0..32).map(|n| {
            let at = tms::attributes(r) + n * 4;
            let b = &v.vram[at..at + 4];
            over |= b[0] == 0xD0;
            let (x, y) = (b[1] as i32 - ((b[3] & 0x80) >> 2) as i32, if b[0] > 0xE0 { b[0] as i32 - 255 } else { b[0] as i32 + 1 });
            json!({"number": n, "x": x, "y": y, "width": size, "height": size, "pattern": b[2], "address": tms::sprite_patterns(r) + ((b[2] as usize) << 3), "palette": b[3] & 15, "visible": !over && b[3] & 15 != 0 && x > -size && x < 256 && y < 192})
        }).collect();
    }
    let (width, height) = (8i32 << twice, 8i32 << tall << twice);
    (0..64).map(|n| {
        let t = v.attributes();
        let (y, x, name) = (v.vram[t + n], v.vram[t + 0x80 + n * 2], v.vram[t + 0x81 + n * 2]);
        over |= y == 0xD0 && v.height() == 192;
        let x = x as i32 - (r[0] & 8) as i32 - left as i32;
        let y = if y >= 240 { y as i32 - 255 } else { y as i32 + 1 } - top as i32;
        let name = name as usize & if tall != 0 { 0xFE } else { 0xFF };
        json!({"number": n, "x": x, "y": y, "width": width, "height": height, "pattern": name | (r[6] as usize & 4) << 6, "address": (r[6] as usize & 4) << 11 | name << 5, "palette": 1, "visible": !over && x > -width && x < w as i32 && y > -height && y < h as i32})
    }).collect()
}

const CLEAR: u32 = 0;

/// Video memory as a picture: `tiles`, `map`, `sprites`, `sprite`, `palette` or `screen`. RGBA, clear where there's nothing.
pub fn picture(c: &Console, what: &str, a: &Value) -> Result<(usize, usize, Vec<u32>), String> {
    let v = &c.board.vdp;
    let r = &v.regs;
    let mode4 = v.mode4();
    let number = |k: &str, or: usize| a[k].as_u64().map_or(or, |v| v as usize);
    let put = |out: &mut [u32], w: usize, x: usize, y: usize, c: u32| if x < w { if let Some(o) = out.get_mut(y * w + x) { *o = c } };
    let byte = |a: usize| v.vram[a & 0x3FFF];
    // Eight by eight of Sega's, or of the older kind: which has a bit to a dot, and its colours somewhere else.
    let tile = |out: &mut [u32], w: usize, x: usize, y: usize, at: usize, palette: usize, (fx, fy): (bool, bool)| {
        for (dy, dx) in (0..8).flat_map(|y| (0..8).map(move |x| (y, x))) {
            let row = if fy { 7 - dy } else { dy };
            let k = if mode4 { planes(&[0, 1, 2, 3].map(|i| byte(at + row * 4 + i)), if fx { 7 - dx } else { dx }) } else { byte(at + row) >> (7 - dx) & 1 } as usize;
            if k != 0 {
                put(out, w, x + dx, y + dy, if mode4 { v.seen(palette * 16 + k) } else { v.seen(palette & 15) });
            }
        }
    };
    let (tall, size) = (r[1] >> 1 & 1 != 0, if mode4 { 32 } else { 8 });
    let sprite = |out: &mut [u32], w: usize, n: usize, ox: usize, oy: usize| {
        if mode4 {
            let name = byte(v.attributes() + 0x81 + n * 2) as usize & if tall { 0xFE } else { 0xFF };
            for i in 0..1 + tall as usize {
                tile(out, w, ox, oy + i * 8, ((r[6] as usize & 4) << 6 | name | i) * 32, 1, (false, false));
            }
        } else {
            let at = tms::attributes(r) + n * 4;
            let name = byte(at + 2) as usize & if tall { 0xFC } else { 0xFF };
            for i in 0..if tall { 4 } else { 1 } {
                tile(out, w, ox + i / 2 * 8, oy + i % 2 * 8, tms::sprite_patterns(r) + (name + i) * 8, byte(at + 3) as usize & 15, (false, false));
            }
        }
    };
    let (sw, sh) = (if mode4 { 8 } else { 8 << tall as usize }, 8 << tall as usize);
    Ok(match what {
        "screen" => (v.frame.width, v.frame.height, v.frame.pixels.clone()),
        "palette" => (16, if mode4 { 2 } else { 1 }, (0..if mode4 { 32 } else { 16 }).map(|i| v.seen(i)).collect()),
        "tiles" => {
            let (at, palette) = (number("address", 0), number("palette", if mode4 { 0 } else { 15 }));
            let columns = number("columns", 16).clamp(1, 64);
            let rows = number("rows", 32).clamp(1, 128);
            let mut out = vec![CLEAR; columns * 8 * rows * 8];
            for t in 0..columns * rows {
                if at + t * size < 0x4000 {
                    tile(&mut out, columns * 8, t % columns * 8, t / columns * 8, at + t * size, palette, (false, false));
                }
            }
            (columns * 8, rows * 8, out)
        }
        "map" if mode4 => {
            let rows = v.name_rows();
            let mut out = vec![CLEAR; WIDTH * rows * 8];
            for (y, x) in (0..rows).flat_map(|y| (0..32).map(move |x| (y, x))) {
                let t = v.tile(y, x);
                tile(&mut out, WIDTH, x * 8, y * 8, t.number as usize * 32, t.palette as usize, (t.flip_x, t.flip_y));
            }
            (WIDTH, rows * 8, out)
        }
        "map" => {
            // (The registers say how it's drawn, and all of it's on the screen.)
            let mut out = vec![CLEAR; WIDTH * 192];
            for (y, x) in (0..192).flat_map(|y| (0..32).map(move |x| (y, x))) {
                for (i, c) in tms::cell(&v.vram, r, y, x).into_iter().enumerate() {
                    if c != 0 || Mode::of(r) == Mode::Text {
                        put(&mut out, WIDTH, x * 8 + i, y, v.seen(c as usize));
                    }
                }
            }
            (WIDTH, 192, out)
        }
        "sprite" => {
            let mut out = vec![CLEAR; sw * sh];
            sprite(&mut out, sw, number("number", 0).min(if mode4 { 63 } else { 31 }), 0, 0);
            (sw, sh, out)
        }
        // All of them, sixteen to a row, each in as much room as the largest takes.
        "sprites" => {
            let rows = if mode4 { 4 } else { 2 };
            let mut out = vec![CLEAR; 16 * 16 * 16 * rows];
            (0..rows * 16).for_each(|n| sprite(&mut out, 16 * 16, n, n % 16 * 16, n / 16 * 16));
            (16 * 16, 16 * rows, out)
        }
        _ => return Err(format!("There’s no picture of “{what}”: it’s screen, tiles, map, sprites, sprite or palette.")),
    })
}

/// What the picture log calls one of its registers.
pub fn logged(r: u16) -> String {
    match r {
        vdp::COLOUR => "Colour".into(),
        vdp::MEMORY => "Video memory".into(),
        r => names::VDP.get(r as usize).map_or(format!("Register {r}"), |n| n.to_string()),
    }
}
/// How the debugger writes an address.
pub fn written(a: u32) -> String {
    place::text(a)
}
/// Which console it is, as people say it.
pub fn console(m: Model) -> &'static str {
    match m {
        Model::Sg1000 => "SG-1000",
        Model::Master1 => "Master System",
        Model::Master2 => "Master System II",
        Model::GameGear => "Game Gear",
    }
}
