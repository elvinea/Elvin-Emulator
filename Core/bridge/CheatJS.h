// Runs the cheat library's JavaScript with QuickJS, for platforms without a built-in engine.
#ifndef CHEAT_JS_H
#define CHEAT_JS_H
#include <stdbool.h>
#include <stddef.h>
bool cjs_start(void);
bool cjs_eval(const char* code, size_t size);
/// Sets a global string, then runs load(RAW) on it. Used once for the big cheat database.
bool cjs_load(const char* json, size_t size);
/// Calls a global function with a JSON array of arguments. Returns a malloc'd UTF-8 string, or NULL if it threw.
char* cjs_call(const char* function, const char* argsJson, size_t argsSize, size_t* outSize);
#endif
