#include "EmuCore.h"
#include "DSCore.h"
#include <fcntl.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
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
	struct mCore* core;  // one of these two is set
	DSCore* ds;
	color_t video[EMU_STRIDE * 384];
	double phase;        // DS sound resampler
	int16_t last[2];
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
	if (e->ds) { ds_close(e->ds); free(e); return; }
	mCoreConfigDeinit(&e->core->config);
	e->core->deinit(e->core);  // also flushes and closes the save file
	free(e);
}

void emu_reset(EmuCore* e) { if (e->ds) ds_reset(e->ds); else e->core->reset(e->core); }
bool emu_is_ds(const EmuCore* e) { return e->ds != NULL; }
bool emu_is_gba(const EmuCore* e) { return e->core && e->core->platform(e->core) == mPLATFORM_GBA; }
double emu_fps(const EmuCore* e) { if (e->ds) return 33513982.0 / (355 * 6 * 263); return e->core->frequency(e->core) / (double) e->core->frameCycles(e->core); }
void emu_set_keys(EmuCore* e, uint32_t keys) { atomic_store(&e->keys, keys); }

void emu_touch(EmuCore* e, bool down, int x, int y) { if (e->ds) ds_touch(e->ds, down, x, y); }
void emu_blow(EmuCore* e, int n) { if (e->ds) ds_blow(e->ds, n); }
void emu_shut_lid(EmuCore* e, int n) { if (e->ds) ds_lid(e->ds, n); }
void emu_flush(EmuCore* e) { if (e->ds) ds_flush(e->ds); }

static void dsFrame(EmuCore* e, bool sound) {
	ds_keys(e->ds, atomic_load(&e->keys));
	ds_frame(e->ds, (uint32_t*) e->video);
	int16_t in[2048];
	int n;
	while ((n = ds_audio(e->ds, in, 1024)) > 0) {
		if (!sound) continue;
		// Stretch or squeeze by up to 0.5% to keep the buffer near 45 ms, as setRates does for mGBA.
		double want = e->sampleRate * 0.045, adj = ((double) emu_audio_buffered(e) - want) / want * 0.005;
		double step = 1.0 + (adj > 0.005 ? 0.005 : adj < -0.005 ? -0.005 : adj);
		uint32_t h = atomic_load_explicit(&e->head, memory_order_relaxed), t = atomic_load_explicit(&e->tail, memory_order_acquire);
		double p = e->phase;  // position between the previous sample (-1) and in[0]
		for (; p < n && h - t < RING; p += step, ++h) {
			int i = (int) p;
			double f = p - i;
			for (int c = 0; c < 2; ++c) {
				double a = i ? in[(i - 1) * 2 + c] : e->last[c];
				e->ring[(h & (RING - 1)) * 2 + c] = (int16_t) (a + (in[i * 2 + c] - a) * f);
			}
		}
		e->phase = p < n ? 0 : p - n;
		e->last[0] = in[n * 2 - 2];
		e->last[1] = in[n * 2 - 1];
		atomic_store_explicit(&e->head, h, memory_order_release);
	}
}

void emu_run_frame(EmuCore* e, bool sound) {
	if (e->ds) { dsFrame(e, sound); return; }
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
	if (e->ds) { *w = 256; *h = 384; }
	else e->core->desiredVideoDimensions(e->core, w, h);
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
	if (e->ds) { ds_flush(e->ds); return ds_save_state(e->ds, size); }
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
	if (e->ds) return ds_load_state(e->ds, data, size);
	struct VFile* vf = VFileFromConstMemory(data, size);
	if (!vf) return false;
	// Like desktop mGBA: the in-game save file is left alone when a state is loaded.
	bool ok = mCoreLoadStateNamed(e->core, vf, SAVESTATE_RTC);
	vf->close(vf);
	return ok;
}

int emu_set_cheats(EmuCore* e, const char* text) {
	if (e->ds) return ds_cheats(e->ds, text, &e->rejected);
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
uint32_t emu_peek8(EmuCore* e, uint32_t a) { if (e->ds) return ds_peek8(e->ds, a); return e->core->rawRead8(e->core, a, -1); }

static uint32_t rd(const uint8_t* p, int n) { uint32_t v = 0; while (n--) v = v << 8 | p[n]; return v; }

// Finds the first game in a zip. `off` is where its packed bytes start.
struct Entry { const char* name; unsigned nameLen, method; uint32_t crc; size_t packed, size, off; bool ds; };
static bool findRom(const uint8_t* z, size_t zs, struct Entry* o) {
	if (zs < 22) return false;
	size_t e = zs - 22, stop = zs > 65557 ? zs - 65557 : 0;
	while (rd(z + e, 4) != 0x06054b50) { if (e-- <= stop) return false; }
	unsigned count = rd(z + e + 10, 2);
	size_t p = rd(z + e + 16, 4);
	for (unsigned i = 0; i < count && p + 46 <= zs && rd(z + p, 4) == 0x02014b50; ++i) {
		unsigned nl = rd(z + p + 28, 2), skip = nl + rd(z + p + 30, 2) + rd(z + p + 32, 2);
		if (p + 46 + nl > zs) return false;
		struct Entry x = { (const char*) z + p + 46, nl, rd(z + p + 10, 2), rd(z + p + 16, 4), rd(z + p + 20, 4), rd(z + p + 24, 4), rd(z + p + 42, 4), false };
		p += 46 + skip;
		unsigned dot = nl;
		while (dot && x.name[dot - 1] != '.') --dot;
		char ext[5] = {0};
		if (!dot || nl - dot > 3 || nl - dot < 2) continue;
		for (unsigned k = dot; k < nl; ++k) ext[k - dot] = x.name[k] | 0x20;
		x.ds = !strcmp(ext, "nds");
		if (!x.ds && strcmp(ext, "gba") && strcmp(ext, "gb") && strcmp(ext, "gbc")) continue;
		if (nl >= 9 && !memcmp(x.name, "__MACOSX/", 9)) continue;
		if (!x.size || x.size > (x.ds ? 512u : 64u) << 20 || x.off + 30 > zs) return false;
		x.off += 30 + rd(z + x.off + 26, 2) + rd(z + x.off + 28, 2);
		if (x.off > zs || x.packed > zs - x.off || (x.method == 0 && x.packed != x.size)) return false;
		*o = x;
		return true;
	}
	return false;
}
// Unpacks the first `want` bytes. When that's all of it, the checksum must match too.
static bool unpack(const uint8_t* z, const struct Entry* x, uint8_t* out, size_t want) {
	bool ok = false;
	if (x->method == 0) { memcpy(out, z + x->off, want); ok = true; }
	else if (x->method == 8) {
		z_stream s = {0};
		s.next_in = (Bytef*) z + x->off; s.avail_in = (uInt) x->packed; s.next_out = out; s.avail_out = (uInt) want;
		if (inflateInit2(&s, -15) == Z_OK) {
			int r = inflate(&s, want == x->size ? Z_FINISH : Z_SYNC_FLUSH);
			ok = s.total_out == want && (r == Z_STREAM_END || want < x->size);
			inflateEnd(&s);
		}
	}
	return ok && (want < x->size || crc32(0, out, (uInt) want) == x->crc);
}

void* emu_unzip_rom(const void* zip, size_t zs, size_t* size, char* name, size_t nameSize) {
	struct Entry x;
	*size = 0;
	if (nameSize < 2 || !findRom(zip, zs, &x) || x.ds) return NULL;
	uint8_t* out = malloc(x.size);
	if (!out) return NULL;
	if (!unpack(zip, &x, out, x.size)) { free(out); return NULL; }
	unsigned a = x.nameLen;
	while (a && x.name[a - 1] != '/' && x.name[a - 1] != '\\') --a;
	size_t n = x.nameLen - a < nameSize - 1 ? x.nameLen - a : nameSize - 1;
	memcpy(name, x.name + a, n);
	name[n] = 0;
	*size = x.size;
	return out;
}

static const uint8_t* map(const char* path, size_t* n) {
	int fd = open(path, O_RDONLY);
	struct stat st;
	void* p = MAP_FAILED;
	if (fd >= 0 && !fstat(fd, &st) && st.st_size > 0) p = mmap(NULL, st.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
	if (fd >= 0) close(fd);
	if (p == MAP_FAILED) return NULL;
	*n = st.st_size;
	return p;
}
static int kind(const uint8_t* h) {
	if (rd(h + 0x15C, 2) == 0xCF56 && rd(h + 0x20, 4) >= 0x200) return 3;
	if (rd(h + 0x104, 4) == 0x6666EDCE) return 1;
	return h[0xB2] == 0x96 || h[3] == 0xEA ? 2 : 0;
}

int emu_identify(const char* path, uint8_t* h) {
	size_t n;
	const uint8_t* p = map(path, &n);
	if (!p) return 0;
	struct Entry x;
	bool ok = false;
	memset(h, 0, 512);
	if (n > 4 && rd(p, 4) == 0x04034b50) ok = findRom(p, n, &x) && x.size >= 512 && unpack(p, &x, h, 512);
	else if (n >= 512) { memcpy(h, p, 512); ok = true; }
	munmap((void*) p, n);
	return ok ? kind(h) : 0;
}

EmuCore* emu_open_file(const char* path, const char* savePath, double rate) {
	size_t n;
	const uint8_t* p = map(path, &n);
	if (!p) return NULL;
	EmuCore* e = NULL;
	struct Entry x = { .size = n };
	bool zip = n > 4 && rd(p, 4) == 0x04034b50;
	if ((!zip || findRom(p, n, &x)) && x.size >= 512) {
		uint8_t* rom = ds_alloc(x.size);
		if (rom && zip && !unpack(p, &x, rom, x.size)) { ds_free(rom); rom = NULL; }
		if (rom && !zip) memcpy(rom, p, n);
		munmap((void*) p, n);
		p = NULL;
		if (rom && kind(rom) == 3) {
			DSCore* d = ds_open(rom, x.size, savePath, rate);
			if (d) { e = calloc(1, sizeof(*e)); e->ds = d; e->sampleRate = rate; }
		} else if (rom) { e = emu_open(rom, x.size, savePath, rate); ds_free(rom); }
	}
	if (p) munmap((void*) p, n);
	return e;
}
void* emu_inflate(const void* data, size_t size, size_t unpacked) {
	uint8_t* o = malloc(unpacked + 1);
	z_stream s = {0};
	if (!o) return NULL;
	s.next_in = (Bytef*) data; s.avail_in = (uInt) size; s.next_out = o; s.avail_out = (uInt) unpacked;
	bool ok = inflateInit2(&s, -15) == Z_OK && inflate(&s, Z_FINISH) == Z_STREAM_END && s.total_out == unpacked;
	inflateEnd(&s);
	if (!ok) { free(o); return NULL; }
	o[unpacked] = 0;
	return o;
}
void emu_free(void* p) { free(p); }
