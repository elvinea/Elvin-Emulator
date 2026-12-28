#include "CheatJS.h"
#include <stdlib.h>
#include <string.h>
#include "../quickjs/quickjs.h"

static JSRuntime* rt;
static JSContext* cx;

bool cjs_start(void) {
	if (cx) return true;
	rt = JS_NewRuntime();
	if (!rt) return false;
	JS_SetMaxStackSize(rt, 256 * 1024);
	cx = JS_NewContext(rt);
	return cx != NULL;
}
static bool done(JSValue v) {
	bool ok = !JS_IsException(v);
	if (!ok) JS_FreeValue(cx, JS_GetException(cx));
	JS_FreeValue(cx, v);
	return ok;
}
bool cjs_eval(const char* code, size_t size) {
	JS_UpdateStackTop(rt);
	return done(JS_Eval(cx, code, size, "cheats", JS_EVAL_TYPE_GLOBAL));
}
bool cjs_load(const char* json, size_t size) {
	JS_UpdateStackTop(rt);
	JSValue g = JS_GetGlobalObject(cx);
	JS_SetPropertyStr(cx, g, "RAW", JS_NewStringLen(cx, json, size));
	JS_FreeValue(cx, g);
	const char* s = "load(RAW);RAW=null";
	return done(JS_Eval(cx, s, strlen(s), "load", JS_EVAL_TYPE_GLOBAL));
}
char* cjs_call(const char* fn, const char* args, size_t n, size_t* out) {
	*out = 0;
	JS_UpdateStackTop(rt);
	JSValue f = JS_Eval(cx, fn, strlen(fn), "call", JS_EVAL_TYPE_GLOBAL);
	if (JS_IsException(f)) { done(f); return NULL; }
	JSValue list = JS_ParseJSON(cx, args, n, "args");
	if (JS_IsException(list)) { done(list); JS_FreeValue(cx, f); return NULL; }
	JSValue argv[8];
	int argc = 0;
	JSValue len = JS_GetPropertyStr(cx, list, "length");
	JS_ToInt32(cx, &argc, len);
	JS_FreeValue(cx, len);
	if (argc > 8) argc = 8;
	for (int i = 0; i < argc; ++i) argv[i] = JS_GetPropertyUint32(cx, list, i);
	JSValue r = JS_Call(cx, f, JS_UNDEFINED, argc, argv);
	for (int i = 0; i < argc; ++i) JS_FreeValue(cx, argv[i]);
	JS_FreeValue(cx, list);
	JS_FreeValue(cx, f);
	char* text = NULL;
	if (!JS_IsException(r) && !JS_IsUndefined(r)) {
		size_t z;
		const char* s = JS_ToCStringLen(cx, &z, r);
		if (s) {
			if ((text = malloc(z + 1))) { memcpy(text, s, z); text[z] = 0; *out = z; }
			JS_FreeCString(cx, s);
		}
	}
	done(r);
	return text;
}
