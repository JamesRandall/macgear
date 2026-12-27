# MacGear: Game Gear and Master System debugger

Debug Game Gear, Master System and SG-1000 programs from VS Code, running in [MacGear](../../README.md)'s window.

Press F5 in some Z80 source, or with a configuration like this in `launch.json`:

```json
{ "type": "macgear", "request": "launch", "name": "Run", "program": "${workspaceFolder}/main.asm" }
```

MacGear assembles `.asm` files itself. If you build with something else, make `program` the ROM and `symbols` its `.sym` from WLA-DX, or `.noi` or `.map` from SDCC, for the names. `"request": "attach"` joins whatever's running in the window.

There are breakpoints on lines, functions, instructions and data, with conditions, counts and log messages; stepping back and running backwards, over the last minute; registers (which you can change), banks, memory and disassembly.

To install it from here: `npx @vscode/vsce package` in this folder, then *Install from VSIX…* in VS Code.
