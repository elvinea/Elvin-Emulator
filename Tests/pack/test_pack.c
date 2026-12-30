// Checks the R4 cheat file reader on a small file made here, on damaged copies of it, and on a real one if you give it.
#include "EmuCore.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static uint8_t f[4096]; static size_t n;
static void w32(uint32_t v) { for (int i = 0; i < 4; ++i) f[n++] = v >> (8 * i); }
static void str(const char* s) { strcpy((char*) f + n, s); n += strlen(s) + 1; }
static void pad(void) { while (n & 3) f[n++] = 0; }
int main(int c, char** v) {
	uint8_t head[512] = { 0 }; memcpy(head + 12, "TSTE", 4); int r, bad = 0;
	memcpy(f, "R4 CheatCode\0\1\0\0", 16); n = 0x4C; w32(0x594153D5); n = 0x100; memcpy(f + n, "TSTE", 4); n += 4; w32(cheat_pack_id(head)); w32(0x140); w32(0); n = 0x140;
	str("Test game"); pad(); w32(4); n += 32;
	w32(0x10000002); str("Money"); str(""); pad();
	w32(6); str("Max"); str("Press L"); pad(); w32(2); w32(0x02001234); w32(0x000F423F);
	w32(6); str("None"); str(""); pad(); w32(2); w32(0x02001234); w32(0);
	w32(8); str("Walk"); str(""); pad(); w32(4); w32(0x12000000); w32(1); w32(0xD2000000); w32(0);
	char* t = cheat_pack(f, n, head, &r); const char* want = "=Money: Max (Press L)\n02001234 000F423F\n=Money: None\n02001234 00000000\n=Walk\n12000000 00000001\nD2000000 00000000\n";
	if (r != PACK_OK || !t || strcmp(t, want)) { printf("FAIL %d\n%s", r, t ? t : ""); bad = 1; } free(t);
	head[20] = 1; if (cheat_pack(f, n, head, &r) || r != PACK_OTHER) bad = 1; head[12] = 'X'; if (cheat_pack(f, n, head, &r) || r != PACK_NO_GAME) bad = 1; head[20] = 0; head[12] = 'T';
	if (cheat_pack((uint8_t*) "hello", 5, head, &r) || r != PACK_NOT) bad = 1;
	for (int i = 0; i < 200000; ++i) { uint8_t* g = malloc(n); memcpy(g, f, n); size_t m = i & 1 ? n : 0x120 + rand() % (n - 0x120); for (int k = rand() % 6; k >= 0; --k) g[0x100 + rand() % (n - 0x100)] = rand(); g = realloc(g, m); free(cheat_pack(g, m, head, &r)); free(g); }
	if (c > 1) {
		FILE* h = fopen(v[1], "rb"); uint8_t* d = malloc(1 << 25); size_t k = fread(d, 1, 1 << 25, h); fclose(h); int ok = 0, all = 0; long codes = 0;
		// Every game in it, by borrowing its own entry's number
		for (size_t i = 0x100; d[i + 8] | d[i + 9] | d[i + 10] | d[i + 11]; i += 16) { memcpy(head + 12, d + i, 4); uint32_t id = cheat_pack_id(head); uint8_t was[4]; memcpy(was, d + i + 4, 4); for (int j = 0; j < 4; ++j) d[i + 4 + j] = id >> (8 * j); char* t = cheat_pack(d, k, head, &r); ++all; if (t) { ++ok; for (char* p = t; *p; ++p) codes += *p == '='; } free(t); memcpy(d + i + 4, was, 4); }
		printf("     real file: %d of %d games, %ld cheats\n", ok, all, codes);
	}
	puts(bad ? "R4 CHEAT FILE CHECKS FAILED" : "R4 cheat file checks passed"); return bad;
}
