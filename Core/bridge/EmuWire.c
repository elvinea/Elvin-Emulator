// A direct, encrypted line between two phones over the internet, with no server in between.
//
// The host makes an invite holding a one-time secret and every address it might be reached on. The other phone knocks on all
// of them. If the host's router won't let it in, it sends a reply holding its own addresses, and both knock at once: each
// router then takes the other's knocking for an answer. On top of that runs a small reliable stream, because the game's
// conversation needs every byte in order. Phones without the secret get no answer at all.
#include "EmuCore.h"
#include "../monocypher/monocypher.h"
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <poll.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

#define CANDS 8
#define RING (1u << 18)
#define PIECE 1000
#define SEGS 1024
#define GAPS 32
#define LEASE 7200            // seconds a router's door stays open if the app never gets to close it
#define HEAD 29               // type, number, both sessions, two clocks
enum { P_HELLO = 1, P_DATA, P_CLOSE };

typedef struct { uint8_t ip[16]; uint16_t port; } Addr;
typedef struct { uint32_t off, len, pn; uint64_t at; bool done; int tries; } Seg;
typedef struct { uint32_t a, b; } Gap;
struct EmuWire {
	pthread_mutex_t m;
	pthread_t io, gather, pump;
	bool host, over, pumping, gathered, wake, ipv4only, near;
	int sock, status, sys;
	uint16_t port;
	char gateway[64], name[32];
	uint8_t secret[16], tag[4], out[32], in[32], mine[8], theirs[8];
	uint64_t born, connectedAt;
	// where we might be found
	Addr lan, six, seen[2], door;
	bool symmetric, carrier;
	// asking a public service what our address looks like
	Addr stun[2];
	uint8_t ask[2][12];
	uint64_t asked, answered;
	// where they might be
	Addr cand[CANDS * 2], path;
	int cands;
	uint64_t knocked, eager, heard, heardPath, spoke;
	// the stream
	EmuNet* net;
	uint8_t *sb, *rb;
	uint32_t base, next, end, pn, topPn;    // sending: acknowledged up to, sent up to, written up to
	Seg seg[SEGS];
	uint32_t s0, s1;
	uint32_t topAcked, cutPn;
	double cwnd, srtt, var;
	uint32_t rbase, rgiven;                 // receiving: all here up to, handed over up to
	Gap gap[GAPS];
	int gaps, owe;
	uint64_t oweAt, echoAt;
	uint32_t echo;
	bool fin, theirFin;
	uint32_t finAt;
	int errors;
	// the router's door
	int doorKind;                           // 1 NAT-PMP, 2 PCP, 3 UPnP
	uint8_t doorNonce[12];
	char control[300], service[80], controlHost[64];
	int controlPort;
};

static uint64_t ms(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1000ull + t.tv_nsec / 1000000; }
static void w32(uint8_t* p, uint32_t v) { for (int i = 0; i < 4; ++i) p[i] = v >> (8 * i); }
static uint32_t r32(const uint8_t* p) { return p[0] | p[1] << 8 | p[2] << 16 | (uint32_t) p[3] << 24; }
#if defined(__linux__) && !defined(__ANDROID__)
#include <sys/random.h>
static void dice(void* p, size_t n) { while (getrandom(p, n, 0) != (ssize_t) n) {} }
#else
static void dice(void* p, size_t n) { arc4random_buf(p, n); }
#endif

// ---- addresses ----
static const uint8_t V4[12] = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xFF, 0xFF};
static bool isV4(const Addr* a) { return !memcmp(a->ip, V4, 12); }
static bool same(const Addr* a, const Addr* b) { return a->port == b->port && !memcmp(a->ip, b->ip, 16); }
static Addr fromSock(const struct sockaddr* s) {
	Addr a = {{0}, 0};
	if (s->sa_family == AF_INET) { const struct sockaddr_in* x = (const void*) s; memcpy(a.ip, V4, 12); memcpy(a.ip + 12, &x->sin_addr, 4); a.port = ntohs(x->sin_port); }
	else if (s->sa_family == AF_INET6) { const struct sockaddr_in6* x = (const void*) s; memcpy(a.ip, &x->sin6_addr, 16); a.port = ntohs(x->sin6_port); }
	return a;
}
static socklen_t toSock(const Addr* a, bool four, struct sockaddr_storage* o) {
	memset(o, 0, sizeof *o);
	if (four) { if (!isV4(a)) return 0; struct sockaddr_in* x = (void*) o; x->sin_family = AF_INET; memcpy(&x->sin_addr, a->ip + 12, 4); x->sin_port = htons(a->port); return sizeof *x; }
	struct sockaddr_in6* x = (void*) o; x->sin6_family = AF_INET6; memcpy(&x->sin6_addr, a->ip, 16); x->sin6_port = htons(a->port); return sizeof *x;
}
static bool privateV4(const uint8_t* p) { return p[0] == 10 || p[0] == 127 || (p[0] == 172 && p[1] >= 16 && p[1] < 32) || (p[0] == 192 && p[1] == 168) || (p[0] == 169 && p[1] == 254) || (p[0] == 100 && p[1] >= 64 && p[1] < 128); }
/// Which of our own addresses the phone would use to reach somewhere. Sends nothing.
static bool ownAddress(const char* to, int family, Addr* out) {
	int s = socket(family, SOCK_DGRAM, 0);
	if (s < 0) return false;
	struct sockaddr_storage a; socklen_t n = 0;
	memset(&a, 0, sizeof a);
	if (family == AF_INET) { struct sockaddr_in* x = (void*) &a; x->sin_family = AF_INET; x->sin_port = htons(53); inet_pton(AF_INET, to, &x->sin_addr); n = sizeof *x; }
	else { struct sockaddr_in6* x = (void*) &a; x->sin6_family = AF_INET6; x->sin6_port = htons(53); inet_pton(AF_INET6, to, &x->sin6_addr); n = sizeof *x; }
	bool ok = !connect(s, (void*) &a, n);
	n = sizeof a;
	ok = ok && !getsockname(s, (void*) &a, &n);
	close(s);
	if (ok) *out = fromSock((void*) &a);
	return ok;
}

// ---- invites and replies ----
static const char B32[] = "abcdefghijklmnopqrstuvwxyz234567";
static int pack(const uint8_t* p, int n, char* o, int max) {
	int k = 0, bits = 0; uint32_t v = 0;
	if (max < n * 8 / 5 + 6) return 0;
	o[k++] = 'g'; o[k++] = 's'; o[k++] = '1';
	for (int i = 0; i < n; ++i) { v = v << 8 | p[i]; bits += 8; while (bits >= 5) { o[k++] = B32[v >> (bits - 5) & 31]; bits -= 5; } }
	if (bits) o[k++] = B32[v << (5 - bits) & 31];
	o[k] = 0;
	return k;
}
typedef struct { int kind, sys, cands; uint8_t secret[16], tag[4]; Addr cand[CANDS]; char name[32]; } Note;
static bool unpack(const char* t, Note* o) {
	for (const char* s = strstr(t, "gs1"); s; s = strstr(s + 1, "gs1")) {
		uint8_t b[400]; int n = 0, bits = 0; uint32_t v = 0;
		for (const char* p = s + 3; *p && n < 400; ++p) {
			char c = *p >= 'A' && *p <= 'Z' ? *p + 32 : *p;
			const char* f = strchr(B32, c);
			if (!f) break;
			v = v << 5 | (uint32_t) (f - B32); bits += 5;
			if (bits >= 8) { b[n++] = v >> (bits - 8); bits -= 8; }
		}
		if (n < 10) continue;
		uint8_t h[4];
		crypto_blake2b(h, 4, b, n - 2);
		if (h[0] != b[n - 2] || h[1] != b[n - 1]) continue;
		n -= 2;
		memset(o, 0, sizeof *o);
		int at = 0;
		if (b[at++] != 1) continue;
		o->kind = b[at++]; o->sys = b[at++];
		if (o->kind > 1 || at + (o->kind ? 4 : 16) + 1 > n) continue;
		if (o->kind) { memcpy(o->tag, b + at, 4); at += 4; } else { memcpy(o->secret, b + at, 16); at += 16; crypto_blake2b(o->tag, 4, o->secret, 16); }
		int c = b[at++]; bool ok = c <= CANDS;
		for (int i = 0; ok && i < c; ++i) {
			int z = at < n && b[at] == 6 ? 16 : 4;
			if (at + 3 + z > n) { ok = false; break; }
			++at;
			if (z == 4) memcpy(o->cand[i].ip, V4, 12);
			memcpy(o->cand[i].ip + 16 - z, b + at, z); at += z;
			o->cand[i].port = b[at] | b[at + 1] << 8; at += 2;
		}
		if (!ok || at >= n || b[at] > 24 || at + 1 + b[at] > n) continue;
		o->cands = c;
		memcpy(o->name, b + at + 1, b[at]);
		return true;
	}
	return false;
}
int emu_wire_read(const char* text, int* system, char* name, size_t max) {
	Note n;
	if (!unpack(text, &n)) return 0;
	*system = n.sys;
	if (max) { strncpy(name, n.name, max - 1); name[max - 1] = 0; }
	return n.kind ? 2 : 1;
}
static int addCand(Addr* l, int n, int max, Addr a) {
	if (!a.port) return n;
	for (int i = 0; i < n; ++i) if (same(l + i, &a)) return n;
	if (n < max) l[n++] = a;
	return n;
}
int emu_wire_code(EmuWire* w, char* out, size_t max) {
	uint8_t b[300]; int n = 0;
	Addr l[CANDS]; int c = 0;
	if (max) out[0] = 0;
	pthread_mutex_lock(&w->m);
	bool ok = w->status != EMU_WIRE_PREPARING;
	if (w->door.ip[0] != 0xFF) c = addCand(l, c, CANDS, w->door);
	c = addCand(l, c, CANDS, w->seen[0]); c = addCand(l, c, CANDS, w->seen[1]);
	c = addCand(l, c, CANDS, w->six); c = addCand(l, c, CANDS, w->lan);
	b[n++] = 1; b[n++] = w->host ? 0 : 1; b[n++] = w->sys;
	if (w->host) { memcpy(b + n, w->secret, 16); n += 16; } else { memcpy(b + n, w->tag, 4); n += 4; }
	b[n++] = c;
	for (int i = 0; i < c; ++i) {
		int z = isV4(l + i) ? 4 : 16;
		b[n++] = z == 4 ? 4 : 6; memcpy(b + n, l[i].ip + 16 - z, z); n += z;
		b[n++] = l[i].port; b[n++] = l[i].port >> 8;
	}
	int k = (int) strlen(w->name);
	if (k > 24) { k = 24; while (k && (w->name[k] & 0xC0) == 0x80) --k; }
	b[n++] = k; memcpy(b + n, w->name, k); n += k;
	pthread_mutex_unlock(&w->m);
	uint8_t h[4]; crypto_blake2b(h, 4, b, n);
	b[n++] = h[0]; b[n++] = h[1];
	int r = ok && c ? pack(b, n, out, (int) max) : 0;
	crypto_wipe(b, sizeof b);
	return r;
}

// ---- sending and receiving packets. The caller holds w->m ----
#ifdef EMU_WIRE_TEST
int emu_wire_loss, emu_wire_lag;       // percent, and ms with as much again of jitter
const char* emu_wire_stun;
typedef struct { uint64_t at; int n; Addr to; uint8_t d[1400]; } Late;
static __thread unsigned luck;
static struct { pthread_mutex_t m; Late* q; } late = { PTHREAD_MUTEX_INITIALIZER, NULL };
#define LATE 4096
#endif
static void rawSend(EmuWire* w, const Addr* to, const void* p, int n) {
	struct sockaddr_storage s; socklen_t z = toSock(to, w->ipv4only, &s);
	if (z && w->sock >= 0 && sendto(w->sock, p, n, 0, (void*) &s, z) < 0 && (errno == EPIPE || errno == EBADF || errno == ENOTCONN)) ++w->errors;
}
static void toWire(EmuWire* w, const Addr* to, const uint8_t* p, int n) {
#ifdef EMU_WIRE_TEST
	if (!luck) luck = (unsigned) (uintptr_t) w ^ (unsigned) ms();
	if (emu_wire_loss && (int) (rand_r(&luck) % 100) < emu_wire_loss) return;
	if (emu_wire_lag) {
		if (!w->port) return;
		pthread_mutex_lock(&late.m);
		if (!late.q) late.q = calloc(LATE, sizeof(Late));
		for (int i = 0; i < LATE; ++i) if (!late.q[i].at) { late.q[i].at = ms() + emu_wire_lag + rand_r(&luck) % (emu_wire_lag / 4 + 1); late.q[i].n = n; late.q[i].to = *to; memcpy(late.q[i].d, p, n); memcpy(late.q[i].d + 1396, &w->sock, 4); break; }
		pthread_mutex_unlock(&late.m);
		return;
	}
#endif
	rawSend(w, to, p, n);
}
#ifdef EMU_WIRE_TEST
static void sendLate(EmuWire* w) {
	if (!emu_wire_lag || !late.q) return;
	pthread_mutex_lock(&late.m);
	uint64_t t = ms();
	for (int i = 0; i < LATE; ++i) if (late.q[i].at && late.q[i].at <= t && !memcmp(late.q[i].d + 1396, &w->sock, 4)) { rawSend(w, &late.q[i].to, late.q[i].d, late.q[i].n); late.q[i].at = 0; }
	pthread_mutex_unlock(&late.m);
}
#endif
static uint32_t say(EmuWire* w, const Addr* to, int type, const uint8_t* theirs, const uint8_t* body, int n) {
	uint8_t p[1300], c[1300];
	uint64_t t = ms();
	uint32_t pn = ++w->pn;
	p[0] = type; w32(p + 1, pn); memcpy(p + 5, w->mine, 8); memcpy(p + 13, theirs, 8);
	w32(p + 21, (uint32_t) t); w32(p + 25, w->echoAt ? w->echo + (uint32_t) (t - w->echoAt) : 0);
	if (n) memcpy(p + HEAD, body, n);
	dice(c, 24);
	crypto_aead_lock(c + 40, c + 24, w->out, c, NULL, 0, p, HEAD + n);
	toWire(w, to, c, 40 + HEAD + n);
	w->spoke = t;
	return pn;
}
static int ackBody(EmuWire* w, uint8_t* b) {
	int n = 0;
	w32(b, w->rbase); n = 5; b[4] = 0;
	for (int i = 0; i < w->gaps && i < 4; ++i) { w32(b + n, w->gap[i].a); w32(b + n + 4, w->gap[i].b); n += 8; ++b[4]; }
	w->owe = 0;
	return n;
}
static uint32_t sendRange(EmuWire* w, uint32_t off, uint32_t len) {
	uint8_t b[1200]; int n = ackBody(w, b);
	w32(b + n, off); n += 4;
	for (uint32_t i = 0; i < len; ++i) b[n + i] = w->sb[(off + i) % RING];
	return say(w, &w->path, P_DATA, w->theirs, b, n + len);
}
static Seg* seg(EmuWire* w, uint32_t i) { return &w->seg[i % SEGS]; }
static double rto(EmuWire* w) { double r = w->srtt ? w->srtt + 4 * w->var + 15 : 300; return r < 50 ? 50 : r > 2000 ? 2000 : r; }
static void transmit(EmuWire* w) {
	if (w->status != EMU_WIRE_CONNECTED) return;
	uint64_t t = ms();
	while (w->s0 != w->s1 && seg(w, w->s0)->done) ++w->s0;
	// Anything that's gone missing
	bool shrink = false;
	for (uint32_t i = w->s0; i != w->s1; ++i) {
		Seg* s = seg(w, i);
		if (s->done) continue;
		int k = s->tries < 5 ? s->tries : 5;
		bool late = t - s->at > rto(w) * (1 + k * 0.5);
		if (!late && (int32_t) (w->topAcked - s->pn) < 3) continue;
		if ((int32_t) (s->pn - w->cutPn) > 0) shrink = true;
		s->pn = sendRange(w, s->off, s->len); s->at = t; ++s->tries;
	}
	if (shrink) { w->cwnd = w->cwnd * 0.7 < 24 ? 24 : w->cwnd * 0.7; w->cutPn = w->pn; }
	while (w->next != w->end && w->next - w->base < w->cwnd * PIECE && w->s1 - w->s0 < SEGS - 1) {
		uint32_t len = w->end - w->next > PIECE ? PIECE : w->end - w->next;
		Seg* s = seg(w, w->s1++);
		*s = (Seg) { .off = w->next, .len = len };
		w->next += len;
		// Key presses are tiny, so each packet repeats everything not yet acknowledged. A lost packet then costs one frame, not a round trip.
		if (w->next - w->base <= PIECE) {
			uint32_t pn = sendRange(w, w->base, w->next - w->base);
			for (uint32_t i = w->s0; i != w->s1; ++i) { seg(w, i)->pn = pn; seg(w, i)->at = t; }
		} else { s->pn = sendRange(w, s->off, len); s->at = t; }
	}
}
static void gotAck(EmuWire* w, uint32_t a, uint32_t b) {
	for (uint32_t i = w->s0; i != w->s1; ++i) {
		Seg* s = seg(w, i);
		if (s->done || s->off - a > RING || s->off + s->len - a > b - a) continue;
		s->done = true;
		if ((int32_t) (s->pn - w->topAcked) > 0) w->topAcked = s->pn;
		if (w->next - w->base > PIECE && w->cwnd < 200) w->cwnd += w->cutPn ? 1 / w->cwnd : 1;
	}
}
static bool gotData(EmuWire* w, uint32_t off, const uint8_t* p, uint32_t len) {
	uint32_t e = off + len;
	if (!len) return true;
	if ((int32_t) (e - w->rbase) <= 0) return true;
	if ((int32_t) (off - w->rbase) < 0) { p += w->rbase - off; len -= w->rbase - off; off = w->rbase; }
	if (e - w->rgiven > RING) return false;
	for (uint32_t i = 0; i < len; ++i) w->rb[(off + i) % RING] = p[i];
	// Newest range first, swallowing any it touches
	Gap g = { off, e };
	int k = 0;
	for (int i = 0; i < w->gaps; ++i) {
		Gap o = w->gap[i];
		if ((int32_t) (o.b - g.a) < 0 || (int32_t) (g.b - o.a) < 0) { w->gap[k++] = o; continue; }
		if ((int32_t) (o.a - g.a) < 0) g.a = o.a;
		if ((int32_t) (o.b - g.b) > 0) g.b = o.b;
	}
	w->gaps = k;
	if (g.a == w->rbase) { w->rbase = g.b; return true; }
	if (w->gaps == GAPS) --w->gaps;     // forget the oldest: it'll be sent again
	memmove(w->gap + 1, w->gap, w->gaps * sizeof(Gap));
	w->gap[0] = g; ++w->gaps;
	return true;
}

static void got(EmuWire* w, const Addr* from, const uint8_t* c, int n) {
	uint8_t p[1500];
	n -= 40 + HEAD;
	if (n < 0 || n > 1400 || crypto_aead_unlock(p, c + 24, w->in, c, NULL, 0, c + 40, n + HEAD)) return;
	uint32_t pn = r32(p + 1);
	uint64_t t = ms();
	bool knowsMe = !memcmp(p + 13, w->mine, 8);
	static const uint8_t none[8];
	if (w->status != EMU_WIRE_CONNECTED) {
		if (!knowsMe) {
			if (p[0] == P_HELLO) say(w, from, P_HELLO, p + 5, NULL, 0);   // tell them they got through. Remembers nothing
			return;
		}
		memcpy(w->theirs, p + 5, 8);
		w->status = EMU_WIRE_CONNECTED; w->connectedAt = t; w->path = *from; w->topPn = pn; w->heard = w->heardPath = t;
		say(w, from, P_HELLO, w->theirs, NULL, 0);
	} else {
		if (memcmp(p + 5, w->theirs, 8)) return;                          // someone else with the same invite, or an old recording
		if (!knowsMe) { if (p[0] == P_HELLO && !memcmp(p + 13, none, 8)) say(w, from, P_HELLO, w->theirs, NULL, 0); return; }
	}
	bool fresh = (int32_t) (pn - w->topPn) >= 0;
	w->heard = t;
	if (same(from, &w->path)) w->heardPath = t;
	else if (fresh && t - w->heardPath > 400) { w->path = *from; w->heardPath = t; }   // they've moved, to mobile data say
	if (fresh) {
		w->topPn = pn; w->echo = r32(p + 21); w->echoAt = t;
		uint32_t e = r32(p + 25);
		int32_t d = (int32_t) ((uint32_t) t - e);
		if (e && d >= 0 && d < 10000) {
			if (!w->srtt) { w->srtt = d + 0.5; w->var = d / 2.0; }
			else { double x = d - w->srtt; w->srtt += x / 8; w->var += ((x < 0 ? -x : x) - w->var) / 4; }
		}
	}
	const uint8_t* b = p + HEAD;
	if (p[0] == P_CLOSE && n >= 4) { w->theirFin = true; w->finAt = r32(b); }
	if (p[0] != P_DATA || n < 5) return;
	uint32_t ack = r32(b); int k = b[4], at = 5;
	if (k > 4 || at + 8 * k > n) return;
	if (ack - w->base <= w->next - w->base) { gotAck(w, w->base, ack); for (int i = 0; i < k; ++i, at += 8) { uint32_t x = r32(b + at), y = r32(b + at + 4); if (x - w->base <= w->next - w->base && y - w->base <= w->next - w->base && y - x <= RING) gotAck(w, x, y); } w->base = ack; }
	else at += 8 * k;
	if (n >= at + 4 && n > at + 4) {
		gotData(w, r32(b + at), b + at + 4, n - at - 4);
		if (!w->owe++) w->oweAt = t;
		if (w->gaps) w->owe += 2;
	}
	transmit(w);
}

// ---- asking what our address looks like from outside (STUN, RFC 5389) ----
static void askStun(EmuWire* w) {
	uint64_t t = ms();
	w->asked = t;
	for (int i = 0; i < 2; ++i) {
		if (!w->stun[i].port) continue;
		uint8_t b[20] = {0, 1, 0, 0, 0x21, 0x12, 0xA4, 0x42};
		if (!w->ask[i][0]) { dice(w->ask[i], 12); w->ask[i][0] |= 1; }
		memcpy(b + 8, w->ask[i], 12);
		rawSend(w, &w->stun[i], b, 20);
	}
}
static bool gotStun(EmuWire* w, const uint8_t* b, int n) {
	if (n < 20 || b[0] != 1 || b[1] != 1 || r32(b + 4) != 0x42A41221) return false;
	int i = w->ask[0][0] && !memcmp(b + 8, w->ask[0], 12) ? 0 : w->ask[1][0] && !memcmp(b + 8, w->ask[1], 12) ? 1 : -1;
	if (i < 0) return false;
	for (int at = 20; at + 4 <= n;) {
		int type = b[at] << 8 | b[at + 1], len = b[at + 2] << 8 | b[at + 3];
		if (at + 4 + len > n) break;
		if (type == 0x20 && len >= 8 && b[at + 5] == 1) {
			Addr a; memcpy(a.ip, V4, 12);
			for (int k = 0; k < 4; ++k) a.ip[12 + k] = b[at + 8 + k] ^ b[4 + k];
			a.port = (b[at + 6] ^ 0x21) << 8 | (b[at + 7] ^ 0x12);
			w->seen[i] = a; w->answered = ms();
			w->symmetric = w->seen[0].port && w->seen[1].port && !same(&w->seen[0], &w->seen[1]);
		}
		at += 4 + ((len + 3) & ~3);
	}
	return true;
}
static Addr lookUp(const char* host, const char* port) {
	Addr a = {{0}, 0};
	for (int pass = 0; pass < 2 && !a.port; ++pass) {
		struct addrinfo h = { .ai_family = pass ? AF_INET6 : AF_INET, .ai_socktype = SOCK_DGRAM }, *r = NULL;
		if (!getaddrinfo(host, port, &h, &r) && r) a = fromSock(r->ai_addr);
		if (r) freeaddrinfo(r);
	}
	return a;
}

// ---- opening a door in the router: NAT-PMP, PCP, then UPnP ----
static bool gone(EmuWire* w) { pthread_mutex_lock(&w->m); bool o = w->over; pthread_mutex_unlock(&w->m); return o; }
static int askRouter(EmuWire* w, int s, const uint8_t* q, int qn, uint8_t* a, int max, int tries) {
	for (int i = 0; i < tries && !gone(w); ++i) {
		send(s, q, qn, 0);
		struct pollfd f = { s, POLLIN, 0 };
		if (poll(&f, 1, 250 << i) > 0) { int n = (int) recv(s, a, max, 0); if (n > 0) return n; if (n < 0 && errno == ECONNREFUSED) return 0; }
	}
	return 0;
}
static int routerSocket(EmuWire* w, int port) {
	int s = socket(AF_INET, SOCK_DGRAM, 0);
	struct sockaddr_in a = { .sin_family = AF_INET, .sin_port = htons(port) };
	if (s >= 0 && (inet_pton(AF_INET, w->gateway, &a.sin_addr) != 1 || connect(s, (void*) &a, sizeof a))) { close(s); s = -1; }
	return s;
}
/// Tries the two small protocols. Returns the outside port, and the router's own outside address if it said.
static int smallDoor(EmuWire* w, uint32_t life, uint8_t outside[4], int only) {
	int s = routerSocket(w, 5351), port = 0;
	if (s < 0) return 0;
	uint8_t q[60] = {0}, a[1100];
	int n = 0;
	bool pcp = only == 2;
	if (!pcp) {
		q[1] = 1; q[4] = w->port >> 8; q[5] = w->port; if (life) { q[6] = q[4]; q[7] = q[5]; }
		q[8] = life >> 24; q[9] = life >> 16; q[10] = life >> 8; q[11] = life;
		n = askRouter(w, s, q, 12, a, sizeof a, life ? 3 : 1);
		if (n >= 16 && a[0] == 0 && a[1] == 129 && !a[2] && !a[3]) {
			port = a[10] << 8 | a[11];
			w->doorKind = 1;
			uint8_t e[2] = {0, 0};
			if (life && askRouter(w, s, e, 2, a, sizeof a, 2) >= 12 && a[1] == 128 && !a[3]) memcpy(outside, a + 8, 4);
		} else pcp = life && n >= 2 && a[0] == 2;
	}
	if (pcp) {
		Addr me;
		memset(q, 0, 60);
		q[0] = 2; q[1] = 1; q[4] = life >> 24; q[5] = life >> 16; q[6] = life >> 8; q[7] = life;
		if (ownAddress(w->gateway, AF_INET, &me)) {
			memcpy(q + 8, me.ip, 16);
			if (life) dice(w->doorNonce, 12);
			memcpy(q + 24, w->doorNonce, 12);
			q[36] = 17; q[40] = w->port >> 8; q[41] = w->port; q[42] = q[40]; q[43] = q[41]; memcpy(q + 44, V4, 12);
			n = askRouter(w, s, q, 60, a, sizeof a, life ? 3 : 1);
			if (n >= 60 && a[0] == 2 && a[1] == 129 && !a[3]) { port = a[42] << 8 | a[43]; memcpy(outside, a + 56, 4); w->doorKind = 2; }
		}
	}
	close(s);
	return port;
}
static int http(EmuWire* w, const char* ip, int port, const char* req, int len, char* out, int max) {
	int s = socket(AF_INET, SOCK_STREAM, 0), n = 0;
	struct sockaddr_in a = { .sin_family = AF_INET, .sin_port = htons(port) };
	if (s < 0) return 0;
#ifdef SO_NOSIGPIPE
	int one = 1; setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);
#endif
	inet_pton(AF_INET, ip, &a.sin_addr);
	fcntl(s, F_SETFL, fcntl(s, F_GETFL) | O_NONBLOCK);
	struct pollfd f = { s, POLLOUT, 0 };
	int bad = 0; socklen_t z = sizeof bad;
	if ((connect(s, (void*) &a, sizeof a) && errno != EINPROGRESS) || poll(&f, 1, 1500) <= 0 || getsockopt(s, SOL_SOCKET, SO_ERROR, &bad, &z) || bad) { close(s); return 0; }
#ifdef MSG_NOSIGNAL
	bool ok = send(s, req, len, MSG_NOSIGNAL) == len;
#else
	bool ok = send(s, req, len, 0) == len;
#endif
	f.events = POLLIN;
	uint64_t t = ms();
	while (ok && n < max - 1 && ms() - t < 3000 && !gone(w)) {
		if (poll(&f, 1, 300) <= 0) { if (n && (strstr(out, "</root>") || strstr(out, "Envelope>"))) break; continue; }
		int k = (int) recv(s, out + n, max - 1 - n, 0);
		if (k <= 0) break;
		n += k; out[n] = 0;
	}
	out[n] = 0;
	close(s);
	char* body = strstr(out, "\r\n\r\n");
	if (!body) return 0;
	char* chunked = strcasestr(out, "transfer-encoding: chunked");
	if (chunked && chunked < body) {
		char *r = body + 4, *o = r;
		for (;;) { char* e; long k = strtol(r, &e, 16); if (k <= 0 || !(e = strstr(e, "\r\n")) || e + 2 + k > out + n) break; memmove(o, e + 2, k); o += k; r = e + 2 + k; while (*r == '\r' || *r == '\n') ++r; }
		*o = 0;
	}
	return n;
}
static bool tag(const char* x, const char* end, const char* name, char* out, int max) {
	char t[64]; snprintf(t, sizeof t, "<%s>", name);
	const char* a = strstr(x, t);
	if (!a || (end && a > end)) return false;
	a += strlen(t);
	while (*a == ' ' || *a == '\n' || *a == '\r' || *a == '\t') ++a;
	int n = 0;
	while (*a && *a != '<' && *a > ' ' && n < max - 1) out[n++] = *a++;
	out[n] = 0;
	return true;
}
static int soap(EmuWire* w, const char* action, const char* args, char* out, int max) {
	char body[1200], req[2000];
	int b = snprintf(body, sizeof body, "<?xml version=\"1.0\"?>\r\n<s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\"><s:Body><u:%s xmlns:u=\"%s\">%s</u:%s></s:Body></s:Envelope>\r\n", action, w->service, args, action);
	int n = snprintf(req, sizeof req, "POST %s HTTP/1.1\r\nHost: %s:%d\r\nContent-Type: text/xml; charset=\"utf-8\"\r\nSOAPAction: \"%s#%s\"\r\nContent-Length: %d\r\nConnection: close\r\n\r\n%s", w->control, w->controlHost, w->controlPort, w->service, action, b, body);
	if (b >= (int) sizeof body || n >= (int) sizeof req || !http(w, w->controlHost, w->controlPort, req, n, out, max)) return 0;
	char* s = strchr(out, ' ');
	return s ? atoi(s) : 0;
}
static bool upnpFind(EmuWire* w, char* x, int max) {
	int s = socket(AF_INET, SOCK_DGRAM, 0);
	if (s < 0) return false;
	bool found = false;
	struct sockaddr_in to = { .sin_family = AF_INET, .sin_port = htons(1900) };
	uint64_t t = ms(), said = 0;
	while (!found && ms() - t < 2500 && !gone(w)) {
		if (!said || ms() - said > 800) {
			said = ms();
			for (int v = 1; v <= 2; ++v) for (int i = 0; i < 2; ++i) {
				char m[300];
				int n = snprintf(m, sizeof m, "M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: \"ssdp:discover\"\r\nMX: 1\r\nST: urn:schemas-upnp-org:device:InternetGatewayDevice:%d\r\n\r\n", v);
				// Many routers answer when asked directly too, which matters because iPhones don't let ordinary apps ask everyone at once
				inet_pton(AF_INET, i ? "239.255.255.250" : w->gateway, &to.sin_addr);
				sendto(s, m, n, 0, (void*) &to, sizeof to);
			}
		}
		struct pollfd f = { s, POLLIN, 0 };
		if (poll(&f, 1, 200) <= 0) continue;
		struct sockaddr_in from; socklen_t z = sizeof from;
		int n = (int) recvfrom(s, x, max - 1, 0, (void*) &from, &z);
		if (n <= 0) continue;
		x[n] = 0;
		char *l = strcasestr(x, "\nlocation:"), host[64], ip[64], path[256] = "/"; int port = 80;
		if (!l || !privateV4((uint8_t*) &from.sin_addr)) continue;
		l += 10; while (*l == ' ') ++l;
		if (strncasecmp(l, "http://", 7) || sscanf(l + 7, "%63[0-9.]:%d", host, &port) < 1) continue;
		sscanf(l + 7 + strcspn(l + 7, "/\r\n"), "%255[^ \r\n]", path);
		inet_ntop(AF_INET, &from.sin_addr, ip, sizeof ip);
		if (strcmp(ip, host)) continue;                                      // only ever talk to the thing that answered
		char req[500];
		n = snprintf(req, sizeof req, "GET %s HTTP/1.1\r\nHost: %s:%d\r\nConnection: close\r\n\r\n", path, host, port);
		if (!http(w, host, port, req, n, x, max)) continue;
		static const char* kinds[] = { "WANIPConnection:", "WANPPPConnection:" };
		for (int k = 0; k < 2 && !found; ++k) for (char* p = strstr(x, "<service>"); p && !found; p = strstr(p + 1, "<service>")) {
			char* e = strstr(p, "</service>"); char u[256];
			if (!e || !tag(p, e, "serviceType", w->service, sizeof w->service) || !strstr(w->service, kinds[k]) || !tag(p, e, "controlURL", u, sizeof u)) continue;
			char* r = u;
			if (!strncasecmp(r, "http://", 7)) { char h[64]; int q = 80; if (sscanf(r + 7, "%63[0-9.]:%d", h, &q) < 1 || strcmp(h, host)) continue; port = q; r += 7 + strcspn(r + 7, "/"); }
			snprintf(w->control, sizeof w->control, "%s%s", *r == '/' ? "" : "/", r);
			strcpy(w->controlHost, host); w->controlPort = port;
			found = true;
		}
	}
	close(s);
	return found;
}
static int upnpDoor(EmuWire* w, uint8_t outside[4]) {
	const int max = 1 << 17;
	char* x = malloc(max); int port = 0; Addr me; char ip[64];
	if (upnpFind(w, x, max) && ownAddress(w->controlHost, AF_INET, &me)) {
		inet_ntop(AF_INET, me.ip + 12, ip, sizeof ip);
		for (int i = 0; i < 4 && !port && !gone(w); ++i) {
			int p = i ? 20000 + (w->port * 7 + i * 1237) % 40000 : w->port;
			char a[700];
			snprintf(a, sizeof a, "<NewRemoteHost></NewRemoteHost><NewExternalPort>%d</NewExternalPort><NewProtocol>UDP</NewProtocol><NewInternalPort>%d</NewInternalPort><NewInternalClient>%s</NewInternalClient><NewEnabled>1</NewEnabled><NewPortMappingDescription>Game Shelf</NewPortMappingDescription><NewLeaseDuration>%d</NewLeaseDuration>", p, w->port, ip, LEASE);
			int r = soap(w, "AddPortMapping", a, x, max);
			if (r == 200) { port = p; w->doorKind = 3; }
			else if (!strstr(x, ">718<")) break;       // taken: try another. Anything else, 725 included, is a no: a door that never shuts isn't worth it
		}
		if (port && soap(w, "GetExternalIPAddress", "", x, max) == 200 && tag(x, NULL, "NewExternalIPAddress", ip, sizeof ip)) inet_pton(AF_INET, ip, outside);
	}
	free(x);
	return port;
}
static void shutDoor(EmuWire* w) {
	uint8_t o[4];
	if (!w->doorKind) return;
	w->over = false;            // the asking stops early once it's over, and nothing else is running by now
	if (w->doorKind == 1 || w->doorKind == 2) smallDoor(w, 0, o, w->doorKind);
	if (w->doorKind == 3) {
		char a[200], *x = malloc(8192);
		snprintf(a, sizeof a, "<NewRemoteHost></NewRemoteHost><NewExternalPort>%d</NewExternalPort><NewProtocol>UDP</NewProtocol>", w->door.port);
		soap(w, "DeletePortMapping", a, x, 8192);
		free(x);
	}
}

static void* gatherer(void* v) {
	EmuWire* w = v;
	if (w->near) { pthread_mutex_lock(&w->m); w->gathered = true; pthread_mutex_unlock(&w->m); return NULL; }
	const char* def[2][2] = { { "stun.cloudflare.com", "3478" }, { "stun.l.google.com", "19302" } };
	char mineStun[2][64]; char mineports[2][8];
#ifdef EMU_WIRE_TEST
	if (emu_wire_stun && sscanf(emu_wire_stun, "%63[^:]:%7[0-9],%63[^:]:%7[0-9]", mineStun[0], mineports[0], mineStun[1], mineports[1]) == 4)
		for (int i = 0; i < 2; ++i) { def[i][0] = mineStun[i]; def[i][1] = mineports[i]; }
#endif
	for (int i = 0; i < 2; ++i) {
		Addr a = lookUp(def[i][0], def[i][1]);
		pthread_mutex_lock(&w->m);
		w->stun[i] = a; w->asked = 0;
		pthread_mutex_unlock(&w->m);
	}
	Addr lan;
	if (ownAddress("8.8.8.8", AF_INET, &lan) && privateV4(lan.ip + 12)) {
		if (!w->gateway[0]) { uint8_t g[4]; memcpy(g, lan.ip + 12, 4); g[3] = 1; inet_ntop(AF_INET, g, w->gateway, sizeof w->gateway); }
		uint8_t outside[4] = {0};
		int port = smallDoor(w, LEASE, outside, 0);
		if (!port && !gone(w)) port = upnpDoor(w, outside);
		if (port) {
			// Whether that door opens onto the street or only onto another router's hallway
			for (int i = 0; i < 40 && !gone(w); ++i) { pthread_mutex_lock(&w->m); bool y = w->answered; pthread_mutex_unlock(&w->m); if (y) break; usleep(50000); }
			pthread_mutex_lock(&w->m);
			Addr s = w->seen[0].port ? w->seen[0] : w->seen[1];
			w->door.port = port;
			if (outside[0] && !privateV4(outside)) { memcpy(w->door.ip, V4, 12); memcpy(w->door.ip + 12, outside, 4); }
			else if (!outside[0] && s.port) memcpy(w->door.ip, s.ip, 16);
			else w->door.ip[0] = 0xFF;                       // still remembered, so it gets shut
			w->carrier = w->door.ip[0] == 0xFF || (s.port && memcmp(s.ip, w->door.ip, 16));
			pthread_mutex_unlock(&w->m);
		}
	}
	pthread_mutex_lock(&w->m);
	w->gathered = true;
	pthread_mutex_unlock(&w->m);
	return NULL;
}

// ---- the line itself ----
static void openSocket(EmuWire* w) {
	if (w->sock >= 0) close(w->sock);
	w->errors = 0;
	int off = 0, big = 1 << 19;
	for (int pass = 0; pass < 2; ++pass) {
		int s = socket(pass ? AF_INET : AF_INET6, SOCK_DGRAM, 0);
		if (s < 0) continue;
		if (!pass) setsockopt(s, IPPROTO_IPV6, IPV6_V6ONLY, &off, sizeof off);
#ifdef SO_NOSIGPIPE
		int one = 1; setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);
#endif
		setsockopt(s, SOL_SOCKET, SO_RCVBUF, &big, sizeof big);
		int tos = 0xB8; setsockopt(s, IPPROTO_IP, IP_TOS, &tos, sizeof tos);
		fcntl(s, F_SETFL, fcntl(s, F_GETFL) | O_NONBLOCK);
		struct sockaddr_storage a; socklen_t z;
		Addr any = {{0}, w->port};
		if (pass) memcpy(any.ip, V4, 12);
		z = toSock(&any, pass, &a);
		if (bind(s, (void*) &a, z)) {
			any.port = 0; z = toSock(&any, pass, &a);
			if (bind(s, (void*) &a, z)) { close(s); continue; }
		}
		z = sizeof a;
		getsockname(s, (void*) &a, &z);
		w->port = fromSock((void*) &a).port;
		w->sock = s; w->ipv4only = pass;
		break;
	}
	Addr a;
	memset(&w->lan, 0, sizeof w->lan); memset(&w->six, 0, sizeof w->six);
	if (ownAddress("8.8.8.8", AF_INET, &a)) { a.port = w->port; w->lan = a; }
	if (!w->ipv4only && ownAddress("2001:4860:4860::8888", AF_INET6, &a) && (a.ip[0] & 0xE0) == 0x20) { a.port = w->port; w->six = a; }
}
static void knock(EmuWire* w) {
	w->knocked = ms();
	for (int i = 0; i < w->cands; ++i) say(w, &w->cand[i], P_HELLO, w->theirs, NULL, 0);
}
static void* line(void* v) {
	EmuWire* w = v;
	static const int most = 1500;
	uint8_t b[1500];
	uint8_t* give = malloc(RING);
	pthread_mutex_lock(&w->m);
	while (!w->over) {
		bool busy = w->status == EMU_WIRE_CONNECTED;
		int s = w->sock;
		pthread_mutex_unlock(&w->m);
		struct pollfd f = { s, POLLIN, 0 };
		int r = s >= 0 ? poll(&f, 1, busy ? 4 : 20) : (usleep(20000), 0);
		pthread_mutex_lock(&w->m);
#ifdef EMU_WIRE_TEST
		sendLate(w);
#endif
		if (r > 0) for (int i = 0; i < 200; ++i) {
			struct sockaddr_storage a; socklen_t z = sizeof a;
			int n = (int) recvfrom(w->sock, b, most, 0, (void*) &a, &z);
			if (n < 0) { if (errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR && errno != ECONNREFUSED) ++w->errors; break; }
			w->errors = 0;
			Addr from = fromSock((void*) &a);
			if (!gotStun(w, b, n)) got(w, &from, b, n);
		}
		uint64_t t = ms();
		if (w->wake || w->errors > 3 || w->sock < 0) {     // iPhones take sockets away from apps left in the background
			w->wake = false;
			openSocket(w);
			memset(w->ask, 0, sizeof w->ask);
			w->asked = 0; w->eager = t; w->knocked = 0;
			if (w->sock < 0) { pthread_mutex_unlock(&w->m); usleep(200000); pthread_mutex_lock(&w->m); }
		}
		if (w->status != EMU_WIRE_CONNECTED) {
			if (t - w->asked > (w->answered && t - w->answered < 20000 && (w->symmetric || same(&w->seen[0], &w->seen[1])) ? 15000 : 500)) askStun(w);
			if (w->status == EMU_WIRE_PREPARING && ((w->gathered && (w->seen[0].port && w->seen[1].port)) || t - w->born > (w->answered ? 7000 : 9000) || (w->gathered && t - w->born > (w->near ? 200 : 4000)))) w->status = EMU_WIRE_READY;
			if (w->cands && t - w->knocked > (t - w->eager < 30000 ? 200 : 1000)) knock(w);
		} else {
			transmit(w);
			if (w->owe && (w->owe > 1 || t - w->oweAt >= 8)) { uint8_t a[60]; int n = ackBody(w, a); say(w, &w->path, P_DATA, w->theirs, a, n); }
			if (t - w->spoke > 1000) say(w, &w->path, P_HELLO, w->theirs, NULL, 0);
			if (t - w->heard > 2000 && t - w->knocked > 500) { knock(w); }
			if (w->fin && w->base == w->end && t - w->knocked > 60) { uint8_t e[4]; w32(e, w->end); say(w, &w->path, P_CLOSE, w->theirs, e, 4); w->knocked = t; }
			EmuNet* net = w->net;
			uint32_t n = w->rbase - w->rgiven;
			if (net) {
				for (uint32_t i = 0; i < n; ++i) give[i] = w->rb[(w->rgiven + i) % RING];
				bool drop = (w->theirFin && w->finAt == w->rbase) || t - w->heard > 65000;
				w->rgiven += n;
				if (n || drop) {
					pthread_mutex_unlock(&w->m);
					if (n) emu_net_feed(net, give, n);
					if (drop) emu_net_drop(net);
					pthread_mutex_lock(&w->m);
				}
			}
		}
	}
	pthread_mutex_unlock(&w->m);
	free(give);
	return NULL;
}
static void* pumper(void* v) {
	EmuWire* w = v;
	uint8_t b[4096];
	for (;;) {
		pthread_mutex_lock(&w->m);
		bool over = w->over, full = RING - (w->end - w->base) < sizeof b;
		pthread_mutex_unlock(&w->m);
		if (over) break;
		if (full) { usleep(2000); continue; }
		int n = emu_net_take(w->net, b, sizeof b, 100);
		if (!n) continue;
		pthread_mutex_lock(&w->m);
		if (n > 0) { for (int i = 0; i < n; ++i) w->sb[(w->end + i) % RING] = b[i]; w->end += n; transmit(w); }
		else w->fin = true;
		pthread_mutex_unlock(&w->m);
		if (n < 0) break;
	}
	return NULL;
}

static void addCandidates(EmuWire* w, const Note* n) {
	for (int i = 0; i < n->cands; ++i) {
		w->cands = addCand(w->cand, w->cands, CANDS * 2, n->cand[i]);
#ifdef __APPLE__
		// On networks with only the newer kind of address, the phone knows how to write an old one as a new one
		if (isV4(&n->cand[i]) && !privateV4(n->cand[i].ip + 12)) {
			char ip[64], port[8]; inet_ntop(AF_INET, n->cand[i].ip + 12, ip, sizeof ip); snprintf(port, sizeof port, "%d", n->cand[i].port);
			struct addrinfo h = { .ai_family = AF_INET6, .ai_socktype = SOCK_DGRAM, .ai_flags = AI_DEFAULT }, *r = NULL;
			if (!getaddrinfo(ip, port, &h, &r) && r) w->cands = addCand(w->cand, w->cands, CANDS * 2, fromSock(r->ai_addr));
			if (r) freeaddrinfo(r);
		}
#endif
	}
}
EmuWire* emu_wire_open(const char* invite, const char* gateway, int system, const char* name) {
	Note n;
	if (invite && (!unpack(invite, &n) || n.kind)) return NULL;
	EmuWire* w = calloc(1, sizeof *w);
	pthread_mutex_init(&w->m, NULL);
	w->sock = -1; w->host = !invite; w->sys = system; w->born = w->eager = ms(); w->cwnd = 24;
	w->sb = malloc(RING); w->rb = malloc(RING);
	w->near = !strcmp(gateway, "near");
	strncpy(w->gateway, gateway, sizeof w->gateway - 1);
	struct in_addr x; if (inet_pton(AF_INET, w->gateway, &x) != 1) w->gateway[0] = 0;
	strncpy(w->name, name, sizeof w->name - 1);
	if (invite) memcpy(w->secret, n.secret, 16); else dice(w->secret, 16);
	crypto_blake2b(w->tag, 4, w->secret, 16);
	crypto_blake2b_keyed(w->host ? w->out : w->in, 32, w->secret, 16, (const uint8_t*) "gameshelf host", 14);
	crypto_blake2b_keyed(w->host ? w->in : w->out, 32, w->secret, 16, (const uint8_t*) "gameshelf join", 14);
	dice(w->mine, 8);
	w->mine[0] |= 1;
	if (invite) addCandidates(w, &n);
	openSocket(w);
	pthread_create(&w->io, NULL, line, w);
	pthread_create(&w->gather, NULL, gatherer, w);
	return w;
}
int emu_wire_reply(EmuWire* w, const char* text) {
	Note n;
	if (!unpack(text, &n) || n.kind != 1) return 0;
	pthread_mutex_lock(&w->m);
	bool ok = w->host && !memcmp(n.tag, w->tag, 4);
	if (ok) { addCandidates(w, &n); w->eager = ms(); w->knocked = 0; }
	pthread_mutex_unlock(&w->m);
	return ok ? 1 : 2;
}
int emu_wire_status(EmuWire* w) { pthread_mutex_lock(&w->m); int s = w->status; pthread_mutex_unlock(&w->m); return s; }
int emu_wire_doors(EmuWire* w) {
	pthread_mutex_lock(&w->m);
	int d = (w->answered ? EMU_WIRE_ONLINE : 0) | (w->door.port && !w->carrier ? EMU_WIRE_DOOR : 0) | (w->symmetric ? EMU_WIRE_STRICT : 0) | (w->carrier ? EMU_WIRE_SHARED : 0) | (w->six.port ? EMU_WIRE_SIX : 0);
	pthread_mutex_unlock(&w->m);
	return d;
}
void emu_wire_wake(EmuWire* w) { pthread_mutex_lock(&w->m); w->wake = true; pthread_mutex_unlock(&w->m); }
void emu_wire_run(EmuWire* w, EmuNet* n) {
	pthread_mutex_lock(&w->m);
	bool go = !w->net && !w->over;
	if (go) { w->net = n; w->pumping = true; }
	pthread_mutex_unlock(&w->m);
	if (go) pthread_create(&w->pump, NULL, pumper, w);
}
void emu_wire_close(EmuWire* w) {
	if (!w) return;
	// Give the goodbye a moment to get there
	for (int i = 0; i < 100; ++i) {
		pthread_mutex_lock(&w->m);
		bool wait = w->status == EMU_WIRE_CONNECTED && w->fin && !w->theirFin && ms() - w->heard < 1500 && (w->base != w->end || i < 20);
		pthread_mutex_unlock(&w->m);
		if (!wait) break;
		usleep(10000);
	}
	pthread_mutex_lock(&w->m); w->over = true; pthread_mutex_unlock(&w->m);
	pthread_join(w->io, NULL); pthread_join(w->gather, NULL);
	if (w->pumping) pthread_join(w->pump, NULL);
	shutDoor(w);
	if (w->sock >= 0) close(w->sock);
	free(w->sb); free(w->rb);
	pthread_mutex_destroy(&w->m);
	crypto_wipe(w, sizeof *w);
	free(w);
}
