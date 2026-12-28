// Usage: quickjs calls.txt  - each line is function<TAB>argsJson; prints one result per line. Compared with Node's answers.
#include "CheatJS.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static char* slurp(const char* p, size_t* n) { FILE* f = fopen(p, "rb"); fseek(f, 0, SEEK_END); *n = ftell(f); rewind(f); char* b = calloc(1, *n + 1); fread(b, 1, *n, f); fclose(f); return b; }
int main(int c, char** v) {
	size_t n; char* s;
	cjs_start();
	s = slurp("App/Resources/cheatlib.js", &n); if (!cjs_eval(s, n)) return 2;
	s = slurp("App/Resources/cheatapp.js", &n); if (!cjs_eval(s, n)) return 3;
	s = slurp("App/Resources/cheats.json", &n); if (!cjs_load(s, n)) return 4;
	s = slurp(v[1], &n);
	for (char* l = s; l && *l;) {
		char* e = strchr(l, '\n'); if (e) *e = 0;
		char* t = strchr(l, '\t'); *t = 0; size_t z;
		char* r = cjs_call(l, t + 1, strlen(t + 1), &z);
		for (char* q = r; q && *q; ++q) if (*q == '\n') *q = '~';
		puts(r ? r : "<null>"); free(r); l = e ? e + 1 : NULL;
	}
}
