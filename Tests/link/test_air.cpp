// DS wireless: packets, replies and time-outs between two consoles, without a game driving them.
#include "../../Core/melonds/Platform.h"
#include "../../Core/bridge/DSCore.h"
#include <cstdio>
#include <cstring>
#include <thread>
#include <chrono>
using namespace melonDS;
static int bad;
#define T(c) do { if (!(c)) { bad = 1; printf("FAIL %d: %s\n", __LINE__, #c); } else puts("ok   " #c); } while (0)
static DSCore* open(const char* p, uint32_t id) { FILE* f = fopen(p, "rb"); fseek(f, 0, 2); size_t n = ftell(f); rewind(f); auto* r = ds_alloc(n); fread(r, 1, n, f); fclose(f); ds_identity(id); return ds_open(r, n, "/tmp/air.sav", 48000); }
static void to(void* o, int t, int a, uint64_t m, const uint8_t* p, int n) { ds_link_in((DSCore*) o, t, a, m, p, n); }
int main(int, char** v) {
	DSCore *a = open(v[1], 0x010203), *b = open(v[1], 0x040506); T(a && b);
	u8 in[16384]; u64 t = 0;
	T(Platform::MP_SendPacket((u8*) "none", 4, 1, a) == 0 && Platform::MP_RecvPacket(in, &t, a) == 0);
	ds_link(a, to, b); ds_link(b, to, a); Platform::MP_Begin(a); Platform::MP_Begin(b); Platform::MP_Begin(a);
	T(Platform::MP_SendPacket((u8*) "beacon", 6, 100, a) == 6); T(Platform::MP_RecvPacket(in, &t, b) == 6 && !memcmp(in, "beacon", 6) && t == 100); T(Platform::MP_RecvPacket(in, &t, b) == 0);
	std::thread r([&] { u8 x[2048]; u64 q; int n = 0; for (int i = 0; i < 400 && n != 3; ++i) n = Platform::MP_RecvHostPacket(x, &q, b); if (n == 3) Platform::MP_SendReply((u8*) "yes", 3, q, 1, b); });
	u16 got = 0; Platform::MP_SendCmd((u8*) "cmd", 3, 200, a); for (int i = 0; i < 400 && got != 2; ++i) got = Platform::MP_RecvReplies(in, 200, 2, a);  // a busy test machine can miss the 25 ms
	T(got == 2 && !memcmp(in, "yes", 3)); r.join();
	auto s = std::chrono::steady_clock::now(); T(Platform::MP_RecvReplies(in, 300, 2, a) == 0); auto w = std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now() - s).count(); T(w >= 20 && w < 900);
	Platform::MP_End(a); T(Platform::MP_RecvHostPacket(in, &t, b) == -1);
	static uint32_t px[256 * 384]; for (int i = 0; i < 30; ++i) { ds_frame(a, px); ds_frame(b, px); } T(1);
	ds_link(a, nullptr, nullptr); ds_link(b, nullptr, nullptr); ds_close(a); ds_close(b); puts(bad ? "AIR CHECKS FAILED" : "all DS wireless checks passed"); return bad;
}
