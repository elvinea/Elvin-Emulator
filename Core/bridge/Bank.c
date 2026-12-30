// The Pokémon bank: reads and writes the boxes inside Gen 1 to 5 saves, and turns a Pokémon of one generation into the next one up or down.
//
// The layouts and the rules for the real games' own transfers (1 to 2, 2 to 1, 3 to 4, 4 to 5) follow PKHeX (GPL 3,
// https://github.com/kwsch/PKHeX), and Tests/bank checks this code against it. The games never allowed 2 to 3, or going back down
// from 3 upwards, so those rules are this app's own.
#include "EmuCore.h"
#include "BankData.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef uint8_t u8; typedef uint16_t u16; typedef uint32_t u32;
static u16 r16(const u8* p) { return p[0] | p[1] << 8; }
static u32 r32(const u8* p) { return p[0] | p[1] << 8 | p[2] << 16 | (u32) p[3] << 24; }
static void w16(u8* p, u32 v) { p[0] = v; p[1] = v >> 8; }
static void w32(u8* p, u32 v) { w16(p, v); w16(p + 2, v >> 16); }
static u16 b16(const u8* p) { return p[0] << 8 | p[1]; }
static void wb16(u8* p, u32 v) { p[0] = v >> 8; p[1] = v; }
static bool blank(const u8* p, size_t n) { while (n--) if (p[n]) return false; return true; }
static u16 crc(const u8* p, size_t n) { u16 c = 0xFFFF; while (n--) { c ^= *p++ << 8; for (int i = 0; i < 8; ++i) c = c & 0x8000 ? c << 1 ^ 0x1021 : c << 1; } return c; }

// Where things sit in a stored Pokémon. Gen 1 and 2: the list's own byte, the body, the trainer's name, the nickname
#define OT12 34
#define NICK12 45
#define BODY(m) ((m)->raw + 1)
enum { SHINY_NEVER = -1 };

// ---- text ----
static int text(int gen, int jp, const u8* p, int max, u16* o) {
	int n = 0;
	for (int i = 0; i < max && n < 14; ++i) {
		if (gen <= 2) {
			if (p[i] == 0x50 || !p[i]) break;
			if (p[i] == 0x5D && gen == 1) { memcpy(o, u"TRAINER", 14); n = 7; break; }     // in-game trades
			const u16* c = gen == 1 ? A1[p[i]] : A2[p[i]];
			o[n++] = c[0] ? c[0] : '?';
			if (c[1]) o[n++] = c[1];
		} else if (gen == 3) { if (p[i] == 0xFF) break; u16 c = A3[jp][p[i]]; o[n++] = c == 0x246D ? 0x2642 : c == 0x246E ? 0x2640 : c ? c : p[i] ? '?' : ' '; }
		else {
			u16 v = r16(p + i * 2);
			if (v == 0xFFFF || !v) break;
			if (gen == 4) v = v < A4N && A4[v] ? A4[v] : '?';
			o[n++] = v == 0x246D ? 0x2642 : v == 0x246E ? 0x2640 : v;
		}
	}
	o[n] = 0;
	return n;
}
static int find(int gen, int jp, u16 c) {
	int n = gen == 4 ? A4N : 256;
	for (int i = 0; i < n; ++i) {
		u16 v = gen == 1 ? A1[i][0] : gen == 2 ? (A2[i][1] ? 0 : A2[i][0]) : gen == 3 ? (i >= 0xF7 ? 0 : A3[jp][i]) : A4[i];
		if (v == c && c) return i;
	}
	return -1;
}
static void put(int gen, int jp, const u16* s, int max, u8* p, int size) {
	int n = 0;
	for (int i = 0; s[i] && n < max; ++i) {
		u16 c = s[i];
		if (gen == 5) { w16(p + n++ * 2, c == 0x2642 ? 0x246D : c == 0x2640 ? 0x246E : c); continue; }
		int v = -1;
		if (gen >= 3) v = find(gen, jp, c == 0x2642 ? 0x246D : c == 0x2640 ? 0x246E : c);
		if (v < 0) v = find(gen, jp, c);
		if (v < 0 && c == '\'') v = find(gen, jp, 0x2019);
		if (v < 0 && c == 0x2019) v = find(gen, jp, '\'');
		if (v < 0 && c >= 'a' && c <= 'z') v = find(gen, jp, c - 32);
		if (v < 0) v = c == ' ' && gen == 3 ? 0 : find(gen, jp, jp ? 0xFF1F : '?');
		if (v < 0) v = find(gen, 0, '?');
		if (gen == 4) w16(p + n++ * 2, v); else p[n++] = v;
	}
	if (gen >= 4) { memset(p + n * 2, 0, size - n * 2); if (n * 2 < size) w16(p + n * 2, 0xFFFF); }
	else memset(p + n, gen == 3 ? 0xFF : 0x50, size - n);
}
static void wide(const char* s, u16* o) {
	int n = 0;
	for (const u8* p = (const u8*) s; *p && n < 13;) {
		u32 c = *p++;
		if (c >= 0xE0) { c = (c & 15) << 12 | (p[0] & 63) << 6 | (p[1] & 63); p += 2; } else if (c >= 0xC0) c = (c & 31) << 6 | (*p++ & 63);
		o[n++] = c;
	}
	o[n] = 0;
}
static void narrow(const u16* s, char* o, int max) {
	int n = 0;
	for (; *s && n < max - 4; ++s) {
		u32 c = *s;
		if (c < 0x80) o[n++] = c;
		else if (c < 0x800) { o[n++] = 0xC0 | c >> 6; o[n++] = 0x80 | (c & 63); }
		else { o[n++] = 0xE0 | c >> 12; o[n++] = 0x80 | (c >> 6 & 63); o[n++] = 0x80 | (c & 63); }
	}
	o[n] = 0;
}
static bool sameText(const u16* a, const u16* b) {
	for (;; ++a, ++b) { u16 x = *a == 0x2019 ? '\'' : *a, y = *b == 0x2019 ? '\'' : *b; if (x != y) return false; if (!x) return true; }
}
static const char* kindName(int s, int gen) { const Kind* k = &KIND[s]; return gen <= 2 ? k->n12 : gen == 3 ? k->n3 : gen == 4 ? k->n4 : k->n5; }

// ---- scrambling ----
static const char ORDER[24][5] = { "0123", "0132", "0213", "0312", "0231", "0321", "1023", "1032", "2013", "3012", "2031", "3021", "1203", "1302", "2103", "3102", "2301", "3201", "1230", "1320", "2130", "3120", "2310", "3210" };
static void shuffle(u8* p, int size, int o, bool back) {     // p holds four blocks
	u8 t[128]; memcpy(t, p, size * 4);
	for (int i = 0; i < 4; ++i) { int j = ORDER[o][i] - '0'; memcpy(back ? p + j * size : p + i * size, back ? t + i * size : t + j * size, size); }
}
static void xor3(u8* p) { u32 k = r32(p) ^ r32(p + 4); for (int i = 32; i < 80; i += 4) w32(p + i, r32(p + i) ^ k); }
static void lcg(u8* p, int n, u32 s) { for (int i = 0; i < n; i += 2) { s = s * 0x41C64E6D + 0x6073; w16(p + i, r16(p + i) ^ s >> 16); } }
static u16 sum16(const u8* p, int from, int to) { u16 s = 0; for (; from < to; from += 2) s += r16(p + from); return s; }
static void open3(u8* p) { xor3(p); shuffle(p + 32, 12, r32(p) % 24, false); }
static void shut3(u8* p) { w16(p + 28, sum16(p, 32, 80)); shuffle(p + 32, 12, r32(p) % 24, true); xor3(p); }
static void open45(u8* p) { lcg(p + 8, 128, r16(p + 6)); shuffle(p + 8, 32, (r32(p) >> 13 & 31) % 24, false); }
static void shut45(u8* p) { w16(p + 6, sum16(p, 8, 136)); shuffle(p + 8, 32, (r32(p) >> 13 & 31) % 24, true); lcg(p + 8, 128, r16(p + 6)); }

// ---- the facts of one Pokémon, whichever generation it's in ----
typedef struct {
	int species, form, nature, gender, slot;     // slot: which of its abilities, 2 for hidden
	bool shiny, egg, nicked, fateful;
	u32 pid, exp; u16 tid, sid;
	int ev[6], iv[6], move[4], ups[4], item;     // HP, attack, defence, speed, special attack, special defence. Items by Gen 4's numbers
	int ball, lang, otg, version, level, virus, happy, marks;
	u8 contest[6]; u32 rib3;                     // Hoenn ribbons, as Gen 4 keeps them
	u16 nick[16], ot[16];
} Facts;
static int levelOf(int species, u32 exp) { const u32* t = EXP[KIND[species].growth]; int l = 1; while (l < 100 && exp >= t[l + 1]) ++l; return l; }
static bool two3(int s) { return KIND[s].a3[1] && KIND[s].a3[1] != KIND[s].a3[0]; }        // whether it has a choice of abilities
static int genderOf(int species, int v) { int g = KIND[species].gender; return g == 255 ? 2 : g == 254 ? 1 : g == 0 ? 0 : v < g; }
static int letter3(u32 p) { return ((p >> 18 & 0xC0) | (p >> 12 & 0x30) | (p >> 6 & 0xC) | (p & 3)) % 28; }
static int letter2(u16 d) { return ((d >> 13 & 3) << 6 | (d >> 9 & 3) << 4 | (d >> 5 & 3) << 2 | (d >> 1 & 3)) / 10; }
static bool shiny2(u16 d) { return (d & 0xFFF) == 0xAAA && (d >> 13 & 1); }
static bool shiny3(u32 pid, u16 t, u16 s) { return ((pid >> 16) ^ (pid & 0xFFFF) ^ t ^ s) < 8; }
static bool bit(const u8* t, int i) { return i > 0 && i < 640 && (t[i >> 3] >> (i & 7) & 1); }
static int species(const BankMon* m) {
	int s = m->gen == 1 ? G1[BODY(m)[0]] : m->gen == 2 ? BODY(m)[0] : m->gen == 3 ? (r16(m->raw + 32) < 440 ? G3[r16(m->raw + 32)] : 0) : r16(m->raw + 8);
	static const int top[6] = { 0, 151, 251, 386, 493, 649 };
	return m->gen >= 1 && m->gen <= 5 && s <= top[m->gen] ? s : 0;
}
static void facts(const BankMon* m, Facts* f) {
	memset(f, 0, sizeof *f);
	const u8* p = m->raw;
	int s = f->species = species(m), g = m->gen;
	if (g <= 2) {
		const u8* b = BODY(m); int at = g == 1 ? 8 : 2, pp = g == 1 ? 29 : 23;
		f->tid = b16(b + at + 4); f->exp = b[at + 6] << 16 | b[at + 7] << 8 | b[at + 8];
		u16 d = b16(b + at + 19); int spc = d & 15, a = d >> 12, df = d >> 8 & 15, sp = d >> 4 & 15;
		int dv[6] = { (a & 1) << 3 | (df & 1) << 2 | (sp & 1) << 1 | (spc & 1), a, df, sp, spc, spc };
		for (int i = 0; i < 6; ++i) { f->iv[i] = dv[i]; f->ev[i] = b16(b + at + 9 + 2 * (i < 5 ? i : 4)); }
		for (int i = 0; i < 4; ++i) { f->move[i] = b[at + i]; f->ups[i] = b[pp + i] >> 6; }
		f->item = g == 2 ? ITEM2[b[1]] : 0;
		f->shiny = shiny2(d); f->gender = KIND[s].gender == 255 ? 2 : KIND[s].gender == 254 ? 1 : !KIND[s].gender ? 0 : a <= KIND[s].gender >> 4;
		f->form = s == 201 ? letter2(d) : 0; f->nature = f->exp % 25; f->ball = 4; f->lang = 2;
		f->egg = g == 2 && p[0] == 0xFD; f->otg = g == 2 ? b[30] >> 7 : 0; f->virus = g == 2 ? b[28] : 0; f->happy = g == 2 ? b[27] : 0;
		text(g, 0, p + OT12, 11, f->ot); text(g, 0, p + NICK12, 11, f->nick);
	} else {
		int o = g == 3 ? 0x38 : 0x18; u32 iv = r32(p + (g == 3 ? 0x48 : 0x38));
		f->pid = r32(p); f->tid = r16(p + (g == 3 ? 4 : 12)); f->sid = r16(p + (g == 3 ? 6 : 14)); f->exp = r32(p + (g == 3 ? 0x24 : 0x10));
		for (int i = 0; i < 6; ++i) { f->ev[i] = p[o + i]; f->iv[i] = iv >> (5 * i) & 31; f->contest[i] = p[o + 6 + i]; }
		for (int i = 0; i < 4; ++i) { f->move[i] = r16(p + (g == 3 ? 0x2C : 0x28) + 2 * i); f->ups[i] = g == 3 ? p[0x28] >> (2 * i) & 3 : p[0x34 + i] & 3; }
		f->egg = iv >> 30 & 1; f->shiny = shiny3(f->pid, f->tid, f->sid); f->nature = g == 5 ? p[0x41] % 25 : f->pid % 25;
		if (g == 3) {
			u16 or = r16(p + 0x46); u32 r = r32(p + 0x4C); int it = r16(p + 0x22);
			f->lang = p[0x12]; bool jp = f->lang == 1;
			text(3, jp, p + 8, 10, f->nick); text(3, jp, p + 0x14, 7, f->ot);
			f->item = it < 377 ? ITEM3[it] : 0; f->gender = genderOf(s, f->pid & 255); f->slot = iv >> 31 && two3(s);
			f->form = s == 201 ? letter3(f->pid) : 0; f->version = or >> 7 & 15; f->ball = or >> 11 & 15; f->otg = or >> 15; f->virus = p[0x44]; f->happy = p[0x29];
			f->marks = (p[0x1B] & 9) | (p[0x1B] & 2) << 1 | (p[0x1B] & 4) >> 1; f->fateful = r >> 31;
			for (int i = 0; i < 5; ++i) { int n = r >> (3 * i) & 7; f->rib3 |= (n > 3 ? 15u : (1u << n) - 1) << (4 * i); }
			f->rib3 |= (r >> 15 & 0xFFF) << 20;
			u16 k[16]; wide(kindName(s, 3), k); f->nicked = !sameText(k, f->nick);
		} else {
			f->item = r16(p + 10); f->gender = p[0x40] >> 1 & 3; f->form = p[0x40] >> 3; f->fateful = p[0x40] & 1; f->nicked = iv >> 31;
			f->slot = g == 5 && p[0x42] & 1 ? 2 : (g == 4 ? KIND[s].a4[1] : KIND[s].a5[1]) == p[0x15] && (g == 4 ? KIND[s].a4[0] : KIND[s].a5[0]) != p[0x15];
			f->version = p[0x5F]; f->ball = g == 4 && p[0x86] > p[0x83] ? p[0x86] : p[0x83]; f->lang = p[0x17]; f->otg = p[0x84] >> 7; f->virus = p[0x82]; f->happy = p[0x14]; f->marks = p[0x16];
			f->rib3 = r32(p + 0x3C); text(g, 0, p + 0x48, 11, f->nick); text(g, 0, p + 0x68, 8, f->ot);
		}
	}
	f->level = s ? levelOf(s, f->exp) : 0;
}

// ---- making a new one fit ----
static u32 dice(u32* s) { *s ^= *s << 13; *s ^= *s >> 17; *s ^= *s << 5; return *s; }
static u32 seedOf(const BankMon* m) { u32 h = 2166136261u; for (size_t i = 0; i < sizeof m->raw; ++i) h = (h ^ m->raw[i]) * 16777619u; return h ? h : 1; }
/// A personality number that keeps the nature, gender, colour, ability and letter. Keeps the old one if it'll do.
static u32 pidFor(const Facts* f, int gen, int slot, u32 seed) {
	int s = f->species, r = KIND[s].gender; bool two = gen == 3 ? two3(s) : KIND[s].a4[1] && KIND[s].a4[1] != KIND[s].a4[0];
	u32 p = f->pid;
	for (int i = 0;; ++i, p = dice(&seed)) {
		if (i && f->shiny) p = (p & 0xFFFF) | ((p & 0xFFFF) ^ f->tid ^ f->sid ^ (dice(&seed) & 7)) << 16;
		if (!i && !p) continue;
		if ((int) (p % 25) != f->nature || shiny3(p, f->tid, f->sid) != f->shiny) continue;
		if (r && r < 254 && ((int) (p & 255) < r) != (f->gender == 1)) continue;
		if (two && (int) (p & 1) != slot) continue;
		if (gen == 3 && s == 201 && letter3(p) != f->form) continue;
		return p;
	}
}
static int homeVersion(int game, int was) { return was >= 1 && was <= 5 ? was : game == BANK_RS ? 2 : game == BANK_FRLG ? 4 : 3; }
typedef struct { char* t; size_t n; } Say;
static void say(Say* s, const char* a, const char* b) { if (!s->t) return; size_t k = strlen(s->t); snprintf(s->t + k, s->n - k, "%s%s%s", k ? "\n" : "", a, b); }
/// Takes off moves the other game doesn't have. False if there'd be none left.
static bool moves(Facts* f, int top, Say* w) {
	int n = 0;
	for (int i = 0; i < 4; ++i) {
		int m = f->move[i], u = f->ups[i];
		if (!m) continue;
		if (m > top) { say(w, "Forgets ", m < 560 ? MOVE[m] : "a move"); continue; }
		f->move[n] = m; f->ups[n++] = u;
	}
	for (int i = n; i < 4; ++i) f->move[i] = f->ups[i] = 0;
	return n;
}
static int ppOf(int gen, int m, int ups) { int b = m && m < 560 ? PP[gen - 1][m] : 0; return gen <= 2 ? b + (b / 5 > 7 ? 7 : b / 5) * ups : b + b * ups / 5; }
static int hp12(int base, int dv, int se, int lv) { int r = 0; while (r < 255 && r * r < se) ++r; return ((base + dv) * 2 + r / 4) * lv / 100 + lv + 10; }

static int to12(const BankMon* m, BankMon* o, Say* w) {          // between Gen 1 and Gen 2, as the Time Capsule does it
	const u8* b = BODY(m); u8* q = BODY(o); Facts f; facts(m, &f);
	memcpy(o->raw + OT12, m->raw + OT12, 22);
	if (m->gen == 1) {
		static const u8 held[32] = { 0x3F, 0xFF, 0xFF, 0xFD, 0xFF, 0xDF, 0x3B, 0xD2, 0x03, 0xFF, 0xFF, 0xFB, 0xEF, 0xFF, 0xE7, 0x7E, 0x18, 0x9C, 0xC5, 0xF1, 0xFB, 0x77, 0xF0, 0xBF, 0xF7, 0xFF, 0xFF, 0xEF, 0xFF, 0xFF, 0x07, 0x00 };
		memcpy(q + 1, b + 7, 26);
		q[0] = o->raw[0] = f.species;
		if (!(held[b[7] >> 3] >> (b[7] & 7) & 1)) switch (b[7]) {
			case 0x19: q[1] = 0x92; break; case 0x2D: q[1] = 0x53; break; case 0x32: q[1] = 0xAE; break;
			case 0x5A: case 0x64: case 0x78: case 0x87: case 0xBE: case 0xC3: case 0xDC: case 0xFA: case 0xFF: q[1] = 0xAD;
		}
		q[27] = 70; q[31] = f.level;
		for (int i = 0; i < 4; ++i) { int k = b[8 + i], top = ppOf(2, k, b[29 + i] >> 6); if ((b[29 + i] & 63) > top) q[23 + i] = (b[29 + i] & 0xC0) | top; }
		if (ITEM2[q[1]]) say(w, "Will be holding ", ITEM[ITEM2[q[1]]]);
		return BANK_OK;
	}
	memcpy(q + 7, b + 1, 26);
	int n = 0;
	for (int i = 0; i < 4; ++i) { u8 k = b[2 + i], pp = b[23 + i]; if (k > 165) { say(w, "Forgets ", MOVE[k]); continue; } if (k) { q[8 + n] = k; q[29 + n++] = pp; } }
	if (!n) return BANK_NO_MOVES;
	for (; n < 4; ++n) q[8 + n] = q[29 + n] = 0;
	for (int i = 1; i < 256; ++i) if (G1[i] == f.species) { q[0] = o->raw[0] = i; break; }
	q[5] = KIND[f.species].t1; q[6] = KIND[f.species].t2; q[3] = f.level;
	wb16(q + 1, hp12(KIND[f.species].hp1, f.iv[0], f.ev[0], f.level));
	if (b[1]) say(w, "Its held item can't be seen in this game, but it keeps it", "");
	return BANK_OK;
}
static int to2(const BankMon* m, BankMon* o, Say* w) {           // Gen 3 down to Gen 2
	Facts f; facts(m, &f); u8* q = BODY(o); int s = f.species, r = KIND[s].gender;
	if (s == 201 && f.form > 25) return BANK_NO_LETTER;
	if (!moves(&f, 251, w)) return BANK_NO_MOVES;
	int a = f.iv[1] / 2, d = f.iv[2] / 2, sp = f.iv[3] / 2, c = (f.iv[4] + f.iv[5]) / 4, best = -1, near = 99;
	if (f.shiny) d = sp = c = 10;
	// The nearest numbers that keep its gender, colour and letter, because Gen 2 works all three out from them
	for (int v = 0; v < 65536; ++v) {
		int x = v >> 12, y = v >> 8 & 15, z = v >> 4 & 15, k = v & 15;
		if (f.shiny && (v & 0xFFF) != 0xAAA) continue;
		if (shiny2(v) != f.shiny || (s == 201 && letter2(v) != f.form)) continue;
		if (r && r < 254 && (x <= r >> 4) != (f.gender == 1)) continue;
		int e = abs(x - a) + abs(y - d) + abs(z - sp) + abs(k - c);
		if (e < near) { near = e; best = v; }
	}
	if (best < 0) return BANK_NO_SHINY;                          // a shiny female of a kind that's nearly always male can't exist there
	q[0] = o->raw[0] = s;
	int it = 0; if (f.item) for (int i = 1; i < 256; ++i) if (ITEM2[i] == f.item && bit(HELD2, i)) { it = i; break; }
	if (f.item && !it) say(w, "Leaves behind its ", ITEM[f.item < 639 ? f.item : 0]);
	q[1] = it;
	for (int i = 0; i < 4; ++i) { q[2 + i] = f.move[i]; int p = ppOf(2, f.move[i], f.ups[i]); q[23 + i] = p | f.ups[i] << 6; }
	wb16(q + 6, f.tid); q[8] = f.exp >> 16; q[9] = f.exp >> 8; q[10] = f.exp;
	for (int i = 0; i < 5; ++i) { int e = i < 4 ? f.ev[i] : f.ev[4] > f.ev[5] ? f.ev[4] : f.ev[5]; wb16(q + 11 + 2 * i, e == 255 ? 65535 : e * e); }
	wb16(q + 21, best); q[27] = 70; q[28] = f.virus; q[31] = f.level;
	u16 k[16]; wide(kindName(s, 2), k);
	put(2, 0, f.ot, 7, o->raw + OT12, 11); put(2, 0, f.nicked ? f.nick : k, 10, o->raw + NICK12, 11);
	say(w, "Loses its nature and ability, which this game doesn't have", "");
	return BANK_OK;
}
static int to3(const BankMon* m, int game, BankMon* o, Say* w) { // up from Gen 2, or down from Gen 4
	Facts f; facts(m, &f); u8* q = o->raw; int s = f.species, slot;
	if (!moves(&f, 354, w)) return BANK_NO_MOVES;
	if (m->gen == 2) {
		int total = 0; f.sid = 0;
		for (int i = 0; i < 6; ++i) { f.iv[i] = f.iv[i] * 2 + 1; int r = 0; while (r < 255 && r * r < f.ev[i]) ++r; total += f.ev[i] = r; }
		if (total > 510) for (int i = 0; i < 6; ++i) f.ev[i] = f.ev[i] * 510 / total;     // later games cap training
		slot = seedOf(m) >> 8 & 1; f.fateful = s == 151; f.lang = 2; f.otg = m->flags & 1 ? f.otg : 0;
		u16 k[16]; wide(kindName(s, 2), k); f.nicked = !sameText(k, f.nick);
		say(w, "Gets a nature and an ability, which its own game didn't have", "");
	} else {
		if (f.slot && !two3(s)) say(w, "Its ability changes to ", ABILITY[KIND[s].a3[0]]);
		slot = f.slot == 1; f.fateful |= s == 151 || s == 386;       // the game won't let these two battle without it
		if (s != 201 && f.form && s != 386) say(w, "Goes back to its usual form", "");
	}
	if (!two3(s)) slot = 0;
	u32 pid = pidFor(&f, 3, slot, seedOf(m));
	w32(q, pid); w16(q + 4, f.tid); w16(q + 6, f.sid);
	int lang = f.lang >= 1 && f.lang <= 7 && f.lang != 6 ? f.lang : 2; bool jp = lang == 1;
	u16 k[16]; wide(kindName(s, 3), k);
	put(3, jp, f.nicked || lang != 2 ? f.nick : k, jp ? 5 : 10, q + 8, 10); put(3, jp, f.ot, jp ? 5 : 7, q + 0x14, 7);
	q[0x12] = lang; q[0x13] = 2; q[0x1B] = (f.marks & 9) | (f.marks & 2) << 1 | (f.marks & 4) >> 1;
	for (int i = 1; i < 440; ++i) if (G3[i] == s) { w16(q + 0x20, i); break; }
	int it = 0; if (f.item) for (int i = 1; i < 377; ++i) if (ITEM3[i] == f.item && bit(HELD3, i)) { it = i; break; }
	if (f.item && !it) say(w, "Leaves behind its ", f.item < 639 && *ITEM[f.item] ? ITEM[f.item] : "item");
	w16(q + 0x22, it); w32(q + 0x24, f.exp); q[0x29] = m->gen == 2 ? 70 : KIND[s].friendly;
	for (int i = 0; i < 4; ++i) { w16(q + 0x2C + 2 * i, f.move[i]); q[0x34 + i] = ppOf(3, f.move[i], f.ups[i]); q[0x28] |= f.ups[i] << (2 * i); }
	u32 iv = (u32) slot << 31;
	for (int i = 0; i < 6; ++i) { q[0x38 + i] = f.ev[i]; q[0x3E + i] = f.contest[i]; iv |= (u32) f.iv[i] << (5 * i); }
	w32(q + 0x48, iv); q[0x44] = f.virus; q[0x45] = 254;             // "met in a trade"
	w16(q + 0x46, f.level | homeVersion(game, f.version) << 7 | (f.ball >= 1 && f.ball <= 12 ? f.ball : 4) << 11 | f.otg << 15);
	u32 r = (u32) f.fateful << 31 | (f.rib3 >> 20) << 15;
	for (int i = 0; i < 5; ++i) { int x = f.rib3 >> (4 * i) & 15, n = 0; while (x) { n += x & 1; x >>= 1; } r |= n << (3 * i); }
	w32(q + 0x4C, r);
	w16(q + 0x1C, sum16(q, 32, 80));
	return BANK_OK;
}
static void nameDS(u8* q, int gen, const u16* nick, const u16* ot) { put(gen, 0, nick, 10, q + 0x48, 22); put(gen, 0, ot, 7, q + 0x68, 16); }
static int to4(const BankMon* m, int game, const int day[3], BankMon* o, Say* w) {   // up from Gen 3, or down from Gen 5
	Facts f; facts(m, &f); u8* q = o->raw; int s = f.species;
	if (!moves(&f, 467, w)) return BANK_NO_MOVES;
	int item = bit(HELD4, f.item) ? f.item : 0;
	if (f.item && !item) say(w, "Leaves behind its ", f.item < 639 && *ITEM[f.item] ? ITEM[f.item] : "item");
	if (m->gen == 5) {
		memcpy(q, m->raw, 136);
		int slot = f.slot == 1 && KIND[s].a4[1];
		int ab = slot ? KIND[s].a4[1] : KIND[s].a4[0];
		if (f.slot == 2) say(w, "Swaps its hidden ability for ", ABILITY[ab]);
		w32(q, pidFor(&f, 4, slot, seedOf(m))); q[0x15] = ab;
		if (r32(q) != f.pid) say(w, "Its hidden numbers are redone to keep its nature", "");
		memset(q + 0x41, 0, 7); q[0x87] = 0; w16(q + 4, 0);
		w16(q + 0x80, f.version <= 5 ? 55 : 2002); w16(q + 0x7E, 0); w16(q + 0x46, game == BANK_DP ? 0 : r16(q + 0x80));
		if (f.version > 15 || !f.version) q[0x5F] = game == BANK_HGSS ? 7 : game == BANK_PT ? 12 : 10;
		int ball = f.ball <= 24 ? f.ball : 4; q[0x83] = ball <= 16 ? ball : 4; q[0x86] = ball > 16 ? ball : 0;
		u16 k[16]; wide(kindName(s, 4), k);
		nameDS(q, 4, f.nicked || f.lang != 2 ? f.nick : k, f.ot);
	} else {
		w32(q, f.pid); w16(q + 8, s); w16(q + 12, f.tid); w16(q + 14, f.sid); w32(q + 16, f.exp);
		q[0x14] = 70; q[0x15] = KIND[s].a3[f.slot]; q[0x16] = f.marks & 15; q[0x17] = f.lang;
		u32 iv = f.nicked ? 1u << 31 : 0;
		for (int i = 0; i < 6; ++i) { q[0x18 + i] = f.ev[i]; q[0x1E + i] = f.contest[i]; iv |= (u32) f.iv[i] << (5 * i); }
		w32(q + 0x38, iv); w32(q + 0x3C, f.rib3); q[0x40] = f.fateful | f.gender << 1 | f.form << 3;
		q[0x5F] = f.version; w16(q + 0x80, 55); q[0x82] = f.virus; q[0x83] = f.ball;
		if (s == 386) q[0x40] = (q[0x40] & 7) | (f.version == 3 ? 3 : f.version == 4 ? 1 : f.version == 5 ? 2 : 0) << 3;
		nameDS(q, 4, f.nick, f.ot);
	}
	w16(q + 10, item);
	for (int i = 0; i < 4; ++i) { w16(q + 0x28 + 2 * i, f.move[i]); q[0x30 + i] = ppOf(4, f.move[i], f.ups[i]); q[0x34 + i] = f.ups[i]; }
	q[0x7B] = day[0]; q[0x7C] = day[1]; q[0x7D] = day[2]; q[0x84] = f.level | f.otg << 7;
	if (s == 493 && !item) q[0x40] &= 7;
	if (game == BANK_DP && (s == 479 || s == 487 || s == 492) && q[0x40] >> 3) { q[0x40] &= 7; say(w, "Goes back to its usual form", ""); }
	w16(q + 6, sum16(q, 8, 136));
	return BANK_OK;
}
static int to5(const BankMon* m, const int day[3], BankMon* o, Say* w) {             // the Poké Transfer
	Facts f; facts(m, &f); u8* q = o->raw; int s = f.species;
	memcpy(q, m->raw, 136);
	w16(q + 4, 0);
	bool plate = s == 493;
	int item = !plate && bit(HELD5, f.item) ? f.item : 0;
	if (f.item && !item) say(w, "Leaves behind its ", f.item < 639 && *ITEM[f.item] ? ITEM[f.item] : "item");
	if (plate) q[0x40] &= 7;
	w16(q + 10, item); q[0x14] = 70; q[0x41] = f.nature; q[0x42] = q[0x43] = 0; memset(q + 0x44, 0, 4);
	bool star = f.fateful && f.version >= 7 && f.version <= 12;
	w16(q + 0x80, star && s >= 243 && s <= 245 ? 30012 : star && s == 251 ? 30010 : 30001);
	q[0x83] = f.ball; q[0x86] = q[0x87] = 0; q[0x7B] = day[0]; q[0x7C] = day[1]; q[0x7D] = day[2]; q[0x84] = f.level | f.otg << 7;
	if (s == 292) q[0x40] = (q[0x40] & ~6) | 4;
	for (int i = 0; i < 4; ++i) q[0x30 + i] = ppOf(5, f.move[i], f.ups[i]);
	nameDS(q, 5, f.nick, f.ot);
	w16(q + 6, sum16(q, 8, 136));
	return BANK_OK;
}
int bank_convert(const BankMon* m, int game, int year, int month, int dayOf, BankMon* out, char* notes, size_t max) {
	static const u8 GEN[BANK_GAMES] = { 0, 1, 1, 2, 2, 3, 3, 3, 4, 4, 4, 5, 5 };
	static const int top[6] = { 0, 151, 251, 386, 493, 649 };
	int day[3] = { year - 2000, month, dayOf }, g = game > 0 && game < BANK_GAMES ? GEN[game] : 0, s = species(m); Say w = { notes, max };
	if (max) *notes = 0;
	BankMon o; memset(&o, 0, sizeof o); o.gen = g; o.game = m->game; o.flags = m->flags;
	if (!g || !s) return BANK_BAD;
	if (g == m->gen) { *out = *m; return BANK_OK; }
	if (abs(g - m->gen) > 1) return BANK_TOO_FAR;
	Facts f; facts(m, &f);
	if (f.egg) return BANK_EGG;
	if (s > top[g]) return BANK_NO_SPECIES;
	int r = g <= 2 && m->gen <= 2 ? to12(m, &o, &w) : g == 2 ? to2(m, &o, &w) : g == 3 ? to3(m, game, &o, &w) : g == 4 ? to4(m, game, day, &o, &w) : to5(m, day, &o, &w);
	if (r == BANK_OK) { o.flags = 0; *out = o; }
	return r;
}

// ---- evolving by trade ----
static const struct { u16 from, item, to; u8 gen; } TRADE[] = {
	{ 64, 0, 65, 1 }, { 67, 0, 68, 1 }, { 75, 0, 76, 1 }, { 93, 0, 94, 1 }, { 61, 221, 186, 2 }, { 79, 221, 199, 2 }, { 95, 233, 208, 2 }, { 123, 233, 212, 2 }, { 117, 235, 230, 2 }, { 137, 252, 233, 2 },
	{ 366, 226, 367, 3 }, { 366, 227, 368, 3 }, { 112, 321, 464, 4 }, { 125, 322, 466, 4 }, { 126, 323, 467, 4 }, { 233, 324, 474, 4 }, { 356, 325, 477, 4 },
	{ 525, 0, 526, 5 }, { 533, 0, 534, 5 }, { 588, 0, 589, 5 }, { 616, 0, 617, 5 } };
static int tradeOf(const BankMon* m, const Facts* f, int* needs) {
	*needs = 0;
	if (f->egg || f->item == 229) return 0;                       // an Everstone stops it
	for (size_t i = 0; i < sizeof TRADE / sizeof *TRADE; ++i) if (TRADE[i].from == f->species && TRADE[i].gen <= m->gen) {
		if (!TRADE[i].item || TRADE[i].item == f->item) { *needs = 0; return (int) i + 1; }
		if (!*needs) *needs = TRADE[i].item;
	}
	return 0;
}
bool bank_evolve(BankMon* m) {
	Facts f; facts(m, &f); int need, i = tradeOf(m, &f, &need), g = m->gen; u8* p = m->raw;
	if (!i) return false;
	int to = TRADE[i - 1].to; bool item = TRADE[i - 1].item;
	u16 k[16]; wide(kindName(f.species, g), k);
	bool plain = g >= 4 ? !f.nicked : sameText(k, f.nick);
	wide(kindName(to, g), k);
	if (g <= 2) {
		u8* b = BODY(m);
		if (g == 1) { for (int j = 1; j < 256; ++j) if (G1[j] == to) b[0] = j; b[5] = KIND[to].t1; b[6] = KIND[to].t2; wb16(b + 1, hp12(KIND[to].hp1, f.iv[0], f.ev[0], f.level)); }
		else { b[0] = to; if (item) b[1] = 0; }
		p[0] = b[0];
		if (plain) put(g, 0, k, 10, p + NICK12, 11);
	} else if (g == 3) {
		for (int j = 1; j < 440; ++j) if (G3[j] == to) { w16(p + 0x20, j); break; }
		if (item) w16(p + 0x22, 0);
		if (!two3(to)) p[0x4B] &= 0x7F; else if (r32(p) & 1) p[0x4B] |= 0x80; else p[0x4B] &= 0x7F;
		if (plain && f.lang == 2) put(3, 0, k, 10, p + 8, 10);
		w16(p + 0x1C, sum16(p, 32, 80));
	} else {
		w16(p + 8, to); if (item) w16(p + 10, 0);
		const u8* a = g == 4 ? KIND[to].a4 : KIND[to].a5;
		p[0x15] = f.slot == 2 && a[2] ? a[2] : f.slot == 1 && a[1] ? a[1] : a[0];
		if (plain && f.lang == 2) put(g, 0, k, 10, p + 0x48, 22);
		w16(p + 6, sum16(p, 8, 136));
	}
	return true;
}

// ---- showing one ----
void bank_show(const BankMon* m, BankShow* o) {
	static const char* const N[25] = { "Hardy", "Lonely", "Brave", "Adamant", "Naughty", "Bold", "Docile", "Relaxed", "Impish", "Lax", "Timid", "Hasty", "Serious", "Jolly", "Naive", "Modest", "Mild", "Quiet", "Bashful", "Rash", "Calm", "Gentle", "Sassy", "Careful", "Quirky" };
	memset(o, 0, sizeof *o);
	Facts f; facts(m, &f); int s = f.species, need;
	o->gen = m->gen; o->species = s; o->level = f.level; o->gender = f.egg ? 2 : f.gender; o->shiny = f.shiny && !f.egg; o->egg = f.egg; o->tid = f.tid; o->form = f.form;
	if (!s) return;
	snprintf(o->name, sizeof o->name, "%s", KIND[s].n5);
	u16 k[16]; wide(kindName(s, m->gen), k);
	if (f.egg) strcpy(o->nick, "Egg"); else if (m->gen >= 4 ? f.nicked : !sameText(k, f.nick)) narrow(f.nick, o->nick, sizeof o->nick);
	narrow(f.ot, o->trainer, sizeof o->trainer);
	if (f.item > 0 && f.item < 639) snprintf(o->item, sizeof o->item, "%s", ITEM[f.item]);
	for (int i = 0; i < 4; ++i) if (f.move[i] > 0 && f.move[i] < 560) snprintf(o->moves[i], sizeof o->moves[i], "%s", MOVE[f.move[i]]);
	if (m->gen >= 3) {
		int a = m->gen == 3 ? KIND[s].a3[f.slot] : m->raw[0x15];
		snprintf(o->nature, sizeof o->nature, "%s", N[f.nature]); if (a < 165) snprintf(o->ability, sizeof o->ability, "%s", ABILITY[a]);
	}
	int t = tradeOf(m, &f, &need);
	if (t) snprintf(o->evolves, sizeof o->evolves, "%s", KIND[TRADE[t - 1].to].n5);
	else if (need) snprintf(o->needs, sizeof o->needs, "%s", ITEM[need]);
}

// ---- saves ----
struct Bank {
	u8* d; size_t n; int game, gen, boxes, slots, party;
	u8 *small, *large, *store;          // Gen 3's pieces put back together
	u8 *general, *storage; int gsize, ssize;
	u32 at3;                            // which half is the newer
	bool grown;                         // Gen 1's other boxes have been set up
	bool gifted;                        // Gen 5's wonder cards have been changed
};
#define LIST1 0x462
#define LIST2 0x44E
static bool listOK(const u8* p, int cap) { return p[0] <= cap && (p[1 + p[0]] == 0xFF || (!p[0] && !p[1])); }
static u8* list12(Bank* b, int box, int* cap, int* body) {
	bool one = b->gen == 1;
	*cap = box < 0 ? 6 : 20; *body = box < 0 ? (one ? 44 : 48) : one ? 33 : 32;
	if (one) return box < 0 ? b->d + 0x2F2C : box == (b->d[0x284C] & 0x7F) ? b->d + 0x30C0 : b->d + (box < 6 ? 0x4000 + box * LIST1 : 0x6000 + (box - 6) * LIST1);
	return box < 0 ? b->d + (b->game == BANK_C ? 0x2865 : 0x288A) : b->d + (box < 7 ? 0x4000 + box * (LIST2 + 2) : 0x6000 + (box - 7) * (LIST2 + 2));
}
static u8 sum8(const u8* p, size_t n) { u8 s = 0; while (n--) s += *p++; return s; }
static u16 sumWide(const u8* p, size_t n) { u16 s = 0; while (n--) s += *p++; return s; }
static u16 sum3(const u8* p) { u32 s = 0; for (int i = 0; i < 0xF80; i += 4) s += r32(p + i); return s + (s >> 16); }
static bool newer(u32 a, u32 b) { if (a == 0xFFFFFFFF && b != 0xFFFFFFFE) return false; if (b == 0xFFFFFFFF && a != 0xFFFFFFFE) return true; return a > b; }
static u8* piece3(Bank* b, int id) { return id == 0 ? b->small : id < 5 ? b->large + (id - 1) * 0xF80 : b->store + (id - 5) * 0xF80; }
static u8* slot(Bank* b, int box, int i) {
	if (box < 0) return b->gen == 3 ? b->large + (b->game == BANK_FRLG ? 0x38 : 0x238) + 100 * i : b->gen == 4 ? b->general + (b->game == BANK_PT ? 0xA0 : 0x98) + 236 * i : b->d + 0x18E08 + 220 * i;
	return b->gen == 3 ? b->store + 4 + 80 * (box * 30 + i) : b->gen == 4 ? (b->game == BANK_HGSS ? b->storage + box * 0x1000 + 136 * i : b->storage + 4 + box * 0xFF0 + 136 * i) : b->d + 0x400 + box * 0x1000 + 136 * i;
}
static u8* partyCount(Bank* b) { int o; return b->gen <= 2 ? list12(b, -1, &o, &o) : b->gen == 3 ? b->large + (b->game == BANK_FRLG ? 0x34 : 0x234) : b->gen == 4 ? b->general + (b->game == BANK_PT ? 0x9C : 0x94) : b->d + 0x18E04; }
/// 1 there's one, 0 it's empty, -1 it's something this doesn't understand
static int read345(Bank* b, int box, int i, BankMon* o) {
	const u8* p = slot(b, box, i); int size = b->gen == 3 ? 80 : 136;
	memset(o, 0, sizeof *o); o->gen = b->gen; o->game = b->game;
	memcpy(o->raw, p, size);
	if (b->gen == 3) {
		if (blank(p, 80) || (!(p[0x13] & 2) && !r32(p))) return 0;
		open3(o->raw);
		if (!(p[0x13] & 2)) return blank(o->raw + 32, 48) ? 0 : -1;
		if (sum16(o->raw, 32, 80) != r16(o->raw + 28)) return -1;
	} else {
		if (!r32(p) && !r16(p + 6) && blank(p + 8, 0)) { if (blank(p, 136)) return 0; }
		open45(o->raw);
		if (sum16(o->raw, 8, 136) != r16(o->raw + 6)) return -1;
		if (!r16(o->raw + 8)) return 0;
	}
	if (!species(o)) return -1;
	static const int top[6] = { 0, 165, 251, 354, 467, 559 };
	Facts f; facts(o, &f);
	for (int k = 0; k < 4; ++k) if (f.move[k] > top[b->gen]) return -1;
	return 1;
}
static bool ok5(const u8* d, int at, int n, int chk) { return crc(d + at, n) == r16(d + chk); }
Bank* bank_open(const uint8_t* d, size_t n) {
	Bank t; memset(&t, 0, sizeof t);
	Bank* b = calloc(1, sizeof *b);
	b->d = malloc(n + 16); memcpy(b->d, d, n); b->n = n; b->slots = 30;
	d = b->d;
	// The emulator adds a few bytes of clock to the end of some saves
	if (n >= 0x8000 && n < 0x8000 + 0x200) {
		b->slots = 20;
		if (listOK(d + 0x2F2C, 6) && listOK(d + 0x30C0, 20) && (u8) ~sum8(d + 0x2598, 0xF8B) == d[0x3523] && (d[0x284C] & 0x7F) < 12) {
			b->gen = 1; b->boxes = 12; b->grown = d[0x284C] & 0x80;
			b->game = d[0x29C3] == 0x54 || (!d[0x29C3] && d[0x271C]) ? BANK_Y : BANK_RB;
		} else if (listOK(d + 0x288A, 6) && listOK(d + 0x2D6C, 20) && r16(d + 0x2D69) && sumWide(d + 0x2009, 0xD60) == r16(d + 0x2D69)) { b->gen = 2; b->boxes = 14; b->game = BANK_GS; }
		else if (listOK(d + 0x2865, 6) && listOK(d + 0x2D10, 20) && r16(d + 0x2D0D) && sumWide(d + 0x2009, 0xB7A) == r16(d + 0x2D0D)) { b->gen = 2; b->boxes = 14; b->game = BANK_C; }
		int c, z;
		for (int i = -1; b->gen && i < b->boxes; ++i) if ((b->gen == 2 || b->grown || i < 0) && !listOK(list12(b, i, &c, &z), i < 0 ? 6 : 20)) b->gen = 0;
	} else if (n >= 0x20000 && n < 0x20000 + 0x200) {
		int best = -1; u32 when = 0;
		for (int h = 0; h < 2; ++h) {
			int seen = 0; u32 c = 0; bool ok = true;
			for (int i = 0; i < 14; ++i) { const u8* s = d + h * 0xE000 + i * 0x1000; int id = r16(s + 0xFF4); if (id > 13 || r32(s + 0xFF8) != 0x08012025 || sum3(s) != r16(s + 0xFF6)) { ok = false; break; } seen |= 1 << id; if (!id) c = r32(s + 0xFFC); }
			if (ok && seen == 0x3FFF && (best < 0 || newer(c, when))) { best = h; when = c; }
		}
		if (best >= 0) {
			b->at3 = best; b->gen = 3; b->boxes = 14; b->small = calloc(1, 14 * 0xF80); b->large = b->small + 0xF80; b->store = b->large + 4 * 0xF80;
			for (int i = 0; i < 14; ++i) { const u8* s = d + best * 0xE000 + i * 0x1000; memcpy(piece3(b, r16(s + 0xFF4)), s, 0xF80); }
			u32 k = r32(b->small + 0xAC);
			b->game = k == 1 ? BANK_FRLG : !k || blank(b->small + 0x890, 0xF2C - 0x890) ? BANK_RS : BANK_E;
			if (!r16(b->small + 6)) b->gen = 0;                       // Japanese games keep names differently
		}
	} else if (n >= 0x80000 && n < 0x80000 + 0x200) {
		static const struct { int game, g, s, at, foot; } K[3] = { { BANK_DP, 0xC100, 0x121E0, 0xC100, 0x14 }, { BANK_PT, 0xCF2C, 0x121E4, 0xCF2C, 0x14 }, { BANK_HGSS, 0xF628, 0x12310, 0xF700, 0x10 } };
		for (int i = 0; i < 3 && !b->gen; ++i) {
			const u8* pick[2] = { NULL, NULL };
			for (int part = 0; part < 2; ++part) for (int h = 0; h < 2; ++h) {
				int size = part ? K[i].s : K[i].g; const u8* p = d + h * 0x40000 + (part ? K[i].at : 0);
				u32 magic = r32(p + size - 8);
				if (r32(p + size - 12) != (u32) size || (magic != 0x20060623 && magic != 0x20070903) || crc(p, size - K[i].foot) != r16(p + size - 2)) continue;
				const u8* f = p + size - 0x14, *q = pick[part] ? pick[part] + size - 0x14 : NULL;
				if (!q || (r32(f) != r32(q) ? newer(r32(f), r32(q)) : newer(r32(f + 4), r32(q + 4)))) pick[part] = p;
			}
			if (!pick[0] || !pick[1]) continue;
			b->gen = 4; b->boxes = 18; b->game = K[i].game; b->gsize = K[i].g; b->ssize = K[i].s; b->general = (u8*) pick[0]; b->storage = (u8*) pick[1]; b->party = K[i].foot;
		}
		if (!b->gen && ok5(d, 0x23F00, 0x8C, 0x23F9A)) { b->gen = 5; b->game = BANK_BW; b->boxes = 24; }
		if (!b->gen && ok5(d, 0x25F00, 0x94, 0x25FA2)) { b->gen = 5; b->game = BANK_B2W2; b->boxes = 24; }
	}
	// Changed games often keep Pokémon in their own way. Anything that doesn't read properly means hands off.
	BankMon m;
	if (b->gen >= 3) {
		if (*partyCount(b) > 6) b->gen = 0;
		for (int i = 0; b->gen && i < *partyCount(b); ++i) if (read345(b, -1, i, &m) < 0) b->gen = 0;
		for (int x = 0; b->gen && x < b->boxes; ++x) for (int i = 0; i < 30; ++i) if (read345(b, x, i, &m) < 0) { b->gen = 0; break; }
	} else for (int x = -1; b->gen && x < b->boxes; ++x) for (int i = 0; i < b->slots; ++i) if (bank_get(b, x, i, &m) && !species(&m)) { b->gen = 0; break; }
	if (!b->gen) { bank_close(b); return NULL; }
	return b;
}
void bank_close(Bank* b) { if (b) { free(b->d); free(b->small); free(b); } }
void bank_about(Bank* b, BankAbout* o) {
	memset(o, 0, sizeof *o);
	u16 t[16]; const u8* p; u32 id;
	if (b->gen == 1) { p = b->d + 0x2598; id = b16(b->d + 0x2605); } else if (b->gen == 2) { p = b->d + 0x200B; id = b16(b->d + 0x2009); }
	else if (b->gen == 3) { p = b->small; id = r32(b->small + 10); } else if (b->gen == 4) { p = b->general + (b->game == BANK_PT ? 0x68 : 0x64); id = r32(p + 16); } else { p = b->d + 0x19404; id = r32(b->d + 0x19414); }
	text(b->gen, 0, p, b->gen <= 2 ? 11 : 7, t); narrow(t, o->trainer, sizeof o->trainer);
	o->game = b->game; o->gen = b->gen; o->boxes = b->boxes; o->slots = b->slots; o->party = *partyCount(b); o->tid = id;
	o->current = b->gen == 1 ? b->d[0x284C] & 0x7F : b->gen == 2 ? b->d[b->game == BANK_C ? 0x2700 : 0x2724] & 15 : b->gen == 3 ? b->store[0] : b->gen == 4 ? b->storage[b->game == BANK_HGSS ? 0x12000 : 0] : b->d[0];
	if (o->current >= b->boxes) o->current = 0;
}
bool bank_get(Bank* b, int box, int i, BankMon* o) {
	memset(o, 0, sizeof *o);
	if (i < 0 || box >= b->boxes || i >= (box < 0 ? 6 : b->slots)) return false;
	if (b->gen <= 2) {
		int cap, body; const u8* l = list12(b, box, &cap, &body);
		if (b->gen == 1 && box >= 0 && !b->grown && box != (b->d[0x284C] & 0x7F)) return false;
		if (i >= l[0]) return false;
		o->gen = b->gen; o->game = b->game; o->raw[0] = l[1 + i];
		memcpy(BODY(o), l + 2 + cap + i * body, b->gen == 1 ? 33 : 32);
		memcpy(o->raw + OT12, l + 2 + cap + cap * body + i * 11, 11); memcpy(o->raw + NICK12, l + 2 + cap + cap * (body + 11) + i * 11, 11);
		return true;
	}
	if (box < 0 && i >= *partyCount(b)) return false;
	return read345(b, box, i, o) == 1;
}
static void flag(u8* p, int i) { p[i >> 3] |= 1 << (i & 7); }
static bool flagged(const u8* p, int i) { return p[i >> 3] >> (i & 7) & 1; }
static void dex(Bank* b, const BankMon* m) {
	Facts f; facts(m, &f); int s = f.species - 1; u8* d = b->d;
	if (f.egg || s < 0) return;
	if (b->gen == 1) { flag(d + 0x25A3, s); flag(d + 0x25B6, s); }
	else if (b->gen == 2) {
		int c = b->game == BANK_C ? 0x2A27 : 0x2A4C; flag(d + c, s); flag(d + c + 0x20, s);
		if (s == 200) { u8* u = d + c + 0x20 + 0x1F + 1; for (int i = 0; i < 26 && u[i] != f.form + 1; ++i) if (!u[i]) { u[i] = f.form + 1; break; } if (!u[27]) u[27] = f.form + 1; }
	} else if (b->gen == 3) {
		static const int two[3] = { 0x938, 0x988, 0x5F8 }, three[3] = { 0x3A8C, 0x3B24, 0x3A18 };
		if (!flagged(b->small + 0x5C, s)) { if (s == 200) w32(b->small + 0x1C, f.pid); if (s == 326) w32(b->small + 0x20, f.pid); }
		flag(b->small + 0x28, s); flag(b->small + 0x5C, s); flag(b->large + two[b->game - BANK_RS], s); flag(b->large + three[b->game - BANK_RS], s);
	} else if (b->gen == 4) {
		u8* z = b->general + (b->game == BANK_DP ? 0x12DC : b->game == BANK_PT ? 0x1328 : 0x12B8) + 4;
		bool g = f.gender == 1;
		if (!flagged(z + 0x40, s)) { if (s == 326) w32(z + 0x100, f.pid); if (g) { flag(z + 0x80, s); flag(z + 0xC0, s); } }
		else if (flagged(z + 0x80, s) == flagged(z + 0xC0, s)) { if (g) flag(z + 0xC0, s); else z[0xC0 + (s >> 3)] &= ~(1 << (s & 7)); }
		flag(z, s); flag(z + 0x40, s);
		int l = f.lang == 4 ? 4 : f.lang == 5 ? 3 : f.lang >= 1 && f.lang <= 6 ? f.lang - 1 : 1;
		static const u16 few[14] = { 23, 25, 54, 77, 120, 129, 202, 214, 215, 216, 228, 278, 287, 315 };
		int at = s + 1; if (b->game == BANK_DP) { at = 0; for (int i = 0; i < 14; ++i) if (few[i] == s + 1) at = i + 1; }
		if (at) z[0x104 + (b->game == BANK_HGSS ? 0x3C : 0x20) + at] |= 1 << l;
	} else {
		u8* z = d + (b->game == BANK_BW ? 0x21600 : 0x21400) + 8; int r = (f.shiny ? 2 : 0) | (f.gender & 1); bool any = false, shown = false;
		for (int i = 0; i < 4; ++i) { any |= flagged(z + 0x54 * (1 + i), s); shown |= flagged(z + 0x54 * (5 + i), s); }
		int lang = z - d + 0x54 * 9 + (b->game == BANK_BW ? 36 : 44);
		if (s == 326 && !any) w32(d + lang + 432, f.pid);
		flag(z, s); flag(z + 0x54 * (1 + r), s); if (!shown) flag(z + 0x54 * (5 + r), s);
		int l = f.lang - 1; if (l > 5) --l;
		if (s < 493 && l >= 0 && l <= 5) flag(d + lang, s * 7 + l);
	}
}
void bank_dex(Bank* b, uint8_t* o) {
	memset(o, 0, 650);
	static const u16 most[6] = { 0, 151, 251, 386, 493, 649 };
	const u8 *d = b->d, *seen, *got, *z = NULL;
	if (b->gen == 1) { got = d + 0x25A3; seen = d + 0x25B6; }
	else if (b->gen == 2) { got = d + (b->game == BANK_C ? 0x2A27 : 0x2A4C); seen = got + 0x20; }
	else if (b->gen == 3) { got = b->small + 0x28; seen = b->small + 0x5C; }
	else if (b->gen == 4) { got = b->general + (b->game == BANK_DP ? 0x12DC : b->game == BANK_PT ? 0x1328 : 0x12B8) + 4; seen = got + 0x40; }
	else { got = d + (b->game == BANK_BW ? 0x21600 : 0x21400) + 8; seen = got + 0x54; z = seen; }
	for (int s = 0; s < most[b->gen]; ++s) {
		bool c = flagged(got, s), v = flagged(seen, s);
		if (z) for (int i = 1; i < 4; ++i) v |= flagged(z + 0x54 * i, s);
		o[s + 1] = c ? BANK_DEX_CAUGHT : v ? BANK_DEX_SEEN : 0;
	}
}
int bank_species(int n, char* o, size_t max) {
	if (max) *o = 0;
	if (n < 1 || n > 649) return 0;
	int k = snprintf(o, max, "%s\n%s\n%s\n%d\n%s", KIND[n].n5, TYPE[DEX[n].t1], DEX[n].t1 == DEX[n].t2 ? "" : TYPE[DEX[n].t2], DEX[n].from, DEX[n].how);
	for (int i = 1; i < 650; ++i) if (DEX[i].from == n && k > 0 && (size_t) k < max) k += snprintf(o + k, max - k, "\n%d", i);
	return n < 152 ? 1 : n < 252 ? 2 : n < 387 ? 3 : n < 494 ? 4 : 5;
}
int bank_put(Bank* b, int box, int i, const BankMon* in) {
	if (in->gen != b->gen || !species(in) || box < 0 || box >= b->boxes) return -1;
	BankMon m = *in, x;
	if (b->gen <= 2) {
		if (b->gen == 1 && !b->grown) {                               // the game sets these up the first time the player changes box
			int cur = b->d[0x284C] & 0x7F;
			for (int k = 0; k < 12; ++k) { u8* l = b->d + (k < 6 ? 0x4000 + k * LIST1 : 0x6000 + (k - 6) * LIST1); if (k == cur) memcpy(l, b->d + 0x30C0, LIST1); else { l[0] = 0; l[1] = 0xFF; } }
			b->d[0x284C] |= 0x80; b->grown = true;
		}
		int cap, body; u8* l = list12(b, box, &cap, &body);
		if (l[0] >= cap) return -1;
		i = l[0]++; l[1 + i] = m.raw[0]; l[2 + i] = 0xFF;
		memcpy(l + 2 + cap + i * body, BODY(&m), body);
		memcpy(l + 2 + cap + cap * body + i * 11, m.raw + OT12, 11); memcpy(l + 2 + cap + cap * (body + 11) + i * 11, m.raw + NICK12, 11);
	} else {
		if (i < 0) for (i = 0; i < 30 && read345(b, box, i, &x); ++i) {}
		if (i >= 30 || read345(b, box, i, &x)) return -1;
		if (b->gen == 5 && m.flags & 2) { int v = b->d[0x1941F]; if (v >= 20 && v <= 23) m.raw[0x5F] = v; }
		if (b->gen == 3) shut3(m.raw); else shut45(m.raw);
		memcpy(slot(b, box, i), m.raw, b->gen == 3 ? 80 : 136);
	}
	dex(b, in);
	return i;
}
bool bank_take(Bank* b, int box, int i) {
	BankMon m;
	if (!bank_get(b, box, i, &m)) return false;
	u8* count = partyCount(b);
	if (box < 0) {                                                    // never leave the player with nobody who can battle
		int able = 0; for (int k = 0; k < *count; ++k) if (k != i && bank_get(b, -1, k, &m)) { Facts f; facts(&m, &f); able += !f.egg; }
		if (!able) return false;
	}
	if (b->gen <= 2) {
		int cap, body; u8* l = list12(b, box, &cap, &body); int n = l[0] - 1 - i;
		u8* z = l + 2 + cap;
		memmove(l + 1 + i, l + 2 + i, n + 1); l[l[0] + 1] = 0; --l[0]; l[1 + l[0]] = 0xFF;
		memmove(z + i * body, z + (i + 1) * body, n * body); z += cap * body;
		memmove(z + i * 11, z + (i + 1) * 11, n * 11); z += cap * 11; memmove(z + i * 11, z + (i + 1) * 11, n * 11);
	} else if (box < 0) {
		int size = b->gen == 3 ? 100 : b->gen == 4 ? 236 : 220;
		memmove(slot(b, -1, i), slot(b, -1, i + 1), size * (*count - 1 - i)); --*count;
		u8* p = slot(b, -1, *count); memset(p, 0, size);
		if (b->gen > 3) { shut45(p); lcg(p + 136, size - 136, 0); }
	} else {
		u8* p = slot(b, box, i); memset(p, 0, b->gen == 3 ? 80 : 136);
		if (b->gen > 3) shut45(p);                                    // empty places are scrambled nothing, not nothing
	}
	return true;
}
static void sign5(Bank* b, int at, int n, int chk, int mirror) { u16 c = crc(b->d + at, n); w16(b->d + chk, c); w16(b->d + mirror, c); }
size_t bank_save(Bank* b, uint8_t* out) {
	u8* d = b->d;
	if (b->gen == 1) {
		int cur = d[0x284C] & 0x7F;
		if (b->grown) {
			memcpy(d + (cur < 6 ? 0x4000 + cur * LIST1 : 0x6000 + (cur - 6) * LIST1), d + 0x30C0, LIST1);
			for (int h = 0; h < 2; ++h) { u8* z = d + 0x4000 + h * 0x2000; z[6 * LIST1] = ~sum8(z, 6 * LIST1); for (int i = 0; i < 6; ++i) z[6 * LIST1 + 1 + i] = ~sum8(z + i * LIST1, LIST1); }
		}
		d[0x3523] = ~sum8(d + 0x2598, 0xF8B);
	} else if (b->gen == 2) {
		bool c = b->game == BANK_C; int cur = d[c ? 0x2700 : 0x2724] & 15, x;
		if (cur < 14) memcpy(d + (c ? 0x2D10 : 0x2D6C), list12(b, cur, &x, &x), LIST2);
		u16 s = sumWide(d + 0x2009, c ? 0xB7A : 0xD60);
		w16(d + (c ? 0x2D0D : 0x2D69), s); w16(d + (c ? 0x1F0D : 0x7E6D), s);
		if (c) memcpy(d + 0x1209, d + 0x2009, 0xB7A);
		else { memcpy(d + 0x15C7, d + 0x2009, 0x226); memcpy(d + 0x3D69, d + 0x222F, 0x1AA); memcpy(d + 0xC6B, d + 0x23D9, 0x47D); memcpy(d + 0x7E39, d + 0x2856, 0x34); memcpy(d + 0x10E8, d + 0x288A, 0x4DF); }
	} else if (b->gen == 3) {
		for (int i = 0; i < 14; ++i) { u8* s = d + b->at3 * 0xE000 + i * 0x1000; memcpy(s, piece3(b, r16(s + 0xFF4)), 0xF80); w16(s + 0xFF6, sum3(s)); }
	} else if (b->gen == 4) {
		if (b->game == BANK_HGSS) w32(b->storage + 0x12004, 0x3FFFF);
		w16(b->general + b->gsize - 2, crc(b->general, b->gsize - b->party)); w16(b->storage + b->ssize - 2, crc(b->storage, b->ssize - b->party));
	} else {
		bool two = b->game == BANK_B2W2; int m = two ? 0x25F00 : 0x23F00;
		for (int i = 0; i < 24; ++i) sign5(b, 0x400 + i * 0x1000, 0xFF0, 0x13F2 + i * 0x1000, m + 2 + 2 * i);
		sign5(b, 0x18E00, 0x534, 0x19336, m + 0x34);
		if (two) sign5(b, 0x21400, 0x4DC, 0x218DE, m + 0x6C); else sign5(b, 0x21600, 0x4D4, 0x21AD6, m + 0x6E);
		if (b->gifted) sign5(b, 0x1C800, 0xA94, 0x1D296, m + 0x44);
		w16(d + (two ? 0x25FA2 : 0x23F9A), crc(d + m, two ? 0x94 : 0x8C));
	}
	memcpy(out, d, b->n);
	return b->n;
}

// ---- event tickets ----
static const struct { int item; u16 e[3], f[3], r; } TICKETS[4] = {      // switches in Emerald, then FireRed and LeafGreen, then Ruby and Sapphire
	{ 275, { 0x8B3 }, { 0 }, 0x853 }, { 370, { 0x8E0, 0x13B }, { 0x84A, 0x2A8 }, 0 }, { 371, { 0x8D5, 0x13A }, { 0x84B, 0x2A7 }, 0 }, { 376, { 0x8D6, 0x13C }, { 0 }, 0 } };
static u8* keyItem(Bank* b, int item, int* free) {
	int at = b->game == BANK_RS ? 0x498 + 0x118 : b->game == BANK_E ? 0x498 + 0x140 : 0x298 + 0x120, n = b->game == BANK_RS ? 20 : 30;
	*free = -1;
	for (int i = 0; i < n; ++i) { u8* p = b->large + at + 4 * i; if (r16(p) == item) return p; if (!r16(p) && *free < 0) *free = at + 4 * i; }
	return NULL;
}
int bank_ticket(Bank* b, int which, bool give) {
	int g = b->game, free;
	if (which == 4) {                                                 // the game looks for this when the player walks into Goldenrod's Pokémon Center
		if (g != BANK_C) return BANK_TICKET_NO;
		if (give) b->d[0x3E3C] = b->d[0x3E44] = 11;
		return b->d[0x3E3C] == 11 ? BANK_TICKET_HAS : BANK_TICKET_CAN;
	}
	if (b->gen != 3 || which < 0 || which > 3) return BANK_TICKET_NO;
	const u16* fl = g == BANK_E ? TICKETS[which].e : g == BANK_FRLG ? TICKETS[which].f : &TICKETS[which].r;
	if (!fl[0]) return BANK_TICKET_NO;
	if (keyItem(b, TICKETS[which].item, &free)) return BANK_TICKET_HAS;
	if (free < 0) return BANK_TICKET_FULL;
	if (!give) return BANK_TICKET_CAN;
	u8* p = b->large + free; w16(p, TICKETS[which].item);
	w16(p + 2, 1 ^ (g == BANK_E ? r16(b->small + 0xAC) : g == BANK_FRLG ? r16(b->small + 0xF20) : 0));
	u8* flags = b->large + (g == BANK_RS ? 0x1220 : g == BANK_E ? 0x1270 : 0xEE0);
	for (int i = 0; i < (g == BANK_RS ? 1 : 3) && fl[i]; ++i) flag(flags, fl[i]);
	return BANK_TICKET_HAS;
}

// ---- Wonder Cards, put in the game's own Mystery Gift ----
// This follows what the games do when a card arrives (pret's decompilations of Diamond, Platinum and HeartGold):
// the card goes in one of 3 places, its gift in one of 8, and the gift remembers which card it came with.
#define PGT 0x104
#define PCD 0x358
static u8* gifts4(Bank* b) { return b->general + (b->game == BANK_DP ? 0xA6D0 : b->game == BANK_PT ? 0xB4C0 : 0x9D3C); }
static u8* pgt(Bank* b, int i) { return gifts4(b) + (b->game == BANK_DP ? 0x12C : 0x100) + i * PGT; }
static u8* pcd(Bank* b, int i) { return pgt(b, 8) + i * PCD; }
// Diamond and Pearl mark a place in use with a number. The later games go by the gift's type.
static u8* mark(Bank* b, int i) { return gifts4(b) + 0x100 + 4 * i; }
static bool used4(Bank* b, int i) { if (b->game == BANK_DP) return r32(mark(b, i)); int t = r16(i < 8 ? pgt(b, i) : pcd(b, i - 8)); return t > 0 && t < (b->game == BANK_PT ? 14 : 16); }
static int link4(Bank* b, int card) { return b->game == BANK_DP ? card + 1 : card; }
static int waiting(Bank* b, int card) { for (int i = 0; i < 8; ++i) if (used4(b, i) && (r16(pgt(b, i) + 2) & 3) == link4(b, card)) return i; return -1; }
static u8* gifts5(Bank* b) { return b->d + 0x1C800; }
static void swap5(Bank* b) { u8* g = gifts5(b); lcg(g, 0xA90, r32(g + 0xA90)); }
static bool blank5(Bank* b) { const u8* g = gifts5(b); for (int i = 0; i < 0xA94; ++i) if (g[i]) return false; return true; }
static bool used5(const u8* c) { for (int i = 0; i < 0xCC; ++i) if (c[i]) return true; return false; }
static void title4(const u8* p, char* o, size_t max) { u16 w[40]; int k = 0; for (; k < 36; ++k) { u16 v = r16(p + 2 * k); if (v == 0xFFFF || !v) break; w[k] = v == 0xE000 ? ' ' : v < A4N && A4[v] ? A4[v] : '?'; } w[k] = 0; narrow(w, o, (int) max); }
static void title5(const u8* p, char* o, size_t max) { u16 w[40]; int k = 0; for (; k < 37; ++k) { u16 v = r16(p + 2 * k); if (v == 0xFFFF || !v) break; w[k] = v < 32 || v == 0xFFFE ? ' ' : v; } w[k] = 0; narrow(w, o, (int) max); }
int bank_version(Bank* b) { return b->gen == 5 ? b->d[0x1941F] : 0; }
int bank_gifts(Bank* b, char* o, size_t max) {
	size_t n = 0; if (max) *o = 0;
	if (b->gen == 4) for (int i = 0; i < 3; ++i) {
		char t[160] = ""; bool u = used4(b, 8 + i); if (u) title4(pcd(b, i) + PGT, t, sizeof t);
		if (n < max) n += snprintf(o + n, max - n, "%s%d%s", i ? "\n" : "", !u ? 0 : waiting(b, i) < 0 ? 2 : 1, t);
	}
	if (b->gen == 5) {
		bool none = blank5(b); if (!none) swap5(b);
		for (int i = 0; i < 12; ++i) {
			const u8* c = gifts5(b) + 0x100 + i * 0xCC; char t[160] = ""; bool u = !none && used5(c); if (u) title5(c + 0x60, t, sizeof t);
			if (n < max) n += snprintf(o + n, max - n, "%s%d%s", i ? "\n" : "", !u ? 0 : c[0xB4] & 2 ? 2 : 1, t);
		}
		if (!none) swap5(b);
	}
	return b->gen == 4 ? 3 : b->gen == 5 ? 12 : 0;
}
int bank_gift(Bank* b, const uint8_t* d, size_t n, int day) {
	if (b->gen == 4 && (n == PCD || n == PGT)) {
		int type = r16(d), id = n == PCD ? r16(d + 0x150) : 0; u32 games = n == PCD ? r32(d + 0x14C) : 0;
		if (type < 1 || type > 15 || id > 2046) return BANK_GIFT_BAD;
		if (id >= 100 && id <= 152) games |= 0x1180;
		if (games && !(games & (b->game == BANK_DP ? 0xC00 : b->game == BANK_PT ? 0x1000 : 0x180))) return BANK_GIFT_GAME;
		if (type >= (b->game == BANK_HGSS ? 16 : b->game == BANK_PT ? 14 : 12)) return BANK_GIFT_GAME;
		u8 c[PCD] = { 0 }; memcpy(c, d, n);
		if ((type == 1 || type == 2) && !r32(c + 8 + 0x64)) { u8* q = c + 8; shut45(q); lcg(q + 136, 100, r32(q)); }   // kept scrambled in the save
		int card = -1, gift = -1;
		for (int i = 2; i >= 0; --i) if (!used4(b, 8 + i)) card = i; else if (n == PCD && r16(pcd(b, i) + 0x150) == id && !memcmp(pcd(b, i), c, 0x14C)) return BANK_GIFT_HAS;
		for (int i = 7; i >= 0; --i) if (!used4(b, i)) gift = i;
		if ((n == PCD && card < 0) || gift < 0) return BANK_GIFT_FULL;
		if (n == PCD) {
			c[0x348] = c[0x350] = 0; w32(c + 0x354, day);
			memcpy(pcd(b, card), c, PCD); if (b->game == BANK_DP) w32(mark(b, 8 + card), 0xEDB88320);
			flag(gifts4(b), id);
		}
		memcpy(pgt(b, gift), c, PGT); if (b->game == BANK_DP) w32(mark(b, gift), 0xEDB88320);
		int l = n == PCD ? link4(b, card) : b->game == BANK_DP ? 0 : 3;
		w16(pgt(b, gift) + 2, (r16(pgt(b, gift) + 2) & ~3) | l);
		b->general[72] |= 1; flag(gifts4(b), 2047);                 // so Mystery Gift is on the menu, to look at or delete cards
		return BANK_GIFT_OK;
	}
	if (b->gen == 5 && n == 0xCC) {
		if (d[0xB3] < 1 || d[0xB3] > 3) return BANK_GIFT_BAD;
		bool none = blank5(b); if (none) w32(gifts5(b) + 0xA90, 0x5EED0001); else swap5(b);
		int at = -1, r = BANK_GIFT_OK;
		for (int i = 11; i >= 0; --i) { const u8* c = gifts5(b) + 0x100 + i * 0xCC; if (!used5(c)) at = i; else if (!memcmp(c, d, 0xAC) && r16(c + 0xB0) == r16(d + 0xB0)) r = BANK_GIFT_HAS; }
		if (r == BANK_GIFT_OK && at < 0) r = BANK_GIFT_FULL;
		if (r == BANK_GIFT_OK) { u8* c = gifts5(b) + 0x100 + at * 0xCC; memcpy(c, d, 0xCC); c[0xB4] &= ~2; b->gifted = true; }
		swap5(b); if (none && r != BANK_GIFT_OK) memset(gifts5(b), 0, 0xA94);
		return r;
	}
	return n == PCD || n == PGT || n == 0xCC ? BANK_GIFT_GAME : BANK_GIFT_BAD;
}
bool bank_gift_remove(Bank* b, int i) {
	if (b->gen == 4 && i >= 0 && i < 3 && used4(b, 8 + i)) {
		int g = waiting(b, i);
		if (g >= 0) { int id = r16(pcd(b, i) + 0x150); w16(pgt(b, g), 0); w16(pgt(b, g) + 2, r16(pgt(b, g) + 2) & ~3); if (b->game == BANK_DP) w32(mark(b, g), 0); if (id < 2047) gifts4(b)[id >> 3] &= ~(1 << (id & 7)); }
		w16(pcd(b, i), 0); if (b->game == BANK_DP) w32(mark(b, 8 + i), 0);
		return true;
	}
	if (b->gen == 5 && i >= 0 && i < 12 && !blank5(b)) { swap5(b); u8* c = gifts5(b) + 0x100 + i * 0xCC; bool u = used5(c); memset(c, 0, 0xCC); swap5(b); if (u) b->gifted = true; return u; }
	return false;
}

// ---- files: event cards, and single Pokémon ----
static void roll(u8* q, bool ivs, u32* s) { if (ivs) w32(q + 0x38, (r32(q + 0x38) & 0xC0000000) | (dice(s) & 0x3FFFFFFF)); }
int bank_file(const uint8_t* d, size_t n, uint32_t seed, int year, int month, int dayOf, BankMon* o, char* title, size_t max) {
	memset(o, 0, sizeof *o); if (max) *title = 0;
	u8* q = o->raw; u16 t[80]; seed |= 1; for (int i = 0; i < 8; ++i) dice(&seed);
	if (n == 0x358 || n == 0x104) {                                   // a Gen 4 card: .pcd or .wc4, and .pgt
		int type = r16(d);
		if (n == 0x358) { u16 w[40]; int k = 0; for (; k < 35; ++k) { u16 v = r16(d + 0x104 + 2 * k); if (v == 0xFFFF || !v) break; w[k] = v == 0xE000 ? ' ' : v < A4N && A4[v] ? A4[v] : '?'; } w[k] = 0; narrow(w, title, (int) max); }
		if (type == 3 || (type > 3 && type != 7)) return BANK_CARD_ITEM;
		if (type < 1) return BANK_CARD_BAD;
		o->gen = 4; memcpy(q, d + 8, 136);
		if (type == 7) {                                              // the Manaphy egg from Pokémon Ranger
			memset(q, 0, 136); w16(q + 8, 490); q[0x14] = 10; q[0x15] = 93; q[0x17] = 2; w16(q + 0x28, 294); w16(q + 0x2A, 145); w16(q + 0x2C, 346); q[0x30] = 20; q[0x31] = 30; q[0x32] = 15;
			w32(q + 0x38, 0xC0000000); q[0x40] = 5; q[0x5F] = 10; q[0x83] = 4; w32(q + 0x10, 1); w16(q + 0x7E, 3001); u16 e[4] = { 'E', 'g', 'g', 0 }, x[1] = { 0 }; nameDS(q, 4, e, x);
			q[0x78] = year - 2000; q[0x79] = month; q[0x7A] = dayOf; do w32(q, dice(&seed)); while (shiny3(r32(q), 0, 0));
			roll(q, true, &seed); w16(q + 6, sum16(q, 8, 136));
			return BANK_CARD_OK;
		}
		if (d[8 + 0x64] | d[8 + 0x65] | d[8 + 0x66] | d[8 + 0x67]) open45(q);   // most files keep it scrambled
		if (!species(o)) { memcpy(q, d + 8, 136); if (!species(o)) return BANK_CARD_BAD; }
		w16(q + 4, 0);
		if (r32(q) == 1) { int s = r16(q + 8), r = KIND[s].gender, g = q[0x40] >> 1 & 3; u32 p; do p = dice(&seed); while (shiny3(p, r16(q + 12), r16(q + 14)) || (r && r < 254 && ((int) (p & 255) < r) != (g == 1)) || (KIND[s].a4[1] && KIND[s].a4[(p & 1)] != q[0x15])); w32(q, p); }
		roll(q, !(r32(q + 0x38) & 0x3FFFFFFF), &seed);
		q[0x14] = KIND[r16(q + 8)].friendly;
		if (!(r32(q + 0x38) >> 30 & 1)) { int l = r16(q + 0x44) ? r16(q + 0x44) : r16(q + 0x7E); w16(q + 0x80, l + 3000); w16(q + 0x46, l + 3000); w16(q + 0x7E, 0); w16(q + 0x44, 0); }
		q[0x7B] = year - 2000; q[0x7C] = month; q[0x7D] = dayOf;
		w16(q + 6, sum16(q, 8, 136));
		return BANK_CARD_OK;
	}
	if (n == 0xCC) {                                                  // a Gen 5 card: .pgf or .wc5
		int k = 0; for (; k < 36; ++k) { u16 v = r16(d + 0x60 + 2 * k); if (v == 0xFFFF || !v) break; t[k] = v < 32 || v == 0xFFFE ? ' ' : v; } t[k] = 0; narrow(t, title, (int) max);
		if (d[0xB3] == 2 || d[0xB3] == 3) return BANK_CARD_ITEM;
		int s = r16(d + 0x1A);
		if (d[0xB3] != 1 || s < 1 || s > 649) return BANK_CARD_BAD;
		if (d[0x5C] == 1) return BANK_CARD_EGG;
		o->gen = 5;
		int lang = d[0x1D] ? d[0x1D] : 2, lv = d[0x5B] ? d[0x5B] : 50, nature = d[0x34] < 25 ? d[0x34] : dice(&seed) % 25, ab = d[0x36] < 3 ? d[0x36] : dice(&seed) & 1, r = KIND[s].gender;
		int g = r == 255 ? 2 : r == 254 ? 1 : !r ? 0 : d[0x35] < 2 ? d[0x35] : (int) (dice(&seed) & 255) < r;
		if (ab && !KIND[s].a5[ab]) ab = 0;
		w16(q + 8, s); w16(q + 10, r16(d + 0x10)); w32(q + 12, r32(d)); w32(q + 16, EXP[KIND[s].growth][lv > 100 ? 100 : lv]); q[0x14] = KIND[s].friendly; q[0x15] = KIND[s].a5[ab]; q[0x17] = lang;
		memcpy(q + 0x1E, d + 0x3D, 6);
		static const u8 at[15] = { 0x3F, 0x3F, 0x3F, 0x3F, 0x27, 0x27, 0x26, 0x26, 0x26, 0x27, 0x27, 0x3F, 0x3F, 0x3F, 0x26 }, bi[15] = { 4, 5, 6, 7, 2, 3, 3, 6, 7, 0, 1, 1, 2, 3, 5 };
		for (int i = 0; i < 15; ++i) if (r16(d + 0x0C) >> i & 1) q[at[i]] |= 1 << bi[i];
		for (int i = 0; i < 4; ++i) { int m = r16(d + 0x12 + 2 * i); if (m > 559) m = 0; w16(q + 0x28 + 2 * i, m); q[0x30 + i] = ppOf(5, m, 0); }
		if (!r16(q + 0x28)) {                                         // two cards leave the moves to the game
			static const u16 own[3][4] = { { 453, 43, 24, 61 }, { 496, 98, 93, 0 }, { 33, 0, 0, 0 } }; const u16* k = own[s == 647 ? 0 : s == 648 ? 1 : 2];
			for (int i = 0; i < 4; ++i) { w16(q + 0x28 + 2 * i, k[i]); q[0x30 + i] = ppOf(5, k[i], 0); }
		}
		u32 iv = 0; for (int i = 0; i < 6; ++i) iv |= (d[0x43 + i] < 32 ? d[0x43 + i] : dice(&seed) & 31u) << (5 * i);
		u16 nick[16]; text(5, 0, d + 0x1E, 11, nick); if (nick[0]) iv |= 1u << 31; else wide(kindName(s, 5), nick);
		w32(q + 0x38, iv); q[0x40] = 1 | g << 1 | d[0x1C] << 3; q[0x41] = nature; q[0x42] = ab == 2;
		u16 ot[16]; text(5, 0, d + 0x4A, 8, ot); nameDS(q, 5, nick, ot);
		q[0x5F] = d[4] ? d[4] : 21; if (!d[4]) o->flags |= 2;   // it'll say it's from whichever game it goes into
		 w16(q + 0x7E, r16(d + 0x38)); w16(q + 0x80, r16(d + 0x3A)); q[0x83] = d[0x0E] ? d[0x0E] : 4; q[0x84] = lv | (d[0x5A] & 1) << 7;
		int y = r16(d + 0xAE); if (d[0xAC] && y >= 2000) { q[0x7B] = y - 2000; q[0x7C] = d[0xAD]; q[0x7D] = d[0xAC]; } else { q[0x7B] = year - 2000; q[0x7C] = month; q[0x7D] = dayOf; }
		u32 p = r32(d + 8); u16 x = r16(q + 12) ^ r16(q + 14);
		if (!p) do {
			p = dice(&seed); if (ab == 1) p |= 0x10000; else p &= ~0x10000u;
			if (d[0x37] == 2) { p &= 0xFF; p |= (p ^ x) << 16; if ((p >> 16 & 1) != (u32) (ab == 1)) p ^= 0x10000; }
		} while ((r && r < 254 && ((int) (p & 255) < r) != (g == 1)) || (d[0x37] != 1 && shiny3(p, r16(q + 12), r16(q + 14)) != (d[0x37] == 2)));
		w32(q, p); w16(q + 6, sum16(q, 8, 136));
		return BANK_CARD_OK;
	}
	// One Pokémon on its own, as other tools save them
	if (n == 80 || n == 100) {
		o->gen = 3; memcpy(q, d, 80);
		if (sum16(q, 32, 80) != r16(q + 28)) { open3(q); if (sum16(q, 32, 80) != r16(q + 28)) return BANK_CARD_BAD; }
	} else if (n == 136 || n == 236 || n == 220) {
		memcpy(q, d, 136);
		if (sum16(q, 8, 136) != r16(q + 6)) return BANK_CARD_BAD;
		if (!blank(q + 0x64, 4)) open45(q);
		o->gen = n == 220 || r16(q + 8) > 493 || r16(q + 0x80) >= 30000 || q[0x5F] >= 20 ? 5 : 4;
	} else if (n == 69 || n == 73) { o->gen = n == 69 ? 1 : 2; int body = n == 69 ? 44 : 48; if (d[0] != 1) return BANK_CARD_BAD; q[0] = d[1]; memcpy(BODY(o), d + 3, n == 69 ? 33 : 32); memcpy(q + OT12, d + 3 + body, 22); }
	else return BANK_CARD_BAD;
	return species(o) ? BANK_CARD_OK : BANK_CARD_BAD;
}

// ---- the same, as plain text for the apps ----
void bank_text(const BankMon* m, char* o, size_t max) {
	BankShow s; bank_show(m, &s);
	snprintf(o, max, "%s\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n%d\n%d\n%d\n%d\n%d\n%d\n%d", s.name, s.nick, s.trainer, s.item, s.nature, s.ability, s.moves[0], s.moves[1], s.moves[2], s.moves[3], s.evolves, s.needs, s.gen, s.species, s.level, s.gender, s.tid, s.shiny, s.egg);
}
const char* bank_why(int r) {
	switch (r) {
		case BANK_OK: return "";
		case BANK_TOO_FAR: return "Too far in one go. Pokémon move one generation at a time.";
		case BANK_EGG: return "Eggs can't change generation. Hatch it first.";
		case BANK_NO_SPECIES: return "This Pokémon doesn't exist in that game.";
		case BANK_NO_MOVES: return "None of its moves exist in that game. Teach it an older move first.";
		case BANK_NO_LETTER: return "That game's Unown only go from A to Z.";
		case BANK_NO_SHINY: return "That game can't have a shiny one of this gender.";
		default: return "This one can't be read.";
	}
}
const char* bank_game(int g) {
	static const char* const n[BANK_GAMES] = { "", "Red or Blue", "Yellow", "Gold or Silver", "Crystal", "Ruby or Sapphire", "Emerald", "FireRed or LeafGreen", "Diamond or Pearl", "Platinum", "HeartGold or SoulSilver", "Black or White", "Black 2 or White 2" };
	return g > 0 && g < BANK_GAMES ? n[g] : "";
}
