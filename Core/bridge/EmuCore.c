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
#include <mgba/internal/gb/gb.h>
#include <mgba/internal/gb/io.h>
#include <mgba/internal/sm83/sm83.h>
#include <mgba/internal/arm/arm.h>
#include <mgba/internal/gba/gba.h>
#include <mgba/internal/gba/io.h>

#include <stddef.h>
#include <time.h>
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

static EmuCore* openCore(const void* rom, size_t size, struct VFile* save, double sampleRate) {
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
	if (save) core->loadSave(core, save);
	core->reset(core);
	setRates(e);
	return e;
}
EmuCore* emu_open(const void* rom, size_t size, const char* savePath, double sampleRate) { return openCore(rom, size, VFileOpen(savePath, O_CREAT | O_RDWR), sampleRate); }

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
void emu_ds_identity(uint32_t id) { ds_identity(id); }
void emu_ds_link(EmuCore* e, EmuAir send, void* to) { if (e->ds) ds_link(e->ds, send, to); }
void emu_ds_link_in(EmuCore* e, int type, int aid, uint64_t time, const uint8_t* p, int n) { if (e->ds) ds_link_in(e->ds, type, aid, time, p, n); }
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

static void pump(EmuCore* e, bool sound) {
	struct mCore* c = e->core;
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

void emu_run_frame(EmuCore* e, bool sound) {
	if (e->ds) { dsFrame(e, sound); return; }
	struct mCore* c = e->core;
	c->setKeys(c, atomic_load(&e->keys));
	setRates(e);
	c->runFrame(c);
	pump(e, sound);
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

// ---- the link cable ----
// Two games in one process, joined by a pretend cable. The one that's behind always runs next, one engine event at a
// time, so the pair behaves the same every time from the same start and the same key presses. That's what lets two
// phones each run both games and only swap key presses.
struct Side {
	struct GBASIODriver gba;  // these two must come first in their own wrappers, see sideOf
	struct GBSIODriver gb;
	struct mTimingEvent done;
	EmuCore* e;
	EmuLink* l;
	int id;
	int mode;            // the GBA serial mode this side has open, or -1
	bool busy, hears;    // hears: the other side's data is coming, not just silence
	uint64_t started;    // when the current transfer began, in this pair's shared time
	uint64_t clock;      // shared time so far, and the engine's own 32-bit clock when it was last read
	uint32_t last;
	uint32_t frames;     // finished pictures
	struct VFile* save;  // in memory: the app writes the real file only when both phones agree
	uint8_t* stable;
	size_t stableSize;
	color_t shown[EMU_STRIDE * 160];
};
struct EmuLink {
	struct Side s[2];
	uint16_t multi[2];
	uint32_t normal;     // what the parent's sending in normal mode
	uint64_t now;
	int listen;
	double rate;
	uint32_t frame, seen, good, quiet, stableCount;
	bool dirty;
};

static struct mTiming* clockOf(struct Side* s) { return s->e->core->platform(s->e->core) == mPLATFORM_GBA ? &((struct GBA*) s->e->core->board)->timing : &((struct GB*) s->e->core->board)->timing; }
static uint64_t timeOf(struct Side* s) {
	uint32_t t = (uint32_t) mTimingCurrentTime(clockOf(s));
	s->clock += (int32_t) (t - s->last);
	s->last = t;
	return s->clock;
}
static struct Side* other(struct Side* s) { return &s->l->s[!s->id]; }
// Schedules this side's end of a transfer for a moment in shared time. If that's just gone, it happens straight away.
static void doneAt(struct Side* s, uint64_t t) {
	int64_t in = (int64_t) (t - timeOf(s));
	mTimingDeschedule(clockOf(s), &s->done);
	mTimingSchedule(clockOf(s), &s->done, in < 1 ? 1 : (int32_t) in);
}

static struct GBASIO* sio(struct Side* s) { return &((struct GBA*) s->e->core->board)->sio; }
static uint16_t* io(struct Side* s, unsigned reg) { return &((struct GBA*) s->e->core->board)->memory.io[reg >> 1]; }
static void lines(EmuLink* l) {
	bool ready = l->s[0].mode == SIO_MULTI && l->s[1].mode == SIO_MULTI;
	for (int i = 0; i < 2; ++i) if (l->s[i].mode == SIO_MULTI) sio(&l->s[i])->siocnt = GBASIOMultiplayerSetReady(sio(&l->s[i])->siocnt, ready);
}
static bool gbaLoad(struct GBASIODriver* d) {
	struct Side* s = (struct Side*) d;
	s->mode = d->p->mode;
	if (s->mode == SIO_MULTI) {
		d->p->siocnt = GBASIOMultiplayerSetSlave(d->p->siocnt, s->id);
		d->p->rcnt = (d->p->rcnt & ~4) | (s->id ? 4 : 0);
	}
	lines(s->l);
	return true;
}
static bool gbaUnload(struct GBASIODriver* d) {
	struct Side* s = (struct Side*) d;
	s->mode = -1;
	s->busy = false;
	mTimingDeschedule(clockOf(s), &s->done);
	lines(s->l);
	return true;
}
static void startMulti(struct Side* s) {
	EmuLink* l = s->l;
	uint64_t t = timeOf(s), end = t + GBASIOCyclesPerTransfer[GBASIOMultiplayerGetBaud(sio(s)->siocnt)][1];
	for (int i = 0; i < 2; ++i) {
		struct Side* x = &l->s[i];
		l->multi[i] = 0xFFFF;
		if (x->mode != SIO_MULTI) continue;
		l->multi[i] = *io(x, REG_SIOMLT_SEND);
		for (int k = 0; k < 4; ++k) io(x, REG_SIOMULTI0)[k] = 0xFFFF;
		sio(x)->siocnt = GBASIOMultiplayerFillBusy(sio(x)->siocnt);
		sio(x)->rcnt &= ~1;
		x->busy = true;
		x->started = t;
		doneAt(x, end);
	}
}
static void startNormal(struct Side* s, uint16_t value) {
	bool wide = s->mode == SIO_NORMAL_32;
	int32_t cycles = (value & 2 ? 8 : 64) * (wide ? 32 : 8);
	uint64_t t = timeOf(s);
	if (!s->id) s->l->normal = wide ? *io(s, REG_SIODATA32_LO) | (uint32_t) *io(s, REG_SIODATA32_HI) << 16 : *io(s, REG_SIODATA8) & 0xFF;
	for (int i = 0; i < 2; ++i) {
		struct Side* x = &s->l->s[i];
		if (x->mode != s->mode || (x != s && (s->id || !(sio(x)->siocnt & 0x80)))) continue;  // the cable only carries the first console's clock
		x->busy = true;
		x->hears = x != s;
		x->started = t;
		doneAt(x, t + cycles);
	}
}
static uint16_t gbaWrite(struct GBASIODriver* d, uint32_t address, uint16_t value) {
	struct Side* s = (struct Side*) d;
	if (address == REG_SIOMLT_SEND) {
		// This side can be a hair behind the other. A value it wrote before the transfer began still counts.
		if (s->mode == SIO_MULTI && s->busy && timeOf(s) <= s->started) s->l->multi[s->id] = value;
		return value;
	}
	if (address != REG_SIOCNT || (s->mode != SIO_MULTI && s->mode != SIO_NORMAL_8 && s->mode != SIO_NORMAL_32)) return value;
	if (s->mode == SIO_MULTI) {
		bool go = !s->id && (value & 0x80) && !s->busy;
		// Bits 2 to 7 belong to the hardware
		value = (value & 0xFF03) | (d->p->siocnt & 0x7C) | (s->busy ? 0x80 : 0);
		if (go) { d->p->siocnt = value; startMulti(s); value = d->p->siocnt; }
	} else {
		value = GBASIONormalClearSi(value);
		if (s->id && (other(s)->mode == s->mode)) value = GBASIONormalSetSi(value, GBASIONormalGetIdleSo(sio(other(s))->siocnt));
		if (s->busy) value |= 0x80;
		else if ((value & 0x81) == 0x81) startNormal(s, value);
		else if ((value & 0x80) && s->id && other(s)->busy && other(s)->mode == s->mode && timeOf(s) <= other(s)->started) {
			s->busy = s->hears = true;
			s->started = other(s)->started;
			doneAt(s, timeOf(other(s)) + mTimingUntil(clockOf(other(s)), &other(s)->done));
		}
		if (!s->id && other(s)->mode == s->mode && !other(s)->busy) sio(other(s))->siocnt = GBASIONormalSetSi(sio(other(s))->siocnt, GBASIONormalGetIdleSo(value));
	}
	return value;
}
static void gbaDone(struct mTiming* t, void* u, uint32_t late) {
	struct Side* s = u;
	struct GBASIO* o = sio(s);
	if (!s->busy) return;
	s->busy = false;
	if (s->mode == SIO_MULTI) {
		io(s, REG_SIOMULTI0)[0] = s->l->multi[0];
		io(s, REG_SIOMULTI0)[1] = s->l->multi[1];
		io(s, REG_SIOMULTI0)[2] = io(s, REG_SIOMULTI0)[3] = 0xFFFF;
		o->rcnt |= 1;
		o->siocnt = GBASIOMultiplayerSetId(GBASIOMultiplayerClearBusy(o->siocnt), s->id);
	} else {
		uint32_t v = s->hears ? s->l->normal : 0xFFFFFFFF;
		if (s->mode == SIO_NORMAL_32) { *io(s, REG_SIODATA32_LO) = v; *io(s, REG_SIODATA32_HI) = v >> 16; }
		else *io(s, REG_SIODATA8) = v & 0xFF;
		o->siocnt = GBASIONormalClearStart(o->siocnt);
	}
	if (o->siocnt & 0x4000) GBARaiseIRQ(o->p, GBA_IRQ_SIO, late);
}

// On Game Boy the engine shifts the bits itself. This only tells each side what's coming down the wire.
#define SIDE_GB(d) ((struct Side*) ((char*) (d) - offsetof(struct Side, gb)))
static struct GB* gb(struct Side* s) { return s->e->core->board; }
static void gbFollow(struct Side* s) {
	struct Side* o = other(s);
	struct GBSIO* x = &gb(s)->sio;
	x->pendingSB = gb(o)->memory.io[GB_REG_SB];
	x->remainingBits = 8;
	x->period = gb(o)->sio.period * (2 - gb(o)->doubleSpeed) / (2 - gb(s)->doubleSpeed);
	int64_t in = (int64_t) (o->started + x->period * (2 - gb(s)->doubleSpeed) - timeOf(s));
	mTimingDeschedule(clockOf(s), &x->event);
	mTimingSchedule(clockOf(s), &x->event, in < 1 ? 1 : (int32_t) in);
}
static void gbSB(struct GBSIODriver* d, uint8_t v) { (void) d; (void) v; }
static uint8_t gbSC(struct GBSIODriver* d, uint8_t v) {
	struct Side* s = SIDE_GB(d);
	struct Side* o = other(s);
	if ((v & 0x81) == 0x81) {
		s->started = timeOf(s);
		bool there = (gb(o)->memory.io[GB_REG_SC] & 0x81) == 0x80;
		d->p->pendingSB = there ? gb(o)->memory.io[GB_REG_SB] : 0xFF;
		if (there) gbFollow(o);
	} else if ((v & 0x81) == 0x80 && (gb(o)->memory.io[GB_REG_SC] & 0x81) == 0x81 && gb(o)->sio.remainingBits == 8 && timeOf(s) <= o->started) {
		// It got ready before the other side began, but is a hair behind
		gb(o)->sio.pendingSB = gb(s)->memory.io[GB_REG_SB];
		gbFollow(s);
	}
	return v;
}

EmuLink* emu_link_new(double sampleRate) {
	EmuLink* l = calloc(1, sizeof(*l));
	l->rate = sampleRate;
	for (int i = 0; i < 2; ++i) { l->s[i].id = i; l->s[i].l = l; l->s[i].mode = -1; }
	return l;
}
bool emu_link_load(EmuLink* l, int side, const void* rom, size_t size, const void* save, size_t saveSize, const void* state, size_t stateSize, int64_t clock) {
	struct Side* s = &l->s[side];
	if (s->e) return false;
	s->save = VFileMemChunk(save, saveSize);
	s->e = openCore(rom, size, s->save, l->rate);
	if (!s->e) return false;
	struct mCore* c = s->e->core;
	if (state && stateSize) {
		struct VFile* vf = VFileFromConstMemory(state, stateSize);
		bool ok = vf && mCoreLoadStateNamed(c, vf, 0);
		if (vf) vf->close(vf);
		if (!ok) c->reset(c);
	}
	// The game's clock runs from the moment both phones agreed on, not from each phone's own clock.
	if (c->platform(c) == mPLATFORM_GBA) {
		// Pokemon and others read the hour of the day, so find the time that reads the same on this phone.
		time_t t = (time_t) clock;
		struct tm n;
		gmtime_r(&t, &n);
		n.tm_isdst = -1;
		clock = mktime(&n);
	}
	c->rtc.override = RTC_FAKE_EPOCH;
	c->rtc.value = clock * 1000LL - (int64_t) c->frameCounter(c) * (c->frameCycles(c) * 1000LL) / c->frequency(c);
	s->done.context = s;
	s->done.name = "Link cable";
	s->done.callback = gbaDone;
	s->done.priority = 0x80;
	return true;
}
bool emu_link_start(EmuLink* l) {
	struct Side *a = &l->s[0], *b = &l->s[1];
	if (!a->e || !b->e || emu_is_gba(a->e) != emu_is_gba(b->e)) return false;
	for (int i = 0; i < 2; ++i) {
		struct Side* s = &l->s[i];
		s->last = (uint32_t) mTimingCurrentTime(clockOf(s));
		s->frames = s->e->core->frameCounter(s->e->core);
	}
	for (int i = 0; i < 2; ++i) {
		struct Side* s = &l->s[i];
		if (emu_is_gba(s->e)) {
			s->gba.load = gbaLoad; s->gba.unload = gbaUnload; s->gba.writeRegister = gbaWrite;
			GBASIOSetDriver(sio(s), &s->gba, SIO_NORMAL_8);
			GBASIOSetDriver(sio(s), &s->gba, SIO_MULTI);
		} else {
			s->gb.writeSB = gbSB; s->gb.writeSC = gbSC;
			GBSIOSetDriver(&gb(s)->sio, &s->gb);
		}
	}
	return true;
}
static uint32_t saveHash(EmuLink* l, int i) {
	struct VFile* v = l->s[i].save;
	size_t n = v->size(v);
	void* p = n ? v->map(v, n, MAP_READ) : NULL;
	uint32_t h = p ? (uint32_t) crc32((uint32_t) n, p, (uInt) n) : 0;
	if (p) v->unmap(v, p, n);
	return h;
}
static uint32_t bothSaves(EmuLink* l) { return saveHash(l, 0) * 31 + saveHash(l, 1); }
static void* copySave(struct Side* s, size_t* n) {
	*n = s->save->size(s->save);
	void* p = malloc(*n + 1);
	s->save->seek(s->save, 0, SEEK_SET);
	if (p) *n = s->save->read(s->save, p, *n);
	return p;
}
void emu_link_frame(EmuLink* l, uint32_t keys0, uint32_t keys1, bool sound) {
	struct Side *a = &l->s[0], *b = &l->s[1];
	a->e->core->setKeys(a->e->core, keys0);
	b->e->core->setKeys(b->e->core, keys1);
	if (!l->frame) l->seen = l->good = bothSaves(l);
	setRates(l->s[l->listen].e);
	l->now += a->e->core->frameCycles(a->e->core) * (emu_is_gba(a->e) ? 1 : 2);  // the GB engine counts in half cycles
	for (;;) {
		uint64_t ta = timeOf(a), tb = timeOf(b);
		struct Side* s = ta <= tb ? a : b;
		if ((ta <= tb ? ta : tb) >= l->now) break;
		s->e->core->runLoop(s->e->core);
		uint32_t f = s->e->core->frameCounter(s->e->core);
		if (f != s->frames) { s->frames = f; memcpy(s->shown, s->e->video, sizeof(s->shown)); }
	}
	for (int i = 0; i < 2; ++i) pump(l->s[i].e, sound && i == l->listen);
	++l->frame;
	if (l->frame % 6) return;
	// A save counts once neither game has touched its save memory for a second
	uint32_t h = bothSaves(l);
	if (h != l->seen) { l->seen = h; l->quiet = 0; }
	else if (h != l->good && ++l->quiet >= 10) {
		for (int i = 0; i < 2; ++i) { free(l->s[i].stable); l->s[i].stable = copySave(&l->s[i], &l->s[i].stableSize); }
		l->good = h;
		++l->stableCount;
	}
}
uint32_t emu_link_saves(const EmuLink* l) { return l->stableCount; }
bool emu_link_saving(const EmuLink* l) { return l->seen != l->good; }
void* emu_link_save(EmuLink* l, int side, size_t* size) {
	struct Side* s = &l->s[side];
	*size = 0;
	void* p = s->stable ? malloc(s->stableSize + 1) : NULL;
	if (p) memcpy(p, s->stable, *size = s->stableSize);
	return p;
}
void* emu_link_state(EmuLink* l, int side, size_t* size) { return emu_save_state(l->s[side].e, size); }
const uint32_t* emu_link_pixels(const EmuLink* l, int side, unsigned* w, unsigned* h) {
	l->s[side].e->core->desiredVideoDimensions(l->s[side].e->core, w, h);
	return (const uint32_t*) l->s[side].shown;
}
void emu_link_listen(EmuLink* l, int side) { l->listen = side; }
void emu_link_read_audio(EmuLink* l, float* left, float* right, size_t n) { emu_read_audio(l->s[l->listen].e, left, right, n); }
double emu_link_fps(const EmuLink* l) { return emu_fps(l->s[0].e); }
uint32_t emu_link_peek8(EmuLink* l, int side, uint32_t a) { return emu_peek8(l->s[side].e, a); }
uint32_t emu_link_check(EmuLink* l) {
	uint32_t h = 0;
	for (int i = 0; i < 2; ++i) {
		struct mCore* c = l->s[i].e->core;
		if (emu_is_gba(l->s[i].e)) {
			struct GBA* g = c->board;
			h = (uint32_t) crc32(h, (void*) g->memory.wram, SIZE_WORKING_RAM);
			h = (uint32_t) crc32(h, (void*) g->memory.iwram, SIZE_WORKING_IRAM);
			h = (uint32_t) crc32(h, (void*) g->cpu->gprs, sizeof(g->cpu->gprs));
		} else {
			struct GB* g = c->board;
			h = (uint32_t) crc32(h, g->memory.wram, GB_SIZE_WORKING_RAM);
			h = (uint32_t) crc32(h, g->memory.hram, GB_SIZE_HRAM);
			uint16_t r[2] = { g->cpu->pc, g->cpu->sp };
			h = (uint32_t) crc32(h, (void*) r, sizeof(r));
		}
	}
	return h;
}
void emu_link_close(EmuLink* l) {
	if (!l) return;
	for (int i = 0; i < 2; ++i) {
		struct Side* s = &l->s[i];
		if (!s->e) continue;
		if (emu_is_gba(s->e)) { GBASIOSetDriver(sio(s), NULL, SIO_NORMAL_8); GBASIOSetDriver(sio(s), NULL, SIO_MULTI); }
		else GBSIOSetDriver(&gb(s)->sio, NULL);
	}
	for (int i = 0; i < 2; ++i) { emu_close(l->s[i].e); free(l->s[i].stable); }
	free(l);
}
