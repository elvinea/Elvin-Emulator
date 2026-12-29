#include "EmuCore.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
static int bad;
#define T(c, ...) do { if (!(c)) { bad = 1; printf("FAIL %d: %s  ", __LINE__, #c); printf(__VA_ARGS__); puts(""); } else puts("ok   " #c); } while (0)
static uint8_t* file(const char* p, size_t* n) { FILE* f = fopen(p, "rb"); fseek(f, 0, 2); *n = ftell(f); rewind(f); uint8_t* d = malloc(*n); fread(d, 1, *n, f); fclose(f); return d; }
static uint32_t w(EmuLink* l, int s, uint32_t a) { uint32_t v = 0; for (int i = 4; i--;) v = v << 8 | emu_link_peek8(l, s, a + i); return v; }
#define G(s, i) w(l, s, 0x02000000 + (i) * 4)
#define B(s, i) emu_link_peek8(l, s, 0xC000 + (i))
static EmuLink* pair(const uint8_t* r, size_t n, const void* st, size_t sn) {
	EmuLink* l = emu_link_new(48000);
	uint8_t sav[32768]; memset(sav, 0xFF, sizeof sav);
	if (!emu_link_load(l, 0, r, n, sav, sizeof sav, st, sn, 1800000000) || !emu_link_load(l, 1, r, n, sav, sizeof sav, NULL, 0, 1800000000) || !emu_link_start(l)) { puts("FAIL start"); exit(1); }
	return l;
}
int main(int c, char** v) {
	size_t n, gn, z; uint8_t *r = file(v[1], &n), *g = file(v[2], &gn);
	EmuLink* l = pair(r, n, NULL, 0);
	for (int i = 0; i < 600; ++i) emu_link_frame(l, i > 100 && i < 110 ? EMU_B : 0, i > 200 && i < 205 ? EMU_START : 0, true);
	printf("     GBA: %u and %u frames, %u and %u transfers, mistakes %u %u, last %08X %08X\n", G(0,0), G(1,0), G(0,1), G(1,1), G(0,2), G(1,2), G(0,4), G(1,4));
	T(G(0,1) > 1500 && G(0,1) - G(1,1) + 1 <= 2, "");
	T(!G(0,2) && !G(1,2), "");
	T(G(0,3) == 0 && G(1,3) == 1, "");
	T(G(1,5) == EMU_B && G(0,5) == EMU_START, "%u %u", G(1,5), G(0,5));
	T(emu_link_saves(l) == 0 && !emu_link_saving(l), "%u", emu_link_saves(l));
	unsigned pw, ph; const uint32_t* px = emu_link_pixels(l, 1, &pw, &ph); T(pw == 240 && ph == 160 && px[256 * 20 + 5] != 0, "");
	emu_link_frame(l, 0, EMU_A, true); T(1, ""); for (int i = 0; i < 12; ++i) emu_link_frame(l, 0, i < 3 ? EMU_A : 0, true);
	T(emu_link_saving(l), ""); for (int i = 0; i < 90; ++i) emu_link_frame(l, 0, 0, true);
	T(!emu_link_saving(l) && emu_link_saves(l) == 1, "%u", emu_link_saves(l));
	uint8_t *s0 = emu_link_save(l, 0, &z), *s1 = emu_link_save(l, 1, &z);
	T(z == 32768 && s0[0] == 0xFF && s1[0] != 0xFF && s1[64] == 0xFF, "%zu %x %x", z, s0[0], s1[0]);
	// 32-bit normal mode: the second console hears the first
	for (int i = 0; i < 300; ++i) emu_link_frame(l, i < 5 ? EMU_SELECT : 0, i < 5 ? EMU_SELECT : 0, true);
	printf("     normal mode: %u %u\n", G(0,6), G(1,6)); T(G(0,6) > 100 && G(1,6) + 3 > G(0,6), "");
	void* st = emu_link_state(l, 0, &z); T(st && z > 1000, "");
	EmuLink* q = pair(r, n, st, z); for (int i = 0; i < 60; ++i) emu_link_frame(q, 0, 0, true); T(w(q, 0, 0x02000000) > 900, "%u", w(q, 0, 0x02000000));
	emu_link_close(q); emu_link_close(l);
	// The same keys always give the same result, whichever side you listen to
	EmuLink *a = pair(r, n, st, z), *b = pair(r, n, st, z); emu_link_listen(b, 1); srand(3); int same = 1;
	for (int i = 0; i < 1500; ++i) { uint32_t x = rand() % 7 ? 0 : rand() & 0x3F3, y = rand() % 5 ? 0 : rand() & 0x3F7; emu_link_frame(a, x, y, true); emu_link_frame(b, x, y, i & 1); if (emu_link_check(a) != emu_link_check(b)) same = 0; }
	T(same, ""); T(emu_link_saves(a) == emu_link_saves(b), "");
	emu_link_close(a); emu_link_close(b); free(st);
	// Game Boy: either side can hold the clock
	for (int k = 0; k < 2; ++k) {
		l = pair(g, gn, NULL, 0);
		for (int i = 0; i < 250; ++i) emu_link_frame(l, k ? 0 : EMU_START, k ? EMU_START : 0, true);
		printf("     GB: transfers %u %u, mistakes %u %u, clock %u %u\n", B(0,3), B(1,3), B(0,4), B(1,4), B(0,5), B(1,5));
		T(B(0,3) > 200 && B(0,3) == B(1,3) && !B(0,4) && !B(1,4) && B(k,5) && !B(!k,5), "");
		T(B(k,6) + 1 == B(k,2) && B(k,6) + 1 == B(!k,1), "%u %u", B(k,6), B(!k,1));
		emu_link_close(l);
	}
	l = emu_link_new(48000); T(emu_link_load(l, 0, r, n, NULL, 0, NULL, 0, 0) && emu_link_load(l, 1, g, gn, NULL, 0, "junk", 4, 0) && !emu_link_start(l), ""); emu_link_close(l);
	l = emu_link_new(48000); T(!emu_link_load(l, 0, "x", 1, NULL, 0, NULL, 0, 0), ""); emu_link_close(l);
	l = pair(r, n, NULL, 0); clock_t t = clock(); for (int i = 0; i < 1200; ++i) emu_link_frame(l, 0, 0, true); printf("SPEED two games at once: %.0f fps (60 needed)\n", 1200 / ((double) (clock() - t) / CLOCKS_PER_SEC)); emu_link_close(l);
	puts(bad ? "LINK CHECKS FAILED" : "all link checks passed"); return bad;
}
