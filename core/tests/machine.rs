//! The whole machine, run from the programs that come with it and from small ones made here.

use gear_core::board::Model;
use gear_core::cart::{Bios, Cart, Mapper};
use gear_core::console::{buttons, Region, Setup};
use gear_core::expr::Nothing;
use gear_core::pads::{PADDLE, PHASER};
use gear_core::session::Session;
use gear_core::vdp::{rgb12, rgb6};
use gear_core::{place, z80asm as asm, Console, Stop};
use serde_json::{json, Value};
use std::path::PathBuf;
use std::sync::Arc;

const PROGRAMS: [&str; 4] = ["Minnow.gg.asm", "Sleeper.sms.asm", "Clay.sms.asm", "Hello.sg.asm"];
fn program(n: &str) -> String {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../resources/programs").join(n).to_string_lossy().into()
}
fn session(n: &str) -> Session {
    Session::new(&json!({"path": program(n)})).unwrap()
}
fn ask(s: &mut Session, name: &str, a: Value) -> Value {
    s.command(name, &a).unwrap_or_else(|e| panic!("{name}: {e}"))
}
fn frames(s: &mut Session, n: u64) {
    let end = s.console.board.vdp.frame_number + n;
    while s.console.board.vdp.frame_number < end {
        s.run(10_000_000);
    }
}
fn press(s: &mut Session, names: &[&str], n: u64) {
    s.input(0, 1, buttons(names).unwrap(), 0, 0);
    frames(s, n);
}
fn value(s: &mut Session, e: &str) -> u64 {
    ask(s, "evaluate", json!({"expression": e}))["value"].as_u64().unwrap()
}
/// Runs until the debugger stops it, and says why.
#[track_caller]
fn until(s: &mut Session) -> Value {
    for _ in 0..600 {
        if s.run(10_000_000) == Stop::Debugger {
            return ask(s, "stop_reason", Value::Null);
        }
    }
    panic!("it never stopped");
}

/// What the small programs all start with: an empty picture that's off, interrupts that are counted, and macros to write to the video chip.
const SETUP: &str = "
.macro reg args n, v
 ld a, v
 out ($BF), a
 ld a, $80 + n
 out ($BF), a
.endm
.macro vram args at
 ld a, <(at)
 out ($BF), a
 ld a, >(at) | $40
 out ($BF), a
.endm
.macro colour args n, v
 ld a, n
 out ($BF), a
 ld a, $C0
 out ($BF), a
 ld a, <(v)
 out ($BE), a
 ld a, >(v)
 out ($BE), a
.endm
.macro put args v
 ld a, v
 out ($BE), a
.endm
.org $0000
 di
 im 1
 ld sp, $DFE0
 jp start
.org $0038
 push af
 in a, ($BF)
 ld ($C001), a
 ld a, ($C000)
 inc a
 ld ($C000), a
 pop af
 ei
 ret
.org $0066
 push af
 ld a, ($C002)
 inc a
 ld ($C002), a
 pop af
 retn
.org $0100
fill:
 ld a, e
 out ($BE), a
 dec bc
 ld a, b
 or c
 jr nz, fill
 ret
start:
 reg 0, 4
 reg 1, $80
 reg 2, $FF
 reg 5, $FF
 reg 6, $FF
 reg 7, 0
 reg 8, 0
 reg 9, 0
 reg 10, $FF
 vram 0
 ld bc, 32
 ld e, 0
 call fill
 vram $3F00
 put $D0
";
fn rom(source: &str) -> Vec<u8> {
    asm::assemble(&format!("{SETUP}{source}\ndone: jr done\n"), 0, &Nothing).unwrap_or_else(|e| panic!("{e}")).rom().unwrap()
}
fn small(source: &str) -> Console {
    with(rom(source), "test.sms", Setup::default())
}
fn with(rom: Vec<u8>, name: &str, setup: Setup) -> Console {
    Console::new(Arc::new(Cart::new(&rom, name).unwrap()), None, setup)
}
fn go(c: &mut Console, frames: u32) {
    for _ in 0..frames {
        while c.run(u64::MAX) != Stop::Frame {}
    }
    c.settle();
}
/// Somewhere in the console's memory
fn ram(c: &Console, at: usize) -> u8 {
    c.board.ram[at]
}
fn dot(c: &Console, x: usize, y: usize) -> u32 {
    let f = &c.board.vdp.frame;
    f.pixels[y * f.width + x]
}
const RED: u8 = 3;
const GREEN: u8 = 3 << 2;
const BLUE: u8 = 3 << 4;
/// Character 1's all of colour 1 and character 2's of colour 2, and the first 16 sprites' patterns are too. Background colours 1 and 2 are red
/// and blue, and sprites' first is green.
fn shapes() -> String {
    format!(" vram 32\n .rept 8\n put $FF\n put 0\n put 0\n put 0\n .endr\n .rept 8\n put 0\n put $FF\n put 0\n put 0\n .endr\n vram $2000\n .rept 64\n put $FF\n put 0\n put 0\n put 0\n .endr\n colour 1, {RED}\n colour 2, {BLUE}\n colour 17, {GREEN}\n")
}
/// Sprites, by where they are across and down, and everything on.
fn sprites(list: &[(u8, u8)]) -> String {
    let y: String = list.iter().map(|s| format!(" put {}\n", s.1.wrapping_sub(1))).collect();
    let x: String = list.iter().map(|s| format!(" put {}\n put 0\n", s.0)).collect();
    format!("{} vram $3F00\n{y} put $D0\n vram $3F80\n{x} reg 1, $E0\n ei\n", shapes())
}

// MARK: The programs

#[test]
fn the_same_every_time() {
    for n in PROGRAMS {
        let run = || {
            let mut s = session(n);
            for f in 0..300u16 {
                s.input(0, 1, if f > 60 { 0x40 | 0x11 << (f / 20 % 2) } else { 0 }, 0, 0);
                frames(&mut s, 1);
            }
            assert!(!s.crashed() && s.console.board.sound.output.iter().any(|v| v.abs() > 500), "{n}");
            let f = &s.console.board.vdp.frame;
            assert!(f.pixels.iter().any(|p| *p != f.pixels[0]), "{n} has a picture");
            let picture = f.pixels.clone();
            (s.console.save_state(), picture, std::mem::take(&mut s.console.board.sound.output))
        };
        assert!(run() == run(), "{n}");
    }
}

/// Which machine each says it's for, and what it's called.
#[test]
fn what_the_programs_are() {
    for (n, title, model, size) in [("Minnow.gg.asm", "Minnow", Model::GameGear, (160, 144)), ("Sleeper.sms.asm", "Sleeper", Model::Master2, (256, 192)), ("Clay.sms.asm", "Clay", Model::Master2, (256, 192)), ("Hello.sg.asm", "Hello", Model::Sg1000, (256, 192))] {
        let mut s = session(n);
        frames(&mut s, 3);
        let v = ask(&mut s, "status", Value::Null);
        assert_eq!((v["cartridge"]["title"].as_str().unwrap(), s.console.board.model), (title, model));
        assert_eq!((v["width"].as_u64(), v["height"].as_u64()), (Some(size.0), Some(size.1)), "{n}");
    }
}

/// Minnow, played by something that goes for what's smaller and keeps away from what isn't.
#[test]
fn minnow_can_be_played() {
    let mut s = session("Minnow.gg.asm");
    frames(&mut s, 60);
    press(&mut s, &["start"], 5);
    press(&mut s, &[], 5);
    assert_eq!((value(&mut s, "b[Playing_]"), value(&mut s, "b[Lives]")), (1, 3));
    let others = value(&mut s, "Others") as usize & 0x1FFF;
    let (mx, my) = (value(&mut s, "MyX") as usize & 0x1FFF, value(&mut s, "MyY") as usize & 0x1FFF);
    let mut most = 0;
    for _ in 0..60 * 90 {
        let m = &s.console.board.ram;
        let (x, y) = (m[mx + 1] as i32, m[my + 1] as i32);
        let size = value(&mut s, "b[Size]") as u8;
        most = most.max(size);
        let m = &s.console.board.ram;
        let (mut gx, mut gy, mut near) = (0, 0, 999);
        for f in m[others..].chunks(7).take(7).filter(|f| f[0] != 0xFF) {
            let (dx, dy) = (f[2] as i32 - x, f[5] as i32 - y);
            let d = dx.abs() + dy.abs() * 2;
            if f[0] > size + 1 {
                if d < 50 { (gx, gy, near) = (-dx, if dy == 0 { 1 } else { -dy }, -1) }
            } else if d < near {
                (gx, gy, near) = (dx, dy, d);
            }
        }
        let b = if gx < -1 { 4 } else if gx > 1 { 8 } else { 0 } | if gy < -1 { 1 } else if gy > 1 { 2 } else { 0 };
        s.input(0, 1, b, 0, 0);
        frames(&mut s, 1);
        if value(&mut s, "b[Playing_]") != 1 {
            break;
        }
    }
    let score = value(&mut s, "w[Score]");
    println!("{score:x}0, and it got to size {most} at depth {}", value(&mut s, "b[Depth]"));
    assert!(score >= 0x20 && most >= 1, "it ate, and grew");
}

/// Clay, with the Light Phaser: pointed at the clay, it hits it, and somewhere else it doesn't.
#[test]
fn clay_sees_the_light() {
    for hit in [true, false] {
        let mut s = session("Clay.sms.asm");
        let at = |s: &mut Session, trigger: bool| {
            let (x, y) = (value(s, "b[ClayX+1]") as i16 + 8, value(s, "b[ClayY+1]") as i16 + 5);
            s.input(0, PHASER, if trigger { 0x10 } else { 0 }, if hit { x } else { (x + 90) % 256 }, y);
        };
        s.input(0, PHASER, 0, 100, 100);
        frames(&mut s, 30);
        s.input(0, PHASER, 0x10, 100, 100);
        frames(&mut s, 5);
        s.input(0, PHASER, 0, 100, 100);
        assert_eq!(value(&mut s, "b[Playing_]"), 1);
        for _ in 0..5 {
            while value(&mut s, "b[Flying]") != 1 {
                frames(&mut s, 1);
            }
            frames(&mut s, 30);
            at(&mut s, true);
            frames(&mut s, 6);
            at(&mut s, false);
            while value(&mut s, "b[Flying]") != 0 {
                frames(&mut s, 1);
            }
        }
        assert_eq!((value(&mut s, "b[Hits]"), value(&mut s, "b[Score+1]") > 0 || value(&mut s, "b[Score]") > 0), if hit { (5, true) } else { (0, false) });
    }
}

#[test]
fn states_go_back_to_where_they_were() {
    let mut s = session("Minnow.gg.asm");
    frames(&mut s, 40);
    s.run(100_000);
    let state = s.console.save_state();
    s.input(0, 1, 0x40, 0, 0);
    frames(&mut s, 30);
    let (after, picture) = (s.console.save_state(), s.console.board.vdp.frame.pixels.clone());
    s.load_state(&state).unwrap();
    s.input(0, 1, 0x40, 0, 0);
    frames(&mut s, 30);
    assert!(s.console.save_state() == after && s.console.board.vdp.frame.pixels == picture);
    // Ones that are no good are turned down, and nothing's changed.
    let mut bad = after.clone();
    bad.truncate(5000);
    assert!(s.load_state(&bad).is_err() && s.console.save_state() == after);
    assert!(s.load_state(b"nonsense").is_err());
    let other = session("Clay.sms.asm").console.save_state();
    assert!(s.load_state(&other).unwrap_err().contains("different game"));
    let mut old = Session::new(&json!({"path": program("Minnow.gg.asm"), "console": "mastersystem"})).unwrap();
    assert!(old.load_state(&after).unwrap_err().contains("different console"));
}

/// States that have been damaged in any way at all do no harm: they're turned down, or they run.
#[test]
fn damaged_states() {
    let mut seed = 12345u64;
    let mut chance = |n: usize| {
        seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        (seed >> 33) as usize % n
    };
    for n in PROGRAMS {
        let mut s = session(n);
        frames(&mut s, 30);
        let good = s.console.save_state();
        for _ in 0..100 {
            let mut b = good.clone();
            for _ in 0..1 + chance(8) {
                // (Mostly in the part that isn't memory.)
                let at = 17 + if chance(2) == 0 { chance(b.len() - 17) } else { chance(600) };
                b[at] = chance(256) as u8;
            }
            if s.load_state(&b).is_ok() {
                (0..3).for_each(|_| { s.run(300_000); });
                for n in ["status", "hardware", "registers", "sprites", "call_stack"] {
                    let _ = s.command(n, &Value::Null);
                }
            }
        }
        s.load_state(&good).unwrap();
        assert!(s.console.save_state() == good);
    }
}

#[test]
fn going_back() {
    let mut s = session("Minnow.gg.asm");
    for f in 0..240u16 {
        s.input(0, 1, if f == 20 { 0x40 } else { 0x10 | 1 << (f / 30 % 2) * 2 }, 0, 0);
        frames(&mut s, 1);
    }
    let (now, state, picture) = (s.console.board.now, s.console.save_state(), s.console.board.vdp.frame.pixels.clone());
    let line = ask(&mut s, "timeline", Value::Null);
    assert!(line["snapshots"].as_array().unwrap().len() >= 7);
    ask(&mut s, "rewind", json!({"seconds": 2}));
    assert!(s.console.seconds() < now as f64 / s.console.hz() as f64 - 1.9);
    // And forward again: exactly, what was held and all.
    ask(&mut s, "go_to", json!({"at": now}));
    assert!(s.console.board.now == now && s.console.save_state() == state, "it's all as it was");
    assert!(s.console.board.vdp.frame.pixels == picture, "and so's the picture");

    // An instruction at a time.
    let ran = |s: &Session| s.console.cpu.instructions + s.console.cpu.interrupts;
    let before = ran(&s);
    ask(&mut s, "step", json!({"kind": "into", "count": 25}));
    until(&mut s);
    assert_eq!(ran(&s), before + 25);
    let regs = |s: &Session| (s.console.cpu.pc, s.console.cpu.af(), s.console.cpu.hl(), s.console.cpu.sp, s.console.board.now);
    let there = regs(&s);
    ask(&mut s, "step", json!({"kind": "into"}));
    until(&mut s);
    ask(&mut s, "back", Value::Null);
    assert_eq!(regs(&s), there);

    // Back to when something was last written.
    ask(&mut s, "add_breakpoint", json!({"kind": "write", "address": "Held"}));
    let r = ask(&mut s, "reverse_continue", Value::Null);
    assert!(r["reason"]["text"].as_str().unwrap().contains("to Held"), "{r}");
    assert!(s.console.board.now < there.4);
}

/// What's changed from outside is part of the past too.
#[test]
fn going_back_over_a_change() {
    let mut s = session("Minnow.gg.asm");
    frames(&mut s, 60);
    ask(&mut s, "assemble", json!({"address": "$DE00", "source": " di\n xor a\nloop: inc a\n jr loop", "write": true}));
    ask(&mut s, "set_register", json!({"name": "pc", "value": "$DE00"}));
    ask(&mut s, "step", json!({"kind": "into", "count": 21}));
    until(&mut s);
    assert_eq!((s.console.cpu.pc, s.console.cpu.af() >> 8), (0xDE03, 10));
    ask(&mut s, "back", json!({"count": 2}));
    assert_eq!((s.console.cpu.pc, s.console.cpu.af() >> 8), (0xDE03, 9));
    ask(&mut s, "back", json!({"count": 19}));
    assert_eq!(s.console.cpu.pc, 0xDE00);
}

// MARK: The debugger

#[test]
fn breakpoints() {
    let mut s = session("Minnow.gg.asm");
    // Its symbols and lines are known, from having been assembled.
    let b = ask(&mut s, "add_breakpoint", json!({"address": "MoveOthers"}));
    assert!(b["file"].as_str().unwrap().ends_with("Minnow.gg.asm") && b["place"] == "MoveOthers", "{b}");
    let r = until(&mut s);
    assert_eq!((r["breakpoint"].clone(), r["text"].clone()), (b["id"].clone(), json!("Reached MoveOthers")));
    let calls = ask(&mut s, "call_stack", Value::Null);
    let names: Vec<&str> = calls.as_array().unwrap().iter().map(|c| c["name"].as_str().unwrap()).collect();
    assert_eq!(names[0], "MoveOthers");
    assert!(names[1].starts_with("Main"), "{names:?}");
    let clear = json!({"all": true});
    ask(&mut s, "delete_breakpoint", clear.clone());

    // Memory and ports.
    ask(&mut s, "add_breakpoint", json!({"kind": "write", "address": "Frames", "condition": "b[Frames] > 3"}));
    assert!(until(&mut s)["text"].as_str().unwrap().contains(" wrote $"));
    ask(&mut s, "delete_breakpoint", clear.clone());
    ask(&mut s, "add_breakpoint", json!({"kind": "read", "address": "Others"}));
    assert!(until(&mut s)["text"].as_str().unwrap().contains("read $"));
    ask(&mut s, "delete_breakpoint", clear.clone());
    // The same place by its other address.
    let twice = place::logical(value(&mut s, "Frames") as u32) as u32 | 0x2000;
    ask(&mut s, "add_breakpoint", json!({"kind": "access", "address": twice}));
    let t = until(&mut s)["text"].as_str().unwrap().to_string();
    assert!(t.contains("Frames"), "{t}");
    ask(&mut s, "delete_breakpoint", clear.clone());
    ask(&mut s, "add_breakpoint", json!({"kind": "out", "address": 0x7F}));
    let t = until(&mut s)["text"].as_str().unwrap().to_string();
    assert!(t.contains(" sent $"), "{t}");
    ask(&mut s, "delete_breakpoint", clear.clone());
    ask(&mut s, "add_breakpoint", json!({"kind": "in", "address": 0x7E}));
    let t = until(&mut s)["text"].as_str().unwrap().to_string();
    assert!(t.contains("Wave") && t.contains(" read $"), "{t}");
    ask(&mut s, "delete_breakpoint", clear.clone());

    // A log point doesn't stop it; ignoring lets it pass; a line of the picture; interrupts.
    ask(&mut s, "add_breakpoint", json!({"address": "MoveOthers", "log": "at {w[MyX]} {a:x}"}));
    ask(&mut s, "add_breakpoint", json!({"address": "MoveOthers", "ignore": 3}));
    let from = s.console.board.vdp.frame_number;
    until(&mut s);
    assert!((3..=4).contains(&(s.console.board.vdp.frame_number - from)));
    assert_eq!(ask(&mut s, "log", Value::Null)["lines"].as_array().unwrap().len(), 4);
    ask(&mut s, "delete_breakpoint", clear.clone());
    ask(&mut s, "add_breakpoint", json!({"kind": "scanline", "address": 100}));
    until(&mut s);
    assert_eq!(s.console.board.vdp.line, 100);
    ask(&mut s, "delete_breakpoint", clear.clone());
    for (source, says) in [("frame", "The end of the picture"), ("line", "The line’s")] {
        ask(&mut s, "add_breakpoint", json!({"kind": "interrupt", "source": source}));
        let r = until(&mut s);
        assert!(s.console.cpu.pc == 0x38 && r["text"].as_str().unwrap().starts_with(says), "{r}");
        ask(&mut s, "delete_breakpoint", clear.clone());
    }
    for bad in [json!({"address": "nowhere"}), json!({"address": "Main", "condition": "a +"}), json!({"kind": "odd"})] {
        assert!(s.command("add_breakpoint", &bad).is_err(), "{bad}");
    }
    // Something gone wrong: it's stopped for good.
    ask(&mut s, "add_breakpoint", json!({"kind": "crash"}));
    ask(&mut s, "assemble", json!({"address": "$DE00", "source": " di\n halt", "write": true}));
    ask(&mut s, "set_register", json!({"name": "pc", "value": "$DE00"}));
    let r = until(&mut s);
    assert!(r["text"].as_str().unwrap().starts_with("It halted with interrupts off"), "{r}");
    assert_eq!(ask(&mut s, "status", Value::Null)["crashed"], true);
}

#[test]
fn stepping() {
    let mut s = session("Minnow.gg.asm");
    ask(&mut s, "add_breakpoint", json!({"address": "Main"}));
    until(&mut s);
    ask(&mut s, "delete_breakpoint", json!({"all": true}));
    let source = std::fs::read_to_string(program("Minnow.gg.asm")).unwrap();
    let call = source.lines().position(|l| l.contains("call ReadPad")).unwrap() as u64 + 1;
    let mut step = |k: &str| {
        ask(&mut s, "step", json!({"kind": k}));
        until(&mut s);
        let v = ask(&mut s, "status", Value::Null);
        let pc = v["pc"].as_u64().unwrap();
        (v["place"].as_str().unwrap_or("").to_string(), ask(&mut s, "source_line", json!({"address": pc}))["line"].as_u64().unwrap_or(0), s.console.cpu.sp)
    };
    // Over a call, and into and out of one.
    let at = step("line_over");
    let sp = at.2;
    assert_eq!(at.1, call);
    let (p, ..) = step("into");
    assert_eq!(p, "ReadPad");
    let (p, l, s2) = step("out");
    assert!(p.starts_with("Main+") && l == call + 1 && s2 == sp, "{p} {l}");
    ask(&mut s, "step", json!({"kind": "scanline", "line": 30}));
    until(&mut s);
    assert_eq!(s.console.board.vdp.line, 30);
    let f = s.console.board.vdp.frame_number;
    ask(&mut s, "step", json!({"kind": "frame"}));
    until(&mut s);
    assert_eq!(s.console.board.vdp.frame_number, f + 1);
    ask(&mut s, "step", json!({"kind": "to", "address": "MoveBubbles"}));
    until(&mut s);
    assert_eq!(s.symbols.describe(s.console.pc()).unwrap(), "MoveBubbles");
}

#[test]
fn looking_and_changing() {
    let mut s = session("Sleeper.sms.asm");
    frames(&mut s, 60);
    let v = ask(&mut s, "disassemble", json!({"address": "Main", "count": 4, "before": 2}));
    let v = v.as_array().unwrap();
    assert!(v.len() == 4 && v[2]["symbol"] == "Main", "{v:?}");
    for n in ["registers", "hardware", "sprites", "status", "cartridge", "trace", "profile", "picture_log", "memories", "breakpoints", "timeline"] {
        ask(&mut s, n, Value::Null);
    }
    ask(&mut s, "options", json!({"logPicture": true, "mutedVoices": 0x3FFFF, "hiddenLayers": 1}));
    frames(&mut s, 60);
    s.console.board.sound.output.clear();
    frames(&mut s, 5);
    assert!(s.console.board.sound.output.iter().all(|v| v.abs() < 8), "it's silent");
    // Every eighth line, it scrolls.
    let log = ask(&mut s, "picture_log", Value::Null);
    let lines: Vec<u64> = log["changes"].as_array().unwrap().iter().filter(|c| c["register"] == 8).map(|c| c["line"].as_u64().unwrap()).collect();
    assert!(lines.len() >= 23 && lines.windows(2).filter(|w| w[1] == w[0] + 8).count() >= 20, "{lines:?}");
    // All of its memories.
    for (space, at) in [("vram", 0x100u32), ("palette", 0x1C), ("ram", 0x1D00), ("cpu", 0xDD40), ("rom", 0x7000)] {
        ask(&mut s, "poke", json!({"space": space, "address": at, "hex": "2601"}));
        assert_eq!(ask(&mut s, "peek", json!({"space": space, "address": at, "length": 2}))["hex"].as_str().unwrap().replace(' ', ""), "2601", "{space}");
    }
    assert!(s.command("poke", &json!({"space": "palette", "address": 63, "hex": "1234"})).is_err());
    let f = ask(&mut s, "search", json!({"hex": "2601"}));
    assert!(!f["addresses"].as_array().unwrap().is_empty());
    // A patch, and running it.
    ask(&mut s, "assemble", json!({"address": "$DE00", "source": " ld a, $12\nloop: jr loop", "write": true}));
    assert_eq!(value(&mut s, "w[$DE00]"), 0x123E);
    ask(&mut s, "set_register", json!({"name": "ix", "value": 0x4243}));
    assert_eq!(s.console.cpu.ix, 0x4243);
    // Profiling and tracing.
    ask(&mut s, "profile", json!({"on": true}));
    ask(&mut s, "trace", json!({"on": true}));
    frames(&mut s, 5);
    let p = ask(&mut s, "profile", json!({"on": false}));
    assert!(p["functions"].as_array().unwrap().iter().any(|f| f["name"].as_str().unwrap().starts_with("Music")), "{p}");
    assert_eq!(ask(&mut s, "trace", json!({"on": false, "count": 10}))["lines"].as_array().unwrap().len(), 10);
    for n in PROGRAMS {
        let mut s = session(n);
        frames(&mut s, 60);
        for what in ["screen", "tiles", "map", "palette", "sprites", "sprite"] {
            let p = gear_core::inspect::picture(&s.console, what, &Value::Null).unwrap();
            assert!(p.0 > 0 && p.2.len() == p.0 * p.1, "{what}");
        }
    }
    assert!(s.command("nonsense", &Value::Null).is_err());
}

// MARK: Cartridges

/// Banks with their number at the start of each half, with a program in the first.
fn banks(code: &str, n: usize) -> Vec<u8> {
    let code = rom(code);
    let mut r = vec![0u8; n << 14];
    r[..0x3000].copy_from_slice(&code[..0x3000]);
    (0..n * 2).for_each(|b| (r[(b << 13) + 0x1F00]) = b as u8);
    r
}
fn mapped(code: &str, n: usize, mapper: Mapper) -> Console {
    with(banks(code, n), "test.sms", Setup { mapper: Some(mapper), ..Setup::default() })
}
/// Reads each 8K's number to $C010 on.
const NUMBERS: &str = " ld a, ($1F00)\n ld ($C010), a\n ld a, ($3F00)\n ld ($C011), a\n ld a, ($5F00)\n ld ($C012), a\n ld a, ($7F00)\n ld ($C013), a\n ld a, ($9F00)\n ld ($C014), a\n ld a, ($BF00)\n ld ($C015), a\n";
fn numbers(c: &mut Console) -> Vec<u8> {
    go(c, 8);
    c.board.ram[0x10..0x16].to_vec()
}

#[test]
fn segas_mapper() {
    assert_eq!(numbers(&mut mapped(NUMBERS, 8, Mapper::Sega)), [0, 1, 2, 3, 4, 5]);
    assert_eq!(numbers(&mut mapped(&format!(" ld a, 5\n ld ($FFFE), a\n ld a, 9\n ld ($FFFF), a\n{NUMBERS}"), 8, Mapper::Sega)), [0, 1, 10, 11, 2, 3]);
    // Memory of its own, both halves of it. The registers are over the console's memory, too.
    let mut c = mapped(" ld a, 8\n ld ($FFFC), a\n ld a, $47\n ld ($8123), a\n ld a, $C\n ld ($FFFC), a\n ld a, $48\n ld ($8123), a\n ld a, 8\n ld ($FFFC), a\n ld a, ($8123)\n ld ($C010), a\n xor a\n ld ($FFFC), a\n ld a, ($9F00)\n ld ($C011), a\n ld a, ($DFFE)\n ld ($C012), a", 8, Mapper::Sega);
    go(&mut c, 8);
    assert_eq!((ram(&c, 0x10), ram(&c, 0x11), c.board.save[0x123], c.board.save[0x4123]), (0x47, 4, 0x47, 0x48));
    assert_eq!(c.board.saved().len(), 0x6000);
}

#[test]
fn other_mappers() {
    assert_eq!(numbers(&mut mapped(NUMBERS, 8, Mapper::Codemasters)), [0, 1, 2, 3, 0, 1]);
    let mut c = mapped(&format!(" ld a, 3\n ld ($4000), a\n ld a, 6\n ld ($8000), a\n{NUMBERS}"), 8, Mapper::Codemasters);
    assert_eq!(numbers(&mut c), [0, 1, 6, 7, 12, 13]);
    let mut c = mapped(&format!(" ld a, $81\n ld ($4000), a\n ld a, $66\n ld ($BF00), a\n{NUMBERS}"), 8, Mapper::Codemasters);
    assert_eq!(numbers(&mut c), [0, 1, 2, 3, 0, 0x66]);
    assert_eq!(numbers(&mut mapped(&format!(" ld a, 6\n ld ($A000), a\n{NUMBERS}"), 8, Mapper::Korean)), [0, 1, 2, 3, 12, 13]);
    let four = " ld a, 9\n ld ($0002), a\n ld a, 8\n ld ($0003), a\n ld a, 7\n ld ($0000), a\n ld a, 6\n ld ($0001), a\n";
    assert_eq!(numbers(&mut mapped(&format!("{four}{NUMBERS}"), 8, Mapper::Msx)), [0, 1, 9, 8, 7, 6]);
    let four = " ld a, 9\n ld ($4000), a\n ld a, 8\n ld ($6000), a\n ld a, 7\n ld ($8000), a\n ld a, 6\n ld ($A000), a\n";
    assert_eq!(numbers(&mut mapped(&format!("{four}{NUMBERS}"), 8, Mapper::Janggun)), [0, 1, 9, 8, 7, 6]);
    // Eight bits of bank for each of 8K's memory, on an SG-1000.
    for (m, at) in [(Mapper::Memory8000, "$8055"), (Mapper::Memory2000, "$2055")] {
        let mut c = with(banks(&format!(" ld a, $5A\n ld ({at}), a\n xor a\n ld a, ({at})\n ld ($C010), a"), 2), "test.sg", Setup { mapper: Some(m), ..Setup::default() });
        go(&mut c, 8);
        assert_eq!((ram(&c, 0x10), c.board.save[0x55]), (0x5A, 0x5A), "{m:?}");
    }
}

#[test]
fn what_is_kept() {
    let mut s = session("Minnow.gg.asm");
    frames(&mut s, 60);
    assert!(s.console.board.saved().is_empty(), "nothing's been saved");
    ask(&mut s, "poke", json!({"address": "Score", "hex": "504301"}));
    let keep = value(&mut s, "KeepBest") as u32 & 0xFFFF;
    ask(&mut s, "assemble", json!({"address": "$DE00", "source": format!(" di\n call ${keep:04X}\nloop: jr loop"), "write": true}));
    ask(&mut s, "set_register", json!({"name": "pc", "value": "$DE00"}));
    frames(&mut s, 5);
    let saved = s.console.board.saved();
    assert_eq!((saved.len(), &saved[..7]), (0x2000, &b"MINW\x50\x43\x01"[..]));
    // Turning it off doesn't lose it, and another console can have it.
    ask(&mut s, "power_cycle", Value::Null);
    frames(&mut s, 60);
    assert_eq!(value(&mut s, "w[Best]"), 0x4350);
    let mut t = session("Minnow.gg.asm");
    assert!(t.load_ram(&saved));
    ask(&mut t, "power_cycle", Value::Null);
    frames(&mut t, 60);
    assert_eq!(value(&mut t, "w[Best]"), 0x4350);
    // Something with nowhere to keep anything says so.
    assert!(!session("Hello.sg.asm").load_ram(&saved));
}

/// The serial memory's got at through one address, a bit at a time.
#[test]
fn serial_memory() {
    let program = " ld a, 8\n ld ($FFFC), a\n ld hl, $0130\n ld b, 9\n call send\n xor a\n ld ($8000), a\n ld hl, $0145\n ld b, 9\n call send\n ld hl, $BEEF\n ld b, 16\n call send\n xor a\n ld ($8000), a\n ld hl, $0185\n ld b, 9\n call send\n ld b, 16\n ld de, 0\nread: push bc\n ld hl, 0\n ld b, 1\n call send\n ld a, ($8000)\n rrca\n rl e\n rl d\n pop bc\n djnz read\n ld ($C010), de\n jp done\nsend: ld a, 16\n sub b\n jr z, bits\nup: add hl, hl\n dec a\n jr nz, up\nbits: add hl, hl\n ld a, 4\n adc a, 0\n ld ($8000), a\n or 2\n ld ($8000), a\n djnz bits\n ret\n";
    let mut cart = Cart::new(&banks(program, 8), "test.gg").unwrap();
    cart.eeprom = true;
    let mut c = Console::new(Arc::new(cart), None, Setup::default());
    go(&mut c, 8);
    assert_eq!((c.board.eeprom.words[5], ram(&c, 0x10), ram(&c, 0x11)), (0xBEEF, 0xEF, 0xBE));
    assert_eq!((c.board.saved().len(), &c.board.saved()[10..12]), (128, &[0xEF, 0xBE][..]));
    let state = c.save_state();
    go(&mut c, 2);
    c.load_state(&state).unwrap();
    assert!(c.save_state() == state);
}

/// A BIOS runs first, and lets go of the console through port $3E.
#[test]
fn a_bios_first() {
    let dir = std::env::temp_dir().join(format!("macgear-bios-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let make = |n: &str, source: &str, size: usize| {
        let p = asm::assemble(source, 0, &Nothing).unwrap();
        let mut b = vec![0; size];
        p.lines.iter().for_each(|l| b[l.address as usize & 0x3FFF..][..l.bytes.len()].copy_from_slice(&l.bytes));
        std::fs::write(dir.join(n), b).unwrap();
        Arc::new(Bios::open(&dir.join(n)).unwrap())
    };
    let cart = |n: &str| Arc::new(Cart::new(&rom(" ld a, $77\n ld ($C010), a\n ld a, ($C011)\n ld ($C012), a"), n).unwrap());
    // The Master System's copies the end of itself to memory, which swaps the cartridge in.
    let b = make("m.sms", " di\n ld sp, $DFE0\n ld a, $55\n ld ($C011), a\n ld hl, go\n ld de, $C100\n ld bc, 16\n ldir\n jp $C100\ngo: ld a, $A8\n out ($3E), a\n rst 0", 0x2000);
    let mut c = Console::new(cart("x.sms"), Some(b), Setup::default());
    go(&mut c, 8);
    assert_eq!((ram(&c, 0x10), ram(&c, 0x12)), (0x77, 0x55));
    // The Game Gear's is only over the first 1K.
    let b = make("g.gg", " di\n ld sp, $DFE0\n ld a, $44\n ld ($C011), a\n ld a, ($1000)\n ld hl, go\n ld de, $C100\n ld bc, 16\n ldir\n jp $C100\ngo: ld a, $A8\n out ($3E), a\n rst 0", 0x400);
    let mut c = Console::new(cart("x.gg"), Some(b), Setup::default());
    go(&mut c, 8);
    assert_eq!((ram(&c, 0x10), ram(&c, 0x12)), (0x77, 0x44));
    std::fs::remove_dir_all(dir).unwrap();
}

/// Whatever's opened, however odd, it's either turned down or run.
#[test]
fn nonsense_does_no_harm() {
    let good = rom(" jp start");
    let mut seed = 99u64;
    let mut chance = |n: usize| {
        seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        (seed >> 33) as usize % n
    };
    for i in 0..120 {
        let mut b: Vec<u8> = (0..[8192, 32768, 49152, 1 << 17, 5000, 0x64200][i % 6]).map(|_| chance(256) as u8).collect();
        if i % 2 == 0 {
            let n = b.len().min(good.len());
            b[..n].copy_from_slice(&good[..n]);
            (0..400).for_each(|_| { let at = chance(n); b[at] = chance(256) as u8; });
        }
        let mapper = gear_core::cart::MAPPERS.get(chance(18)).map(|m| m.1);
        if let Ok(cart) = Cart::new(&b, ["x.gg", "x.sms", "x.sg", "x.bin"][i / 2 % 4]) {
            let mut c = Console::new(Arc::new(cart), None, Setup { mapper, ..Setup::default() });
            c.run(3_000_000);
            (0..4).for_each(|_| { c.run(c.board.now + 700_000); });
            c.compose();
            gear_core::inspect::hardware(&c);
            gear_core::inspect::sprites(&c);
        }
    }
}

// MARK: Consoles, and what's plugged in

/// Which kind of console it is can be told from a line that's sent out and read back.
#[test]
fn regions() {
    let program = " ld a, $F5\n out ($3F), a\n in a, ($DD)\n and $C0\n ld ($C010), a\n ld a, $55\n out ($3F), a\n in a, ($DD)\n and $C0\n ld ($C011), a\n reg 1, $E0\n ei";
    for (region, seen, rate) in [(Region::America, (0xC0, 0), 59.92), (Region::Europe, (0xC0, 0), 49.70), (Region::Japan, (0, 0), 59.92)] {
        let mut c = with(rom(program), "x.sms", Setup { region, ..Setup::default() });
        go(&mut c, 8);
        assert_eq!((ram(&c, 0x10), ram(&c, 0x11)), seen, "{region:?}");
        let (n, from) = (c.board.vdp.frame_number, c.board.now);
        go(&mut c, 100);
        let hz = (c.board.vdp.frame_number - n) as f64 * c.hz() as f64 / (c.board.now - from) as f64;
        assert!((hz - rate).abs() < 0.02, "{region:?}: {hz}");
        assert_eq!(c.board.pal(), region == Region::Europe);
    }
    // A Game Gear says in its own port.
    for (region, bit) in [(Region::America, 0x40), (Region::Japan, 0)] {
        let mut c = with(rom(" in a, (0)\n ld ($C010), a"), "x.gg", Setup { region, ..Setup::default() });
        go(&mut c, 8);
        assert_eq!(ram(&c, 0x10) & 0xC0, 0x80 | bit);
    }
}

#[test]
fn pads() {
    let program = " reg 1, $E0\n ei\nagain: in a, ($DC)\n ld ($C010), a\n in a, ($DD)\n ld ($C011), a\n in a, (0)\n ld ($C012), a\n jr again";
    let mut c = small(program);
    c.board.plug(0, 1, buttons(&["up", "right", "1"]).unwrap(), 0, 0);
    c.board.plug(1, 1, buttons(&["down", "left", "2", "reset"]).unwrap(), 0, 0);
    go(&mut c, 8);
    // (Nothing's held is all ones.) The second's is split between the two ports.
    assert_eq!((!ram(&c, 0x10) & 0xFF, !ram(&c, 0x11) & 0x0F), (0b1001_1001, 0b1001));
    // Pause interrupts, once for each time it's pressed.
    assert_eq!(ram(&c, 2), 0);
    for down in [1, 1, 0, 1] {
        c.board.plug(0, 1, if down != 0 { buttons(&["pause"]).unwrap() } else { 0 }, 0, 0);
        go(&mut c, 3);
    }
    assert_eq!(ram(&c, 2), 2);
    // Only the first Master System's reset button's looked at like this.
    let mut c = with(rom(program), "x.sms", Setup { model: Some(Model::Master1), ..Setup::default() });
    c.board.plug(0, 1, buttons(&["reset"]).unwrap(), 0, 0);
    go(&mut c, 8);
    assert_eq!(ram(&c, 0x11) & 0x10, 0);
    // And on a Game Gear, Start's in a port of its own and doesn't.
    let mut c = with(rom(program), "x.gg", Setup::default());
    c.board.plug(0, 1, buttons(&["start"]).unwrap(), 0, 0);
    go(&mut c, 8);
    assert_eq!((ram(&c, 0x12) & 0x80, ram(&c, 2)), (0, 0));
}

#[test]
fn a_paddle() {
    // Out of Japan it's asked for each half in turn.
    let half = |v: u8, at: u16| format!(" ld a, {v}\n out ($3F), a\n nop\n nop\n in a, ($DC)\n ld ({at}), a\n");
    let mut c = small(&format!("again: {}{} jr again", half(0xDD, 0xC010), half(0xFD, 0xC011)));
    c.board.plug(0, PADDLE, 0x10, 0xA7, 0);
    go(&mut c, 8);
    let mut v = [ram(&c, 0x10), ram(&c, 0x11)].map(|v| v & 15);
    v.sort();
    assert!(v == [7, 10] || v == [!10 & 15, !7 & 15] || v == [5, 8], "{v:?}");
    assert_eq!(ram(&c, 0x10) & 0x10, 0);
}

// MARK: The picture

#[test]
fn background_and_sprites() {
    // A character at the top left, one 2 along and 1 down that's in front of sprites, and one in the other palette; and a border.
    let map = " vram $3800\n put 1\n put 0\n vram $3800 + 68\n put 1\n put $10\n vram $3800 + 40\n put 1\n put 8\n reg 7, 1\n";
    let c = |list: &[(u8, u8)], more: &str| {
        let mut c = small(&format!("{map}{}{more}", sprites(list)));
        go(&mut c, 10);
        c
    };
    let v = c(&[(4, 1), (20, 4)], "");
    let (r, g) = (rgb6(RED), rgb6(GREEN));
    assert_eq!((dot(&v, 0, 1), dot(&v, 8, 1), dot(&v, 4, 1), dot(&v, 160, 1)), (r, g, g, g));
    // The second's behind the character that says so: it only shows where there's nothing else.
    assert_eq!((dot(&v, 20, 4), dot(&v, 20, 8), dot(&v, 24, 8), dot(&v, 27, 11), dot(&v, 28, 12)), (g, r, g, g, rgb6(0)));
    // Scrolled: along, and down. And the first column hidden, and the top two rows held still.
    let v = c(&[], " reg 8, 3\n reg 9, 5\n");
    assert_eq!((dot(&v, 2, 0), dot(&v, 3, 0), dot(&v, 10, 0), dot(&v, 11, 0)), (g, r, r, rgb6(0)));
    assert_eq!((dot(&v, 18, 2), dot(&v, 19, 3), dot(&v, 26, 10), dot(&v, 27, 10)), (rgb6(0), r, r, rgb6(0)));
    let v = c(&[], " reg 8, 3\n reg 0, $64\n");
    assert_eq!((dot(&v, 0, 0), dot(&v, 7, 8), dot(&v, 8, 0), dot(&v, 16, 8), dot(&v, 19, 8)), (g, g, rgb6(0), r, r));
}

/// Eight on a line, and it's said if there are more; and it's said if two of them touch.
#[test]
fn too_many_sprites() {
    let mut many: Vec<_> = (0..9).map(|i| (i * 20 + 8, 100)).collect();
    let mut c = small(&sprites(&many));
    go(&mut c, 10);
    assert_eq!((dot(&c, 150, 105), dot(&c, 170, 105)), (rgb6(GREEN), rgb6(0)));
    assert_eq!(ram(&c, 1) & 0x60, 0x40, "there were too many");
    many[8] = (30, 107);
    let mut c = small(&sprites(&many));
    go(&mut c, 10);
    assert_eq!(ram(&c, 1) & 0x60, 0x40, "a ninth's on one line, where it'd be touching the second if it were drawn");
    let mut c = small(&sprites(&[(100, 100), (107, 107)]));
    go(&mut c, 10);
    assert_eq!(ram(&c, 1) & 0x60, 0x20, "one dot's in both");
    let mut c = small(&sprites(&[(100, 100), (107, 108)]));
    go(&mut c, 10);
    assert_eq!(ram(&c, 1) & 0x60, 0);
    let mut c = small(&sprites(&many[..8]));
    go(&mut c, 10);
    assert_eq!(ram(&c, 1) & 0x60, 0);
}

/// Bigger ones: two characters each, or every dot four.
#[test]
fn sprite_sizes() {
    for (r1, w, h) in [(0xE0, 8, 8), (0xE2, 8, 16), (0xE1, 16, 16), (0xE3, 16, 32)] {
        let mut c = small(&format!("{} reg 1, {r1}", sprites(&[(50, 50)])));
        go(&mut c, 10);
        let wide = (0..256).filter(|x| dot(&c, *x, 52) == rgb6(GREEN)).count();
        let tall = (0..192).filter(|y| dot(&c, 52, *y) == rgb6(GREEN)).count();
        assert_eq!((wide, tall), (w, h), "{r1:02X}");
    }
}

#[test]
fn heights_and_colours() {
    // Three heights, but not on the first Master System.
    for (r1, height) in [(0xE0, 192), (0xF0, 224), (0xE8, 240)] {
        for model in [Model::Master2, Model::Master1] {
            let mut c = with(rom(&format!(" reg 0, 6\n reg 1, {r1}\n colour 0, 5\n ei")), "x.sms", Setup { model: Some(model), region: Region::Europe, ..Setup::default() });
            go(&mut c, 10);
            assert_eq!(c.board.vdp.frame.height, if model == Model::Master1 { 192 } else { height }, "{r1:02X} {model:?}");
        }
    }
    // The Game Gear has twelve bits to a colour, and shows the middle.
    let source = format!("{} colour 2, $A5C\n vram $3800 + (3 * 32 + 6) * 2\n put 1\n reg 1, $E0", shapes());
    let mut c = with(rom(&source), "x.gg", Setup::default());
    go(&mut c, 10);
    let f = &c.board.vdp.frame;
    assert_eq!((f.width, f.height, dot(&c, 0, 0), dot(&c, 8, 0)), (160, 144, rgb12(0xA5C), rgb12(0x300)));
}

#[test]
fn interrupts() {
    // One for each frame, at the end of the picture; and one for every 16 lines with that.
    let mut c = small(" reg 1, $E0\n ei");
    go(&mut c, 10);
    let n = ram(&c, 0);
    go(&mut c, 10);
    assert_eq!((ram(&c, 0).wrapping_sub(n), ram(&c, 1) & 0x80), (10, 0x80));
    let mut c = small(" reg 1, $E0\n reg 0, $14\n reg 10, 15\n ei");
    go(&mut c, 10);
    let n = ram(&c, 0);
    go(&mut c, 10);
    assert_eq!(ram(&c, 0).wrapping_sub(n), 130);
}

// MARK: Sound

/// How often it goes from below to above, and how loud each side is.
fn heard(c: &mut Console, n: u32) -> (f64, [f64; 2]) {
    c.board.sound.output.clear();
    go(c, n);
    let o = std::mem::take(&mut c.board.sound.output);
    let side = |i: usize| o.iter().skip(i).step_by(2).map(|v| *v as f64).collect::<Vec<_>>();
    let l = side(0);
    let r = side(1);
    let loud = |v: &[f64]| (v.iter().map(|x| x * x).sum::<f64>() / v.len() as f64).sqrt();
    let best = if loud(&l) > loud(&r) { &l } else { &r };
    let mean = best.iter().sum::<f64>() / best.len() as f64;
    let ups = best.windows(2).filter(|w| w[0] < mean && w[1] >= mean).count();
    (ups as f64 * 48000.0 / best.len() as f64, [loud(&l), loud(&r)])
}

#[test]
fn tones_and_sides() {
    // The clock, by 32, by 254: middle A, more or less.
    let a = " ld a, $8E\n out ($7F), a\n ld a, $0F\n out ($7F), a\n ld a, $90\n out ($7F), a\n";
    let mut c = small(a);
    go(&mut c, 10);
    let (hz, sides) = heard(&mut c, 60);
    assert!((hz - 440.4).abs() < 2.0 && (sides[0] - sides[1]).abs() < 1.0 && sides[0] > 500.0, "{hz} {sides:?}");
    // A Game Gear can have it on one side only.
    let mut c = with(rom(&format!("{a} ld a, $FE\n out (6), a")), "x.gg", Setup::default());
    go(&mut c, 10);
    let (_, sides) = heard(&mut c, 60);
    assert!(sides[0] > 500.0 && sides[1] < 5.0, "{sides:?}");
    // It's silenced, and it isn't there at all, and it's off.
    c.board.sound.muted = 1;
    go(&mut c, 60);
    let (_, sides) = heard(&mut c, 10);
    assert!(sides[0] < 5.0, "{sides:?}");
}

#[test]
fn fm() {
    // The unit's found by what's written to $F2 coming back, and only if it's there.
    let find = " ld a, 1\n out ($F2), a\n in a, ($F2)\n and 7\n ld ($C010), a\n";
    let f = |r: u8, v: u8| format!(" ld a, {r}\n out ($F0), a\n ld a, {v}\n nop\n out ($F1), a\n nop\n nop\n nop\n");
    // Middle A: 291 in block 4, by 49716 / 2^(19 - 4) (and it's the organ, more or less at full).
    let note = format!("{find}{}{}{}", f(0x30, 0x80), f(0x10, 0x22), f(0x20, 0x19));
    let mut c = small(&note);
    go(&mut c, 20);
    let (_, sides) = heard(&mut c, 30);
    assert!(ram(&c, 0x10) == 1 && sides[0] > 100.0, "{sides:?}");
    let v = gear_core::inspect::hardware(&c);
    println!("{}", v["sound"]);
    let mut c = with(rom(&note), "x.sms", Setup { fm: false, ..Setup::default() });
    go(&mut c, 20);
    assert!(ram(&c, 0x10) != 1 && heard(&mut c, 30).1[0] < 5.0);
}

/// Names from another assembler, for a ROM.
#[test]
fn symbols_from_files() {
    let dir = std::env::temp_dir().join(format!("macgear-symbols-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    std::fs::write(dir.join("a.sms"), rom(" call there\n jp done\nthere: ret")).unwrap();
    std::fs::write(dir.join("a.sym"), "; made up\n[labels]\n00:0106 Somewhere\n00:c010 Something\n\n[definitions]\n00000005 Five\n").unwrap();
    let mut s = Session::new(&json!({"path": dir.join("a.sms")})).unwrap();
    frames(&mut s, 5);
    assert_eq!(value(&mut s, "Somewhere & $FFFF"), 0x0106);
    assert_eq!(s.symbols.describe(place::PLACE), None);
    assert_eq!(place::logical(value(&mut s, "Something") as u32), 0xC010);
    ask(&mut s, "clear_symbols", Value::Null);
    assert!(s.command("evaluate", &json!({"expression": "Somewhere"})).is_err());
    std::fs::remove_dir_all(dir).unwrap();
}
