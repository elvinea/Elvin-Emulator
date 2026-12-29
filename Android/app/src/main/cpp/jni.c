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
F(jboolean, soundStart)(JNIEnv* v, jclass c, jlong h) {
	Java_com_elvinea_emulator_Native_soundStop(v, c);
	lost = false;
	AAudioStreamBuilder* b;
	if (AAudio_createStreamBuilder(&b) != AAUDIO_OK) return false;
	AAudioStreamBuilder_setFormat(b, AAUDIO_FORMAT_PCM_FLOAT);
	AAudioStreamBuilder_setChannelCount(b, 2);
	AAudioStreamBuilder_setSampleRate(b, 48000);
	AAudioStreamBuilder_setPerformanceMode(b, AAUDIO_PERFORMANCE_MODE_LOW_LATENCY);
	AAudioStreamBuilder_setDataCallback(b, feed, E(h));
	AAudioStreamBuilder_setErrorCallback(b, broken, NULL);
	aaudio_result_t r = AAudioStreamBuilder_openStream(b, &stream);
	AAudioStreamBuilder_delete(b);
	if (r != AAUDIO_OK) { stream = NULL; return false; }
	AAudioStream_setBufferSizeInFrames(stream, AAudioStream_getFramesPerBurst(stream) * 2);
	if (AAudioStream_requestStart(stream) != AAUDIO_OK) { Java_com_elvinea_emulator_Native_soundStop(v, c); return false; }
	return true;
}
F(jboolean, soundLost)(JNIEnv* v, jclass c) { return lost; }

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
