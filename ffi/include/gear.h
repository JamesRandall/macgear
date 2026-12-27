// The emulator core (Rust) as C: see ffi/src/lib.rs.
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/// A console with a cartridge in, its debugger and rewind. Use it from one thread at a time.
typedef struct GearSession GearSession;

#define GEAR_SOUND_RATE 48000
#define GEAR_THUMB_WIDTH 80
#define GEAR_THUMB_HEIGHT 60

/// From JSON: {"path": a ROM or a program's source, "region": "auto", "america", "europe" or "japan",
/// "console": "auto", "gamegear", "mastersystem", "mastersystem1" or "sg1000", "fm": whether a Master System has the FM chip,
/// "mapper": what's in the cartridge, if it has to be said, "bios": one of your own, or {"gamegear": one, "mastersystem": another}}.
/// NULL if it can't, with why in `error` (free it with gear_string_free).
GearSession *gear_new(const char *description, char **error);
void gear_free(GearSession *s);
void gear_string_free(char *s);
void gear_bytes_free(uint8_t *p, size_t length);

/// Runs for at most `clocks`: 0 it did, 1 a frame ended, 2 the debugger stopped it.
int32_t gear_run(GearSession *s, uint64_t clocks);
uint64_t gear_now(const GearSession *s);
/// Its clocks, a second.
double gear_hz(const GearSession *s);
double gear_refresh_rate(const GearSession *s);
/// Whether the program's stopped the processor for good.
bool gear_crashed(const GearSession *s);
/// The last whole frame, RGBA, until it next runs: 160 by 144, or 256 by 192, 224 or 240.
const uint32_t *gear_frame(const GearSession *s, uint32_t *width, uint32_t *height, uint64_t *number);
/// Video memory as a picture, RGBA: "tiles", "map", "sprites", "sprite", "palette" or "screen". Free it with gear_bytes_free. NULL if there isn't one.
uint8_t *gear_picture(const GearSession *s, const char *what, const char *arguments, uint32_t *width, uint32_t *height, size_t *length);
/// Takes the sound made since last time: 48 kHz, left and right. Says how many numbers.
size_t gear_audio(GearSession *s, int16_t *out, size_t max);

/// Port 0 or 1; kind 0 none, 1 a pad, 2 a Light Phaser pointing at x and y (of 256 across, and -1 for off the screen), 3 a paddle turned to x (0 to 255).
/// Buttons, from bit 0: up, down, left, right, 1, 2, Start (or Pause), Reset.
void gear_input(GearSession *s, uint32_t port, uint8_t kind, uint16_t buttons, int16_t x, int16_t y);

/// Everything else, as JSON: {"ok": …} or {"error": "…"}. With no session, the few that don't need one.
char *gear_command(GearSession *s, const char *name, const char *arguments);
void gear_peek(const GearSession *s, uint32_t address, uint8_t *out, size_t length);
bool gear_poke(GearSession *s, uint32_t address, const uint8_t *data, size_t length);

/// Free it with gear_bytes_free.
uint8_t *gear_save_state(GearSession *s, size_t *length);
/// NULL if it worked, or why it didn't.
char *gear_load_state(GearSession *s, const uint8_t *data, size_t length);

/// What the cartridge keeps; or none, if nothing's been written there. Free it with gear_bytes_free.
uint8_t *gear_ram(const GearSession *s, size_t *length);
bool gear_load_ram(GearSession *s, const uint8_t *data, size_t length);

/// A small picture of a moment there is to go back to, and when it was.
uint64_t gear_thumbnail(const GearSession *s, size_t index, uint32_t *out);
