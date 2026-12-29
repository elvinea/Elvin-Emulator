// melonDS behind a small C interface. EmuCore.c calls this when the game is a DS one; the apps never do.
#ifndef DS_CORE_H
#define DS_CORE_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct DSCore DSCore;
/// `rom` must come from ds_alloc. Ownership passes to the core, even on failure.
uint8_t* ds_alloc(size_t size);
void ds_free(uint8_t* rom);
DSCore* ds_open(uint8_t* rom, size_t size, const char* savePath, double sampleRate);
void ds_close(DSCore* d);
void ds_reset(DSCore* d);
void ds_keys(DSCore* d, uint32_t keys);
void ds_touch(DSCore* d, bool down, int x, int y);
void ds_blow(DSCore* d, int frames);
void ds_lid(DSCore* d, int frames);
/// Runs a frame and writes 256x384 R,G,B,X pixels.
void ds_frame(DSCore* d, uint32_t* pixels);
int ds_audio(DSCore* d, int16_t* stereo, int frames);
void ds_flush(DSCore* d);
void* ds_save_state(DSCore* d, size_t* size);
bool ds_load_state(DSCore* d, const void* data, size_t size);
int ds_cheats(DSCore* d, const char* text, int* rejected);
// Wireless play with one other DS. `send` gets each packet to carry across, and ds_link_in takes what arrives. Any thread.
void ds_identity(uint32_t id);  // used by the next ds_open: 0 for the usual address
void ds_link(DSCore* d, void (*send)(void* to, int type, int aid, uint64_t time, const uint8_t* data, int size), void* to);
void ds_link_in(DSCore* d, int type, int aid, uint64_t time, const uint8_t* data, int size);
uint32_t ds_peek8(DSCore* d, uint32_t address);
#ifdef __cplusplus
}
#endif
#endif
