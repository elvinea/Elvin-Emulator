#include "DSCore.h"
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <mutex>
#include <string>
#include <thread>
#include <zlib.h>
#include "../melonds/Args.h"
#include "../melonds/GPU3D_Soft.h"
#include "../melonds/NDS.h"
#include "../melonds/NDSCart.h"
#include "../melonds/Platform.h"
#include "../melonds/Savestate.h"

#include <deque>
#include <vector>

using namespace melonDS;

// DS wireless, carried to one other phone. Based on how melonDS plays over a network: the game waits up to 25 ms for a reply.
struct Air {
	struct Packet { int type; int aid; u64 time; u64 arrived; std::vector<u8> data; };
	std::mutex m;
	std::condition_variable c;
	std::deque<Packet> in;
	bool there = false;      // the other DS has its wireless on
	bool heardHost = false;
	void (*send)(void*, int, int, uint64_t, const uint8_t*, int) = nullptr;
	void* to = nullptr;
};
static std::atomic<uint32_t> identity{0};

struct DSCore {
	std::unique_ptr<NDS> nds;
	std::string savePath;
	std::atomic<uint32_t> keys{0};
	std::atomic<uint32_t> touch{0};  // bit 31 down, bits 8-15 y, 0-7 x
	std::atomic<int> blow{0}, lid{0};
	int saveIn = 0;                  // frames until changed save data is written out
	Air air;
	bool touching = false, lidShut = false, stopped = false;
};

static void writeSave(DSCore* d) {
	d->saveIn = 0;
	const u8* p = d->nds->GetNDSSave();
	u32 n = d->nds->GetNDSSaveLength();
	if (!p || !n) return;
	// Write beside the old file, then swap, so a crash never leaves half a save.
	std::string tmp = d->savePath + ".tmp";
	FILE* f = fopen(tmp.c_str(), "wb");
	if (!f) return;
	bool ok = fwrite(p, 1, n, f) == n;
	ok = fflush(f) == 0 && ok;
	ok = fclose(f) == 0 && ok;
	if (!ok || rename(tmp.c_str(), d->savePath.c_str())) remove(tmp.c_str());
}

static void boot(DSCore* d) {
	d->nds->Reset();
	time_t t = time(nullptr);
	struct tm n;
	localtime_r(&t, &n);
	d->nds->RTC.SetDateTime(n.tm_year + 1900, n.tm_mon + 1, n.tm_mday, n.tm_hour, n.tm_min, n.tm_sec);
	d->nds->SetupDirectBoot("game.nds");
	d->nds->Start();
	d->stopped = false;
}

extern "C" {
uint8_t* ds_alloc(size_t n) { return new (std::nothrow) uint8_t[n]; }
void ds_free(uint8_t* p) { delete[] p; }

DSCore* ds_open(uint8_t* rom, size_t size, const char* savePath, double rate) {
	std::unique_ptr<u8[]> data(rom);
	auto* d = new DSCore;
	d->savePath = savePath;
	NDSCart::NDSCartArgs ca;
	if (FILE* f = fopen(savePath, "rb")) {
		fseek(f, 0, SEEK_END);
		long n = ftell(f);
		rewind(f);
		if (n > 0 && n <= 64 << 20) {
			ca.SRAM = std::make_unique<u8[]>(n);
			ca.SRAMLength = (u32) fread(ca.SRAM.get(), 1, n, f);
		}
		fclose(f);
	}
	auto cart = NDSCart::ParseROM(std::move(data), (u32) size, d, std::move(ca));
	if (!cart) { delete d; return nullptr; }
	NDSArgs a;
	a.JIT = std::nullopt;
	a.OutputSampleRate = rate;
	a.BitDepth = AudioBitDepth::_16Bit;
	Firmware fw(0);
	auto& u = fw.GetEffectiveUserData();
	const char16_t name[] = u"Player";
	memcpy(u.Nickname, name, 12);
	u.NameLength = 6;
	u.Settings = (Firmware::Language) (((u16) u.Settings & ~7) | 1);  // English
	if (uint32_t id = identity) {  // two consoles need different addresses to hear each other
		auto& mac = fw.GetHeader().MacAddr;
		mac[3] = id >> 16; mac[4] = id >> 8; mac[5] = id;
	}
	fw.UpdateChecksums();
	a.Firmware = std::move(fw);
	d->nds = std::make_unique<NDS>(std::move(a), d);
	d->nds->SetNDSCart(std::move(cart));
	if (auto* s = dynamic_cast<SoftRenderer*>(&d->nds->GPU.GetRenderer3D())) s->SetThreaded(std::thread::hardware_concurrency() > 1, d->nds->GPU);
	boot(d);
	return d;
}
void ds_close(DSCore* d) {
	if (!d) return;
	if (d->saveIn) writeSave(d);
	d->nds->Stop();
	d->nds.reset();
	delete d;
}
void ds_reset(DSCore* d) { boot(d); }
void ds_keys(DSCore* d, uint32_t k) { d->keys = k; }
void ds_touch(DSCore* d, bool down, int x, int y) {
	x = x < 0 ? 0 : x > 255 ? 255 : x;
	y = y < 0 ? 0 : y > 191 ? 191 : y;
	d->touch = down ? 1u << 31 | y << 8 | x : 0;
}
void ds_blow(DSCore* d, int n) { d->blow = n; }
void ds_lid(DSCore* d, int n) { d->lid = n; }

void ds_frame(DSCore* d, uint32_t* out) {
	if (d->stopped) boot(d);  // the game switched the console off
	d->nds->SetKeyMask(~d->keys & 0xFFF);
	uint32_t t = d->touch;
	if (t) { d->nds->TouchScreen(t & 255, t >> 8 & 255); d->touching = true; }
	else if (d->touching) { d->nds->ReleaseScreen(); d->touching = false; }
	bool shut = d->lid > 0;
	if (shut != d->lidShut) { d->nds->SetLidClosed(shut); d->lidShut = shut; }
	if (shut) d->lid--;
	if (d->blow > 0) d->blow--;
	d->nds->RunFrame();
	auto& g = d->nds->GPU;
	for (int s = 0; s < 2; ++s) {
		const u32* p = g.Framebuffer[g.FrontBuffer][s].get();
		if (p) for (int i = 0; i < 256 * 192; ++i) { u32 c = p[i]; *out++ = 0xFF000000u | (c & 0xFF00) | (c >> 16 & 0xFF) | (c & 0xFF) << 16; }
	}
	if (d->saveIn && !--d->saveIn) writeSave(d);
}
int ds_audio(DSCore* d, int16_t* o, int n) { return d->nds->SPU.ReadOutput(o, n); }
void ds_flush(DSCore* d) { if (d->saveIn) writeSave(d); }

// States are zlib-packed: "DSZ1", unpacked size, data.
void* ds_save_state(DSCore* d, size_t* size) {
	*size = 0;
	Savestate st;
	if (st.Error || !d->nds->DoSavestate(&st) || st.Error) return nullptr;
	st.Finish();
	uLong n = st.Length(), z = compressBound(n);
	auto* o = (uint8_t*) malloc(z + 8);
	if (!o || compress2(o + 8, &z, (const Bytef*) st.Buffer(), n, 1) != Z_OK) { free(o); return nullptr; }
	uint32_t len = (uint32_t) n;
	memcpy(o, "DSZ1", 4);
	memcpy(o + 4, &len, 4);
	*size = z + 8;
	return o;
}
bool ds_load_state(DSCore* d, const void* data, size_t size) {
	auto* p = (const uint8_t*) data;
	uint32_t len;
	if (size < 9 || memcmp(p, "DSZ1", 4)) return false;
	memcpy(&len, p + 4, 4);
	if (!len || len > 128u << 20) return false;
	std::vector<uint8_t> raw(len);
	uLongf n = len;
	if (uncompress(raw.data(), &n, p + 8, size - 8) != Z_OK || n != len) return false;
	// Loading a state swaps the save chip's contents too. Keep the player's real save, as with GBA.
	std::vector<uint8_t> keep;
	if (u32 sl = d->nds->GetNDSSaveLength()) keep.assign(d->nds->GetNDSSave(), d->nds->GetNDSSave() + sl);
	Savestate st(raw.data(), len, false);
	if (st.Error || !d->nds->DoSavestate(&st) || st.Error) { boot(d); return false; }
	if (keep.size() && keep.size() == d->nds->GetNDSSaveLength()) memcpy(d->nds->GetNDSSave(), keep.data(), keep.size());
	d->touching = d->lidShut = false;
	d->nds->ReleaseScreen();
	return true;
}

int ds_cheats(DSCore* d, const char* t, int* rejected) {
	auto& list = d->nds->AREngine.Cheats;
	list.clear();
	*rejected = 0;
	bool off = false;
	while (*t) {
		const char* e = strchr(t, '\n');
		std::string l(t, e ? e - t : strlen(t));
		t = e ? e + 1 : t + strlen(t);
		while (!l.empty() && (l.back() == '\r' || l.back() == ' ')) l.pop_back();
		if (l.empty()) continue;
		if (l[0] == '!') { if (l == "!disabled") off = true; continue; }
		if (l[0] == '#') { ARCode c{}; c.Name = l.substr(1); c.Enabled = !off; off = false; list.push_back(std::move(c)); continue; }
		unsigned a, b;
		int used = 0;
		if (list.empty() || sscanf(l.c_str(), "%8x %8x%n", &a, &b, &used) != 2 || used != (int) l.size() || used != 17) { ++*rejected; continue; }
		list.back().Code.push_back(a);
		list.back().Code.push_back(b);
	}
	return (int) list.size();
}
void ds_identity(uint32_t id) { identity = id; }
void ds_link(DSCore* d, void (*send)(void*, int, int, uint64_t, const uint8_t*, int), void* to) {
	std::lock_guard l(d->air.m);
	d->air.send = send; d->air.to = to; d->air.in.clear(); d->air.there = false;
	d->air.c.notify_all();
}
void ds_link_in(DSCore* d, int type, int aid, uint64_t time, const uint8_t* p, int n) {
	std::lock_guard l(d->air.m);
	if (type == 8 || type == 9) d->air.there = type == 8;
	else if (type >= 0 && type <= 3 && n >= 0 && n <= 2048 && d->air.in.size() < 256) {
		d->air.there = true;
		d->air.in.push_back({type, aid, time, Platform::GetMSCount(), std::vector<u8>(p, p + n)});
	}
	d->air.c.notify_all();
}
uint32_t ds_peek8(DSCore* d, uint32_t a) { return d->nds->MainRAM[a & d->nds->MainRAMMask]; }
}

// ---- what melonDS asks of the system ----
namespace melonDS::Platform {
static DSCore* me(void* u) { return (DSCore*) u; }
void SignalStop(StopReason, void* u) { if (u) me(u)->stopped = true; }
std::string GetLocalFilePath(const std::string& n) { return n; }
FileHandle* OpenFile(const std::string&, FileMode) { return nullptr; }
FileHandle* OpenLocalFile(const std::string&, FileMode) { return nullptr; }
bool FileExists(const std::string&) { return false; }
bool LocalFileExists(const std::string&) { return false; }
bool CheckFileWritable(const std::string&) { return false; }
bool CheckLocalFileWritable(const std::string&) { return false; }
bool CloseFile(FileHandle*) { return false; }
bool IsEndOfFile(FileHandle*) { return true; }
bool FileReadLine(char*, int, FileHandle*) { return false; }
u64 FilePosition(FileHandle*) { return 0; }
bool FileSeek(FileHandle*, s64, FileSeekOrigin) { return false; }
void FileRewind(FileHandle*) {}
u64 FileRead(void*, u64, u64, FileHandle*) { return 0; }
bool FileFlush(FileHandle*) { return false; }
u64 FileWrite(const void*, u64, u64, FileHandle*) { return 0; }
u64 FileWriteFormatted(FileHandle*, const char*, ...) { return 0; }
u64 FileLength(FileHandle*) { return 0; }
void Log(LogLevel, const char*, ...) {}

struct Thread { std::thread t; };
Thread* Thread_Create(std::function<void()> f) { return new Thread{std::thread(std::move(f))}; }
void Thread_Free(Thread* t) { if (t->t.joinable()) t->t.detach(); delete t; }
void Thread_Wait(Thread* t) { if (t->t.joinable()) t->t.join(); }
struct Semaphore { std::mutex m; std::condition_variable c; int n = 0; };
Semaphore* Semaphore_Create() { return new Semaphore; }
void Semaphore_Free(Semaphore* s) { delete s; }
void Semaphore_Reset(Semaphore* s) { std::lock_guard l(s->m); s->n = 0; }
void Semaphore_Wait(Semaphore* s) { std::unique_lock l(s->m); s->c.wait(l, [&] { return s->n > 0; }); --s->n; }
bool Semaphore_TryWait(Semaphore* s, int ms) { std::unique_lock l(s->m); if (!s->c.wait_for(l, std::chrono::milliseconds(ms), [&] { return s->n > 0; })) return false; --s->n; return true; }
void Semaphore_Post(Semaphore* s, int n) { { std::lock_guard l(s->m); s->n += n; } s->c.notify_all(); }
struct Mutex { std::mutex m; };
Mutex* Mutex_Create() { return new Mutex; }
void Mutex_Free(Mutex* m) { delete m; }
void Mutex_Lock(Mutex* m) { m->m.lock(); }
void Mutex_Unlock(Mutex* m) { m->m.unlock(); }
bool Mutex_TryLock(Mutex* m) { return m->m.try_lock(); }
void Sleep(u64 us) { std::this_thread::sleep_for(std::chrono::microseconds(us)); }
u64 GetUSCount() { return std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now().time_since_epoch()).count(); }
u64 GetMSCount() { return GetUSCount() / 1000; }

void WriteNDSSave(const u8*, u32, u32, u32, void* u) { if (u) me(u)->saveIn = 40; }
void WriteGBASave(const u8*, u32, u32, u32, void*) {}
void WriteFirmware(const Firmware&, u32, u32, void*) {}
void WriteDateTime(int, int, int, int, int, int, void*) {}
static int airSend(void* u, int type, int aid, u64 t, u8* p, int n) {
	void (*f)(void*, int, int, uint64_t, const uint8_t*, int); void* to;
	{ std::lock_guard l(me(u)->air.m); f = me(u)->air.send; to = me(u)->air.to; }
	if (f) f(to, type, aid, t, p, n);
	return f ? n : 0;
}
void MP_Begin(void* u) { airSend(u, 8, 0, 0, nullptr, 0); std::lock_guard l(me(u)->air.m); me(u)->air.in.clear(); me(u)->air.heardHost = false; }
void MP_End(void* u) { airSend(u, 9, 0, 0, nullptr, 0); }
int MP_SendPacket(u8* p, int n, u64 t, void* u) { return airSend(u, 0, 0, t, p, n); }
int MP_SendCmd(u8* p, int n, u64 t, void* u) { return airSend(u, 1, 0, t, p, n); }
int MP_SendReply(u8* p, int n, u64 t, u16 aid, void* u) { return airSend(u, 2, aid, t, p, n); }
int MP_SendAck(u8* p, int n, u64 t, void* u) { return airSend(u, 3, 0, t, p, n); }
static constexpr u64 STALE = 40;  // ms. Phones on Wi-Fi are slower to answer than PCs on a cable.
static int airTake(Air& a, std::unique_lock<std::mutex>& l, bool wait, u8* out, u64* t) {
	auto until = std::chrono::steady_clock::now() + std::chrono::milliseconds(25);
	for (;;) {
		u64 now = Platform::GetMSCount();
		while (!a.in.empty() && now - a.in.front().arrived > STALE) a.in.pop_front();
		while (!a.in.empty() && a.in.front().type == 2) a.in.pop_front();  // a late reply, no use here
		if (!a.in.empty()) {
			// Looking for ordinary packets: game traffic nobody was waiting for is already too late
			Air::Packet p = std::move(a.in.front());
			a.in.pop_front();
			if (!wait && p.type != 0) continue;
			if (p.type == 1) a.heardHost = true;
			if (!p.data.empty()) memcpy(out, p.data.data(), p.data.size());
			if (t) *t = p.time;
			return (int) p.data.size();
		}
		if (!wait || !a.send || a.c.wait_until(l, until) == std::cv_status::timeout) return 0;
	}
}
int MP_RecvPacket(u8* p, u64* t, void* u) { Air& a = me(u)->air; std::unique_lock l(a.m); return a.send ? airTake(a, l, false, p, t) : 0; }
int MP_RecvHostPacket(u8* p, u64* t, void* u) {
	Air& a = me(u)->air;
	std::unique_lock l(a.m);
	if (!a.send || (a.heardHost && !a.there)) return -1;
	return airTake(a, l, true, p, t);
}
u16 MP_RecvReplies(u8* out, u64 time, u16 mask, void* u) {
	Air& a = me(u)->air;
	std::unique_lock l(a.m);
	auto until = std::chrono::steady_clock::now() + std::chrono::milliseconds(25);
	while (a.send && a.there) {
		while (!a.in.empty()) {
			Air::Packet p = std::move(a.in.front());
			a.in.pop_front();
			if (p.type != 2 || p.time + 32 < time) continue;
			if (p.data.empty() || p.aid < 1 || p.aid > 15) return 0;  // it heard, but had nothing to say
			memcpy(out + (p.aid - 1) * 1024, p.data.data(), std::min<size_t>(p.data.size(), 1024));
			return 1 << p.aid;
		}
		if (a.c.wait_until(l, until) == std::cv_status::timeout) break;
	}
	return 0;
}
int Net_SendPacket(u8*, int, void*) { return 0; }
int Net_RecvPacket(u8*, void*) { return 0; }
void Camera_Start(int, void*) {}
void Camera_Stop(int, void*) {}
void Camera_CaptureFrame(int, u32*, int, int, bool, void*) {}
void Mic_Start(void*) {}
void Mic_Stop(void*) {}
int Mic_ReadInput(s16* o, int n, void* u) {
	bool on = u && me(u)->blow > 0;
	static u32 r = 0x1234567;
	for (int i = 0; i < n; ++i) { r = r * 1664525 + 1013904223; o[i] = on ? (s16) (r >> 16) : 0; }
	return n;
}
AACDecoder* AAC_Init() { return nullptr; }
void AAC_DeInit(AACDecoder*) {}
bool AAC_Configure(AACDecoder*, int, int) { return false; }
bool AAC_DecodeFrame(AACDecoder*, const void*, int, void*, int) { return false; }
bool Addon_KeyDown(KeyType, void*) { return false; }
void Addon_RumbleStart(u32, void*) {}
void Addon_RumbleStop(void*) {}
float Addon_MotionQuery(MotionQueryType, void*) { return 0; }
DynamicLibrary* DynamicLibrary_Load(const char*) { return nullptr; }
void DynamicLibrary_Unload(DynamicLibrary*) {}
void* DynamicLibrary_LoadFunction(DynamicLibrary*, const char*) { return nullptr; }
}
