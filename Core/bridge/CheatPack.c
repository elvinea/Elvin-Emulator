// Reads usrcheat.dat, the list of Action Replay codes that R4 cards use for DS games.
#include "EmuCore.h"
#include <stdlib.h>
#include <string.h>

static uint32_t r32(const uint8_t* p) { return p[0] | p[1] << 8 | p[2] << 16 | (uint32_t) p[3] << 24; }
uint32_t cheat_pack_id(const uint8_t* head) {
	uint32_t c = 0xFFFFFFFF;
	for (int i = 0; i < 512; ++i) { c ^= head[i]; for (int k = 0; k < 8; ++k) c = c & 1 ? 0xEDB88320 ^ c >> 1 : c >> 1; }
	return c;
}
typedef struct { char* p; size_t n, max; } Out;
static void put(Out* o, const char* s, size_t n) {
	if (o->n + n + 1 > o->max) { size_t m = (o->max + n) * 2 + 4096; char* p = realloc(o->p, m); if (!p) return; o->p = p; o->max = m; }
	for (size_t i = 0; i < n; ++i) o->p[o->n + i] = (uint8_t) s[i] < 32 ? ' ' : s[i];
	o->n += n; o->p[o->n] = 0;
}
static void line(Out* o) { put(o, "", 0); if (o->p && o->n + 1 < o->max) { o->p[o->n++] = '\n'; o->p[o->n] = 0; } }
char* cheat_pack(const uint8_t* d, size_t n, const uint8_t* head, int* result) {
	*result = PACK_NOT;
	if (n < 0x120 || memcmp(d, "R4 CheatCode", 12)) return NULL;
	*result = PACK_SCRAMBLED;
	if (r32(d + 0x4C) != 0x594153D5) return NULL;
	uint32_t id = cheat_pack_id(head); size_t at = 0;
	*result = PACK_NO_GAME;
	for (size_t i = 0x100; i + 16 <= n && r32(d + i + 8); i += 16) if (!memcmp(d + i, head + 12, 4)) { *result = PACK_OTHER; if (r32(d + i + 4) == id) { at = r32(d + i + 8); break; } }
	if (!at) return NULL;
	*result = PACK_NOT;
	Out o = { 0 }; const uint8_t* e;
#define TEXT(s, len) const char* s = (const char*) d + at; if (at >= n || !(e = memchr(d + at, 0, n - at))) goto bad; size_t len = e - (d + at); at += len + 1;
	{ TEXT(title, tl) (void) title; (void) tl; }
	at = (at + 3) & ~(size_t) 3; if (at + 36 > n) goto bad;
	uint32_t count = r32(d + at) & 0xFFFFFFF; at += 36;
	const char* folder = ""; size_t fl = 0; uint32_t inside = 0;
	for (uint32_t i = 0; i < count; ++i) {
		if (at + 4 > n) goto bad;
		uint32_t h = r32(d + at); at += 4;
		TEXT(name, nl) TEXT(note, ol)
		at = (at + 3) & ~(size_t) 3;
		if (h >> 28 == 1) { folder = name; fl = nl; inside = h & 0xFFFFFF; continue; }
		if (at + 4 > n) goto bad;
		uint32_t words = r32(d + at); at += 4;
		if (words > (n - at) / 4) goto bad;
		if (words >= 2) {
			put(&o, "=", 1); if (inside && fl) { put(&o, folder, fl); put(&o, ": ", 2); } put(&o, name, nl);
			if (ol) { put(&o, " (", 2); put(&o, note, ol); put(&o, ")", 1); }
			line(&o);
			for (uint32_t k = 0; k + 1 < words; k += 2) {
				static const char X[] = "0123456789ABCDEF"; char t[17]; uint32_t a = r32(d + at + 4 * k), b = r32(d + at + 4 * k + 4);
				for (int j = 0; j < 8; ++j) { t[j] = X[a >> (28 - 4 * j) & 15]; t[9 + j] = X[b >> (28 - 4 * j) & 15]; }
				t[8] = ' '; put(&o, t, 17); line(&o);
			}
		}
		if (inside) --inside;
		at += 4 * (size_t) words;
	}
	if (!o.n) goto bad;
	*result = PACK_OK;
	return o.p;
bad:
	free(o.p); return NULL;
}
