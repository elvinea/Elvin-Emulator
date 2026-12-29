// DS engine checks. Run with Tests/ds/run.sh
#include "EmuCore.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#define CHECK(x) do { if (!(x)) { printf("FAIL %s:%d  %s\n", __FILE__, __LINE__, #x); exit(1); } printf("ok   %s\n", #x); } while (0)
static uint32_t p32(EmuCore* e, uint32_t a) { return emu_peek8(e, a) | emu_peek8(e, a + 1) << 8 | emu_peek8(e, a + 2) << 16 | emu_peek8(e, a + 3) << 24; }
#define OUT(i) p32(e, 0x02200000 + 4 * (i))
static void run(EmuCore* e, int n) { while (n--) emu_run_frame(e, true); }
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec / 1e9; }
static void dump(EmuCore* e, const char* f) { unsigned w, h; const uint8_t* p = (const uint8_t*) emu_pixels(e, &w, &h); FILE* o = fopen(f, "wb"); fprintf(o, "P6 %u %u 255\n", w, h); for (unsigned i = 0; i < w * h; ++i) fwrite(p + i * 4, 1, 3, o); fclose(o); }
int main(int argc, char** v) {
	uint8_t head[512];
	CHECK(emu_identify(v[1], head) == 3 && !memcmp(head + 12, "TEST", 4)); CHECK(emu_identify(v[2], head) == 3); CHECK(emu_identify(v[3], head) == 2); CHECK(emu_identify("/nope", head) == 0); CHECK(emu_identify(v[4], head) == 0);
	remove("/tmp/ds.sav");
	EmuCore* e = emu_open_file(v[2], "/tmp/ds.sav", 48000);   // the zipped copy
	CHECK(e && emu_is_ds(e) && !emu_is_gba(e)); CHECK(fabs(emu_fps(e) - 59.826) < 0.01);
	run(e, 30); unsigned w, h; const uint8_t* px = (const uint8_t*) emu_pixels(e, &w, &h);
	uint32_t f0 = OUT(0); printf("     frames counted by the game: %u\n", f0); CHECK(f0 > 10); run(e, 60); CHECK(OUT(0) - f0 == 60);
	CHECK(w == 256 && h == 384); const uint8_t* q = px + 4 * (256 * 100 + 250); CHECK(q[0] > 200 && q[1] == 0 && q[2] == 0); q = px + 4 * (256 * 300 + 9); CHECK(q[0] == 0 && q[1] == 0 && q[2] > 200);
	emu_set_keys(e, EMU_A * 0 | EMU_X | EMU_L | EMU_UP); run(e, 3); CHECK(OUT(1) == (EMU_X | EMU_L | EMU_UP)); emu_set_keys(e, EMU_Y); run(e, 3); CHECK(OUT(1) == EMU_Y); emu_set_keys(e, 0); run(e, 3); CHECK(OUT(1) == 0);
	emu_touch(e, true, 20, 30); run(e, 4); uint32_t a = OUT(2); CHECK(OUT(4) == 1); q = px + 4 * (256 * 300 + 9); CHECK(q[1] > 200 && q[2] == 0);
	emu_touch(e, true, 220, 170); run(e, 4); uint32_t b = OUT(2); printf("     touch reads %08X then %08X\n", a, b); CHECK((b & 0xFFF) > (a & 0xFFF) + 1500 && (b >> 16) > (a >> 16) + 1500);
	emu_touch(e, true, 900, -5); run(e, 2); emu_touch(e, false, 0, 0); run(e, 4); CHECK(OUT(4) == 0);
	static float l[4096], r[4096]; int silent = 0, loud = 0; double owed = 0;
	for (int i = 0; i < 600; ++i) { run(e, 1); owed += 48000 / emu_fps(e); while (owed >= 256) { emu_read_audio(e, l, r, 256); owed -= 256; if (i > 60) { float m = 0; for (int k = 0; k < 256; ++k) m = fmaxf(m, fabsf(l[k])); m > 0.005 ? ++loud : ++silent; } } }
	printf("     audio blocks loud=%d silent=%d buffered=%zu\n", loud, silent, emu_audio_buffered(e)); CHECK(loud > 1000 && silent == 0); CHECK(emu_audio_buffered(e) > 900 && emu_audio_buffered(e) < 4400);
	// save chip: the game bumps a byte each time A is pressed
	uint32_t s0 = OUT(3); emu_set_keys(e, EMU_A); run(e, 3); emu_set_keys(e, 0); run(e, 3); CHECK(OUT(3) == s0 + 1);
	size_t n; double t = now(); void* st = emu_save_state(e, &n); printf("     state %zu KB in %.0f ms\n", n >> 10, (now() - t) * 1e3); CHECK(st && n > 10000); uint32_t fs = OUT(0);
	emu_set_keys(e, EMU_A); run(e, 3); emu_set_keys(e, 0); run(e, 100); uint32_t s2 = OUT(3); CHECK(emu_load_state(e, st, n)); CHECK(OUT(0) == fs); run(e, 5); CHECK(OUT(0) == fs + 5); CHECK(!emu_load_state(e, "junkjunkjunk", 12)); run(e, 40);
	// Action Replay: write, button-held condition, off, junk
	CHECK(emu_set_cheats(e, "# Always\n02210000 0000BEEF\n# Hold\n94000130 FFFB0000\n02210004 0000CAFE\nD2000000 00000000\n!disabled\n# Off\n02210008 00000001\n") == 3 && !emu_cheats_rejected(e));
	run(e, 5); CHECK(p32(e, 0x02210000) == 0xBEEF && p32(e, 0x02210004) != 0xCAFE && p32(e, 0x02210008) != 1); emu_set_keys(e, EMU_SELECT); run(e, 5); CHECK(p32(e, 0x02210004) == 0xCAFE); emu_set_keys(e, 0);
	CHECK(emu_set_cheats(e, "# Bad\nhello\n") == 1 && emu_cheats_rejected(e) == 1); emu_set_cheats(e, "");
	emu_blow(e, 30); emu_shut_lid(e, 30); run(e, 90); emu_reset(e); run(e, 40); CHECK(OUT(0) > 10 && OUT(0) < 45);
	emu_set_keys(e, EMU_L | EMU_R); run(e, 60); dump(e, "/tmp/ds3d.ppm"); t = now(); for (int i = 0; i < 300; ++i) emu_run_frame(e, false); double heavy = 300 / (now() - t);
	emu_set_keys(e, 0); emu_reset(e); run(e, 40); t = now(); for (int i = 0; i < 300; ++i) emu_run_frame(e, false); printf("SPEED on this computer: 3D scene %.0f fps, idle %.0f fps (60 needed)\n", heavy, 300 / (now() - t));
	emu_close(e); FILE* f = fopen("/tmp/ds.sav", "rb"); CHECK(f); fseek(f, 0x10, SEEK_SET); int saved = fgetc(f); fseek(f, 0, SEEK_END); printf("     save file %ld bytes, byte %d, expected %u\n", ftell(f), saved, s2 & 255); CHECK(saved == (s2 & 255)); fclose(f);
	e = emu_open_file(v[1], "/tmp/ds.sav", 48000); run(e, 30); CHECK((OUT(3) & 255) == (s2 & 255)); emu_close(e);
	e = emu_open_file(v[3], "/tmp/ds2.sav", 48000); CHECK(e && emu_is_gba(e)); run(e, 5); emu_close(e); CHECK(!emu_open_file(v[4], "/tmp/x", 48000)); free(st);
	puts("all DS checks passed");
}
