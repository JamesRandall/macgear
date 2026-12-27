//! A Z80 assembler: enough for patching a program as it runs, and for
//! writing whole ones. It takes the usual directives with or without a dot
//! before them, and enough of what WLA-DX adds (banks and slots, macros,
//! `-` and `+` for labels, `:label` for its bank, the headers) that a good
//! many of the programs people have written for these machines will do.
//!
//! What it makes of a source file is a cartridge.

use crate::cart::{System, BANK};
use crate::expr::{self, Nothing, Scope};
use crate::place;
use crate::z80dis as disasm;
use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::sync::OnceLock;

#[derive(Clone, Debug)]
pub struct Line {
    pub address: u32,
    pub bytes: Vec<u8>,
    pub source: String,
    /// Which of the files, and its line in it.
    pub file: usize,
    pub line: u32,
}

#[derive(Default, Debug)]
pub struct Program {
    pub lines: Vec<Line>,
    /// Name, value, and whether it's somewhere rather than a number.
    pub labels: Vec<(String, u32, bool)>,
    pub files: Vec<String>,
    pub title: String,
    pub author: String,
    pub about: String,
    pub version: u16,
    /// Which machine it's for, if it says.
    pub system: Option<System>,
    fill: u8,
    /// It has a header of its own, and doesn't want another.
    own_header: bool,
    /// How much room it says there is.
    size: usize,
}

struct Form {
    operands: Vec<String>,
    prefix: Vec<u8>,
    op: u8,
}

/// Every instruction, by its name.
fn forms() -> &'static HashMap<String, Vec<Form>> {
    static F: OnceLock<HashMap<String, Vec<Form>>> = OnceLock::new();
    F.get_or_init(|| {
        let mut m: HashMap<String, Vec<Form>> = HashMap::new();
        let mut add = |t: String, prefix: &[u8], op: u8| {
            if t.is_empty() {
                return;
            }
            let (n, o) = t.split_once(' ').unwrap_or((&t, ""));
            let operands: Vec<String> = o.split(',').filter(|s| !s.is_empty()).map(String::from).collect();
            let v = m.entry(n.into()).or_default();
            // (The first way to write each is the usual one.)
            if !v.iter().any(|f| f.operands == operands) {
                v.push(Form { operands, prefix: prefix.to_vec(), op });
            }
        };
        for op in 0..=255u8 {
            if !matches!(op, 0xCB | 0xDD | 0xED | 0xFD) {
                add(disasm::main(op), &[], op);
            }
        }
        for op in 0..=255u8 {
            add(disasm::cb(op), &[0xCB], op);
            add(disasm::ed(op), &[0xED], op);
        }
        for (p, r) in [(0xDD, "ix"), (0xFD, "iy")] {
            for op in 0..=255u8 {
                if !matches!(op, 0xCB | 0xDD | 0xED | 0xFD) {
                    if let Some(t) = disasm::indexed(op, r) {
                        add(t, &[p], op);
                    }
                }
                add(disasm::indexed_cb(op, r), &[p, 0xCB], op);
            }
        }
        m
    })
}

struct Labels<'a> {
    pass: &'a Pass<'a>,
    guess: bool,
}
impl Scope for Labels<'_> {
    fn name(&self, n: &str) -> Option<i64> {
        let p = self.pass;
        if n == "$" {
            return Some(p.here as i64);
        }
        if let Some(l) = p.find(n) {
            return Some(p.labels[&l].0);
        }
        // How far it is from a label to the next one that isn't inside it, or the end of its section.
        if let Some(k) = n.strip_prefix("_sizeof_").and_then(|n| p.find(n)) {
            let (at, bank, _) = p.labels[&k];
            return p.labels.iter().filter(|(n, l)| l.2 && l.1 == bank && l.0 > at && !n.contains('.')).map(|x| x.1.0).min().map(|e| e - at);
        }
        // (Not registers: `a` and `hl` are never what's meant.)
        if REGISTERS.contains(&n.to_lowercase().as_str()) {
            return None;
        }
        if let Some(v) = crate::names::address(n) {
            return Some(v as i64);
        }
        self.pass.outer.name(n).map(|v| if v as u32 & place::PLACE != 0 { place::logical(v as u32) as i64 } else { v }).or(if self.guess { Some(p.here as i64) } else { None })
    }
    fn read(&self, a: u32, bytes: u32) -> u32 {
        self.pass.outer.read(a, bytes)
    }
    fn part(&self, f: &str, v: i64) -> Option<i64> {
        Some(match f { "low" => v & 0xFF, "high" => v >> 8 & 0xFF, "page" => v >> 13 & 7, _ => v >> 14 & 0xFF })
    }
}

/// A line without its comment.
fn strip(l: &str) -> &str {
    let mut quote = None;
    for (i, c) in l.char_indices() {
        match (quote, c) {
            (None, ';') => return &l[..i],
            (None, '"') => quote = Some('"'),
            // (Not the one in AF'.)
            (None, '\'') if !l[..i].to_lowercase().ends_with("af") => quote = Some('\''),
            (Some(q), c) if q == c => quote = None,
            _ => {}
        }
    }
    l
}

/// Splits at commas that aren't in quotes or brackets.
fn split(s: &str) -> Vec<String> {
    let (mut out, mut depth, mut quote) = (vec![String::new()], 0, None);
    for c in s.chars() {
        match (quote, c) {
            (Some(q), _) => {
                if q == c {
                    quote = None;
                }
            }
            (None, '"') => quote = Some('"'),
            (None, '\'') if !out.last().unwrap().to_lowercase().ends_with("af") => quote = Some('\''),
            (None, '(' | '[') => depth += 1,
            (None, ')' | ']') => depth -= 1,
            (None, ',') if depth == 0 => {
                out.push(String::new());
                continue;
            }
            _ => {}
        }
        out.last_mut().unwrap().push(c);
    }
    let out: Vec<String> = out.into_iter().map(|s| s.trim().to_string()).collect();
    if out == [""] { vec![] } else { out }
}

/// Whether brackets go all round it.
fn bracketed(s: &str) -> Option<&str> {
    let inner = s.strip_prefix('(')?.strip_suffix(')')?;
    let mut d = 0;
    for c in inner.chars() {
        d += (c == '(') as i32 - (c == ')') as i32;
        if d < 0 {
            return None;
        }
    }
    Some(inner)
}

const REGISTERS: [&str; 24] = ["a", "b", "c", "d", "e", "h", "l", "f", "i", "r", "af", "bc", "de", "hl", "sp", "ix", "iy", "ixh", "ixl", "iyh", "iyl", "nz", "nc", "af'"];

fn instruction(name: &str, operands: &[String], here: u16, labels: &Labels) -> Result<Vec<u8>, String> {
    // (Some leave out the brackets round a port.)
    if let ("in", [a, port]) | ("out", [port, a]) = (name, operands) {
        let l = port.trim().to_lowercase();
        if a.trim().eq_ignore_ascii_case("a") && !l.starts_with('(') && !REGISTERS.contains(&l.as_str()) {
            let port = format!("({port})");
            return instruction(name, &if name == "in" { [a.clone(), port] } else { [port, a.clone()] }, here, labels);
        }
    }
    let list = forms().get(name).ok_or(format!("There’s no instruction “{name}”."))?;
    let plain = |s: &String| {
        let s: String = s.chars().filter(|c| !c.is_whitespace()).collect::<String>().to_lowercase();
        let s = s.replace("hx", "ixh").replace("lx", "ixl").replace("hy", "iyh").replace("ly", "iyl");
        if s == "(ix)" || s == "(iy)" { s.replace(')', "+0)") } else { s }
    };
    let mut o: Vec<String> = operands.to_vec();
    match (name, o.len()) {
        ("add" | "adc" | "sbc", 1) => o.insert(0, "a".into()),
        ("sub" | "and" | "or" | "xor" | "cp", 2) if plain(&o[0]) == "a" => {
            o.remove(0);
        }
        ("jp", 1) if matches!(plain(&o[0]).as_str(), "hl" | "ix" | "iy") => o[0] = format!("({})", o[0]),
        ("jp", 1) if matches!(plain(&o[0]).as_str(), "(ix+0)" | "(iy+0)") => {}
        ("ex", 2) if plain(&o[0]) == "hl" => o.swap(0, 1),
        _ => {}
    }
    let lower: Vec<String> = o.iter().map(plain).collect();
    let mut problem = None;
    'forms: for f in list {
        if f.operands.len() != o.len() {
            continue;
        }
        let (mut d, mut tail) = (None, vec![]);
        for (p, (text, l)) in f.operands.iter().zip(o.iter().zip(&lower)) {
            if p == l || (name == "jp" && l.trim_end_matches("+0)") == p.trim_end_matches(')') && p.starts_with("(i")) {
                continue;
            }
            let fixed = expr::eval(&p.replace('&', "$"), &Nothing).ok().filter(|_| !p.contains('*'));
            let (want, inner) = if let Some(v) = fixed {
                // BIT, IM and RST have their numbers in the opcode.
                if REGISTERS.contains(&l.as_str()) || expr::eval(text, labels) != Ok(v) {
                    continue 'forms;
                }
                continue;
            } else if p.ends_with("+$)") {
                let r = &p[1..3];
                let inner = match bracketed(l) {
                    Some(i) if i.starts_with(r) && i[2..].starts_with(['+', '-']) => i,
                    _ => continue 'forms,
                };
                ('$', format!("0{}", &inner[2..]))
            } else if let Some(k) = bracketed(p) {
                match (k, bracketed(text)) {
                    ("*" | "@", Some(i)) if !REGISTERS.contains(&i.trim().to_lowercase().as_str()) && !(i.trim().len() > 2 && matches!(&l[1..3], "ix" | "iy") && l[3..].starts_with(['+', '-'])) => (k.chars().next().unwrap(), i.into()),
                    _ => continue 'forms,
                }
            } else if matches!(p.as_str(), "*" | "@" | "~") {
                if REGISTERS.contains(&l.as_str()) || bracketed(text).is_some() {
                    continue 'forms;
                }
                (p.chars().next().unwrap(), text.clone())
            } else {
                continue 'forms;
            };
            let v = match expr::eval(&inner, labels) {
                Ok(v) => v as i32,
                Err(e) => {
                    problem = Some(e);
                    continue 'forms;
                }
            };
            let byte = |v: i32| if labels.guess || (-128..256).contains(&v) { Ok(v as u8) } else { Err(format!("{v} is too big for a byte.")) };
            match want {
                '@' if labels.guess || (-32768..65536).contains(&v) => tail.extend((v as u16).to_le_bytes()),
                '@' => return Err(format!("{v} is too big.")),
                '~' => {
                    let r = v - here as i32 - 2;
                    if !labels.guess && !(-128..128).contains(&r) {
                        return Err(format!("That’s too far for {}: use {}.", name.to_uppercase(), if name == "jr" { "JP" } else { "DEC B and JP NZ" }));
                    }
                    tail.push(r as u8);
                }
                '$' if labels.guess || (-128..128).contains(&v) => d = Some(v as u8),
                '$' => return Err(format!("{v} is too far from the index register.")),
                _ => tail.push(byte(v)?),
            }
        }
        let mut b = f.prefix.clone();
        let late = b.len() == 2;
        if !late {
            b.push(f.op);
        }
        b.extend(d.or(late.then_some(0)));
        if late {
            b.push(f.op);
        }
        b.extend(tail);
        return Ok(b);
    }
    Err(problem.unwrap_or(format!("{} can’t be used that way.", name.to_uppercase())))
}

#[derive(Clone)]
struct Source {
    text: String,
    file: usize,
    line: u32,
}

/// A file's lines, without what's between /* and */, and with those that go on after a \ in one.
fn plain_lines(t: &str) -> Vec<String> {
    let mut out: Vec<String> = vec![];
    let mut on: Option<usize> = None;
    for (i, mut l) in without_comments(t).into_iter().enumerate() {
        let more = strip(&l).trim_end().ends_with('\\');
        if more {
            l = strip(&l).trim_end().trim_end_matches('\\').into();
        }
        match on {
            Some(k) => {
                out[k] += &l;
                out.push(String::new());
            }
            None => out.push(l),
        }
        on = more.then_some(on.unwrap_or(i));
    }
    out
}
fn without_comments(t: &str) -> Vec<String> {
    let mut inside = false;
    t.lines().map(|l| {
        let mut out = String::new();
        let mut rest = l;
        loop {
            if inside {
                let Some(i) = rest.find("*/") else { return out };
                (rest, inside) = (&rest[i + 2..], false);
            }
            match rest.find("/*").filter(|i| *i < strip(rest).len() && !rest[..*i].contains('"')) {
                Some(i) => {
                    out += &rest[..i];
                    (rest, inside) = (&rest[i + 2..], true);
                }
                None => return out + rest,
            }
        }
    }).collect()
}

/// Splits what's in a list with only spaces between, as some do: `$00 $3F` or `30 $00`.
fn split_loose(s: &str) -> Vec<String> {
    split(s).into_iter().flat_map(|a| {
        let c: Vec<char> = a.chars().collect();
        let (mut out, mut from, mut quote) = (vec![], 0, None);
        let whole = |c: char| c.is_ascii_alphanumeric() || "_.\"')$@".contains(c);
        for i in 0..c.len() {
            match (quote, c[i]) {
                (Some(q), x) if q == x => quote = None,
                (None, '"' | '\'') => quote = Some(c[i]),
                (None, x) if x.is_whitespace() && i > from => {
                    let before = c[from..i].iter().rev().find(|c| !c.is_whitespace());
                    let after = c[i..].iter().find(|c| !c.is_whitespace());
                    let start = |c: char| c.is_ascii_alphanumeric() || "_.\"'$@%(".contains(c);
                    if before.is_some_and(|c| whole(*c) && *c != '$') && after.is_some_and(|c| start(*c)) && !(after == Some(&'%') && c[i..].iter().filter(|c| !c.is_whitespace()).nth(1).is_none_or(|c| !matches!(c, '0' | '1'))) {
                        out.push(c[from..i].iter().collect::<String>().trim().to_string());
                        from = i;
                    }
                }
                _ => {}
            }
        }
        out.push(c[from..].iter().collect::<String>().trim().to_string());
        out
    }).collect()
}

fn beside(path: &str, name: &str) -> PathBuf {
    Path::new(path).parent().unwrap_or(Path::new("")).join(name.replace('\\', "/"))
}

const DIRECTIVES: &[&str] = &[
    "org", "orga", "equ", "db", "defb", "dm", "defm", "byte", "text", "dw", "defw", "word", "ds", "defs", "dsb", "dsw", "rmem", "align", "incbin", "include", "if", "ifdef", "ifndef", "ifeq", "ifneq", "elif", "else", "endif", "repeat", "rept", "rend", "endr", "macro", "endm", "end", "nolist", "list", "bank",
    "slot", "define", "def", "redefine", "redef", "undef", "undefine", "enum", "ende", "ramsection", "section", "ends", "asciitable", "enda", "asc", "memorymap", "endme", "rombankmap", "endro", "emptyfill", "title", "author", "about", "system", "sdsctag", "smstag", "smsheader", "endsms", "computesmschecksum",
    "computechecksum", "noheader", "export", "globl", "outname", "name", "print", "printt", "printv", "fail", "bankheader", "endb", "background", "unbackground", "wdc", "dbm", "incdir", "input", "output", "nowdc", "8bit", "16bit", "struct", "endst", "dl", "dd", "tile", "dots", "instanceof", "block", "dstruct", "ifgr", "ifge", "ifle", "ifgreq", "ifleeq", "ifdefm", "ifndefm", "snesheader",
];
/// The ones that mean something with nothing after them: any other with a colon's a label.
const ALONE: [&str; 11] = ["else", "endif", "rend", "endr", "endm", "end", "ende", "ends", "endb", "list", "nolist"];

fn directive(w: &str) -> bool {
    DIRECTIVES.contains(&w)
}
/// Whether a word's one just as it is: without a dot, only the ones everybody has are.
fn directive_word(w: &str) -> bool {
    let w = w.to_lowercase();
    w.strip_prefix('.').map_or_else(|| directive(&w) && !DOTTED.contains(&w.as_str()), directive)
}
/// The ones that are likelier to be a name if they haven't got a dot.
const DOTTED: [&str; 19] = ["section", "bank", "slot", "input", "output", "name", "system", "author", "about", "print", "fail", "struct", "block", "tile", "dots", "background", "export", "asc", "outname"];

/// What starts the names of the ends of sections, which aren't anybody's.
const END: char = '\u{1}';

/// What a label's worth, which 16K bank it's in, and whether it's somewhere rather than a number.
type Label = (i64, u32, bool);

#[derive(Default, Clone, PartialEq)]
struct Sections {
    ends: HashMap<u32, u32>,
    /// Which bank each is in, how big it is, whether it could be in any, and what its address has to be a multiple of. The biggest go first, as WLA-DX has them.
    list: Vec<(u32, u32, bool, u32)>,
    /// How big each list of what's in memory was.
    memory: Vec<u32>,
}

struct Pass<'a> {
    out: Program,
    outer: &'a dyn Scope,
    labels: HashMap<String, Label>,
    /// Every way of writing each name with its capitals, by it without them.
    lower: HashMap<String, String>,
    /// Where the `-`s and `+`s are, by how far through the source they were, from this time through and the last.
    nameless: HashMap<String, Vec<(u32, i64)>>,
    nameless_was: HashMap<String, Vec<(u32, i64)>>,
    macros: HashMap<String, (Vec<String>, Vec<Source>)>,
    seen: HashSet<String>,
    here: u16,
    /// Where what's at `from` goes: a place, for one that's told where; or how far into the ROM.
    base: u32,
    from: u16,
    /// It's going somewhere already there, not into a ROM of its own.
    patch: bool,
    /// The last main label, for local ones.
    parent: String,
    guess: bool,
    step: u32,
    ifs: Vec<(bool, bool)>,
    slots: HashMap<u32, u16>,
    sizes: Vec<u32>,
    letters: Option<Box<[u8; 256]>>,
    expansions: u32,
    total: usize,
    done: bool,
    depth: u32,
    /// In a list of what memory's for: nothing goes in the ROM.
    listing: Option<(u16, u32, u16)>,
    blocks: Vec<(String, u16)>,
    structs: HashMap<String, (i64, Vec<(String, i64)>)>,
    /// Sections that can go anywhere go after everything that can't: where that is in each bank, and how big each was, from the last time through.
    sections: Sections,
    sections_was: Sections,
    /// What to go back to at the end of one of those, and which it is and where it started.
    section: Option<(u16, u32, u16, usize, u16)>,
}

pub fn assemble(text: &str, at: u32, outer: &dyn Scope) -> Result<Program, String> {
    settle(text, "", Some(at), outer)
}
pub fn assemble_file(path: &Path) -> Result<Program, String> {
    let b = std::fs::read(path).map_err(|e| format!("“{}” can’t be read: {e}.", path.display()))?;
    settle(&String::from_utf8_lossy(&b), &path.to_string_lossy(), None, &Nothing)
}

fn settle(text: &str, path: &str, at: Option<u32>, outer: &dyn Scope) -> Result<Program, String> {
    let source: Vec<Source> = plain_lines(text).into_iter().enumerate().map(|(i, l)| Source { text: l, file: 0, line: i as u32 + 1 }).collect();
    let mut labels = HashMap::new();
    let mut lower = HashMap::new();
    let mut nameless = HashMap::new();
    let mut sections = Sections::default();
    // Until the labels settle, then once more to be strict.
    let mut settled = false;
    for pass in 0..24 {
        let from = at.map_or(0, place::logical);
        let before: HashMap<String, Label> = std::mem::take(&mut labels);
        let mut p = Pass {
            out: Program { files: vec![path.into()], fill: 0xFF, ..Program::default() }, outer, labels: before.clone(), lower: std::mem::take(&mut lower), nameless: HashMap::new(), nameless_was: std::mem::take(&mut nameless), macros: HashMap::new(), seen: HashSet::new(), here: from, base: at.unwrap_or(0), from,
            patch: at.is_some(), parent: String::new(), guess: !settled, step: 0, ifs: vec![], slots: HashMap::new(), sizes: vec![], letters: None, expansions: 0, total: 0, done: false, depth: 0, listing: None, blocks: vec![], structs: HashMap::new(), sections: Sections::default(), sections_was: std::mem::take(&mut sections), section: None,
        };
        p.lines(&source)?;
        if !p.ifs.is_empty() {
            return Err("There’s an IF with no ENDIF.".into());
        }
        let same = before == p.labels && p.sections == p.sections_was;
        (labels, lower, nameless, sections) = (p.labels, p.lower, p.nameless, p.sections);
        if !settled || !same {
            settled = same && pass > 1;
            continue;
        }
        {
            let mut out = p.out;
            let base = p.base;
            out.labels = labels.into_iter().filter(|l| !l.0.starts_with(END) && (0..0x1_0000).contains(&l.1.0)).map(|(n, (v, bank, is))| {
                let a = v as u16;
                (n, if !is { v as u32 } else if at.is_some() { let _ = base; along(at.unwrap(), a) } else if a >= 0xC000 { place::at(place::RAM | a as u32 & 0x1FFF, a) } else { place::at(bank << 14 | a as u32 & 0x3FFF, a) }, is)
            }).collect();
            out.labels.sort_by(|a, b| (a.1, &a.0).cmp(&(b.1, &b.0)));
            return Ok(out);
        }
    }
    Err("The labels won’t settle: something depends on itself.".into())
}
/// Somewhere near a place, at another address.
fn along(at: u32, a: u16) -> u32 {
    if at & place::PLACE == 0 { a as u32 } else { place::at(place::physical(at).wrapping_add(a.wrapping_sub(place::logical(at)) as i16 as u32), a) }
}

impl Pass<'_> {
    /// A label's name as it's kept: ones that start with a dot, a line or an @ belong to the last that didn't.
    fn key(&self, n: &str) -> String {
        if n.starts_with(['.', '_', '@']) && !n.starts_with("__") && !self.parent.is_empty() { format!("{}.{}", self.parent, n.trim_start_matches(['.', '_', '@'])) } else { n.into() }
    }
    /// The label that's meant, if there is one: just as it's written, or never mind its capitals.
    fn find(&self, n: &str) -> Option<String> {
        for k in [self.key(n), n.to_string(), n.replace('@', "."), n.replace("._", "."), format!("{}.{n}", self.parent)] {
            if self.labels.contains_key(&k) {
                return Some(k);
            }
            if let Some(k) = self.lower.get(&k.to_lowercase()) {
                return Some(k.clone());
            }
        }
        None
    }
    fn label(&mut self, name: &str, v: Label) -> Result<(), String> {
        let k = self.key(name);
        if v.2 && !self.seen.insert(k.clone()) && self.depth < 100 {
            return Err(format!("“{name}” is there twice."));
        }
        self.lower.entry(k.to_lowercase()).or_insert(k.clone());
        self.labels.insert(k, v);
        Ok(())
    }
    /// Which of the ROM's 16K banks it's putting things in.
    fn bank(&self) -> u32 {
        if self.patch || self.here >= 0xC000 { 0 } else { (self.base + self.here.wrapping_sub(self.from) as u32) >> 14 }
    }
    /// Where what's next goes, as a place.
    fn at(&self) -> u32 {
        if self.patch {
            along(self.base, self.here)
        } else if self.here >= 0xC000 {
            place::at(place::RAM | self.here as u32 & 0x1FFF, self.here)
        } else {
            place::at(self.base + self.here.wrapping_sub(self.from) as u32, self.here)
        }
    }

    /// Puts WLA-DX's ways of saying things as numbers.
    fn plain(&self, e: &str) -> Result<String, String> {
        let e = e.trim();
        if !e.is_empty() && (e.chars().all(|c| c == '-') || e.chars().all(|c| c == '+')) {
            // The nearest `-` before, or `+` after.
            let found = if e.starts_with('-') { self.nameless.get(e).and_then(|l| l.last()) } else { self.nameless_was.get(e).and_then(|l| l.iter().find(|x| x.0 > self.step)) };
            return match found {
                Some(v) => Ok(v.1.to_string()),
                None if self.guess => Ok(self.here.to_string()),
                None => Err(format!("There’s no “{e}” that way.")),
            };
        }
        // A byte of an address: of what's in the brackets that follow, or if there aren't any, of everything.
        let whole = |r: &str| {
            let mut depth = 0;
            !r.trim_start().starts_with('(') || r.trim().char_indices().find(|c| { depth += (c.1 == '(') as i32 - (c.1 == ')') as i32; depth == 0 }).is_none_or(|c| c.0 + 1 == r.trim().len())
        };
        for (c, name) in [('<', "low"), ('>', "high")] {
            if let Some(r) = e.strip_prefix(c).filter(|r| !r.starts_with(c) && whole(r)) {
                return Ok(format!("{name}({})", self.plain(r)?));
            }
        }
        let mut out = String::new();
        let b: Vec<char> = e.chars().collect();
        let word = |c: char| c.is_ascii_alphanumeric() || "_.@".contains(c);
        let mut i = 0;
        while i < b.len() {
            let c = b[i];
            if (c == '"' || c == '\'') && !out.to_lowercase().ends_with("af") {
                let end = (i + 1..b.len()).find(|k| b[*k] == c).unwrap_or(b.len() - 1);
                let length = b[end + 1..].iter().take(7).collect::<String>().eq_ignore_ascii_case(".length");
                if length { out += &(end - i - 1).to_string() } else { out.extend(&b[i..=end]) }
                i = end + 1 + if length { 7 } else { 0 };
                continue;
            }
            // The same, inside something: up to the end of the brackets it's in.
            if matches!(c, '<' | '>') && b.get(i + 1) != Some(&c) && (out.trim().is_empty() || out.trim_end().ends_with(['(', '|', '&', '+', ','])) {
                let own = b[i + 1..].iter().find(|c| **c != ' ') == Some(&'(');
                let mut depth = 0;
                let end = (i + 1..b.len()).find(|k| {
                    depth += (b[*k] == '(') as i32 - (b[*k] == ')') as i32;
                    depth < own as i32 && (!own || b[*k] == ')')
                }).map_or(b.len(), |k| k + own as usize);
                out += &self.plain(&b[i..end].iter().collect::<String>())?;
                i = end;
                continue;
            }
            let bank_of = c == ':' && b.get(i + 1).is_some_and(|c| c.is_ascii_alphabetic() || "_.@".contains(*c)) && out.trim_end().chars().last().is_none_or(|c| "(+-*/,&|".contains(c));
            if bank_of || word(c) {
                let from = i + bank_of as usize;
                let end = (from..b.len()).find(|k| !word(b[*k])).unwrap_or(b.len());
                let w: String = b[from..end].iter().collect();
                if matches!(w.as_str(), "_f" | "_b") && self.find(&w).is_none() {
                    let v = if w == "_b" { self.nameless.get("__").and_then(|l| l.last()) } else { self.nameless_was.get("__").and_then(|l| l.iter().find(|x| x.0 > self.step)) };
                    out += &match v {
                        Some(v) => v.1,
                        None if self.guess => self.here as i64,
                        None => return Err(format!("There’s no “__” that way from “{w}”.")),
                    }.to_string();
                } else if bank_of {
                    out += &self.bank_of(&w)?.to_string();
                } else if w.eq_ignore_ascii_case("bank") && b.get(end) == Some(&'(') {
                    let close = (end..b.len()).find(|k| b[*k] == ')').ok_or("There’s a bracket missing.")?;
                    out += &self.bank_of(b[end + 1..close].iter().collect::<String>().trim())?.to_string();
                    i = close + 1;
                    continue;
                } else if w.len() > 1 && w.starts_with(|c: char| c.is_ascii_digit()) && w.ends_with(['h', 'H']) && w[..w.len() - 1].chars().all(|c| c.is_ascii_hexdigit()) && !out.ends_with(['$', '&', '%']) {
                    out += &format!("${}", &w[..w.len() - 1]);
                } else {
                    out += &w;
                }
                i = end;
                continue;
            }
            // (Between two things, ~ is their XOR.)
            let between = c == '~' && out.trim_end().ends_with(|c: char| c.is_ascii_alphanumeric() || "_)".contains(c));
            out.push(if between { '^' } else { c });
            i += 1;
        }
        Ok(out)
    }
    fn bank_of(&self, n: &str) -> Result<u32, String> {
        match self.find(n) {
            Some(k) => Ok(self.labels[&k].1),
            None if self.guess => Ok(0),
            None => Err(format!("There’s nothing called “{n}”.")),
        }
    }
    fn value(&self, e: &str) -> Result<i64, String> {
        expr::eval(&self.plain(e)?, &Labels { pass: self, guess: self.guess })
    }

    /// The lines from one that starts a block to the one that ends it, which might have others like it inside.
    fn block(source: &[Source], from: usize, starts: &[&str], ends: &[&str]) -> Option<usize> {
        let mut depth = 0;
        for (i, s) in source.iter().enumerate().skip(from) {
            let t = strip(&s.text).trim().trim_start_matches('.').to_lowercase();
            let w = t.split(|c: char| c.is_whitespace() || c == '(').next().unwrap_or("");
            if starts.contains(&w) {
                depth += 1;
            } else if ends.contains(&w) {
                if depth == 0 {
                    return Some(i);
                }
                depth -= 1;
            }
        }
        None
    }

    fn lines(&mut self, source: &[Source]) -> Result<(), String> {
        let mut i = 0;
        while i < source.len() && !self.done {
            let s = &source[i];
            i += 1;
            self.step += 1;
            let r = self.line(source, &mut i);
            r.map_err(|e| {
                // (What went wrong in something that was brought in says where already.)
                if e.contains(", line ") || e.starts_with("Line ") {
                    return e;
                }
                let f = Path::new(&self.out.files[s.file]).file_name().map(|f| format!("{}, line {}", f.to_string_lossy(), s.line));
                format!("{}: {e}", f.unwrap_or(format!("Line {}", s.line)))
            })?;
        }
        Ok(())
    }

    /// Where a section that can go anywhere will: in this bank, or in the first with room.
    fn section(&mut self, anywhere: bool, align: u32) {
        let back = (self.here, self.base, self.from);
        let was = &self.sections_was;
        let n = self.sections.list.len();
        let size = was.list.get(n).map_or(0, |s| s.1);
        let end = |b: u32| was.ends.get(&b).copied().unwrap_or(0);
        // (The biggest first, then in the order they're in.)
        let mut order: Vec<usize> = (0..was.list.len()).collect();
        order.sort_by_key(|i| std::cmp::Reverse(was.list[*i].1));
        // Where this one goes in a bank, after all that go before it; and all the bank's own go before any that could be anywhere.
        let place = |b: u32| {
            let mut at = end(b);
            for any in [false, true] {
                for &i in order.iter().filter(|i| was.list[**i].0 == b && was.list[**i].2 == any || **i == n && any == anywhere) {
                    let s = was.list[i];
                    at = at.next_multiple_of(s.3.max(1));
                    if i == n {
                        return at;
                    }
                    at += s.1;
                }
            }
            at.next_multiple_of(align)
        };
        let mut bank = self.base >> 14;
        if anywhere {
            // (Those that were in a bank stay there if they still fit, so that it settles.)
            let from = was.list.get(n).map_or(0, |s| s.0);
            bank = (from..256).find(|b| place(*b) + size <= if *b == 1 { 0x3FE0 } else { 0x4000 }).unwrap_or(255);
            // (The first two are where they look as if they are.)
            self.from = if bank < 2 { (bank as u16) << 14 } else { 0x8000 };
            self.base = bank << 14;
        }
        let at = place(bank);
        self.here = (self.from & 0xC000).wrapping_add(at as u16);
        self.sections.list.push((bank, 0, anywhere, align));
        self.section = Some((back.0, back.1, back.2, n, self.here));
    }

    fn put(&mut self, s: &Source, bytes: Vec<u8>, shown: &mut bool) -> Result<(), String> {
        self.total += bytes.len();
        if self.total > 4 << 20 {
            return Err("There’s more than fits on a cartridge.".into());
        }
        let n = bytes.len();
        let memory = !self.patch && self.here >= 0xC000 || self.listing.is_some();
        if memory && self.listing.is_none() && bytes.iter().any(|b| *b != 0) {
            return Err("That’s in memory, which has nothing in it when the program starts.".into());
        }
        if !self.patch && !memory && self.section.is_none() && n > 0 {
            let end = self.base + self.here.wrapping_sub(self.from) as u32 + n as u32;
            for b in (end - n as u32) >> 14..=(end - 1) >> 14 {
                let e = self.sections.ends.entry(b).or_default();
                *e = (*e).max((end - (b << 14)).min(0x4000));
            }
        }
        if !self.patch && !memory && self.here as usize + n > 0xC000 {
            return Err("There’s more than fits in this bank.".into());
        }
        let source = if *shown { String::new() } else { s.text.clone() };
        *shown = true;
        self.out.lines.push(Line { address: self.at(), bytes: if memory { vec![] } else { bytes }, source, file: s.file, line: s.line });
        self.here = self.here.wrapping_add(n as u16);
        Ok(())
    }

    fn line(&mut self, source: &[Source], i: &mut usize) -> Result<(), String> {
        let s = source[*i - 1].clone();
        let mut rest = strip(&s.text).trim();
        let mut shown = false;
        let mut labelled = false;
        let running = |p: &Self| p.ifs.iter().all(|f| f.0);
        // A label that's only a direction.
        let n = rest.find(|c| c != '-').unwrap_or(rest.len()).max(rest.find(|c| c != '+').unwrap_or(rest.len()));
        if n > 0 && (n == rest.len() || rest[n..].starts_with([' ', '\t', ':'])) {
            if running(self) {
                self.nameless.entry(rest[..n].into()).or_default().push((self.step, self.here as i64));
            }
            rest = rest[n..].trim_start_matches(':').trim_start();
            labelled = true;
        }
        if rest.strip_prefix("__").is_some_and(|r| r.is_empty() || r.starts_with([':', ' '])) {
            if running(self) {
                self.nameless.entry("__".into()).or_default().push((self.step, self.here as i64));
            }
            rest = rest[2..].trim_start_matches(':').trim_start();
        }
        // A line can have several, with colons between.
        loop {
            let word_end = rest.find(|c: char| !(c.is_ascii_alphanumeric() || "_.@'".contains(c))).unwrap_or(rest.len());
            let word = &rest[..word_end];
            if word.is_empty() {
                if rest.starts_with(':') {
                    rest = rest[1..].trim();
                    continue;
                }
                if rest.is_empty() || !running(self) {
                    return Ok(());
                }
                return Err(format!("“{rest}” doesn’t make sense."));
            }
            let lower = word.to_lowercase();
            let bare = lower.strip_prefix('.').unwrap_or(&lower).to_string();
            let after = rest[word_end..].trim_start();
            let after_word = after.split(|c: char| c.is_whitespace() || c == '(').next().unwrap_or("").to_lowercase();
            let after_word = after_word.trim_start_matches('.');
            // (`text:` is a label, though TEXT with something after it is DB.)
            let is_label = after.starts_with(':') && !word.starts_with('.') && !ALONE.contains(&bare.as_str()) && directive(&bare) || after_word == "equ" || after.starts_with('=') && !after.starts_with("==");
            let known = directive_word(word) || !word.starts_with('.') && forms().contains_key(&lower) || self.macros.contains_key(&lower);
            if !known || is_label && !(directive(&bare) && word.starts_with('.')) {
                if !running(self) {
                    return Ok(());
                }
                if after_word == "instanceof" {
                    let w: Vec<&str> = after.split_whitespace().collect();
                    let kind = w.get(1).ok_or("An instance of what?")?;
                    let n = w.get(2).map_or(Ok(None), |n| self.value(n).map(Some))?;
                    self.instance(word, kind, n)?;
                    return self.put(&s, vec![], &mut shown);
                }
                if after_word == "equ" || after.starts_with('=') {
                    let e = if after.starts_with('=') { &after[1..] } else { &after[after.to_lowercase().find("equ").unwrap() + 3..] };
                    let v = self.value(e)?;
                    self.label(word, (v, 0, false))?;
                    return Ok(());
                }
                let starts = after.trim_start_matches(':').trim_start();
                let next = starts.split(|c: char| c.is_whitespace() || c == '(').next().unwrap_or("").to_lowercase();
                let fine = after.is_empty() || after.starts_with(':') || word.starts_with(['.', '_', '@']) || directive(next.trim_start_matches('.')) || forms().contains_key(&next) || self.macros.contains_key(&next);
                if !fine || labelled && !after.starts_with(':') && !after.is_empty() {
                    return Err(format!("There’s no instruction “{word}”."));
                }
                labelled = true;
                if self.listing.is_none() && !word.starts_with(['.', '_', '@']) || word.starts_with("__") {
                    self.parent = word.into();
                    let v = (self.here as i64, self.bank(), true);
                    self.label_as(word, v)?;
                } else {
                    let v = (self.here as i64, self.bank(), self.listing.is_none() || self.here >= 0xC000);
                    self.label(word, v)?;
                }
                if !shown {
                    self.out.lines.push(Line { address: self.at(), bytes: vec![], source: s.text.clone(), file: s.file, line: s.line });
                    shown = true;
                }
                rest = starts;
                continue;
            }
            // Up to a colon, except in quotes, or where it's asking for something's bank.
            let (mut end, mut quote) = (after.len(), None);
            for (k, c) in after.char_indices() {
                match (quote, c) {
                    (Some(q), c) if q == c => quote = None,
                    (Some(_), _) => {}
                    (None, '"') => quote = Some('"'),
                    (None, '\'') if !after[..k].to_lowercase().ends_with("af") => quote = Some('\''),
                    (None, ':') => {
                        let before = after[..k].trim_end().chars().last();
                        let asks = after[k + 1..].starts_with(|c: char| c.is_ascii_alphabetic() || "_.@".contains(c)) && if k == 0 { directive(&bare) } else { before.is_some_and(|c| ",(+-*/&|".contains(c)) };
                        if !asks {
                            end = k;
                            break;
                        }
                    }
                    _ => {}
                }
            }
            let arguments = after[..end].trim().to_string();
            rest = after[end..].trim_start_matches(':').trim_start();
            if !directive_word(word) || !word.starts_with('.') && self.macros.contains_key(&lower) {
                if !running(self) {
                    continue;
                }
                let list = split(&arguments);
                if self.macros.contains_key(&lower) {
                    self.expand(&lower, &arguments, &s)?;
                    continue;
                }
                let operands = list.iter().map(|o| self.plain(o)).collect::<Result<Vec<_>, _>>()?;
                let b = instruction(&lower, &operands, self.here, &Labels { pass: self, guess: self.guess })?;
                self.put(&s, b, &mut shown)?;
                continue;
            }
            if self.directive(&bare, word.starts_with('.'), &arguments, source, i, &s, &mut shown)? {
                return Ok(());
            }
        }
    }
    /// A main label, whatever it starts with.
    fn label_as(&mut self, name: &str, v: Label) -> Result<(), String> {
        if !self.seen.insert(name.into()) {
            return Err(format!("“{name}” is there twice."));
        }
        self.lower.entry(name.to_lowercase()).or_insert(name.into());
        self.labels.insert(name.into(), v);
        Ok(())
    }

    /// Room for a struct, or several, with a name for each part.
    fn instance(&mut self, name: &str, kind: &str, n: Option<i64>) -> Result<(), String> {
        let (size, parts) = self.structs.get(&kind.to_lowercase()).cloned().ok_or(format!("There’s no struct “{kind}”."))?;
        let place = self.here >= 0xC000 || self.listing.is_none();
        self.label(name, (self.here as i64, self.bank(), place))?;
        for i in 0..n.unwrap_or(1).clamp(0, 4096) {
            let at = self.here as i64;
            for (p, o) in &parts {
                if i == 0 {
                    self.label(&format!("{name}.{p}"), (at + o, self.bank(), place))?;
                }
                if n.is_some() {
                    self.label(&format!("{name}.{}.{p}", i + 1), (at + o, self.bank(), place))?;
                }
            }
            if n.is_some() {
                self.label(&format!("{name}.{}", i + 1), (at, self.bank(), place))?;
            }
            self.here = self.here.wrapping_add(size as u16);
        }
        Ok(())
    }

    fn expand(&mut self, name: &str, arguments: &str, s: &Source) -> Result<(), String> {
        let (names, body) = self.macros[name].clone();
        // (WLA-DX lets there be spaces between them instead of commas.)
        let given: Vec<String> = split_loose(arguments).into_iter().filter(|a| !a.is_empty()).collect();
        self.expansions += 1;
        self.depth += 1;
        if self.depth % 100 > 30 {
            return Err(format!("“{name}” goes round in circles."));
        }
        let number = self.expansions;
        let word = |c: char| c.is_ascii_alphanumeric() || c == '_';
        let body: Vec<Source> = body.iter().map(|l| {
            let mut out = String::new();
            let c: Vec<char> = l.text.chars().collect();
            let mut k = 0;
            while k < c.len() {
                if c[k] == '\\' && k + 1 < c.len() {
                    if c[k + 1].is_ascii_digit() {
                        let end = (k + 1..c.len()).find(|e| !c[*e].is_ascii_digit()).unwrap_or(c.len());
                        let n: usize = c[k + 1..end].iter().collect::<String>().parse().unwrap_or(0);
                        out += given.get(n.wrapping_sub(1)).map_or("", |g| g);
                        k = end;
                        continue;
                    } else if c[k + 1] == '@' {
                        out += &number.to_string();
                    } else {
                        out.push(c[k + 1]);
                    }
                    k += 2;
                } else if word(c[k]) {
                    let end = (k..c.len()).find(|e| !word(c[*e])).unwrap_or(c.len());
                    let w: String = c[k..end].iter().collect();
                    match names.iter().position(|n| n.eq_ignore_ascii_case(&w)) {
                        Some(n) if n < given.len() => out += &given[n],
                        _ if w == "NARGS" => out += &given.len().to_string(),
                        _ => out += &w,
                    }
                    k = end;
                } else {
                    out.push(c[k]);
                    k += 1;
                }
            }
            Source { text: out, file: s.file, line: s.line }
        }).collect();
        // (Labels in it are its own.)
        let parent = std::mem::take(&mut self.parent);
        self.parent = format!("{parent}.{name}{number}");
        let r = self.lines(&body);
        self.parent = parent;
        self.depth -= 1;
        r
    }

    /// True if there's nothing else to do with the line.
    #[allow(clippy::too_many_arguments)]
    fn directive(&mut self, name: &str, dotted: bool, arguments: &str, source: &[Source], i: &mut usize, s: &Source, shown: &mut bool) -> Result<bool, String> {
        let running = self.ifs.iter().all(|f| f.0);
        let list = if matches!(name, "db" | "dw" | "dd" | "dsb" | "dsw" | "ds" | "byte" | "word" | "asc") { split_loose(arguments).into_iter().filter(|a| !a.is_empty()).collect() } else { split(arguments) };
        let first = || list.first().map_or("", |s| s.as_str());
        let words: Vec<&str> = arguments.split_whitespace().collect();
        let text = |s: &str| s.trim().trim_matches(['"', '\'']).to_string();
        match name {
            "if" | "ifdef" | "ifndef" | "ifeq" | "ifneq" | "ifgr" | "ifge" | "ifgreq" | "ifle" | "ifleeq" | "ifdefm" | "ifndefm" => {
                let yes = running && match name {
                    "ifdef" => self.find(arguments).is_some(),
                    "ifndef" => self.find(arguments).is_none(),
                    // (An argument that was given has been put in place of its name.)
                    "ifdefm" | "ifndefm" => (arguments.starts_with('\\') || arguments.is_empty()) == (name == "ifndefm"),
                    "if" => self.value(arguments)? != 0,
                    _ => {
                        let l = if list.len() == 2 { list.clone() } else { words.iter().map(|w| w.to_string()).collect() };
                        let [a, b] = &l[..] else { return Err("It needs two things to compare.".into()) };
                        let (a, b) = (self.value(a)?, self.value(b)?);
                        match name { "ifeq" => a == b, "ifneq" => a != b, "ifgr" => a > b, "ifle" => a < b, "ifleeq" => a <= b, _ => a >= b }
                    }
                };
                self.ifs.push((yes, yes || !running));
                return Ok(false);
            }
            "elif" | "else" => {
                let f = *self.ifs.last().ok_or("There’s no IF for that.")?;
                let yes = !f.1 && (name == "else" || self.value(arguments)? != 0);
                *self.ifs.last_mut().unwrap() = (yes, f.1 || yes);
                return Ok(false);
            }
            "endif" => {
                self.ifs.pop().ok_or("There’s no IF for that.")?;
                return Ok(false);
            }
            _ if !running => return Ok(false),
            _ => {}
        }
        match name {
            "org" => {
                let v = self.value(first())? as u32;
                // (WLA-DX's is how far into the bank; and everybody else's is an address.)
                if dotted && !self.patch && v < 0xC000 && self.from != 0 && v < self.from as u32 {
                    self.here = self.from.wrapping_add(v as u16);
                } else if self.patch {
                    (self.base, self.here) = (along(self.base, v as u16), v as u16);
                } else if v < 0xC000 {
                    let (at, start) = (self.base, self.from as u32);
                    if self.from >= 0xC000 || v < start || v >= start + 0x4000 && (start != 0 || at != 0) {
                        // (Out of memory and back into the ROM, or into another bank: where it'd be with nothing changed.)
                        (self.base, self.from) = (v & !0x3FFF, v as u16 & 0xC000);
                    }
                    self.here = v as u16;
                } else {
                    (self.from, self.here) = (v as u16, v as u16);
                }
            }
            "orga" => self.here = self.value(first())? as u16,
            "bank" | "slot" => {
                let lower = arguments.to_lowercase();
                let (b, slot) = if name == "slot" { (None, Some(arguments)) } else if let Some(k) = lower.find("slot") { (Some(&arguments[..k]), Some(&arguments[k + 4..])) } else { (Some(first()), list.get(1).map(|s| s.as_str())) };
                let b = match b { Some(b) => self.value(b)? as u32, None => self.bank() };
                let to = match slot {
                    Some(s) => {
                        let v = self.value(s)?;
                        if v >= 16 { v as u16 } else { self.slots.get(&(v as u32)).copied().unwrap_or((v as u16) << 14) }
                    }
                    None if dotted => 0,
                    None => [0, 0x4000][..].get(b as usize).copied().unwrap_or(0x8000),
                };
                // (Banks are all 16K unless there's a list that says otherwise.)
                self.base = if self.sizes.is_empty() { b << 14 } else { self.sizes.iter().take(b as usize).sum::<u32>() + (b as usize).saturating_sub(self.sizes.len()) as u32 * self.sizes.last().unwrap() };
                (self.from, self.here) = (to, to);
            }
            "memorymap" | "rombankmap" => {
                let end = Self::block(source, *i, &[], &["endme", "endro"]).ok_or("It doesn’t end.")?;
                let mut size = 0x4000;
                for l in &source[*i..end] {
                    let l = strip(&l.text).replace('=', " ");
                    let w: Vec<&str> = l.split_whitespace().collect();
                    let number = |k: usize| w.get(k).map_or(Err("There’s a number missing.".to_string()), |e| self.value(e)).map(|v| v as u32);
                    match w.first().map(|w| w.to_lowercase()).as_deref() {
                        Some("slotsize" | "banksize") => size = number(1)?,
                        Some("slot") => {
                            let (n, a) = (number(1)?, number(if w.get(2).is_some_and(|w| w.eq_ignore_ascii_case("start")) { 3 } else { 2 })?);
                            self.slots.insert(n, a as u16);
                        }
                        Some("banks") => {
                            for _ in 0..number(1)?.min(256) {
                                self.sizes.push(size);
                            }
                        }
                        _ => {}
                    }
                }
                self.out.size = self.sizes.iter().sum::<u32>() as usize;
                *i = end + 1;
            }
            "include" => {
                let f = beside(&self.out.files[s.file], &text(first()));
                let b = std::fs::read(&f).map_err(|e| format!("{} can’t be read: {e}", text(first())))?;
                self.depth += 1;
                if self.depth % 100 > 16 {
                    return Err("The INCLUDEs go round in circles.".into());
                }
                let name = f.to_string_lossy().to_string();
                let file = self.out.files.iter().position(|x| *x == name).unwrap_or(self.out.files.len());
                if file == self.out.files.len() {
                    self.out.files.push(name);
                }
                let l: Vec<Source> = plain_lines(&String::from_utf8_lossy(&b)).into_iter().enumerate().map(|(k, l)| Source { text: l, file, line: k as u32 + 1 }).collect();
                self.lines(&l)?;
                self.depth -= 1;
            }
            "incbin" => {
                let quoted = arguments.strip_prefix('"').and_then(|a| a.split_once('"'));
                let f = beside(&self.out.files[s.file], &quoted.map_or_else(|| text(words.first().map_or("", |w| w.trim_end_matches(','))), |q| q.0.into()));
                let mut b = std::fs::read(&f).map_err(|e| format!("{} can’t be read: {e}", f.display()))?;
                let named = |k: &str| words.iter().position(|w| w.eq_ignore_ascii_case(k)).and_then(|p| words.get(p + 1));
                if let Some(n) = named("fsize") {
                    self.label(n, (b.len() as i64, 0, false))?;
                }
                let skip = match (named("skip"), list.get(1)) { (Some(n), _) => self.value(n)?, (None, Some(n)) if !n.contains(' ') => self.value(n)?, _ => 0 };
                b.drain(..(skip.max(0) as usize).min(b.len()));
                let read = match (named("read"), list.get(2)) { (Some(n), _) => Some(self.value(n)?), (None, Some(n)) if !n.contains(' ') => Some(self.value(n)?), _ => None };
                if let Some(n) = read {
                    b.truncate(n.max(0) as usize);
                }
                self.put(s, b, shown)?;
            }
            "macro" => {
                let end = Self::block(source, *i, &["macro"], &["endm"]).ok_or("That macro has no ENDM.")?;
                let mut w = words.iter().map(|w| w.trim_matches(',')).filter(|w| !w.is_empty() && !w.eq_ignore_ascii_case("args"));
                let n = w.next().ok_or("What’s it called?")?;
                let names = w.flat_map(|w| w.split(',')).map(String::from).collect();
                self.macros.insert(n.to_lowercase(), (names, source[*i..end].to_vec()));
                *i = end + 1;
            }
            "repeat" | "rept" => {
                let end = Self::block(source, *i, &["repeat", "rept"], &["rend", "endr"]).ok_or("There’s no end to that REPEAT.")?;
                let k = words.iter().position(|w| w.eq_ignore_ascii_case("index"));
                let n = self.value(&words[..k.unwrap_or(words.len())].join(" "))?;
                // (The same labels can come round again.)
                self.depth += 100;
                for t in 0..n.clamp(0, 65536) {
                    if let Some(x) = k.and_then(|k| words.get(k + 1)) {
                        self.label(x, (t, 0, false))?;
                    }
                    self.lines(&source[*i..end])?;
                }
                self.depth -= 100;
                *i = end + 1;
            }
            "define" | "def" | "redefine" | "redef" | "equ" => {
                let w = arguments.split(|c: char| c.is_whitespace() || c == '=').next().unwrap_or("");
                let e = arguments[w.len()..].trim().trim_start_matches('=').trim();
                let v = if e.is_empty() { 0 } else { self.value(e)? };
                self.label(w, (v, 0, false))?;
            }
            "undef" | "undefine" => {
                let k = self.key(arguments);
                self.labels.remove(&k);
                self.lower.remove(&k.to_lowercase());
            }
            "struct" => {
                let end = Self::block(source, *i, &["struct"], &["endst"]).ok_or("It doesn’t end.")?;
                let (mut at, mut parts) = (0, vec![]);
                for l in &source[*i..end] {
                    let l = strip(&l.text).trim();
                    let w: Vec<&str> = l.split_whitespace().collect();
                    let [n, kind, ..] = w[..] else {
                        // (A part with no room of its own.)
                        if let [n] = w[..] { parts.push((n.trim_end_matches(':').to_string(), at)) }
                        continue;
                    };
                    let count = || w.get(2).map_or(Ok(1), |_| self.value(&w[2..].join(" ")));
                    let n = n.trim_end_matches(':');
                    parts.push((n.into(), at));
                    at += match kind.trim_start_matches('.').to_lowercase().as_str() {
                        "db" | "byte" => 1,
                        "dw" | "word" => 2,
                        "dd" => 4,
                        "ds" | "dsb" => count()?,
                        "dsw" => count()? * 2,
                        "instanceof" => {
                            let (size, inner) = self.structs.get(&w.get(2).unwrap_or(&"").to_lowercase()).cloned().ok_or("There’s no struct called that.")?;
                            parts.extend(inner.iter().map(|(p, o)| (format!("{n}.{p}"), at + o)));
                            size * w.get(3).map_or(Ok(1), |c| self.value(c))?
                        }
                        k => return Err(format!("“{k}” can’t go in a struct.")),
                    };
                }
                let n = words.first().ok_or("What’s it called?")?.to_string();
                for (p, o) in &parts {
                    self.label_as(&format!("{n}.{p}"), (*o, 0, false))?;
                }
                self.label_as(&format!("_sizeof_{n}"), (at, 0, false))?;
                self.structs.insert(n.to_lowercase(), (at, parts));
                *i = end + 1;
            }
            // Only a name for how big what's in it is.
            "block" => {
                self.blocks.push((text(first()), self.here));
                return Ok(true);
            }
            "endb" => {
                let (n, from) = self.blocks.pop().ok_or("There’s no BLOCK for that.")?;
                self.label_as(&format!("_sizeof_{n}"), (self.here.wrapping_sub(from) as i64, 0, false))?;
            }
            // Its parts' values, in order: `name instanceof Kind data 1, 2`, or `name, Kind, 1, 2`.
            "dstruct" => {
                let l = arguments.replacen(" data ", ", ", 1).replacen(" DATA ", ", ", 1).replacen(" instanceof ", ", ", 1).replacen(" INSTANCEOF ", ", ", 1);
                let mut l = split_loose(&l);
                if l.len() < 2 {
                    return Err("It needs a name and what it’s an instance of.".into());
                }
                let (n, kind) = (l.remove(0), l.remove(0));
                let (size, parts) = self.structs.get(&kind.to_lowercase()).cloned().ok_or(format!("There’s no struct “{kind}”."))?;
                self.parent = n.clone();
                self.label_as(&n, (self.here as i64, self.bank(), true))?;
                let mut b = vec![0; size as usize];
                let mut values = l.iter();
                for (k, (p, o)) in parts.iter().enumerate() {
                    self.label_as(&format!("{n}.{p}"), (self.here as i64 + o, self.bank(), true))?;
                    let end = parts.get(k + 1).map_or(size, |x| x.1);
                    // (One made of others has only what they have.)
                    if parts.get(k + 1).is_some_and(|x| x.0.starts_with(&format!("{p}."))) {
                        continue;
                    }
                    if let Some(e) = values.next() {
                        let v = self.value(e)?.to_le_bytes();
                        (*o..end.min(o + 4)).for_each(|x| b[x as usize] = v[(x - o) as usize]);
                    }
                }
                self.put(s, b, shown)?;
            }
            "section" => {
                let lower = arguments.to_lowercase();
                let kind = lower.rsplit('"').next().unwrap_or("");
                // (Told exactly where, it follows on from what's before.)
                if !self.patch && !["force", "overwrite"].iter().any(|k| kind.contains(k)) {
                    let align = kind.split_once("align").and_then(|k| k.1.split_whitespace().next()).map_or(Ok(1), |a| self.value(a))?;
                    self.section(kind.contains("superfree"), align.clamp(1, 0x4000) as u32);
                }
            }
            "enum" | "ramsection" => {
                self.listing = Some((self.here, self.base, self.from));
                let at = if name == "enum" { self.value(words.first().ok_or("Where from?")?)? as u16 } else { self.after_memory() };
                (self.here, self.from) = (at, at);
            }
            "ends" if self.section.is_some() => {
                let (here, base, from, n, start) = self.section.take().unwrap();
                self.labels.insert(format!("{END}{n}"), (self.here as i64, self.bank(), true));
                self.sections.list[n].1 = self.here.wrapping_sub(start) as u32;
                (self.here, self.base, self.from) = (here, base, from);
            }
            "ende" | "ends" => {
                if let Some((here, base, from)) = self.listing.take() {
                    if name == "ends" {
                        self.sections.memory.push(self.here.wrapping_sub(self.from) as u32);
                    }
                    (self.here, self.base, self.from) = (here, base, from);
                }
            }
            "db" | "defb" | "dm" | "defm" | "byte" | "text" | "asc" | "dbm" => {
                let mut b = vec![];
                for a in &list {
                    let q = a.chars().next().filter(|c| matches!(c, '"' | '\''));
                    match q {
                        Some(q) if (a.chars().count() != 3 || name == "asc" || q == '"') && a.ends_with(q) && a.len() > 1 => b.extend(a[1..a.len() - 1].chars().map(|c| {
                            let c = c as u32 as u8;
                            if name == "asc" { self.letters.as_ref().map_or(c, |l| l[c as usize]) } else { c }
                        })),
                        _ => {
                            let v = self.value(a)?;
                            if !self.guess && !(-128..256).contains(&v) {
                                return Err(format!("{v} is too big for a byte."));
                            }
                            b.push(v as u8);
                        }
                    }
                }
                // (In a list of what memory's for, there needn't be anything to put there.)
                if list.is_empty() {
                    b.push(0);
                }
                self.put(s, b, shown)?;
            }
            "dd" => {
                let mut b = vec![];
                for a in &list {
                    b.extend((self.value(a)? as u32).to_le_bytes());
                }
                if list.is_empty() {
                    b = vec![0; 4];
                }
                self.put(s, b, shown)?;
            }
            // Eight dots, each a colour from 1 to F or a full stop for none: four bytes, for Sega's mode. And eight that are there or not: one byte, for the others.
            "tile" | "dots" => {
                let mut b = vec![];
                for a in &list {
                    let row = a.strip_prefix('"').and_then(|a| a.strip_suffix('"')).filter(|r| r.len() % 8 == 0 && r.is_ascii()).ok_or("It needs eight dots, in quotes.")?;
                    for eight in row.as_bytes().chunks(8) {
                        let c = eight.iter().map(|c| if *c == b'.' || *c == b' ' { Some(0) } else if name == "dots" { Some(1) } else { (*c as char).to_digit(16) }).collect::<Option<Vec<_>>>().ok_or("A dot’s a colour from 1 to F, or a full stop.")?;
                        b.extend((0..if name == "dots" { 1 } else { 4 }).map(|p| c.iter().fold(0u8, |b, c| b << 1 | (c >> p & 1) as u8)));
                    }
                }
                self.put(s, b, shown)?;
            }
            "dw" | "defw" | "word" => {
                let mut b = vec![];
                for a in &list {
                    b.extend((self.value(a)? as u16).to_le_bytes());
                }
                if list.is_empty() {
                    b = vec![0; 2];
                }
                self.put(s, b, shown)?;
            }
            "ds" | "defs" | "rmem" | "dsb" | "dsw" => {
                let n = self.value(first())?;
                let fill = if list.len() > 1 { self.value(&list[1])? as u16 } else { 0 };
                if !(0..=65536).contains(&n) {
                    return Err("That’s too much space.".into());
                }
                let b = if name == "dsw" { fill.to_le_bytes().repeat(n as usize) } else { vec![fill as u8; n as usize] };
                self.put(s, b, shown)?;
            }
            "align" => {
                let n = self.value(first())?.clamp(1, 16384) as usize;
                self.put(s, vec![0; (n - self.here as usize % n) % n], shown)?;
            }
            "asciitable" => {
                let end = Self::block(source, *i, &[], &["enda"]).ok_or("It doesn’t end.")?;
                let mut l: Box<[u8; 256]> = Box::new(std::array::from_fn(|i| i as u8));
                for x in &source[*i..end] {
                    let t = strip(&x.text).trim().to_string();
                    let Some((k, v)) = t.rsplit_once('=').filter(|x| x.0.to_lowercase().starts_with("map")) else { continue };
                    let v = self.value(v)?;
                    let ends: Vec<i64> = k[3..].replace(" to ", " TO ").split(" TO ").map(|c| {
                        let c = c.trim();
                        match c.strip_prefix('"').and_then(|c| c.chars().next()) { Some(c) => Ok(c as i64), None => self.value(c) }
                    }).collect::<Result<_, _>>()?;
                    let (a, b) = (ends[0], *ends.last().unwrap());
                    (a..=b.min(255)).for_each(|c| l[c as usize & 255] = (v + c - a) as u8);
                }
                self.letters = Some(l);
                *i = end + 1;
            }
            "emptyfill" => self.out.fill = self.value(first())? as u8,
            "title" => self.out.title = text(arguments),
            "author" => self.out.author = text(arguments),
            "about" => self.out.about = text(arguments),
            "noheader" => self.out.own_header = true,
            "system" => {
                self.out.system = Some(match text(arguments).to_lowercase().as_str() {
                    "gamegear" | "gg" => System::GameGear,
                    "mastersystem" | "sms" => System::MasterSystem,
                    "sg1000" | "sg" => System::Sg1000,
                    x => return Err(format!("“{x}” isn’t one it can be for: it’s gamegear, mastersystem or sg1000.")),
                });
            }
            "sdsctag" => {
                if let [v, title, about, author, ..] = &list[..] {
                    let (a, b) = v.split_once('.').unwrap_or((v, "0"));
                    self.out.version = (a.trim().parse::<u16>().unwrap_or(0) & 0xFF) << 8 | u16::from_str_radix(b.trim(), 16).unwrap_or(0) & 0xFF;
                    // (They can be labels with the text at them, which it's no use to us to follow.)
                    let t = |x: &String| if x.starts_with('"') { text(x).replace("\\n", " ").split('"').filter(|p| !p.trim().is_empty()).collect::<String>().trim().to_string() } else { String::new() };
                    (self.out.title, self.out.about, self.out.author) = (t(title), t(about), t(author));
                }
            }
            "smsheader" => {
                let end = Self::block(source, *i, &[], &["endsms"]).ok_or("It doesn’t end.")?;
                for l in &source[*i..end] {
                    let w: Vec<&str> = strip(&l.text).split_whitespace().collect();
                    if w.first().is_some_and(|w| w.eq_ignore_ascii_case("regioncode")) {
                        self.out.system = Some(if self.value(w.get(1).unwrap_or(&"4"))? >= 5 { System::GameGear } else { System::MasterSystem });
                    }
                }
                *i = end + 1;
            }
            "print" | "printt" | "printv" | "name" | "outname" | "export" | "globl" => return Ok(true),
            "fail" => return Err(if arguments.is_empty() { "The program says to stop.".into() } else { text(arguments) }),
            "end" => self.done = true,
            "nolist" | "list" | "incdir" | "smstag" | "computesmschecksum" | "computechecksum" | "enda" | "endme" | "endro" | "endsms" | "background" | "8bit" | "16bit" => return Ok(true),
            "rend" | "endr" | "endm" => return Err(format!("There’s nothing for that {} to end.", name.to_uppercase())),
            _ => return Err(format!("“{name}” isn’t something this assembler does.")),
        }
        Ok(false)
    }
    /// Where the next list of what's in memory starts: the biggest go first here as well.
    fn after_memory(&self) -> u16 {
        let was = &self.sections_was.memory;
        let n = self.sections.memory.len();
        let size = was.get(n).copied().unwrap_or(0);
        0xC000 + was.iter().enumerate().filter(|(i, s)| **s > size || **s == size && *i < n).map(|x| *x.1).sum::<u32>() as u16
    }
}

impl Program {
    /// The whole thing, as a cartridge: with the headers they have, unless it has its own.
    pub fn rom(&self) -> Result<Vec<u8>, String> {
        let end = self.lines.iter().filter(|l| place::physical(l.address) < place::SAVE).map(|l| place::physical(l.address) as usize + l.bytes.len()).max().unwrap_or(0);
        if end == 0 {
            return Err("There’s no program in it.".into());
        }
        let n = end.max(self.size).min(4 << 20).next_power_of_two().max(if self.system == Some(System::Sg1000) { BANK } else { 2 * BANK });
        let mut rom = vec![self.fill; n];
        let mut used = vec![false; n];
        for l in self.lines.iter().filter(|l| !l.bytes.is_empty() && place::physical(l.address) < place::SAVE) {
            let at = place::physical(l.address) as usize;
            if let Some(i) = (at..at + l.bytes.len()).find(|i| used[*i]) {
                return Err(format!("{}, line {}: there’s already something at {}.", Path::new(&self.files[l.file]).file_name().unwrap_or_default().to_string_lossy(), l.line, place::text(place::at(i as u32, place::logical(l.address)))));
            }
            rom[at..at + l.bytes.len()].copy_from_slice(&l.bytes);
            used[at..at + l.bytes.len()].fill(true);
        }
        if self.own_header || self.system == Some(System::Sg1000) || used[0x7FE0..0x8000].iter().any(|u| *u) {
            return Ok(rom);
        }
        // What it's called and who by goes just before the headers, if there's room.
        let mut at = 0x7FE0;
        let mut words = [0xFFFFu16; 3];
        for (w, t) in words.iter_mut().zip([&self.author, &self.title, &self.about]) {
            let b = [t.as_bytes(), &[0]].concat();
            if t.is_empty() || at < b.len() || used[at - b.len()..at].iter().any(|u| *u) {
                continue;
            }
            at -= b.len();
            rom[at..at + b.len()].copy_from_slice(&b);
            *w = at as u16;
        }
        if words[1] != 0xFFFF {
            let mut h = b"SDSC".to_vec();
            h.extend([(self.version >> 8) as u8, self.version as u8, 0, 0, 0, 0]);
            words.iter().for_each(|w| h.extend(w.to_le_bytes()));
            rom[0x7FE0..0x7FF0].copy_from_slice(&h);
        }
        let region = if self.system == Some(System::GameGear) { 7u8 } else { 4 };
        let size = match n { 0x8000 => 0xC, 0x1_0000 => 0xE, 0x2_0000 => 0xF, 0x4_0000 => 0, 0x8_0000 => 1, _ => 2 };
        rom[0x7FF0..0x7FFA].copy_from_slice(b"TMR SEGA\0\0");
        rom[0x7FFC..0x8000].copy_from_slice(&[0, 0, 0, region << 4 | size]);
        let sum = rom[..0x7FF0].iter().chain(&rom[0x8000..]).fold(0u16, |s, b| s.wrapping_add(*b as u16));
        rom[0x7FFA..0x7FFC].copy_from_slice(&sum.to_le_bytes());
        Ok(rom)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Everything the disassembler writes, the assembler reads back as the same bytes (or a shorter way to say it).
    #[test]
    fn reads_what_the_disassembler_writes() {
        let mut wrong = vec![];
        let mut tried = 0;
        for prefix in [&[][..], &[0xCB], &[0xED], &[0xDD], &[0xFD], &[0xDD, 0xCB, 0xFE], &[0xFD, 0xCB, 5]] {
            for op in 0..=255u8 {
                let mut b = prefix.to_vec();
                b.extend([op, 0x34, 0x12, 0x56]);
                let show = |b: &[u8]| disasm::disassemble(0x8000, &|a| b.get((a - 0x8000) as usize).copied().unwrap_or(0), &|_| None);
                let d = show(&b);
                if d.text.starts_with("db") {
                    continue;
                }
                tried += 1;
                match assemble(&format!(" {}", d.text), 0x8000, &Nothing) {
                    Ok(p) => {
                        let got: Vec<u8> = p.lines.iter().flat_map(|l| l.bytes.clone()).collect();
                        if got != d.bytes && show(&got).text != d.text {
                            wrong.push(format!("{}: {:02X?} not {:02X?}", d.text, got, d.bytes));
                        }
                    }
                    Err(e) => wrong.push(format!("{}: {e}", d.text)),
                }
            }
        }
        assert!(wrong.is_empty(), "{wrong:#?}");
        assert!(tried > 1200, "{tried}");
    }

    #[test]
    fn halves_of_addresses() {
        let bytes = |s: &str| assemble(s, 0x8000, &Nothing).unwrap().lines.iter().flat_map(|l| l.bytes.clone()).collect::<Vec<u8>>();
        assert_eq!(bytes(" db <$1234, >$1234, >($1234)|$40, 1|<($1234), >$1234+$100, (>($1200+$100))+1, >($3800|$4000)"), [0x34, 0x12, 0x52, 0x35, 0x13, 0x14, 0x78]);
    }

    #[test]
    fn a_label_can_be_a_directive() {
        let p = assemble("ld hl,text\nret\ntext: db \"it's: a, b\",0", 0x8000, &Nothing).unwrap();
        assert_eq!(p.lines.iter().flat_map(|l| l.bytes.clone()).collect::<Vec<_>>(), b"\x21\x04\x80\xC9it's: a, b\0");
    }
    #[test]
    fn assembles_programs() {
        let p = assemble("org $8000\nstart: ld hl,message\n.loop ld a,(hl) : or a : ret z\n inc hl\n call txt\n jr loop\nmessage db \"Hi, you: it's\",13,10,0 ; hello\ntxt equ $BB5A\nif 1\n repeat 2\n nop\n rend\nelse\n halt\nendif\n ld a,'A'\n ld (ix-3),low+1\nlow equ 4\n\n", 0, &Nothing).unwrap();
        let b: Vec<u8> = p.lines.iter().flat_map(|l| l.bytes.clone()).collect();
        assert_eq!(b[..12], [0x21, 0x0C, 0x80, 0x7E, 0xB7, 0xC8, 0x23, 0xCD, 0x5A, 0xBB, 0x18, 0xF7]);
        assert_eq!(b[12..], [&b"Hi, you: it's\r\n\0\0\0\x3E"[..], &[65, 0xDD, 0x36, 0xFD, 5]].concat());
        for bad in ["ld b,300", "jr $9000", "foo a", "ld hl,nowhere", "a1:\na1:", "ld (ix+200),1", "if 1"] {
            assert!(assemble(bad, 0x8000, &Nothing).is_err(), "{bad}");
        }
    }

    #[test]
    fn whole_programs() {
        let d = std::env::temp_dir().join(format!("macgear-asm-{}", std::process::id()));
        std::fs::create_dir_all(&d).unwrap();
        let made = |t: &str| { std::fs::write(d.join("a.asm"), t).unwrap(); assemble_file(&d.join("a.asm")) };
        // In the way of a good many tutorials.
        let p = made(".memorymap\ndefaultslot 0\nslotsize $4000\nslot 0 $0000\nslot 1 $4000\nslot 2 $8000\n.endme\n.rombankmap\nbankstotal 3\nbanksize $4000\nbanks 3\n.endro\n.define Port $be\n.enum $c000 export\nscore dw\nlives db\n.ende\n.sdsctag 1.10,\"Hi\",\"About it\",\"Me\"\n.macro out2 args port, what\n ld a,what\n out (port),a\n.endm\n.bank 0 slot 0\n.org $0000\n di\n jp main\n.org $0066\n retn\nmain:\n out2 Port 7\n ld a,:far\n ld ($ffff),a\n ld hl,far+1\n ld (score),hl\n-: djnz -\n jr z,+\n nop\n+: ld bc,_end-_from\n_from: .db \"ab\", 1\n_end:\n.bank 2 slot 2\n.org $0010\nfar: .dw main, <main\n .dsb 3,$ee\n").unwrap();
        let rom = p.rom().unwrap();
        assert_eq!((rom.len(), rom[0], &rom[1..4]), (0x1_0000, 0xF3, &[0xC3, 0x68, 0][..]));
        assert_eq!(rom[0x68..0x68 + 26], [0x3E, 7, 0xD3, 0xBE, 0x3E, 2, 0x32, 0xFF, 0xFF, 0x21, 0x11, 0x80, 0x22, 0, 0xC0, 0x10, 0xFE, 0x28, 1, 0, 1, 3, 0, b'a', b'b', 1]);
        assert_eq!(rom[0x8010..0x8017], [0x68, 0, 0x68, 0, 0xEE, 0xEE, 0xEE]);
        assert_eq!((&rom[0x7FE0..0x7FE6], &rom[0x7FF0..0x7FF8]), (&b"SDSC\x01\x10"[..], &b"TMR SEGA"[..]));
        assert!(p.labels.iter().any(|l| l.0 == "far" && l.1 == place::new(2, 0x8010) && l.2));
        assert!(p.labels.iter().any(|l| l.0 == "lives" && place::physical(l.1) == place::RAM + 2));
        for (t, says) in [("nop\nld a,(ix+300)\n", "line 2"), ("org $100\njr $400\n", "line 2"), ("org 5\n nop\n org 5\n nop\n", "already"), ("call nowhere\n", "nowhere"), ("if 1\n", "ENDIF"), ("a1:\na1:\n", "twice")] {
            let e = made(t).and_then(|p| p.rom()).unwrap_err();
            assert!(e.contains(says), "{t}: {e}");
        }
        std::fs::remove_dir_all(&d).unwrap();
    }
}
