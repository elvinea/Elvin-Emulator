// Two pretend phones with a slow, jittery line between them.
#include "EmuCore.h"
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
static int bad;
#define T(c) do { if (!(c)) { bad = 1; printf("FAIL %d: %s\n", __LINE__, #c); } else puts("ok   " #c); } while (0)
static uint8_t* file(const char* p, size_t* n) { FILE* f = fopen(p, "rb"); fseek(f, 0, 2); *n = ftell(f); rewind(f); uint8_t* d = malloc(*n); fread(d, 1, *n, f); fclose(f); return d; }
static uint64_t ms(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1000ull + t.tv_nsec / 1000000; }
typedef struct { EmuNet *from, *to; int lag; volatile int cut, stop; int chop; } Wire;
typedef struct { uint64_t at; int n; uint8_t d[4096]; } Pkt;
static void* wire(void* v) {
	Wire* w = v; static __thread Pkt* q; q = malloc(sizeof(Pkt) * 512); int h = 0, t = 0; unsigned r = 7; uint64_t last = 0;
	while (!w->stop) {
		if (t - h < 500) { Pkt* p = &q[t % 512]; int n = emu_net_take(w->from, p->d, w->chop ? 1 + rand_r(&r) % 40 : 4096, 1); if (n > 0) { p->n = n; p->at = ms() + w->lag + (w->lag ? rand_r(&r) % (w->lag / 2 + 1) : 0); if (p->at < last) p->at = last; last = p->at; ++t; } else if (n < 0 && h == t) break; }
		while (h < t && q[h % 512].at <= ms()) { if (!w->cut) emu_net_feed(w->to, q[h % 512].d, q[h % 512].n); ++h; }
	}
	if (w->cut) emu_net_drop(w->to);
	free(q); return NULL;
}
static uint8_t *rom; static size_t rn;
typedef struct { EmuNet* n; int press, frames, waits, stopAt, saves, slow; uint8_t first; uint32_t sum; volatile int done; int bye, real; } Phone;
static void* phone(void* v) {
	Phone* p = v; uint8_t sav[32768]; memset(sav, 0xFF, sizeof sav); size_t z; unsigned r = p->press + 1;
	uint64_t give = ms() + 60000;
	while (emu_net_status(p->n) < EMU_NET_MET && ms() < give) { emu_net_idle(p->n, false); usleep(1000); }
	usleep(p->slow * 1000);
	emu_net_start(p->n, rom, rn, sav, sizeof sav, NULL, 0, rom, rn, 48000);
	uint64_t t0 = 0;
	while (ms() < give) {
		int k = emu_net_frame(p->n, p->frames >= p->press && p->frames < p->press + 4 ? EMU_A : rand_r(&r) % 6 ? 0 : EMU_B, true);
		if (k == 2) break;
		if (!k) { ++p->waits; usleep(500); } else if (++p->frames == p->stopAt) { if (p->bye) emu_net_leave(p->n, EMU_NET_OK); break; }
		if (k && p->frames == 600) p->sum = emu_link_check(emu_net_link(p->n));
		if (k) { if (!t0) t0 = ms(); long w = (long) (t0 + p->frames * 1000 / (p->real ? 60 : 240)) - (long) ms(); if (w > 0) usleep(w * 1000); }  // four times real speed
		uint8_t* s = emu_net_save(p->n, &z); if (s) { ++p->saves; p->first = s[0]; free(s); }
	}
	p->done = 1; return NULL;
}
static void go(int lag, int chop, Phone* a, Phone* b, int cutAt) {
	a->n = emu_net_new(true, "James é", 2, "aa", "Link One"); b->n = emu_net_new(false, "Sam", 2, "bb", "Link Two");
	Wire w1 = { a->n, b->n, lag, 0, 0, chop }, w2 = { b->n, a->n, lag, 0, 0, chop }; pthread_t t[4];
	pthread_create(t, 0, wire, &w1); pthread_create(t + 1, 0, wire, &w2); pthread_create(t + 2, 0, phone, a); pthread_create(t + 3, 0, phone, b);
	while (!(a->done && b->done)) { usleep(1000); if (cutAt && a->frames >= cutAt) { w1.cut = w2.cut = 1; w1.stop = w2.stop = 1; cutAt = 0; } }
	usleep(300000); w1.stop = w2.stop = 1; for (int i = 0; i < 4; ++i) pthread_join(t[i], 0);
	for (int i = 0; i < 2; ++i) { Phone* p = i ? b : a; emu_net_finish(p->n); size_t z; uint8_t* s = emu_net_save(p->n, &z); if (s) { ++p->saves; p->first = s[0]; free(s); } }
	printf("     lag %d: ping %d, frames %d %d, waits %d %d, reasons %d %d, saves %d %d\n", lag, emu_net_ping(a->n), a->frames, b->frames, a->waits, b->waits, emu_net_reason(a->n), emu_net_reason(b->n), a->saves, b->saves);
}
int main(int c, char** v) {
	rom = file(v[1], &rn); char s[130];
	{ Phone a = { .press = 300, .stopAt = 900, .bye = 1 }, b = { .press = 9999, .stopAt = 5000, .slow = 300 }; go(12, 1, &a, &b, 0);
	  T(a.sum && a.sum == b.sum); T(emu_net_reason(b.n) == EMU_NET_LEFT && emu_net_reason(a.n) == EMU_NET_OK); T(a.saves == 1 && a.first != 0xFF); T(b.saves >= 1 && b.first == 0xFF);
	  emu_net_peer(a.n, 0, s, sizeof s); T(!strcmp(s, "Sam")); emu_net_peer(b.n, 0, s, sizeof s); T(!strcmp(s, "James é")); emu_net_peer(b.n, 1, s, sizeof s); T(!strcmp(s, "Link One")); emu_net_peer(b.n, 2, s, sizeof s); T(!strcmp(s, "aa")); T(emu_net_side(a.n) == 0 && emu_net_side(b.n) == 1);
	  emu_net_close(a.n); emu_net_close(b.n); }
	{ Phone a = { .press = 300, .stopAt = 700, .bye = 1 }, b = { .press = 9999, .stopAt = 5000 }; go(80, 0, &a, &b, 0); T(a.sum && a.sum == b.sum); emu_net_close(a.n); emu_net_close(b.n); }
	// The line's cut just as one side is saving: both must still end up with a finished save
	{ Phone a = { .press = 300, .stopAt = 5000, .real = 1 }, b = { .press = 9999, .stopAt = 5000, .real = 1 }; go(12, 0, &a, &b, 303); T(emu_net_reason(a.n) == EMU_NET_LOST && emu_net_reason(b.n) == EMU_NET_LOST); T(a.frames < 340); T(a.saves == 1 && a.first != 0xFF && b.saves == 1); emu_net_close(a.n); emu_net_close(b.n); }
	// Refusals and rubbish
	uint8_t buf[512]; int n;
	EmuNet *x = emu_net_new(true, "x", 2, "a", "t"), *y = emu_net_new(false, "y", 1, "b", "u"); n = emu_net_take(x, buf, 512, 0); emu_net_feed(y, buf, n); T(emu_net_status(y) == EMU_NET_ENDED && emu_net_reason(y) == EMU_NET_SYSTEM);
	while ((n = emu_net_take(y, buf, 512, 0)) > 0) emu_net_feed(x, buf, n); T(n == -1); T(emu_net_reason(x) == EMU_NET_SYSTEM); emu_net_close(x); emu_net_close(y);
	x = emu_net_new(true, "x", 2, "a", "t"); y = emu_net_new(false, "y", 2, "b", "u"); n = emu_net_take(x, buf, 512, 0); emu_net_feed(y, buf, n); T(emu_net_status(y) == EMU_NET_MET); emu_net_leave(y, EMU_NET_NO_GAME); while ((n = emu_net_take(y, buf, 512, 0)) > 0) emu_net_feed(x, buf, n); T(emu_net_reason(x) == EMU_NET_NO_GAME); emu_net_close(x); emu_net_close(y);
	srand(1); for (int i = 0; i < 3000; ++i) { x = emu_net_new(i & 1, "x", 2, "a", "t"); y = emu_net_new(0, "y", 2, "b", "u"); if (i & 2) { n = emu_net_take(y, buf, 512, 0); emu_net_feed(x, buf, n); if (i & 4) emu_net_start(x, rom, rn, NULL, 0, NULL, 0, rom, rn, 48000); }
		for (int k = 0; k < 6; ++k) { int z = rand() % 60; uint8_t j[80] = { z + 1, 0, 0, 0, rand() % 12 }; for (int q = 5; q < 80; ++q) j[q] = rand() % 3 ? rand() : 0; emu_net_feed(x, j, 5 + z); emu_net_idle(x, false); } emu_net_close(x); emu_net_close(y); } T(1);
	puts(bad ? "NET CHECKS FAILED" : "all net checks passed"); return bad;
}
