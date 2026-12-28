#include "EmuCore.h"
#include <fcntl.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <zlib.h>
#include <mgba/core/blip_buf.h>
#include <mgba/core/cheats.h>
#include <mgba/core/config.h>
#include <mgba/core/core.h>
#include <mgba/core/log.h>
#include <mgba/core/serialize.h>
#include <mgba-util/vfs.h>

#define RING 16384u  // frames of stereo audio, power of two
struct EmuCore {
	struct mCore* core;
	color_t video[EMU_STRIDE * 256];
	double sampleRate;
	_Atomic uint32_t keys;
	int16_t ring[RING * 2];
	_Atomic uint32_t head, tail;
	bool primed;
	int rejected;
};

static void quiet(struct mLogger* l, int c, enum mLogLevel v, const char* f, va_list a) { (void) l; (void) c; (void) v; (void) f; (void) a; }
static struct mLogger logger = { .log = quiet };

static void setRates(EmuCore* e) {
	// Nudge the sound rate by up to 0.5% so the buffer hovers around 45 ms.
	double want = e->sampleRate * 0.045, have = (double) emu_audio_buffered(e);
	double adj = (have - want) / want * 0.005;
	if (adj > 0.005) adj = 0.005;
	if (adj < -0.005) adj = -0.005;
	double f = e->core->frequency(e->core), r = e->sampleRate * (1.0 - adj);
	blip_set_rates(e->core->getAudioChannel(e->core, 0), f, r);
	blip_set_rates(e->core->getAudioChannel(e->core, 1), f, r);
}

EmuCore* emu_open(const void* rom, size_t size, const char* savePath, double sampleRate) {
	mLogSetDefaultLogger(&logger);
	struct VFile* vf = VFileMemChunk(rom, size);
	if (!vf) return NULL;
	struct mCore* core = mCoreFindVF(vf);
	if (!core) { vf->close(vf); return NULL; }
	EmuCore* e = calloc(1, sizeof(*e));
	e->core = core;
	e->sampleRate = sampleRate;
	core->init(core);
	mCoreInitConfig(core, NULL);
	struct mCoreOptions opts = { .useBios = false, .skipBios = true, .volume = 0x100, .audioBuffers = 1024 };
	mCoreConfigLoadDefaults(&core->config, &opts);
	mCoreConfigSetDefaultIntValue(&core->config, "sgb.borders", 0);
	mCoreConfigSetDefaultValue(&core->config, "idleOptimization", "detect");
	mCoreLoadConfig(core);
	core->setVideoBuffer(core, e->video, EMU_STRIDE);
	core->setAudioBufferSize(core, 1024);
	if (!core->loadROM(core, vf)) {
		vf->close(vf);
		mCoreConfigDeinit(&core->config);
		core->deinit(core);
		free(e);
		return NULL;
	}
	struct VFile* save = VFileOpen(savePath, O_CREAT | O_RDWR);
	if (save) core->loadSave(core, save);
	core->reset(core);
	setRates(e);
	return e;
}

void emu_close(EmuCore* e) {
	if (!e) return;
	mCoreConfigDeinit(&e->core->config);
	e->core->deinit(e->core);  // also flushes and closes the save file
	free(e);
}

void emu_reset(EmuCore* e) { e->core->reset(e->core); }
bool emu_is_gba(const EmuCore* e) { return e->core->platform(e->core) == mPLATFORM_GBA; }
double emu_fps(const EmuCore* e) { return e->core->frequency(e->core) / (double) e->core->frameCycles(e->core); }
void emu_set_keys(EmuCore* e, uint32_t keys) { atomic_store(&e->keys, keys); }

void emu_run_frame(EmuCore* e, bool sound) {
	struct mCore* c = e->core;
	c->setKeys(c, atomic_load(&e->keys));
	setRates(e);
	c->runFrame(c);
	struct blip_t* l = c->getAudioChannel(c, 0);
	struct blip_t* r = c->getAudioChannel(c, 1);
	int16_t tmp[4096];
	int n;
	while ((n = blip_samples_avail(l)) > 0) {
		if (n > 2048) n = 2048;
		blip_read_samples(l, tmp, n, true);
		blip_read_samples(r, tmp + 1, n, true);
		if (!sound) continue;
		uint32_t h = atomic_load_explicit(&e->head, memory_order_relaxed);
		uint32_t t = atomic_load_explicit(&e->tail, memory_order_acquire);
		for (int i = 0; i < n && h - t < RING; ++i, ++h) {
			e->ring[(h & (RING - 1)) * 2] = tmp[i * 2];
			e->ring[(h & (RING - 1)) * 2 + 1] = tmp[i * 2 + 1];
		}
		atomic_store_explicit(&e->head, h, memory_order_release);
	}
}

const uint32_t* emu_pixels(const EmuCore* e, unsigned* w, unsigned* h) {
	e->core->desiredVideoDimensions(e->core, w, h);
	return (const uint32_t*) e->video;
}

size_t emu_audio_buffered(const EmuCore* e) {
	return atomic_load_explicit(&((EmuCore*) e)->head, memory_order_acquire) - atomic_load_explicit(&((EmuCore*) e)->tail, memory_order_acquire);
}

void emu_read_audio(EmuCore* e, float* left, float* right, size_t frames) {
	uint32_t t = atomic_load_explicit(&e->tail, memory_order_relaxed);
	uint32_t have = atomic_load_explicit(&e->head, memory_order_acquire) - t;
	if (!e->primed && have >= (uint32_t) (e->sampleRate * 0.03)) e->primed = true;
	if (have > (uint32_t) (e->sampleRate * 0.15)) {  // never let the sound lag far behind the picture
		uint32_t drop = have - (uint32_t) (e->sampleRate * 0.05);
		t += drop;
		have -= drop;
	}
	size_t n = e->primed ? (have < frames ? have : frames) : 0;
	for (size_t i = 0; i < n; ++i, ++t) {
		left[i] = e->ring[(t & (RING - 1)) * 2] / 32768.f;
		right[i] = e->ring[(t & (RING - 1)) * 2 + 1] / 32768.f;
	}
	if (n < frames) {
		e->primed = false;
		memset(left + n, 0, (frames - n) * sizeof(float));
		memset(right + n, 0, (frames - n) * sizeof(float));
	}
	atomic_store_explicit(&e->tail, t, memory_order_release);
}

void* emu_save_state(EmuCore* e, size_t* size) {
	*size = 0;
	struct VFile* vf = VFileMemChunk(NULL, 0);
	void* out = NULL;
	if (mCoreSaveStateNamed(e->core, vf, SAVESTATE_SAVEDATA | SAVESTATE_RTC)) {
		ssize_t n = vf->size(vf);
		if (n > 0 && (out = malloc(n))) {
			vf->seek(vf, 0, SEEK_SET);
			if (vf->read(vf, out, n) == n) *size = n;
			else { free(out); out = NULL; }
		}
	}
	vf->close(vf);
	return out;
}

bool emu_load_state(EmuCore* e, const void* data, size_t size) {
	struct VFile* vf = VFileFromConstMemory(data, size);
	if (!vf) return false;
	// Like desktop mGBA: the in-game save file is left alone when a state is loaded.
	bool ok = mCoreLoadStateNamed(e->core, vf, SAVESTATE_RTC);
	vf->close(vf);
	return ok;
}

int emu_set_cheats(EmuCore* e, const char* text) {
	struct mCheatDevice* d = e->core->cheatDevice(e->core);
	if (!d) return -1;
	while (mCheatSetsSize(&d->cheats)) {
		struct mCheatSet* s = *mCheatSetsGetPointer(&d->cheats, mCheatSetsSize(&d->cheats) - 1);
		s->enabled = false;
		mCheatRefresh(d, s);  // puts patched ROM bytes back
		mCheatRemoveSet(d, s);
		mCheatSetDeinit(s);
	}
	e->rejected = 0;
	size_t n = strlen(text);
	if (!n) return 0;
	// mGBA silently drops lines it can't read, so count what went in against what came out.
	int lines = 0, kept = 0;
	for (const char* p = text; p && *p;) {
		while (*p == ' ' || *p == '\r' || *p == '\n') ++p;
		if (*p && *p != '#' && *p != '!') ++lines;
		p = strchr(p, '\n');
	}
	struct VFile* vf = VFileFromConstMemory(text, n);
	bool ok = mCheatParseFile(d, vf);
	vf->close(vf);
	for (size_t i = 0; i < mCheatSetsSize(&d->cheats); ++i) kept += StringListSize(&(*mCheatSetsGetPointer(&d->cheats, i))->lines);
	e->rejected = lines - kept;
	return ok ? (int) mCheatSetsSize(&d->cheats) : -1;
}
int emu_cheats_rejected(const EmuCore* e) { return e->rejected; }
uint32_t emu_peek8(EmuCore* e, uint32_t a) { return e->core->rawRead8(e->core, a, -1); }

static uint32_t rd(const uint8_t* p, int n) { uint32_t v = 0; while (n--) v = v << 8 | p[n]; return v; }

void* emu_unzip_rom(const void* zip, size_t zs, size_t* size, char* name, size_t nameSize) {
	const uint8_t* z = zip;
	*size = 0;
	if (zs < 22 || nameSize < 2) return NULL;
	size_t e = zs - 22, stop = zs > 65557 ? zs - 65557 : 0;
	while (rd(z + e, 4) != 0x06054b50) { if (e-- <= stop) return NULL; }
	unsigned count = rd(z + e + 10, 2);
	size_t p = rd(z + e + 16, 4);
	for (unsigned i = 0; i < count && p + 46 <= zs && rd(z + p, 4) == 0x02014b50; ++i) {
		unsigned method = rd(z + p + 10, 2), nl = rd(z + p + 28, 2), skip = nl + rd(z + p + 30, 2) + rd(z + p + 32, 2);
		uint32_t crc = rd(z + p + 16, 4);
		size_t cs = rd(z + p + 20, 4), us = rd(z + p + 24, 4), off = rd(z + p + 42, 4);
		if (p + 46 + nl > zs) return NULL;
		const char* fn = (const char*) z + p + 46;
		p += 46 + skip;
		unsigned dot = nl;
		while (dot && fn[dot - 1] != '.') --dot;
		char ext[5] = {0};
		if (!dot || nl - dot > 3 || nl - dot < 2) continue;
		for (unsigned k = dot; k < nl; ++k) ext[k - dot] = fn[k] | 0x20;
		if (strcmp(ext, "gba") && strcmp(ext, "gb") && strcmp(ext, "gbc")) continue;
		if (nl >= 9 && !memcmp(fn, "__MACOSX/", 9)) continue;
		if (!us || us > 64u << 20 || off + 30 > zs) return NULL;
		size_t data = off + 30 + rd(z + off + 26, 2) + rd(z + off + 28, 2);
		if (data > zs || cs > zs - data) return NULL;
		uint8_t* out = malloc(us);
		if (!out) return NULL;
		bool ok = false;
		if (method == 0 && cs == us) { memcpy(out, z + data, us); ok = true; }
		else if (method == 8) {
			z_stream s = {0};
			s.next_in = (Bytef*) z + data; s.avail_in = (uInt) cs; s.next_out = out; s.avail_out = (uInt) us;
			if (inflateInit2(&s, -15) == Z_OK) { ok = inflate(&s, Z_FINISH) == Z_STREAM_END && s.total_out == us; inflateEnd(&s); }
		}
		if (!ok || crc32(0, out, (uInt) us) != crc) { free(out); return NULL; }
		unsigned a = nl;
		while (a && fn[a - 1] != '/' && fn[a - 1] != '\\') --a;
		size_t n = nl - a < nameSize - 1 ? nl - a : nameSize - 1;
		memcpy(name, fn + a, n); name[n] = 0;
		*size = us;
		return out;
	}
	return NULL;
}
void emu_free(void* p) { free(p); }
