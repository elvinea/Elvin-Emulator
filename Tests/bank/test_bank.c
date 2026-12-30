#define _GNU_SOURCE
// The Pokémon bank. With no arguments it checks itself; the other modes are for run.sh, which compares it with PKHeX.
#include "EmuCore.h"
#include <dirent.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static uint8_t* file(const char* p, size_t* n) { FILE* f = fopen(p, "rb"); if (!f) return NULL; fseek(f, 0, 2); *n = ftell(f); rewind(f); uint8_t* d = malloc(*n + 1); if (fread(d, 1, *n, f) != *n) *n = 0; fclose(f); return d; }
static void store(const char* p, const void* d, size_t n) { FILE* f = fopen(p, "wb"); fwrite(d, 1, n, f); fclose(f); }
static void line(FILE* o, const BankMon* m, int b, int i) {
	BankShow s; bank_show(m, &s);
	fprintf(o, "%d.%d %s L%d g%d s%d f%d [%s] %s %d %s | ", b, i, s.name, s.level, s.gender, s.shiny, s.form, s.nick, s.trainer, s.tid, s.item);
	for (int k = 0, n = 0; k < 4; ++k) if (*s.moves[k]) fprintf(o, "%s%s", n++ ? "/" : "", s.moves[k]);
	if (s.gen >= 3) fprintf(o, " | %s %s", s.nature, s.ability);
	fprintf(o, "\n");
}
static void dump(Bank* b, const char* p) { BankAbout a; bank_about(b, &a); BankMon m; FILE* o = fopen(p, "w"); for (int x = -1; x < a.boxes; ++x) for (int i = 0; i < 30; ++i) if (bank_get(b, x, i, &m)) line(o, &m, x, i); uint8_t s[650]; bank_dex(b, s); fputs("dex ", o); for (int i = 1; i < 650; ++i) fputc('0' + s[i], o); fputc('\n', o); if (a.game == BANK_C) fprintf(o, "gs ball %d\n", bank_ticket(b, 4, false) == BANK_TICKET_HAS); fclose(o); }
static const char* const G[] = { "rb", "y", "gs", "c", "rs", "e", "frlg", "dp", "pt", "hgss", "bw", "b2w2" };
static int isCard(const struct dirent* e) { return strstr(e->d_name, ".p") && !strstr(e->d_name, ".out"); }
int main(int c, char** v) {
	int bad = 0; char p[300], q[300]; size_t n;
	if (c < 3) return 2;
	const char* d = v[2];
	if (!strcmp(v[1], "read")) for (int g = 0; g < 12; ++g) {
		snprintf(p, 300, "%s/%s.sav", d, G[g]); uint8_t* s = file(p, &n); Bank* b = s ? bank_open(s, n) : NULL;
		if (!b) { printf("FAIL can't open %s\n", G[g]); bad = 1; continue; }
		BankAbout a; bank_about(b, &a); if (a.game != g + 1 || strcmp(a.trainer, "James") || (a.tid & 0xFFFF) != 12345 || a.party != 3) { printf("FAIL %s: game %d trainer %s %u party %d\n", G[g], a.game, a.trainer, a.tid & 0xFFFF, a.party); bad = 1; }
		snprintf(q, 300, "%s/%s.mine", d, G[g]); dump(b, q);
		uint8_t* z = malloc(n); if (bank_save(b, z) != n) bad = 1; if (memcmp(z, s, n)) { size_t i = 0, k = 0; for (size_t j = 0; j < n; ++j) if (z[j] != s[j]) { if (!k++) i = j; } printf("     %s: opening and saving changes %zu bytes, the first at %zx\n", G[g], k, i); }
		s[n / 3] ^= 1; free(z); bank_close(b);
		// Damage and strangers are turned away
		uint8_t* w = file(p, &n); int open = 0; for (int k = 0; k < 40; ++k) { memcpy(w, s, n); s[n / 3] ^= k ? 0 : 1; for (size_t j = 0; j < n; j += 97) w[j] ^= rand(); Bank* e = bank_open(w, n); open += e != NULL; bank_close(e); } if (open) { printf("FAIL %s: opened %d scrambled saves\n", G[g], open); bad = 1; }
		if (bank_open(s, n / 2 - 1)) { printf("FAIL opened half of %s\n", G[g]); bad = 1; }
		free(w); free(s);
	}
	if (!strcmp(v[1], "move")) {       // everything into every game it can go in
		snprintf(p, 300, "%s/pairs", d); FILE* f = fopen(p, "wb"); int tally[8] = {0};
		Bank* b[12]; size_t z[12]; for (int g = 0; g < 12; ++g) { snprintf(p, 300, "%s/%s.sav", d, G[g]); uint8_t* s = file(p, &z[g]); b[g] = bank_open(s, z[g]); free(s); }
		srand(3);
		for (int g = 0; g < 12; ++g) for (int h = 0; h < 12; ++h) {
			BankAbout A, B; bank_about(b[g], &A); bank_about(b[h], &B);
			for (int x = 0; x < A.boxes; ++x) for (int i = 0; i < A.slots; ++i) {
				BankMon m, o; char notes[400]; if (!bank_get(b[g], x, i, &m)) continue;
				BankMon was = m; int r = bank_convert(&m, h + 1, 2026, 12, 30, &o, notes, sizeof notes); ++tally[r];
				if (memcmp(&was, &m, sizeof m)) { puts("FAIL converting changed the original"); bad = 1; }
				if (abs(A.gen - B.gen) > 1) { if (r != BANK_TOO_FAR) { puts("FAIL went too far"); bad = 1; } continue; }
				if (r) continue;
				if (A.gen == B.gen) { if (memcmp(m.raw, o.raw, 140)) { puts("FAIL same generation changed it"); bad = 1; } }
				else { m.spare = 0; fwrite(&m, 144, 1, f); fwrite(&o, 144, 1, f); }
				if (rand() % 14 == 0 && g != h) { int k = rand() % B.boxes; int at = bank_put(b[h], k, -1, &o); BankMon t; if (at >= 0) { if (!bank_get(b[h], k, at, &t) || memcmp(t.raw, o.raw, 140)) { printf("FAIL %s to %s: didn't come back the same\n", G[g], G[h]); bad = 1; } if (!bank_take(b[g], x, i)) { puts("FAIL couldn't take"); bad = 1; } if (A.gen <= 2) --i; } }
			}
		}
		fclose(f); printf("     went %d, too far %d, not in that game %d, no moves left %d, no letter %d, no shiny %d\n", tally[0], tally[2], tally[4], tally[5], tally[6], tally[7]);
		for (int g = 0; g < 12; ++g) {
			BankMon m; if (!bank_take(b[g], -1, 1) || !bank_take(b[g], -1, 0)) { puts("FAIL couldn't take from the party"); bad = 1; } if (bank_take(b[g], -1, 0) || !bank_get(b[g], -1, 0, &m) || bank_get(b[g], -1, 1, &m)) { puts("FAIL emptied the party"); bad = 1; }
			for (int t = 0; t < 5; ++t) { int k = bank_ticket(b[g], t, false), want = t == 4 ? g == 3 : g == 4 ? t == 0 : g == 5 ? 1 : g == 6 ? t == 1 || t == 2 : 0; if ((k == BANK_TICKET_CAN) != want) { printf("FAIL ticket %d in %s: %d\n", t, G[g], k); bad = 1; } if (want && (bank_ticket(b[g], t, true) != BANK_TICKET_HAS || bank_ticket(b[g], t, false) != BANK_TICKET_HAS)) { puts("FAIL ticket"); bad = 1; } }
			uint8_t* s = malloc(z[g]); bank_save(b[g], s); snprintf(p, 300, "%s/%s.moved", d, G[g]); store(p, s, z[g]);
			Bank* e = bank_open(s, z[g]); if (!e) { printf("FAIL can't reopen %s\n", G[g]); bad = 1; } else { snprintf(p, 300, "%s/%s.moved.mine", d, G[g]); dump(e, p); bank_close(e); } bank_close(b[g]); free(s);
		}
	}
	if (!strcmp(v[1], "evolve")) for (int g = 0; g < 12; ++g) {
		static const struct { int from, to, gen; const char* need; } E[] = { { 64, 65, 1, "" }, { 93, 94, 1, "" }, { 95, 208, 2, "Metal Coat" }, { 61, 186, 2, "King’s Rock" }, { 366, 367, 3, "Deep Sea Tooth" }, { 112, 464, 4, "Protector" }, { 588, 589, 5, "" }, { 25, 0, 1, "" } }; (void) E;
		snprintf(p, 300, "%s/%s.sav", d, G[g]); uint8_t* s = file(p, &n); Bank* b = bank_open(s, n); BankAbout a; bank_about(b, &a); int did = 0;
		for (int x = 0; x < a.boxes; ++x) for (int i = 0; i < a.slots; ++i) { BankMon m; if (!bank_get(b, x, i, &m)) continue; BankShow o, w; bank_show(&m, &o); BankMon e = m; if (bank_evolve(&e) != (*o.evolves != 0)) { puts("FAIL evolve"); bad = 1; } if (!*o.evolves) { if (*o.needs) printf("     %s %s needs %s\n", G[g], o.name, o.needs); continue; } bank_show(&e, &w); ++did; if (strcmp(w.name, o.evolves) || w.level != o.level || w.gender != o.gender || w.shiny != o.shiny || strcmp(w.nick, o.nick)) { printf("FAIL %s became %s [%s]\n", o.name, w.name, w.nick); bad = 1; } bank_take(b, x, i); if (bank_put(b, x, a.gen <= 2 ? -1 : i, &e) < 0) { puts("FAIL"); bad = 1; } }
		snprintf(p, 300, "%s/%s.evolved", d, G[g]); uint8_t* z = malloc(n); bank_save(b, z); store(p, z, n); Bank* r = bank_open(z, n); if (!r) { puts("FAIL reopen"); bad = 1; } else { snprintf(p, 300, "%s/%s.evolved.mine", d, G[g]); dump(r, p); bank_close(r); } printf("     %s evolved %d\n", G[g], did); bank_close(b); free(s); free(z);
	}
	if (!strcmp(v[1], "cards")) { DIR* r = opendir(d); struct dirent* e; int got[4] = {0}; while ((e = readdir(r))) { if (strstr(e->d_name, ".out") || e->d_name[0] == '.') continue; snprintf(p, 300, "%s/%s", d, e->d_name); uint8_t* s = file(p, &n); BankMon m; char t[120]; int k = bank_file(s, n, 77 + got[1], 2011, 5, 6, &m, t, sizeof t); ++got[k]; if (k == BANK_CARD_OK) { snprintf(q, 300, "%s.out", p); m.spare = 0; store(q, &m, 144); } free(s); } closedir(r); printf("     cards: %d Pokémon, %d items, %d eggs, %d not understood\n", got[1], got[2], got[3], got[0]); }
	if (!strcmp(v[1], "gifts") && c > 3) {     // every card into every game that takes it, a full Mystery Gift at a time. v[3] is where the cards are
		struct dirent** l; int k = scandir(v[3], &l, isCard, alphasort), made = 0, put = 0, no = 0;
		for (int g = 7; g < 12; ++g) {
			snprintf(p, 300, "%s/%s.sav", d, G[g]); size_t z; uint8_t* s = file(p, &z); Bank* b = NULL; FILE* o = NULL; int in = 0, max = g < 10 ? 3 : 12;
			for (int i = 0; i < k; ++i) {
				snprintf(p, 300, "%s/%s", v[3], l[i]->d_name); uint8_t* f = file(p, &n);
				if (!b) { b = bank_open(s, z); snprintf(q, 300, "%s/g%05d", d, made); o = fopen(q, "w"); in = 0; }
				char t[4000]; int r = bank_gift(b, f, n, 9860);
				if (r == BANK_GIFT_OK) {
					++put; fprintf(o, "%s\n", l[i]->d_name); ++in;
					if (bank_gift(b, f, n, 9860) != BANK_GIFT_HAS) { printf("FAIL took %s twice\n", p); bad = 1; }
					if (bank_gifts(b, t, sizeof t) != max) bad = 1; int w = t[0] == '1'; for (char* x = t; (x = strchr(x, '\n')); ++x) w += x[1] == '1'; if (w != in) { printf("FAIL %d waiting, not %d, after %s in %s\n%s\n", w, in, p, G[g], t); bad = 1; }
				} else if (r == BANK_GIFT_GAME) ++no; else { printf("FAIL %d for %s in %s\n", r, p, G[g]); bad = 1; }
				free(f);
				if (in == max || (i == k - 1 && in)) {
					fclose(o); uint8_t* e = malloc(z); bank_save(b, e); snprintf(q, 300, "%s/g%05d.sav", d, made++); store(q, e, z); bank_close(b); b = bank_open(e, z);
					if (!b) { printf("FAIL reopening %s\n", q); bad = 1; } else {
						if (in == max) { snprintf(p, 300, "%s/%s", v[3], l[i]->d_name); f = file(p, &n); f[0] ^= 1; f[0xB0] ^= 1; if (n > 0x200) { f[0] ^= 1; f[0x104] ^= 1; } if (bank_gift(b, f, n, 1) != BANK_GIFT_FULL) { puts("FAIL not full"); bad = 1; } free(f); }
						for (int x = 0; x < in; ++x) if (!bank_gift_remove(b, x)) { puts("FAIL remove"); bad = 1; }
						bank_gifts(b, t, sizeof t); if (strchr(t, '1') || strchr(t, '2')) { printf("FAIL not empty after removing: %s\n", t); bad = 1; }
					}
					free(e); bank_close(b); b = NULL;
				}
			}
			if (b) { bank_close(b); if (!in) { fclose(o); remove(q); } } free(s);
		}
		printf("     %d cards put in, %d not for that game, %d saves\n", put, no, made);
	}
	if (!strcmp(v[1], "self")) for (int i = 1, from = 0; i < 650; ++i) {   // every Pokédex page makes sense
		char t[300], big[300]; int g = bank_species(i, t, sizeof t); if (g < 1 || g > 5 || strlen(t) > 250 || !*t || *t == '\n') { printf("FAIL page %d: %s\n", i, t); bad = 1; }
		char* q = t; for (int k = 0; k < 3; ++k) q = strchr(q, '\n') + 1; from = atoi(q); q = strchr(q, '\n') + 1; if ((from != 0) != (*q != '\n' && *q != 0)) { printf("FAIL page %d says it's from %d by \"%s\"\n", i, from, q); bad = 1; }
		if (from) { bank_species(from, big, sizeof big); char w[8]; snprintf(w, 8, "\n%d", i); if (!strstr(big, w)) { printf("FAIL %d and %d disagree\n", from, i); bad = 1; } }
		if (i == 1) for (int z = 0; z < 6; ++z) { size_t n = z < 2 ? 0x8000 : z < 4 ? 0x20000 : 0x80000; uint8_t* e = malloc(n); memset(e, z & 1 ? 255 : 0, n); if (bank_open(e, n)) { printf("FAIL opened a blank file of %zu\n", n); bad = 1; } free(e); }
		if (bank_species(0, t, 9) || bank_species(650, t, 9)) bad = 1;
	}
	if (!strcmp(v[1], "self")) {       // no PKHeX needed: every practice Pokémon into every other practice save it can go in, and back out of the file
		static const char* const P[] = { "y", "c", "e", "pt", "b2w2" }; int went = 0, evolved = 0;
		for (int g = 0; g < 5; ++g) for (int h = 0; h < 5; ++h) {
			size_t x, y; snprintf(p, 300, "%s/practice-%s.sav", d, P[g]); uint8_t* s = file(p, &x); snprintf(p, 300, "%s/practice-%s.sav", d, P[h]); uint8_t* t = file(p, &y);
			if (!s || !t) { puts("FAIL no practice saves"); return 1; }
			Bank *a = bank_open(s, x), *b = bank_open(t, y); if (!a || !b) { printf("FAIL %s or %s won't open\n", P[g], P[h]); return 1; }
			for (int i = 0; i < 9; ++i) { BankMon m, o, k; char w[400]; if (!bank_get(a, 0, i, &m)) continue; BankShow e; bank_show(&m, &e); if (*e.evolves && bank_evolve(&m)) ++evolved; int r = bank_convert(&m, b ? (int[]) { BANK_Y, BANK_C, BANK_E, BANK_PT, BANK_B2W2 }[h] : 0, 2026, 12, 30, &o, w, sizeof w); if (abs(g - h) > 1 ? r != BANK_TOO_FAR : r != BANK_OK && r != BANK_NO_SPECIES && r != BANK_NO_MOVES) { printf("FAIL %s to %s: %d\n", P[g], P[h], r); bad = 1; } if (r) continue; int at = bank_put(b, 1, -1, &o); uint8_t* z = malloc(y); bank_save(b, z); Bank* c = bank_open(z, y); if (at < 0 || !c || !bank_get(c, 1, at, &k) || memcmp(k.raw, o.raw, 140)) { printf("FAIL %s to %s didn't last\n", P[g], P[h]); bad = 1; } ++went; bank_close(c); free(z); }
			bank_close(a); bank_close(b); free(s); free(t);
		}
		printf("     %d moved, %d evolved\n", went, evolved); if (went < 60 || evolved < 20) bad = 1;
	}
	puts(bad ? "BANK CHECKS FAILED" : "bank checks passed"); return bad;
}
