// Engine checks. Run with Tests/engine/run.sh (Linux or Mac).
#include "EmuCore.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#define CHECK(x) do { if (!(x)) { printf("FAIL %s:%d  %s\n", __FILE__, __LINE__, #x); exit(1); } printf("ok   %s\n", #x); } while (0)
static void* slurp(const char* p, size_t* n) { FILE* f = fopen(p, "rb"); if (!f) return NULL; fseek(f, 0, SEEK_END); *n = ftell(f); rewind(f); void* b = malloc(*n); fread(b, 1, *n, f); fclose(f); return b; }
static uint32_t peek32(EmuCore* e, uint32_t a) { return emu_peek8(e, a) | emu_peek8(e, a + 1) << 8 | emu_peek8(e, a + 2) << 16 | emu_peek8(e, a + 3) << 24; }
static void run(EmuCore* e, int n) { while (n--) emu_run_frame(e, true); }
int main(int argc, char** argv) {
	size_t n; void* rom = slurp(argv[1], &n);
	remove("/tmp/t.sav");
	EmuCore* e = emu_open(rom, n, "/tmp/t.sav", 48000);
	CHECK(e && emu_is_gba(e)); CHECK(fabs(emu_fps(e) - 59.7275) < 0.01);
	run(e, 10);
	unsigned w, h; const uint32_t* px = emu_pixels(e, &w, &h);
	CHECK(w == 240 && h == 160);
	const uint8_t* p = (const uint8_t*) &px[EMU_STRIDE * 80 + 232];
	CHECK(p[0] > 200 && p[1] == 0 && p[2] == 0);  // red on the right, so the byte order is R,G,B
	CHECK(((const uint8_t*) px)[0] == 0);
	uint32_t f0 = peek32(e, 0x02000000); run(e, 60); CHECK(peek32(e, 0x02000000) - f0 == 60);
	emu_set_keys(e, EMU_A | EMU_L | EMU_UP); run(e, 2); CHECK((peek32(e, 0x02000004) & 0x3FF) == (EMU_A | EMU_L | EMU_UP));
	emu_set_keys(e, 0); run(e, 2); CHECK((peek32(e, 0x02000004) & 0x3FF) == 0);
	// audio: play in step for a few seconds, expect no gaps and an audible wave
	static float l[4096], r[4096]; int silent = 0, loud = 0; double owed = 0;
	for (int i = 0; i < 600; ++i) { run(e, 1); owed += 48000 / emu_fps(e); while (owed >= 256) { emu_read_audio(e, l, r, 256); owed -= 256; if (i > 60) { float m = 0; for (int k = 0; k < 256; ++k) m = fmaxf(m, fabsf(l[k])); m > 0.01 ? ++loud : ++silent; } } }
	printf("     audio blocks loud=%d silent=%d buffered=%zu\n", loud, silent, emu_audio_buffered(e)); CHECK(loud > 1000 && silent == 0);
	CHECK(emu_audio_buffered(e) > 48000 * 0.02 && emu_audio_buffered(e) < 48000 * 0.09);
	// save states
	size_t sn; void* st = emu_save_state(e, &sn); CHECK(st && sn > 100000); uint32_t fs = peek32(e, 0x02000000);
	run(e, 100); CHECK(emu_load_state(e, st, sn)); CHECK(peek32(e, 0x02000000) == fs);
	CHECK(!emu_load_state(e, "junk", 4));
	// cheats: RAM write, ROM patch, and undoing the ROM patch
	CHECK(peek32(e, 0x02000008) == 42);
	CHECK(emu_set_cheats(e, "# Money\n0800019C:2063\n# Ram\n02000010:1234\n") == 2 && emu_cheats_rejected(e) == 0);
	run(e, 3); CHECK(peek32(e, 0x02000008) == 0x63); CHECK((peek32(e, 0x02000010) & 0xFFFF) == 0x1234);
	CHECK(emu_set_cheats(e, "!disabled\n# Money\n0800019C:2063\n") == 1); run(e, 3); CHECK(peek32(e, 0x02000008) == 42);
	emu_set_cheats(e, "# Money\n0800019C:2063\n"); run(e, 3); CHECK(emu_set_cheats(e, "") == 0); run(e, 3); CHECK(peek32(e, 0x02000008) == 42);
	CHECK(emu_set_cheats(e, "# Bad\nhello\n") == 1 && emu_cheats_rejected(e) == 1); emu_set_cheats(e, "");
	uint32_t last = emu_peek8(e, 0x02000000); run(e, 40); (void) last;
	emu_close(e);
	size_t svn; uint8_t* sv = slurp("/tmp/t.sav", &svn); printf("     save file %zu bytes, first byte %d\n", svn, sv ? sv[0] : -1); CHECK(sv && svn >= 32768 && sv[0] != 0xFF);
	CHECK(!emu_open("not a rom", 9, "/tmp/x.sav", 48000));
	// zips
	for (int i = 2; i < argc; ++i) { size_t zn, un = 0; char nm[256] = ""; void* z = slurp(argv[i], &zn); void* u = emu_unzip_rom(z, zn, &un, nm, sizeof nm);
		printf("     %s -> %s %zu\n", argv[i], nm, un);
		if (strstr(argv[i], "good")) CHECK(u && un == n && !memcmp(u, rom, n) && !strcmp(nm, "My Game (E).gba")); else CHECK(!u); emu_free(u); }
	puts("all engine checks passed");
}
