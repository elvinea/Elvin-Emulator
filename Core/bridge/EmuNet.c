#include "EmuCore.h"
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <zlib.h>

#define VERSION 1        // change when anything that could make two phones disagree changes, the engine included
#define BIGGEST (4u << 20)
#define RINGS 256
enum { HELLO = 1, START, PING, PONG, READY, GO, INPUT, CHECK, PAUSE, BYE, AIR };

typedef struct { uint8_t* p; size_t n, cap; } Buf;
typedef struct { uint8_t *save, *state; size_t saveSize, stateSize; int64_t clock; } Begin;
struct EmuNet {
	pthread_mutex_t m;
	pthread_cond_t c;
	bool host, over, told, ready, theyReady, started, theyStarted, building;
	int status, reason, system, side;
	char sha[41], theirs[3][129];
	Buf in, out;
	size_t sent;
	uint64_t heard, pinged, tended;
	double ping;
	int pings;
	bool paused, theyPaused;
	Begin mine, other;
	uint8_t *rom, *theirRom;
	size_t romSize, theirSize;
	double rate;
	EmuLink* link;
	EmuCore* ds;
	int delay;
	uint32_t frame, said, got;            // next frame to run, to send keys for, and to hear keys for
	uint16_t myKeys[RINGS], theirKeys[RINGS];
	uint32_t checks[RINGS], checkFrame[RINGS];
	uint32_t saves, pending;              // the engine's save counter, and the frame the newest one settled on
	bool hasPending, commit;
};

static uint64_t ms(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1000ull + t.tv_nsec / 1000000; }
static void put(Buf* b, const void* p, size_t n) {
	if (b->n + n > b->cap) { b->cap = (b->n + n) * 2 + 64; b->p = realloc(b->p, b->cap); }
	if (n) memcpy(b->p + b->n, p, n);
	b->n += n;
}
static void num(Buf* b, uint64_t v, int n) { uint8_t x[8]; for (int i = 0; i < n; ++i) x[i] = v >> (8 * i); put(b, x, n); }
static uint64_t get(const uint8_t* p, int n) { uint64_t v = 0; while (n--) v = v << 8 | p[n]; return v; }
// Everything below with "locked" in mind: the caller holds n->m.
static void say(EmuNet* n, int type, const void* p, size_t size) {
	if (n->told) return;
	num(&n->out, size + 1, 4); num(&n->out, type, 1); put(&n->out, p, size);
	pthread_cond_broadcast(&n->c);
}
static void end(EmuNet* n, int reason) {
	if (n->over) return;
	n->over = true;
	n->reason = reason;
	n->status = EMU_NET_ENDED;
	pthread_cond_broadcast(&n->c);
}
static void bye(EmuNet* n, int tell, int reason) {
	if (n->over) return;
	uint8_t r = tell;
	say(n, BYE, &r, 1);
	n->told = true;
	end(n, reason);
}

EmuNet* emu_net_new(bool host, const char* name, int system, const char* sha1, const char* title) {
	EmuNet* n = calloc(1, sizeof(*n));
	pthread_mutex_init(&n->m, NULL);
	pthread_cond_init(&n->c, NULL);
	n->host = host; n->system = system; n->side = host ? 0 : 1; n->heard = ms();
	strncpy(n->sha, sha1, 40);
	Buf b = {0};
	size_t a = strlen(name), t = strlen(title);
	if (a > 60) a = 60;
	if (t > 120) t = 120;
	put(&b, "GSLK", 4); num(&b, VERSION, 2); num(&b, system, 1); put(&b, n->sha, 40);
	num(&b, a, 1); put(&b, name, a); num(&b, t, 1); put(&b, title, t);
	say(n, HELLO, b.p, b.n);
	free(b.p);
	return n;
}

static bool readBegin(Begin* b, const uint8_t* p, size_t n) {
	if (n < 16) return false;
	b->clock = (int64_t) get(p, 8);
	b->saveSize = get(p + 8, 4); b->stateSize = get(p + 12, 4);
	if (b->saveSize > BIGGEST || b->stateSize > BIGGEST) return false;
	uLongf all = b->saveSize + b->stateSize;
	uint8_t* raw = malloc(all + 1);
	uLongf got = all;
	bool ok = raw && (!all || (uncompress(raw, &got, p + 16, n - 16) == Z_OK && got == all));
	if (ok) {
		b->save = malloc(b->saveSize + 1); memcpy(b->save, raw, b->saveSize);
		b->state = malloc(b->stateSize + 1); memcpy(b->state, raw + b->saveSize, b->stateSize);
	}
	free(raw);
	return ok;
}
static void go(EmuNet* n) {
	if (n->system != 3) {
		for (int i = 0; i < n->delay; ++i) n->myKeys[i] = n->theirKeys[i] = 0;
		n->said = n->got = n->delay;
	}
	n->status = EMU_NET_RUNNING;
	pthread_cond_broadcast(&n->c);
}
static void maybeGo(EmuNet* n) {
	if (!n->host || !n->ready || !n->theyReady || n->status != EMU_NET_STARTING) return;
	// Keys take effect a few frames late, so they reach the other phone in time. Slower connections need longer.
	int d = (int) (n->ping / 2 / 16.7) + 2;
	n->delay = d < 2 ? 2 : d > 15 ? 15 : d;
	uint8_t b = n->delay;
	say(n, GO, &b, 1);
	go(n);
}
static void agree(EmuNet* n, uint32_t frame, uint32_t check, bool theirCheck) {
	// Whichever of the two arrives second does the comparing
	uint32_t* slot = &n->checks[(frame / 30) % (RINGS / 2) + (theirCheck ? RINGS / 2 : 0)];
	uint32_t* when = &n->checkFrame[slot - n->checks];
	*slot = check; *when = frame + 1;
	int o = (int) ((slot - n->checks + RINGS / 2) % RINGS);
	if (n->checkFrame[o] == frame + 1 && n->checks[o] != check) bye(n, EMU_NET_DRIFT, EMU_NET_DRIFT);
}
static void message(EmuNet* n, int type, const uint8_t* p, size_t size) {
	switch (type) {
	case HELLO: {
		if (n->status != EMU_NET_CALLING || size < 49 || memcmp(p, "GSLK", 4)) { bye(n, EMU_NET_VERSION, EMU_NET_VERSION); return; }
		if (get(p + 4, 2) != VERSION) { bye(n, EMU_NET_VERSION, EMU_NET_VERSION); return; }
		size_t a = p[47];
		if (48 + a + 1 > size || 49 + a + p[48 + a] > size || a > 128 || p[48 + a] > 128) { bye(n, EMU_NET_VERSION, EMU_NET_VERSION); return; }
		memcpy(n->theirs[0], p + 48, a);
		memcpy(n->theirs[1], p + 49 + a, p[48 + a]);
		memcpy(n->theirs[2], p + 7, 40);
		if (p[6] != n->system) { bye(n, EMU_NET_SYSTEM, EMU_NET_SYSTEM); return; }
		n->status = EMU_NET_MET;
		break;
	}
	case PING: say(n, PONG, p, size); break;
	case PONG:
		if (size == 8) { double t = (double) (ms() - get(p, 8)); n->ping = n->pings++ ? n->ping * 0.75 + t * 0.25 : t; }
		break;
	case START:
		if (n->system == 3 || n->theyStarted || n->status < EMU_NET_MET || !readBegin(&n->other, p, size)) { bye(n, EMU_NET_FAILED, EMU_NET_FAILED); return; }
		n->theyStarted = true;
		break;
	case READY: n->theyReady = true; maybeGo(n); break;
	case GO:
		if (n->host || !n->ready || size != 1 || p[0] < 1 || p[0] > 30 || n->status != EMU_NET_STARTING) { bye(n, EMU_NET_FAILED, EMU_NET_FAILED); return; }
		n->delay = p[0];
		go(n);
		break;
	case INPUT:
		if (size != 6 || n->status != EMU_NET_RUNNING || get(p, 4) != n->got || n->got - n->frame >= RINGS / 2) { bye(n, EMU_NET_FAILED, EMU_NET_FAILED); return; }
		n->theirKeys[n->got++ % RINGS] = (uint16_t) get(p + 4, 2);
		n->theyPaused = false;
		break;
	case CHECK: if (size == 8 && n->status == EMU_NET_RUNNING) agree(n, (uint32_t) get(p, 4), (uint32_t) get(p + 4, 4), true); break;
	case PAUSE: n->theyPaused = size && p[0]; break;
	case BYE: n->told = true; end(n, !size || p[0] == EMU_NET_OK || p[0] == EMU_NET_LOST ? EMU_NET_LEFT : p[0] > EMU_NET_FAILED ? EMU_NET_FAILED : p[0]); break;
	case AIR: if (n->ds && size >= 10) emu_ds_link_in(n->ds, p[0], p[1], get(p + 2, 8), p + 10, (int) size - 10); break;
	default: break;  // something a newer version says
	}
	pthread_cond_broadcast(&n->c);
}
void emu_net_feed(EmuNet* n, const void* data, size_t size) {
	pthread_mutex_lock(&n->m);
	n->heard = ms();
	if (!n->over) put(&n->in, data, size);
	size_t at = 0;
	while (!n->over && n->in.n - at >= 5) {
		size_t len = get(n->in.p + at, 4);
		if (!len || len > BIGGEST) { bye(n, EMU_NET_VERSION, EMU_NET_VERSION); break; }
		if (n->in.n - at < 4 + len) break;
		message(n, n->in.p[at + 4], n->in.p + at + 5, len - 1);
		at += 4 + len;
	}
	if (at) { memmove(n->in.p, n->in.p + at, n->in.n - at); n->in.n -= at; }
	pthread_mutex_unlock(&n->m);
}
int emu_net_take(EmuNet* n, void* out, int max, int wait) {
	pthread_mutex_lock(&n->m);
	if (n->sent == n->out.n && !n->over) {
		struct timespec t;
		clock_gettime(CLOCK_REALTIME, &t);
		t.tv_sec += wait / 1000; t.tv_nsec += (wait % 1000) * 1000000L;
		if (t.tv_nsec >= 1000000000L) { t.tv_nsec -= 1000000000L; ++t.tv_sec; }
		pthread_cond_timedwait(&n->c, &n->m, &t);
	}
	size_t k = n->out.n - n->sent;
	if (k > (size_t) max) k = max;
	if (k) memcpy(out, n->out.p + n->sent, k);
	n->sent += k;
	if (n->sent == n->out.n) n->sent = n->out.n = 0;
	int r = k ? (int) k : n->over ? -1 : 0;
	pthread_mutex_unlock(&n->m);
	return r;
}
void emu_net_drop(EmuNet* n) { pthread_mutex_lock(&n->m); n->told = true; end(n, EMU_NET_LOST); pthread_mutex_unlock(&n->m); }
void emu_net_leave(EmuNet* n, int reason) { pthread_mutex_lock(&n->m); bye(n, reason, EMU_NET_OK); pthread_mutex_unlock(&n->m); }

// Keeps the line warm, notices when it's gone dead, and builds the game once both sides have sent theirs.
static void tend(EmuNet* n) {
	uint64_t t = ms();
	if (n->over) return;
	if (n->tended && t - n->tended > 3000) n->heard += t - n->tended;   // this phone was asleep, so silence proves nothing
	n->tended = t;
	bool settling = n->status != EMU_NET_RUNNING && n->status != EMU_NET_CALLING;
	if (t - n->pinged >= (settling ? 100 : 1000)) { n->pinged = t; uint8_t b[8]; for (int i = 0; i < 8; ++i) b[i] = t >> (8 * i); say(n, PING, b, 8); }
	if (t - n->heard > (n->theyPaused ? 60000 : 10000)) { n->told = true; end(n, EMU_NET_LOST); return; }
	if (n->started && n->theyStarted && !n->ready && !n->building) {
		n->building = true;
		pthread_mutex_unlock(&n->m);
		EmuLink* l = emu_link_new(n->rate);
		Begin *a = n->host ? &n->mine : &n->other, *b = n->host ? &n->other : &n->mine;
		bool ok = emu_link_load(l, 0, n->host ? n->rom : n->theirRom, n->host ? n->romSize : n->theirSize, a->save, a->saveSize, a->state, a->stateSize, a->clock)
			&& emu_link_load(l, 1, n->host ? n->theirRom : n->rom, n->host ? n->theirSize : n->romSize, b->save, b->saveSize, b->state, b->stateSize, b->clock)
			&& emu_link_start(l);
		pthread_mutex_lock(&n->m);
		if (!ok) { emu_link_close(l); bye(n, EMU_NET_FAILED, EMU_NET_FAILED); return; }
		emu_link_listen(l, n->side);
		n->link = l;
		n->ready = true;
		say(n, READY, NULL, 0);
		maybeGo(n);
	}
}
void emu_net_start(EmuNet* n, const void* rom, size_t romSize, const void* save, size_t saveSize, const void* state, size_t stateSize, const void* theirRom, size_t theirSize, double rate) {
	pthread_mutex_lock(&n->m);
	if (n->status == EMU_NET_MET && n->system != 3) {
		n->rate = rate;
		n->rom = malloc(n->romSize = romSize); memcpy(n->rom, rom, romSize);
		n->theirRom = malloc(n->theirSize = theirSize); memcpy(n->theirRom, theirRom, theirSize);
		n->mine.save = malloc(saveSize + 1); if (saveSize) memcpy(n->mine.save, save, saveSize); n->mine.saveSize = saveSize;
		n->mine.state = malloc(stateSize + 1); if (stateSize) memcpy(n->mine.state, state, stateSize); n->mine.stateSize = stateSize;
		time_t t = time(NULL);
		n->mine.clock = t;
		if (n->system == 2) { struct tm x; localtime_r(&t, &x); n->mine.clock = timegm(&x); }
		uLongf z = compressBound(saveSize + stateSize);
		uint8_t *raw = malloc(saveSize + stateSize + 1), *packed = malloc(z);
		memcpy(raw, n->mine.save, saveSize); memcpy(raw + saveSize, n->mine.state, stateSize);
		compress2(packed, &z, raw, saveSize + stateSize, 6);
		Buf b = {0};
		num(&b, n->mine.clock, 8); num(&b, saveSize, 4); num(&b, stateSize, 4); put(&b, packed, z);
		say(n, START, b.p, b.n);
		free(b.p); free(raw); free(packed);
		n->started = true;
		n->status = EMU_NET_STARTING;
	}
	pthread_mutex_unlock(&n->m);
}
static void air(void* to, int type, int aid, uint64_t time, const uint8_t* p, int size) {
	EmuNet* n = to;
	Buf b = {0};
	num(&b, type, 1); num(&b, aid, 1); num(&b, time, 8); put(&b, p, size > 0 ? size : 0);
	pthread_mutex_lock(&n->m);
	if (!n->over && n->status == EMU_NET_RUNNING) say(n, AIR, b.p, b.n);
	pthread_mutex_unlock(&n->m);
	free(b.p);
}
void emu_net_start_ds(EmuNet* n, EmuCore* ds) {
	emu_ds_link(ds, air, n);
	pthread_mutex_lock(&n->m);
	if (n->status == EMU_NET_MET && n->system == 3) {
		n->ds = ds; n->ready = true; n->status = EMU_NET_STARTING;
		say(n, READY, NULL, 0);
		maybeGo(n);
	}
	pthread_mutex_unlock(&n->m);
}

int emu_net_frame(EmuNet* n, uint32_t keys, bool sound) {
	pthread_mutex_lock(&n->m);
	if (n->paused) { n->paused = false; uint8_t b = 0; say(n, PAUSE, &b, 1); }
	tend(n);
	if (n->over) { pthread_mutex_unlock(&n->m); return 2; }
	if (n->status != EMU_NET_RUNNING) { pthread_mutex_unlock(&n->m); return 0; }
	if (n->ds) { pthread_mutex_unlock(&n->m); return 1; }
	if (n->said == n->frame + n->delay) {
		n->myKeys[n->said % RINGS] = keys & 0x3FF;
		uint8_t b[6];
		for (int i = 0; i < 4; ++i) b[i] = n->said >> (8 * i);
		b[4] = keys; b[5] = keys >> 8 & 3;
		say(n, INPUT, b, 6);
		++n->said;
	}
	// A save only counts once the other phone has run past it too. Its keys for a frame leave when it's `delay` frames short.
	if (n->hasPending && n->got > n->pending + 1 + n->delay) { n->hasPending = false; n->commit = true; }
	if (n->got <= n->frame) { pthread_mutex_unlock(&n->m); return 0; }
	uint32_t f = n->frame, a = n->myKeys[f % RINGS], b = n->theirKeys[f % RINGS];
	pthread_mutex_unlock(&n->m);
	emu_link_frame(n->link, n->host ? a : b, n->host ? b : a, sound);
	uint32_t check = f % 30 == 0 ? emu_link_check(n->link) : 0, saves = emu_link_saves(n->link);
	pthread_mutex_lock(&n->m);
	if (saves != n->saves) { n->saves = saves; n->pending = f; n->hasPending = true; }
	if (f % 30 == 0) {
		uint8_t m[8];
		for (int i = 0; i < 4; ++i) { m[i] = f >> (8 * i); m[4 + i] = check >> (8 * i); }
		say(n, CHECK, m, 8);
		agree(n, f, check, false);
	}
	++n->frame;
	pthread_mutex_unlock(&n->m);
	return 1;
}
void emu_net_idle(EmuNet* n, bool paused) {
	pthread_mutex_lock(&n->m);
	if (paused && !n->paused && n->status == EMU_NET_RUNNING) { n->paused = true; uint8_t b = 1; say(n, PAUSE, &b, 1); }
	tend(n);
	pthread_mutex_unlock(&n->m);
}
void emu_net_finish(EmuNet* n) {
	if (!n->link || !n->frame || n->reason == EMU_NET_DRIFT) return;
	// Play out the keys both phones already have, then hold nothing. That way both carry on to the same end, even though
	// they can't hear each other any more. Keys leave well before they take effect, so the other phone will have them too.
	for (int i = 0; i < 900 && (i < 90 || emu_link_saving(n->link)); ++i, ++n->frame) {
		uint32_t a = n->frame < n->said ? n->myKeys[n->frame % RINGS] : 0, b = n->frame < n->got ? n->theirKeys[n->frame % RINGS] : 0;
		emu_link_frame(n->link, n->host ? a : b, n->host ? b : a, false);
	}
	pthread_mutex_lock(&n->m);
	if (n->hasPending || emu_link_saves(n->link) != n->saves) { n->saves = emu_link_saves(n->link); n->hasPending = false; n->commit = true; }
	pthread_mutex_unlock(&n->m);
}
void* emu_net_save(EmuNet* n, size_t* size) {
	*size = 0;
	pthread_mutex_lock(&n->m);
	bool yes = n->commit;
	n->commit = false;
	pthread_mutex_unlock(&n->m);
	return yes ? emu_link_save(n->link, n->side, size) : NULL;
}

int emu_net_status(EmuNet* n) { pthread_mutex_lock(&n->m); int v = n->status; pthread_mutex_unlock(&n->m); return v; }
int emu_net_reason(EmuNet* n) { pthread_mutex_lock(&n->m); int v = n->reason; pthread_mutex_unlock(&n->m); return v; }
int emu_net_ping(EmuNet* n) { pthread_mutex_lock(&n->m); int v = (int) n->ping; pthread_mutex_unlock(&n->m); return v; }
bool emu_net_peer_paused(EmuNet* n) { pthread_mutex_lock(&n->m); bool v = n->theyPaused; pthread_mutex_unlock(&n->m); return v; }
void emu_net_peer(EmuNet* n, int what, char* out, size_t max) {
	pthread_mutex_lock(&n->m);
	if (max) { strncpy(out, what >= 0 && what < 3 ? n->theirs[what] : "", max - 1); out[max - 1] = 0; }
	pthread_mutex_unlock(&n->m);
}
EmuLink* emu_net_link(EmuNet* n) { pthread_mutex_lock(&n->m); EmuLink* l = n->link; pthread_mutex_unlock(&n->m); return l; }
int emu_net_side(EmuNet* n) { return n->side; }
void emu_net_close(EmuNet* n) {
	if (!n) return;
	if (n->ds) emu_ds_link(n->ds, NULL, NULL);
	emu_link_close(n->link);
	free(n->in.p); free(n->out.p); free(n->mine.save); free(n->mine.state); free(n->other.save); free(n->other.state); free(n->rom); free(n->theirRom);
	pthread_cond_destroy(&n->c);
	pthread_mutex_destroy(&n->m);
	free(n);
}
