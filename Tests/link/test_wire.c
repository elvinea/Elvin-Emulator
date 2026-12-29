// The direct internet line: two phones in one process on a bad line, or (with a role) one phone, for the pretend routers in routers.py.
#include "EmuCore.h"
#include <arpa/inet.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>
extern int emu_wire_loss, emu_wire_lag; extern const char* emu_wire_stun;
static int bad;
#define T(c) do { if (!(c)) { bad = 1; printf("FAIL %d: %s\n", __LINE__, #c); } else puts("ok   " #c); fflush(stdout); } while (0)
static uint8_t* file(const char* p, size_t* n) { FILE* f = fopen(p, "rb"); if (!f) return NULL; fseek(f, 0, 2); *n = ftell(f); rewind(f); uint8_t* d = calloc(1, *n + 1); fread(d, 1, *n, f); fclose(f); return d; }
static uint64_t ms(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1000ull + t.tv_nsec / 1000000; }
static uint8_t *rom; static size_t rn;
typedef struct { EmuNet* n; int press, frames, waits, stopAt, saves, slow; uint8_t first; uint32_t sum; volatile int done; int bye, real; } Phone;
static void* phone(void* v) {
	Phone* p = v; uint8_t sav[32768]; memset(sav, 0xFF, sizeof sav); static uint8_t junk[300000]; if (!junk[0]) for (int i = 0; i < 300000; ++i) junk[i] = rand() | 1; size_t z; unsigned r = p->press + 1;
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

// A pretend address-lookup service
static int stunPort[2];
static void* stun(void* v) {
	int s = *(int*) v; uint8_t b[600];
	for (;;) { struct sockaddr_in a; socklen_t z = sizeof a; int n = recvfrom(s, b, sizeof b, 0, (void*) &a, &z); if (n < 20) continue;
		b[0] = 1; b[1] = 1; b[3] = 12; uint8_t x[12] = {0, 0x20, 0, 8, 0, 1}; uint8_t* p = (void*) &a.sin_port; x[6] = p[0] ^ 0x21; x[7] = p[1] ^ 0x12; p = (void*) &a.sin_addr; for (int i = 0; i < 4; ++i) x[8 + i] = p[i] ^ b[4 + i]; memcpy(b + 20, x, 12); sendto(s, b, 32, 0, (void*) &a, z); }
}
static void stunStart(int i) { static int s[2]; struct sockaddr_in a = { .sin_family = AF_INET }; a.sin_addr.s_addr = htonl(INADDR_LOOPBACK); s[i] = socket(AF_INET, SOCK_DGRAM, 0); bind(s[i], (void*) &a, sizeof a); socklen_t z = sizeof a; getsockname(s[i], (void*) &a, &z); stunPort[i] = ntohs(a.sin_port); pthread_t t; pthread_create(&t, 0, stun, &s[i]); }
static bool until(EmuWire* w, int s, int wait) { uint64_t t = ms(); while (emu_wire_status(w) < s && ms() - t < wait) usleep(5000); return emu_wire_status(w) >= s; }

static int role(int c, char** v) {     // host|join dir gateway stuns reply? wait
	bool host = !strcmp(v[2], "host"), reply = atoi(v[6]); char inv[200], rep[200], code[700], tmp[210]; size_t n; EmuWire* w; int give = atoi(v[7]);
	snprintf(inv, 200, "%s/invite", v[3]); snprintf(rep, 200, "%s/reply", v[3]); emu_wire_stun = v[5];
	uint64_t t = ms();
	if (host) { w = emu_wire_open(NULL, v[4], 2, "James"); until(w, EMU_WIRE_READY, 12000); printf("host ready after %d ms, doors %d\n", (int) (ms() - t), emu_wire_doors(w)); emu_wire_code(w, code, 700); snprintf(tmp, 210, "%s.t", inv); FILE* f = fopen(tmp, "w"); fputs(code, f); fclose(f); rename(tmp, inv); }
	else { char* i; while (!(i = (char*) file(inv, &n))) usleep(10000); w = emu_wire_open(i, v[4], 2, "Sam"); if (!w) { puts("bad invite"); return 1; } }
	t = ms(); bool sent = !reply;
	while (emu_wire_status(w) < EMU_WIRE_CONNECTED && ms() - t < give) {
		usleep(5000);
		if (!sent && !host && emu_wire_status(w) == EMU_WIRE_READY) { printf("join doors %d\n", emu_wire_doors(w)); emu_wire_code(w, code, 700); snprintf(tmp, 210, "%s.t", rep); FILE* f = fopen(tmp, "w"); fputs(code, f); fclose(f); rename(tmp, rep); sent = true; }
		if (!sent && host) { char* r = (char*) file(rep, &n); if (r) { if (emu_wire_reply(w, r) != 1) puts("bad reply"); sent = true; } }
	}
	bool ok = emu_wire_status(w) == EMU_WIRE_CONNECTED;
	printf("%s %s after %d ms\n", v[2], ok ? "CONNECTED" : "no way through", (int) (ms() - t)); fflush(stdout);
	if (ok) {
		Phone p = { .press = host ? 300 : 9999, .stopAt = host ? 700 : 5000, .bye = host, .n = emu_net_new(host, host ? "James" : "Sam", 2, "aa", "Link") };
		emu_wire_run(w, p.n); phone(&p); emu_net_finish(p.n);
		size_t z; uint8_t* s = emu_net_save(p.n, &z);
		printf("%s played %d frames, sum %08x, reason %d, saved %d\n", v[2], p.frames, p.sum, emu_net_reason(p.n), p.saves || s); emu_wire_close(w); emu_net_close(p.n);
	} else emu_wire_close(w);
	return !ok;
}
static void play(int loss, int lag, bool bulk) {
	emu_wire_loss = loss; emu_wire_lag = lag; char code[700], back[700];
	EmuWire* a = emu_wire_open(NULL, "127.0.0.1", 2, "James"); T(until(a, EMU_WIRE_READY, 12000)); T(emu_wire_code(a, code, 700) > 40);
	EmuWire* b = emu_wire_open(code, "127.0.0.1", 2, "Sam"); T(b != NULL); T(until(b, EMU_WIRE_CONNECTED, 15000) && until(a, EMU_WIRE_CONNECTED, 15000));
	T(emu_wire_open("gs1aaaaaaaaaaaaaaaaaaaaaaaaaa", "", 2, "x") == NULL);
	if (bulk) {   // a big save both ways, byte for byte, through emu_net's own checking
		Phone p = { .press = 300, .stopAt = 700, .bye = 1, .n = emu_net_new(true, "J", 2, "aa", "One") }, q = { .press = 9999, .stopAt = 5000, .n = emu_net_new(false, "S", 2, "bb", "Two") };
		emu_wire_run(a, p.n); emu_wire_run(b, q.n); pthread_t t[2]; pthread_create(t, 0, phone, &p); pthread_create(t + 1, 0, phone, &q); pthread_join(t[0], 0); pthread_join(t[1], 0);
		printf("     loss %d%% lag %d: ping %d, frames %d %d, waits %d %d, reasons %d %d\n", loss, lag, emu_net_ping(p.n), p.frames, q.frames, p.waits, q.waits, emu_net_reason(p.n), emu_net_reason(q.n));
		T(p.sum && p.sum == q.sum); T(emu_net_reason(q.n) == EMU_NET_LEFT); emu_wire_close(a); emu_wire_close(b); emu_net_close(p.n); emu_net_close(q.n);
	} else { emu_wire_close(a); emu_wire_close(b); }
	emu_wire_loss = emu_wire_lag = 0;
}
// Pushes a lot of bytes through by pretending to be a conversation: messages of a kind the other side ignores
static void flood(int loss, int lag) {
	emu_wire_loss = loss; emu_wire_lag = lag; char code[700];
	EmuWire* a = emu_wire_open(NULL, "127.0.0.1", 2, "James"); until(a, EMU_WIRE_READY, 12000); emu_wire_code(a, code, 700); EmuWire* b = emu_wire_open(code, "127.0.0.1", 2, "Sam"); until(a, EMU_WIRE_CONNECTED, 15000); until(b, EMU_WIRE_CONNECTED, 15000);
	EmuNet *x = emu_net_new(true, "J", 2, "aa", "One"), *y = emu_net_new(false, "S", 2, "bb", "Two"); emu_wire_run(a, x); emu_wire_run(b, y);
	uint64_t t = ms(); while ((emu_net_status(x) != EMU_NET_MET || emu_net_status(y) != EMU_NET_MET) && ms() - t < 10000) { emu_net_idle(x, false); emu_net_idle(y, false); usleep(1000); }
	size_t big = 700000; uint8_t* s = malloc(big); srand(5); for (size_t i = 0; i < big; ++i) s[i] = rand();
	t = ms(); emu_net_start(x, rom, rn, s, 131072, s, big, rom, rn, 48000); emu_net_start(y, rom, rn, s, 32768, NULL, 0, rom, rn, 48000);
	while (emu_net_status(y) == EMU_NET_STARTING && ms() - t < 40000) { emu_net_idle(x, false); emu_net_idle(y, false); usleep(1000); }
	printf("     830 KB at loss %d%% lag %d took %d ms, status %d reason %d\n", loss, lag, (int) (ms() - t), emu_net_status(y), emu_net_reason(y));
	// The state is nonsense, so the game refuses it: but only once every byte has arrived and unpacked
	T(emu_net_status(y) >= EMU_NET_RUNNING && emu_net_reason(y) != EMU_NET_LOST && emu_net_reason(y) != EMU_NET_VERSION && ms() - t < 40000);
	emu_wire_close(a); emu_wire_close(b); emu_net_close(x); emu_net_close(y); free(s); emu_wire_loss = emu_wire_lag = 0;
}
int main(int c, char** v) {
	rom = file(v[1], &rn);
	if (c > 7) return role(c, v);
	stunStart(0); stunStart(1); static char at[80]; snprintf(at, 80, "127.0.0.1:%d,127.0.0.1:%d", stunPort[0], stunPort[1]); emu_wire_stun = at;
	// Codes
	EmuWire* a = emu_wire_open(NULL, "", 2, "Jamés with a very long name"); char code[700], up[1000], name[40]; int sys = 0; until(a, EMU_WIRE_READY, 12000);
	int k = emu_wire_code(a, code, 700); printf("     code of %d: %s\n", k, code); T(k > 40 && k < 220); T(emu_wire_doors(a) & EMU_WIRE_ONLINE);
	snprintf(up, 1000, "Come and trade! https://x.github.io/y/join.html#%s\nsee you", code); T(emu_wire_read(up, &sys, name, 40) == 1 && sys == 2 && !strncmp(name, "Jamés", 6));
	for (int i = 0; code[i]; ++i) if (code[i] >= 'a' && code[i] <= 'z' && i > 2) up[i] = code[i] - 32; else up[i] = code[i]; up[k] = 0; T(emu_wire_read(up, &sys, name, 40) == 1);
	T(emu_wire_read("hello gs1 there", &sys, name, 40) == 0 && emu_wire_read("", &sys, name, 40) == 0); { int hits = 0; for (int i = 3; i < k; ++i) { char q[700]; strcpy(q, code); q[i] = q[i] == 'a' ? 'b' : 'a'; if (strcmp(q, code)) hits += emu_wire_read(q, &sys, name, 40) != 0; q[i] = 0; hits += emu_wire_read(q, &sys, name, 40) != 0; } printf("     damaged codes let through: %d\n", hits); T(hits <= 1); }
	// A stranger with a different secret, and noise, get nowhere
	EmuWire* z = emu_wire_open(NULL, "", 2, "Z"); until(z, EMU_WIRE_READY, 12000); char other[700]; emu_wire_code(z, other, 700); EmuWire* b = emu_wire_open(code, "", 2, "Sam"); T(until(b, EMU_WIRE_CONNECTED, 5000)); emu_wire_code(b, up, 700); T(emu_wire_read(up, &sys, name, 40) == 2); T(emu_wire_reply(z, up) == 2); T(emu_wire_reply(a, up) == 1); T(emu_wire_reply(a, "no") == 0); T(emu_wire_open(up, "", 2, "x") == NULL);
	T(emu_wire_status(z) == EMU_WIRE_READY); EmuWire* d = emu_wire_open(code, "", 2, "Late"); usleep(1500000); T(emu_wire_status(d) != EMU_WIRE_CONNECTED);   // the invite's been used
	emu_wire_close(a); emu_wire_close(b); emu_wire_close(z); emu_wire_close(d);
	play(0, 0, true); play(8, 45, true); play(20, 20, true); flood(0, 0); flood(3, 40); flood(10, 80);
	puts(bad ? "WIRE CHECKS FAILED" : "all wire checks passed"); return bad;
}
