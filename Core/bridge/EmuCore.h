// Small C interface between the apps and the engines: mGBA for GB, GBC and GBA, melonDS for DS.
#ifndef EMU_CORE_H
#define EMU_CORE_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct EmuCore EmuCore;

#define EMU_STRIDE 256  // pixels per row in the video buffer
static const uint32_t EMU_A = 1;
static const uint32_t EMU_B = 2;
static const uint32_t EMU_SELECT = 4;
static const uint32_t EMU_START = 8;
static const uint32_t EMU_RIGHT = 16;
static const uint32_t EMU_LEFT = 32;
static const uint32_t EMU_UP = 64;
static const uint32_t EMU_DOWN = 128;
static const uint32_t EMU_R = 256;
static const uint32_t EMU_L = 512;
static const uint32_t EMU_X = 1024;  // DS only
static const uint32_t EMU_Y = 2048;

/// Opens a game straight from its file, zipped or not. The only way to open DS games, which can be 512 MB.
EmuCore* _Nullable emu_open_file(const char* _Nonnull path, const char* _Nonnull savePath, double sampleRate);
/// Reads the first 512 bytes of the game without loading it all. Returns 0 not a game, 1 Game Boy, 2 GBA, 3 DS.
int emu_identify(const char* _Nonnull path, uint8_t* _Nonnull header512);
EmuCore* _Nullable emu_open(const void* _Nonnull rom, size_t size, const char* _Nonnull savePath, double sampleRate);
void emu_close(EmuCore* _Nullable e);
void emu_reset(EmuCore* _Nonnull e);
bool emu_is_gba(const EmuCore* _Nonnull e);
bool emu_is_ds(const EmuCore* _Nonnull e);
/// DS touchscreen, 0-255 by 0-191. Thread-safe, like the keys.
void emu_touch(EmuCore* _Nonnull e, bool down, int x, int y);
/// DS microphone noise, for games that ask you to blow, and shutting the lid. Both last for a number of frames.
void emu_blow(EmuCore* _Nonnull e, int frames);
void emu_shut_lid(EmuCore* _Nonnull e, int frames);
/// Writes out any DS save data that hasn't reached the file yet.
void emu_flush(EmuCore* _Nonnull e);
double emu_fps(const EmuCore* _Nonnull e);

/// Thread-safe. Keys are applied at the start of the next frame.
void emu_set_keys(EmuCore* _Nonnull e, uint32_t keys);
/// Runs one frame. When `sound` is false the frame's audio is thrown away (fast-forward).
void emu_run_frame(EmuCore* _Nonnull e, bool sound);
/// Pixels are R,G,B,X bytes, EMU_STRIDE pixels per row. DS games give both screens, top then bottom, as 256x384.
const uint32_t* _Nonnull emu_pixels(const EmuCore* _Nonnull e, unsigned* _Nonnull width, unsigned* _Nonnull height);
/// Thread-safe against emu_run_frame. Fills interleaved-free float channels, padding with silence.
void emu_read_audio(EmuCore* _Nonnull e, float* _Nonnull left, float* _Nonnull right, size_t frames);
size_t emu_audio_buffered(const EmuCore* _Nonnull e);

/// Returns a malloc'd state (free it with emu_free), or NULL.
void* _Nullable emu_save_state(EmuCore* _Nonnull e, size_t* _Nonnull size);
bool emu_load_state(EmuCore* _Nonnull e, const void* _Nonnull data, size_t size);

/// Replaces every active cheat with the contents of an mGBA .cheats file.
/// ROM patches from cheats that are gone are undone. Returns the number of cheats loaded, or -1.
int emu_set_cheats(EmuCore* _Nonnull e, const char* _Nonnull text);
/// How many codes the engine refused in the last emu_set_cheats call.
int emu_cheats_rejected(const EmuCore* _Nonnull e);
uint32_t emu_peek8(EmuCore* _Nonnull e, uint32_t address);

/// Finds the first .gba/.gb/.gbc inside a zip and unpacks it. Returns malloc'd data and the file name.
void* _Nullable emu_unzip_rom(const void* _Nonnull zip, size_t zipSize, size_t* _Nonnull size, char* _Nonnull name, size_t nameSize);
/// Unpacks one raw-deflate chunk, for the DS cheat library.
void* _Nullable emu_inflate(const void* _Nonnull data, size_t size, size_t unpacked);
void emu_free(void* _Nullable p);
#endif
