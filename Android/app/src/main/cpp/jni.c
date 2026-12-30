#include <aaudio/AAudio.h>
#include <android/bitmap.h>
#include <jni.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include "CheatJS.h"
#include "EmuCore.h"

#define F(r, n) JNIEXPORT r JNICALL Java_com_elvinea_emulator_Native_##n
#define E(h) ((EmuCore*) (intptr_t) (h))

static jbyteArray bytes(JNIEnv* v, const void* p, size_t n) {
	if (!p) return NULL;
	jbyteArray a = (*v)->NewByteArray(v, (jsize) n);
	if (a) (*v)->SetByteArrayRegion(v, a, 0, (jsize) n, p);
	return a;
}
// A NUL-terminated copy, so UTF-8 of any kind survives (JNI strings mangle some of it).
static char* copy(JNIEnv* v, jbyteArray a, size_t* n) {
	*n = (*v)->GetArrayLength(v, a);
	char* p = malloc(*n + 1);
	(*v)->GetByteArrayRegion(v, a, 0, (jsize) *n, (jbyte*) p);
	p[*n] = 0;
	return p;
}

F(jlong, open)(JNIEnv* v, jclass c, jbyteArray rom, jbyteArray save) {
	size_t n, m;
	char* r = copy(v, rom, &n);
	char* s = copy(v, save, &m);
	EmuCore* e = emu_open(r, n, s, 48000);
	free(r); free(s);
	return (intptr_t) e;
}
F(jlong, openFile)(JNIEnv* v, jclass c, jbyteArray path, jbyteArray save) {
	size_t n, m;
	char *p = copy(v, path, &n), *s = copy(v, save, &m);
	EmuCore* e = emu_open_file(p, s, 48000);
	free(p); free(s);
	return (intptr_t) e;
}
// The first 512 bytes of a DS game, or NULL when it's something else.
F(jbyteArray, dsHeader)(JNIEnv* v, jclass c, jbyteArray path) {
	size_t n;
	uint8_t head[512];
	char* p = copy(v, path, &n);
	int k = emu_identify(p, head);
	free(p);
	return k == 3 ? bytes(v, head, 512) : NULL;
}
/// 0 not a game, 1 Game Boy, 2 GBA, 3 DS. Looks inside zips.
F(jint, identify)(JNIEnv* v, jclass c, jbyteArray path) {
	size_t n;
	uint8_t head[512];
	char* p = copy(v, path, &n);
	int k = emu_identify(p, head);
	free(p);
	return k;
}
F(jint, kind)(JNIEnv* v, jclass c, jbyteArray path) {
	size_t n;
	uint8_t head[512];
	char* p = copy(v, path, &n);
	int k = emu_identify(p, head);
	free(p);
	return k == 1 && head[0x143] & 0x80 ? 4 : k;
}
F(jboolean, isDs)(JNIEnv* v, jclass c, jlong h) { return emu_is_ds(E(h)); }
F(void, touch)(JNIEnv* v, jclass c, jlong h, jboolean down, jint x, jint y) { emu_touch(E(h), down, x, y); }
F(void, blow)(JNIEnv* v, jclass c, jlong h, jint n) { emu_blow(E(h), n); }
F(void, shutLid)(JNIEnv* v, jclass c, jlong h, jint n) { emu_shut_lid(E(h), n); }
F(void, flush)(JNIEnv* v, jclass c, jlong h) { emu_flush(E(h)); }
F(jbyteArray, inflate)(JNIEnv* v, jclass c, jbyteArray d, jint size) {
	size_t n;
	char* p = copy(v, d, &n);
	void* o = emu_inflate(p, n, size);
	jbyteArray a = bytes(v, o, size);
	free(p); emu_free(o);
	return a;
}
F(void, close)(JNIEnv* v, jclass c, jlong h) { emu_close(E(h)); }
F(void, reset)(JNIEnv* v, jclass c, jlong h) { emu_reset(E(h)); }
F(jdouble, fps)(JNIEnv* v, jclass c, jlong h) { return emu_fps(E(h)); }
F(void, keys)(JNIEnv* v, jclass c, jlong h, jint k) { emu_set_keys(E(h), k); }
F(void, frame)(JNIEnv* v, jclass c, jlong h, jboolean sound) { emu_run_frame(E(h), sound); }
F(jint, size)(JNIEnv* v, jclass c, jlong h) { unsigned w, t; emu_pixels(E(h), &w, &t); return w << 16 | t; }
F(void, draw)(JNIEnv* v, jclass c, jlong h, jobject bmp) {
	AndroidBitmapInfo i;
	void* out;
	unsigned w, t;
	const uint32_t* px = emu_pixels(E(h), &w, &t);
	if (AndroidBitmap_getInfo(v, bmp, &i) || i.format != ANDROID_BITMAP_FORMAT_RGBA_8888 || i.width != w || i.height != t || AndroidBitmap_lockPixels(v, bmp, &out)) return;
	for (unsigned y = 0; y < t; ++y) {
		uint32_t* d = (uint32_t*) ((char*) out + y * i.stride);
		for (unsigned x = 0; x < w; ++x) d[x] = px[y * EMU_STRIDE + x] | 0xFF000000u;
	}
	AndroidBitmap_unlockPixels(v, bmp);
}
F(jbyteArray, saveState)(JNIEnv* v, jclass c, jlong h) {
	size_t n;
	void* p = emu_save_state(E(h), &n);
	jbyteArray a = bytes(v, p, n);
	emu_free(p);
	return a;
}
F(jboolean, loadState)(JNIEnv* v, jclass c, jlong h, jbyteArray d) {
	size_t n;
	char* p = copy(v, d, &n);
	bool ok = n && emu_load_state(E(h), p, n);
	free(p);
	return ok;
}
F(jint, cheats)(JNIEnv* v, jclass c, jlong h, jbyteArray t) {
	size_t n;
	char* p = copy(v, t, &n);
	int r = emu_set_cheats(E(h), p);
	free(p);
	return r;
}
F(jbyteArray, unzip)(JNIEnv* v, jclass c, jbyteArray z) {
	size_t n, out;
	char name[512], *p = copy(v, z, &n);
	void* r = emu_unzip_rom(p, n, &out, name, sizeof name);
	jbyteArray a = bytes(v, r, out);
	free(p); emu_free(r);
	return a;
}

// ---- sound ----
static AAudioStream* stream;
static _Atomic bool lost;
static aaudio_data_callback_result_t feedLink(AAudioStream* s, void* e, void* data, int32_t frames) {
	float l[256], r[256], *o = data;
	while (frames > 0) {
		int n = frames < 256 ? frames : 256;
		emu_link_read_audio(e, l, r, n);
		for (int i = 0; i < n; ++i) { *o++ = l[i]; *o++ = r[i]; }
		frames -= n;
	}
	return AAUDIO_CALLBACK_RESULT_CONTINUE;
}
static aaudio_data_callback_result_t feed(AAudioStream* s, void* e, void* data, int32_t frames) {
	float l[256], r[256], *o = data;
	while (frames > 0) {
		int n = frames < 256 ? frames : 256;
		emu_read_audio(e, l, r, n);
		for (int i = 0; i < n; ++i) { *o++ = l[i]; *o++ = r[i]; }
		frames -= n;
	}
	return AAUDIO_CALLBACK_RESULT_CONTINUE;
}
static void broken(AAudioStream* s, void* e, aaudio_result_t r) { lost = true; }  // headphones unplugged etc.
F(void, soundStop)(JNIEnv* v, jclass c) {
	if (!stream) return;
	AAudioStream_requestStop(stream);
	AAudioStream_close(stream);  // no callback runs after this returns
	stream = NULL;
}
// `pair` is true when h is two linked games
F(jboolean, soundStart)(JNIEnv* v, jclass c, jlong h, jboolean pair) {
	Java_com_elvinea_emulator_Native_soundStop(v, c);
	lost = false;
	AAudioStreamBuilder* b;
	if (AAudio_createStreamBuilder(&b) != AAUDIO_OK) return false;
	AAudioStreamBuilder_setFormat(b, AAUDIO_FORMAT_PCM_FLOAT);
	AAudioStreamBuilder_setChannelCount(b, 2);
	AAudioStreamBuilder_setSampleRate(b, 48000);
	AAudioStreamBuilder_setPerformanceMode(b, AAUDIO_PERFORMANCE_MODE_LOW_LATENCY);
	AAudioStreamBuilder_setDataCallback(b, pair ? feedLink : feed, E(h));
	AAudioStreamBuilder_setErrorCallback(b, broken, NULL);
	aaudio_result_t r = AAudioStreamBuilder_openStream(b, &stream);
	AAudioStreamBuilder_delete(b);
	if (r != AAUDIO_OK) { stream = NULL; return false; }
	AAudioStream_setBufferSizeInFrames(stream, AAudioStream_getFramesPerBurst(stream) * 2);
	if (AAudioStream_requestStart(stream) != AAUDIO_OK) { Java_com_elvinea_emulator_Native_soundStop(v, c); return false; }
	return true;
}
F(jboolean, soundLost)(JNIEnv* v, jclass c) { return lost; }

// ---- link cable ----
#define L(h) ((EmuLink*) (intptr_t) (h))
#define N(h) ((EmuNet*) (intptr_t) (h))
F(jlong, linkNew)(JNIEnv* v, jclass c) { return (intptr_t) emu_link_new(48000); }
F(jboolean, linkLoad)(JNIEnv* v, jclass c, jlong l, jint side, jbyteArray rom, jbyteArray save, jbyteArray state, jlong clock) {
	size_t r, s, t;
	char *a = copy(v, rom, &r), *b = copy(v, save, &s), *d = copy(v, state, &t);
	bool ok = emu_link_load(L(l), side, a, r, b, s, d, t, clock);
	free(a); free(b); free(d);
	return ok;
}
F(jboolean, linkStart)(JNIEnv* v, jclass c, jlong l) { return emu_link_start(L(l)); }
F(void, linkFrame)(JNIEnv* v, jclass c, jlong l, jint a, jint b, jboolean sound) { emu_link_frame(L(l), a, b, sound); }
F(jint, linkSize)(JNIEnv* v, jclass c, jlong l, jint side) { unsigned w, t; emu_link_pixels(L(l), side, &w, &t); return w << 16 | t; }
// Draws one side's picture, `down` rows from the top of the bitmap
F(void, linkDraw)(JNIEnv* v, jclass c, jlong l, jint side, jobject bmp, jint down) {
	AndroidBitmapInfo i;
	void* out;
	unsigned w, t;
	const uint32_t* px = emu_link_pixels(L(l), side, &w, &t);
	if (down < 0 || AndroidBitmap_getInfo(v, bmp, &i) || i.format != ANDROID_BITMAP_FORMAT_RGBA_8888 || i.width != w || i.height < t + down || AndroidBitmap_lockPixels(v, bmp, &out)) return;
	for (unsigned y = 0; y < t; ++y) {
		uint32_t* d = (uint32_t*) ((char*) out + (y + down) * i.stride);
		for (unsigned x = 0; x < w; ++x) d[x] = px[y * EMU_STRIDE + x] | 0xFF000000u;
	}
	AndroidBitmap_unlockPixels(v, bmp);
}
F(void, linkListen)(JNIEnv* v, jclass c, jlong l, jint side) { emu_link_listen(L(l), side); }
F(jdouble, linkFps)(JNIEnv* v, jclass c, jlong l) { return emu_link_fps(L(l)); }
F(jint, linkSaves)(JNIEnv* v, jclass c, jlong l) { return emu_link_saves(L(l)); }
F(jboolean, linkSaving)(JNIEnv* v, jclass c, jlong l) { return emu_link_saving(L(l)); }
static jbyteArray give(JNIEnv* v, void* p, size_t n) { jbyteArray a = p && n ? bytes(v, p, n) : NULL; emu_free(p); return a; }
F(jbyteArray, linkSave)(JNIEnv* v, jclass c, jlong l, jint side) { size_t n; void* p = emu_link_save(L(l), side, &n); return give(v, p, n); }
F(jbyteArray, linkState)(JNIEnv* v, jclass c, jlong l, jint side) { size_t n; void* p = emu_link_state(L(l), side, &n); return give(v, p, n); }
F(void, linkClose)(JNIEnv* v, jclass c, jlong l) { emu_link_close(L(l)); }

F(jlong, netNew)(JNIEnv* v, jclass c, jboolean host, jbyteArray name, jint sys, jbyteArray sha, jbyteArray title) {
	size_t n;
	char *a = copy(v, name, &n), *b = copy(v, sha, &n), *d = copy(v, title, &n);
	EmuNet* e = emu_net_new(host, a, sys, b, d);
	free(a); free(b); free(d);
	return (intptr_t) e;
}
F(void, netFeed)(JNIEnv* v, jclass c, jlong n, jbyteArray d, jint size) {
	jbyte* p = malloc(size + 1);
	(*v)->GetByteArrayRegion(v, d, 0, size, p);
	emu_net_feed(N(n), p, size);
	free(p);
}
F(jint, netTake)(JNIEnv* v, jclass c, jlong n, jbyteArray out, jint ms) {
	uint8_t b[4096];
	jsize max = (*v)->GetArrayLength(v, out);
	int k = emu_net_take(N(n), b, max < 4096 ? max : 4096, ms);
	if (k > 0) (*v)->SetByteArrayRegion(v, out, 0, k, (jbyte*) b);
	return k;
}
F(void, netDrop)(JNIEnv* v, jclass c, jlong n) { emu_net_drop(N(n)); }
F(jint, netStatus)(JNIEnv* v, jclass c, jlong n) { return emu_net_status(N(n)); }
F(jint, netReason)(JNIEnv* v, jclass c, jlong n) { return emu_net_reason(N(n)); }
F(jint, netPing)(JNIEnv* v, jclass c, jlong n) { return emu_net_ping(N(n)); }
F(jbyteArray, netPeer)(JNIEnv* v, jclass c, jlong n, jint what) { char s[130]; emu_net_peer(N(n), what, s, sizeof s); return bytes(v, s, strlen(s)); }
F(void, netStart)(JNIEnv* v, jclass c, jlong n, jbyteArray rom, jbyteArray save, jbyteArray state, jbyteArray theirs) {
	size_t r, s, t, o;
	char *a = copy(v, rom, &r), *b = copy(v, save, &s), *d = copy(v, state, &t), *e = copy(v, theirs, &o);
	emu_net_start(N(n), a, r, b, s, d, t, e, o, 48000);
	free(a); free(b); free(d); free(e);
}
F(void, netStartDs)(JNIEnv* v, jclass c, jlong n, jlong h) { emu_net_start_ds(N(n), E(h)); }
F(void, netLeave)(JNIEnv* v, jclass c, jlong n, jint why) { emu_net_leave(N(n), why); }
F(jint, netFrame)(JNIEnv* v, jclass c, jlong n, jint keys, jboolean sound) { return emu_net_frame(N(n), keys, sound); }
F(void, netIdle)(JNIEnv* v, jclass c, jlong n, jboolean paused) { emu_net_idle(N(n), paused); }
F(jlong, netLink)(JNIEnv* v, jclass c, jlong n) { return (intptr_t) emu_net_link(N(n)); }
F(jint, netSide)(JNIEnv* v, jclass c, jlong n) { return emu_net_side(N(n)); }
F(jbyteArray, netSave)(JNIEnv* v, jclass c, jlong n) { size_t k; void* p = emu_net_save(N(n), &k); return give(v, p, k); }
F(void, netFinish)(JNIEnv* v, jclass c, jlong n) { emu_net_finish(N(n)); }
F(void, netClose)(JNIEnv* v, jclass c, jlong n) { emu_net_close(N(n)); }
#define W(h) ((EmuWire*) (intptr_t) (h))
F(jlong, wireOpen)(JNIEnv* v, jclass c, jbyteArray invite, jbyteArray gateway, jint sys, jbyteArray name) {
	size_t n;
	char *i = invite ? copy(v, invite, &n) : NULL, *g = copy(v, gateway, &n), *m = copy(v, name, &n);
	EmuWire* w = emu_wire_open(i, g, sys, m);
	free(i); free(g); free(m);
	return (intptr_t) w;
}
F(jint, wireStatus)(JNIEnv* v, jclass c, jlong w) { return emu_wire_status(W(w)); }
F(jint, wireDoors)(JNIEnv* v, jclass c, jlong w) { return emu_wire_doors(W(w)); }
F(jbyteArray, wireCode)(JNIEnv* v, jclass c, jlong w) { char s[700]; int n = emu_wire_code(W(w), s, sizeof s); return n > 0 ? bytes(v, s, n) : NULL; }
F(jint, wireReply)(JNIEnv* v, jclass c, jlong w, jbyteArray t) { size_t n; char* s = copy(v, t, &n); int r = emu_wire_reply(W(w), s); free(s); return r; }
F(void, wireWake)(JNIEnv* v, jclass c, jlong w) { emu_wire_wake(W(w)); }
F(void, wireRun)(JNIEnv* v, jclass c, jlong w, jlong n) { emu_wire_run(W(w), N(n)); }
F(void, wireClose)(JNIEnv* v, jclass c, jlong w) { emu_wire_close(W(w)); }
// What kind of code it is, the console, then the name
F(jbyteArray, wireRead)(JNIEnv* v, jclass c, jbyteArray t) {
	size_t n; char* s = copy(v, t, &n); int sys = 0; char o[42];
	o[0] = emu_wire_read(s, &sys, o + 2, 40); o[1] = sys;
	free(s);
	return o[0] ? bytes(v, o, 2 + strlen(o + 2)) : NULL;
}
F(jbyteArray, cheatPack)(JNIEnv* v, jclass c, jbyteArray d, jbyteArray head) {
	uint8_t h[512]; if ((*v)->GetArrayLength(v, head) < 512) return NULL; (*v)->GetByteArrayRegion(v, head, 0, 512, (jbyte*) h);
	size_t n; char* p = copy(v, d, &n); int r; char* t = cheat_pack((uint8_t*) p, n, h, &r); free(p);
	size_t k = t ? strlen(t) : 0; char* o = malloc(k + 1); o[0] = r; if (t) memcpy(o + 1, t, k);
	jbyteArray a = bytes(v, o, k + 1); free(o); free(t); return a;
}
#define B(h) ((Bank*) (intptr_t) (h))
static bool mon(JNIEnv* v, jbyteArray a, BankMon* m) { memset(m, 0, sizeof *m); if ((*v)->GetArrayLength(v, a) != (jsize) sizeof *m) return false; (*v)->GetByteArrayRegion(v, a, 0, sizeof *m, (jbyte*) m); return true; }
F(jlong, bankOpen)(JNIEnv* v, jclass c, jbyteArray d) { size_t n; char* p = copy(v, d, &n); Bank* b = bank_open((uint8_t*) p, n); free(p); return (intptr_t) b; }
F(void, bankClose)(JNIEnv* v, jclass c, jlong b) { bank_close(B(b)); }
F(jbyteArray, bankAbout)(JNIEnv* v, jclass c, jlong b) { BankAbout a; char o[200]; bank_about(B(b), &a); int n = snprintf(o, sizeof o, "%d\n%d\n%d\n%d\n%d\n%s", a.game, a.boxes, a.slots, a.party, a.current, a.trainer); return bytes(v, o, n); }
F(jbyteArray, bankGet)(JNIEnv* v, jclass c, jlong b, jint box, jint i) { BankMon m; return bank_get(B(b), box, i, &m) ? bytes(v, &m, sizeof m) : NULL; }
F(jint, bankPut)(JNIEnv* v, jclass c, jlong b, jint box, jint i, jbyteArray a) { BankMon m; return mon(v, a, &m) ? bank_put(B(b), box, i, &m) : -1; }
F(jboolean, bankTake)(JNIEnv* v, jclass c, jlong b, jint box, jint i) { return bank_take(B(b), box, i); }
F(jint, bankTicket)(JNIEnv* v, jclass c, jlong b, jint i, jboolean give) { return bank_ticket(B(b), i, give); }
F(jbyteArray, bankSave)(JNIEnv* v, jclass c, jlong b, jint size) { uint8_t* p = malloc(size); bank_save(B(b), p); jbyteArray a = bytes(v, p, size); free(p); return a; }
F(jint, bankVersion)(JNIEnv* v, jclass c, jlong b) { return bank_version(B(b)); }
F(jbyteArray, bankGifts)(JNIEnv* v, jclass c, jlong b) { char o[4000]; int n = bank_gifts(B(b), o, sizeof o); return bytes(v, o, n ? strlen(o) : 0); }
F(jint, bankGift)(JNIEnv* v, jclass c, jlong b, jbyteArray d, jint day) { size_t n; char* p = copy(v, d, &n); int r = bank_gift(B(b), (uint8_t*) p, n, day); free(p); return r; }
F(jboolean, bankGiftRemove)(JNIEnv* v, jclass c, jlong b, jint i) { return bank_gift_remove(B(b), i); }
F(jbyteArray, bankDex)(JNIEnv* v, jclass c, jlong b) { uint8_t d[650]; bank_dex(B(b), d); return bytes(v, d, sizeof d); }
F(jbyteArray, bankSpecies)(JNIEnv* v, jclass c, jint n) { char o[300]; o[0] = bank_species(n, o + 1, sizeof o - 1); return bytes(v, o, 1 + strlen(o + 1)); }
F(jbyteArray, bankText)(JNIEnv* v, jclass c, jbyteArray a) { BankMon m; char o[700]; mon(v, a, &m); bank_text(&m, o, sizeof o); return bytes(v, o, strlen(o)); }
F(jbyteArray, bankEvolve)(JNIEnv* v, jclass c, jbyteArray a) { BankMon m; return mon(v, a, &m) && bank_evolve(&m) ? bytes(v, &m, sizeof m) : NULL; }
// How it went, the Pokémon, then what to say
static jbyteArray result(JNIEnv* v, int r, const BankMon* m, const char* t) { char o[1 + sizeof(BankMon) + 700]; size_t n = strlen(t); o[0] = r; memcpy(o + 1, m, sizeof *m); memcpy(o + 1 + sizeof *m, t, n); return bytes(v, o, 1 + sizeof *m + n); }
F(jbyteArray, bankConvert)(JNIEnv* v, jclass c, jbyteArray a, jint game, jint y, jint mo, jint d) { BankMon m, o; char t[600]; memset(&o, 0, sizeof o); mon(v, a, &m); int r = bank_convert(&m, game, y, mo, d, &o, t, sizeof t); return result(v, r, &o, r ? bank_why(r) : t); }
F(jbyteArray, bankFile)(JNIEnv* v, jclass c, jbyteArray a, jint seed, jint y, jint mo, jint d) { size_t n; char* p = copy(v, a, &n); BankMon o; char t[200]; int r = bank_file((uint8_t*) p, n, seed, y, mo, d, &o, t, sizeof t); free(p); return result(v, r, &o, t); }
F(void, dsIdentity)(JNIEnv* v, jclass c, jint id) { emu_ds_identity(id); }
F(void, dsUnlink)(JNIEnv* v, jclass c, jlong h) { emu_ds_link(E(h), NULL, NULL); }

// ---- cheat library ----
F(jboolean, jsStart)(JNIEnv* v, jclass c, jbyteArray lib, jbyteArray app, jbyteArray data) {
	size_t a, b, d;
	char *l = copy(v, lib, &a), *p = copy(v, app, &b), *j = copy(v, data, &d);
	bool ok = cjs_start() && cjs_eval(l, a) && cjs_eval(p, b) && cjs_load(j, d);
	free(l); free(p); free(j);
	return ok;
}
F(jbyteArray, jsCall)(JNIEnv* v, jclass c, jbyteArray fn, jbyteArray args) {
	size_t a, b, n;
	char *f = copy(v, fn, &a), *g = copy(v, args, &b), *r = cjs_call(f, g, b, &n);
	jbyteArray o = bytes(v, r, n);
	free(f); free(g); free(r);
	return o;
}
