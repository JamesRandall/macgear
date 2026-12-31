# MacGear

A Game Gear and Master System emulator for the Mac and Linux, with the SG-1000 they grew out of: a Rust core with a native app for each (SwiftUI and Metal, or GTK 4 and libadwaita), a Game Library, a debugger that steps backwards, and an MCP server for AI agents.

![The welcome screen](docs/welcome.jpg)

It comes with four small programs of its own, so there's something to run. It doesn't come with games: use ones you own.

MacGear is a sibling of the [Acorn Playground](https://acornplayground.org) emulators, and is built the way they are:

- **[MacBeeb](https://github.com/acorn-playground/macbeeb)**: the BBC Micro
- **[MacElk](https://github.com/acorn-playground/macelk)**: the Acorn Electron
- **[MacArch](https://github.com/acorn-playground/macarch)**: the Acorn Archimedes

You can try all three in your browser at [acornplayground.org](https://acornplayground.org).

## Build and run

You need macOS 26, Xcode 26 and Rust (`rustup`, with the `aarch64-apple-darwin` target, and `x86_64-apple-darwin` for universal builds).

```sh
scripts/build-app.sh && open build/MacGear.app
DEV=1 scripts/build-app.sh      # while working on it: quicker
```

`scripts/release.sh` makes a signed and notarised release.

### On Linux

MacGear is a GNOME app on Linux, with the same core, library, debugger and agent tools. Releases have a `.deb` for Ubuntu and Debian (26.04's libraries or later) and a `.tar.xz` with an installer for others, for Intel and Arm. To build it you need Swift 6.2, Rust, GTK 4 and libadwaita:

```sh
scripts/linux-deps.sh           # what it builds against
scripts/install-linux.sh        # builds it, and installs it in ~/.local
```

Shortcuts use Ctrl where this page has ⌘. [docs/linux.md](docs/linux.md) has the rest.

## The app

![Minnow, one of the programs that come with it](docs/console.jpg)

- **Welcome screen**, with ways into the console, the library and the debugger. Choose what opens first at its foot.
- **Cartridges**: GG, SMS, SG and BIN, zipped or not, with or without a copier's header. **Source**: `.asm` files are assembled and run, in the WLA-DX style. Open one, drop it on the window, or double-click it in the Finder.
- **Game Library** (⌘L): drag in games or whole folders. They stay where they are. Covers are yours to choose. The 8-Bit Classics shelf is a Top 25 that lights up as you add your own.
- **States**: Quick Save ⌘S, Quick Load ⌥⌘S, four slots, or files. Games continue where you left them.
- **Saved games**: what a cartridge keeps, in RAM or a serial EEPROM, is a `.sav` file for each game, which you can copy in and out.
- **Rewind** (⌘Z, or ⌥⌘Z for the timeline) over the last minute.
- **Controllers**: anything that works with your Mac, for two players. Or the keyboard: arrows, Z and X are 1 and 2, and Return is the Game Gear's Start and the Master System's Pause. Change them in Settings. Your mouse can be a Light Phaser (⇧⌘L), or turn a paddle.
- **The screen**: a Game Gear's looks like its LCD, dots, ghosts and all, and the others like a television. Or have either sharp or smooth. Screenshots, movies, full speed.
- Game Gear, Master System (either of them) or SG-1000; American, European or Japanese; with or without the FM sound chip that Japan had: chosen by the game, or by you.

No BIOS is needed: a game starts as if one had just been there. If you have your own console's, add it in Settings ▸ BIOS. (`--bios FILE` for `macgear-cli` and `macgear-mcp`.)

## The debugger (⌘D)

![The debugger, stopped at a line's interrupt](docs/debugger.png)

Disassembly with your source lines; an editor for every kind of memory; registers, the call stack and the hardware. Breakpoints on code, reads, writes, ports, interrupts, crashes and lines of the picture, with conditions, counts, and messages instead of stopping. Step over F6, into F7, out F8, a frame F9, **back ⇧F7**, and run backwards to a breakpoint ⇧F5. Trace, profile, and change instructions as it runs.

**Video Memory** (⇧⌘D) shows the map, tiles, sprites and colours. **Hardware** shows each register written on the way down the picture, every voice (click one to silence it), the video chip's registers, and what the cartridge has where.

![Sleeper, line by line](docs/raster.png)

Expressions work wherever an address does: `hl + 4`, `w[$C010]`, `Main`. `03:8000` is $8000 with the ROM's bank 3 there, whether or not it's there now. Symbols come from the assembler, from WLA-DX's `.sym` files, from SDCC's `.noi` and `.map`, or a plain list of names and addresses.

**VS Code**: `Tools/vscode` is an extension that debugs in the app's window. Any editor with DAP can use `macgear-mcp --dap --attach`.

## AI agents (MCP)

MCP ▸ Connect an AI Agent… has the command for Claude Code or Codex. With `--attach` agents use the console in the window as you watch, and the Activity Log shows what they did; without it, `macgear-mcp` has a hidden one of its own. There are tools to play, look, search memory, set breakpoints, step, patch, trace and profile.

## Layout

| | |
|---|---|
| `core/` | The console, in Rust: rewind, debugger, assembler, symbols, and the chips. `session.rs` puts them behind named commands |
| `core/src/z80.rs`, `core/src/tms9918.rs` | The Z80, and the TMS9918A's four modes and sprites. Neither knows what it's plugged into |
| `core/src/vdp.rs`, `core/src/sound.rs`, `core/src/ym2413.rs` | What Sega added to the video chip; the PSG and its mixing; the FM chip |
| `ffi/` | The C interface Swift uses |
| `cli/` | `macgear-cli`: runs, inspects and measures without a window |
| `resources/programs/` | Minnow, Sleeper, Clay and Hello, in Z80 source. `Tools/programs/art.py` drew their pictures |
| `Apps/GearKit` | Swift over the C interface |
| `Apps/MacGear` | The app; its Linux interface is in `Linux/` |
| `Apps/System` | The libraries it uses on Linux |
| `Tools/GearAgent`, `Tools/macgear-mcp` | MCP and DAP |

The core is deterministic: the same input gives the same machine to the cycle, which is what makes rewind and stepping backwards work.

## Tests

```sh
cargo test --profile quick                    # the core
swift test                                    # the agent tools (after scripts/build-core.sh)
Tests/scripts/agents.py mcp build/MacGear.app/Contents/MacOS/macgear-mcp resources/programs/Minnow.gg.asm
Tests/scripts/agents.py dap build/MacGear.app/Contents/MacOS/macgear-mcp resources/programs/Minnow.gg.asm
Tests/scripts/selftest.sh FOLDER              # the app
node Tests/scripts/wasm.mjs WEBSITE           # the WebAssembly build (after scripts/build-wasm.sh)
```

`selftest.sh` goes through the app's windows, and leaves pictures and `results.txt` in the folder. It keeps its settings and files apart from yours.

The core's own tests cover stepping and going back, states, breakpoints, mappers, saves, controllers, sprites, picture heights, interrupts, sound and the assembler; and something plays Minnow and shoots at Clay. Besides those:

- **Z80**: ZEXALL's 67 tests, and all 1,604,000 cases in 1,604 files of SingleStepTests' z80 suite, for registers, memory, ports and time. (Set `SST_Z80` to its `v1` folder: without it, that one's not run.) ZEXDOC and ZEXALL as Master System programs pass 79 of 79 each.
- **Video**: FluBBa's SMS VDP Test 1.31 is right in all 55 of its tests: 19 of data, 16 of the rest and 20 of sprites.
- **FM**: every instrument, at three pitches, against Nuked-OPLL, which was made from pictures of the chip itself. Most waves agree to 0.92 or better, where 1 is the same; the worst is 0.74.

## What it doesn't do yet

- Video memory written to faster than the chip could manage is written all the same: a real one drops some.
- Korean cartridges with many games on them, and a mapper that Janggun-ui Adeul has, whose bytes can be back to front.
- Two Game Gears joined by a cable.
- A Master System game in a Game Gear fills the window. On the real one it was squeezed into 160 dots by 144.
- The Sports Pad, the 3-D glasses, and the SC-3000's keyboard and tapes.
- The composite video signal: colours bleed only as much as the television display makes them.
- The assembler knows most of WLA-DX's directives, but not all, and doesn't leave out sections that nothing uses.

## Thanks

To Frank Cringle for ZEXALL, and the authors of [SingleStepTests](https://github.com/SingleStepTests); to FluBBa for the VDP test; to Charles MacDonald, Maxim and everyone at [SMS Power!](https://www.smspower.org), who found out how it all works and wrote it down; to Wouter Vermaelen and Joost Damad, for measuring the YM2413; and to Nuke.YKT, for a model of it to compare ours with. None of their code is in MacGear. Which cartridges need something they don't say was taken from [Gearsystem](https://github.com/drhelius/Gearsystem)'s list, by Ignacio Sanchez. Licences are in `Licences/`.

MacGear is free under the GPL, version 3 or later. Game Gear, Master System, SG-1000 and Light Phaser are other people's trademarks, and they have nothing to do with this.

## Licensing

This project is publicly distributed under the GNU General Public License, version 3 or later.

James Randall, as copyright holder, retains the right to distribute and license his original code under alternative terms, including incorporation into proprietary commercial products published under the Playable Things brand.

Third-party components remain subject to their respective licences. This statement does not alter the rights granted to recipients under the GNU General Public License.

The lists of cartridges in `core/src/cart.rs` are from Gearsystem, under the GPL, and aren't covered by the statement above: see [Licences](Licences).
