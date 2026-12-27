//! A Game Gear, a Master System and an SG-1000: no windows, clocks or
//! threads. The same things done to one at the same times always have the
//! same results.

#![allow(clippy::precedence)]

pub mod board;
pub mod cart;
pub mod console;
pub mod debug;
pub mod eeprom;
pub mod expr;
pub mod inspect;
pub mod names;
pub mod pads;
pub mod place;
pub mod png;
pub mod rewind;
pub mod session;
pub mod sound;
pub mod state;
pub mod symbols;
pub mod tms9918;
pub mod vdp;
pub mod ym2413;
pub mod z80;
pub mod z80asm;
pub mod z80dis;

pub use console::{Console, Region, Stop};
