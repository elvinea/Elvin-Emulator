#include "EmuCore.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static char* slurp(const char* p, size_t* n) { FILE* f = fopen(p, "rb"); fseek(f, 0, SEEK_END); *n = ftell(f); rewind(f); char* b = calloc(1, *n + 1); fread(b, 1, *n, f); fclose(f); return b; }
int main(int c, char** v) {
	size_t rn, tn; char* rom = slurp(v[1], &rn); char* t = slurp(v[2], &tn); remove("/tmp/c.sav");
	EmuCore* e = emu_open(rom, rn, "/tmp/c.sav", 48000); if (!e) { puts("rom failed"); return 1; }
	int n = 0, bad = 0;
	for (char* p = strtok(t, "\x01"); p; p = strtok(NULL, "\x01")) { ++n; int k = emu_set_cheats(e, p); if (k != 1 || emu_cheats_rejected(e)) { if (++bad < 5) printf("REJECT %s", p); FILE* r = fopen("/tmp/rejected.txt", "a"); fprintf(r, "%s\x01", p); fclose(r); } }
	printf("%s: %d cheats through the engine, %d rejected\n", v[2], n, bad); emu_close(e); return bad != 0;
}
