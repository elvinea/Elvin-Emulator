// A tiny original DS program used only to test the engine. ARM9 side.
#define R16(a) (*(volatile unsigned short*) (a))
#define R32(a) (*(volatile unsigned*) (a))
#define OUT ((volatile unsigned*) 0x02200000)   // results the test reads
#define SHARE ((volatile unsigned short*) 0x02300000)  // written by the ARM7
void main9(void);
__attribute__((naked, section(".start"))) void start(void) { __asm__("ldr sp,=0x02180000\n b main9\n"); }
static void spi(unsigned char b, int hold) { R16(0x040001A0) = 0xA000 | (hold ? 0x40 : 0); R16(0x040001A2) = b; while (R16(0x040001A0) & 0x80) {} }
static unsigned char spiRead(int hold) { spi(0, hold); return R16(0x040001A2); }
static void save(unsigned v) {
	spi(6, 0);                                             // write enable
	spi(2, 1); spi(0, 1); spi(0x10, 1); spi(v, 0);  // write a byte at 0x10
	do { spi(5, 1); } while (spiRead(0) & 1);
}
static unsigned load(void) { spi(3, 1); spi(0, 1); spi(0x10, 1); return spiRead(0); }
static void gx(int c, unsigned v) { R32(0x04000400 + c * 4) = v; }
static void scene(unsigned t) {   // about 1,500 blended triangles, to measure speed
	gx(0x10, 0); gx(0x15, 0); gx(0x10, 2); gx(0x15, 0);
	for (int i = 0; i < 750; ++i) {
		gx(0x29, 0x000F00C0 | (i & 31) << 24);
		gx(0x40, 1);
		int x = ((i * 37 + t) & 255) - 128, y = ((i * 91) & 255) - 128, s = 28;
		short p[4][2] = {{x - s, y - s}, {x + s, y - s}, {x + s, y + s}, {x - s, y + s}};
		for (int k = 0; k < 4; ++k) { gx(0x20, (i * 977 + k * 331) & 0x7FFF); gx(0x23, (p[k][0] * 20 & 0xFFFF) | (unsigned) (p[k][1] * 20) << 16); gx(0x23 + 0, i & 1023); }
		gx(0x41, 0);
	}
	gx(0x50, 0);
}
void main9(void) {
	R16(0x04000204) &= ~0x880;            // cart slots belong to the ARM9
	R32(0x04000208) = 0;
	R16(0x04000304) = 0x820F;
	*(volatile unsigned char*) 0x04000240 = 0x80;
	R32(0x04000000) = 0x00020000;         // top screen shows VRAM bank A directly
	R32(0x04001000) = 0x00010000;         // bottom screen is just its background colour
	volatile unsigned short* px = (volatile unsigned short*) 0x06800000;
	for (int y = 0; y < 192; ++y) for (int x = 0; x < 256; ++x) px[y * 256 + x] = 0x8000 | x >> 3;
	OUT[3] = load();
	unsigned n = 0, was = 0;
	for (;;) {
		while (R16(0x04000006) != 192) {}
		OUT[0] = ++n;
		unsigned k = (~R16(0x04000130) & 0x3FF) | (~SHARE[2] & 3) << 10;
		OUT[1] = k;
		OUT[2] = SHARE[0] | SHARE[1] << 16;
		OUT[4] = SHARE[3];                // pen down
		OUT[5] = (R16(0x04000130) & 0) + 1;
		R16(0x05000400) = SHARE[3] ? 0x03E0 : 0x7C00;   // blue, or green while touched
		if ((k & 1) && !(was & 1)) { OUT[3] = OUT[3] + 1; save(OUT[3]); }
		was = k;
		if ((k & 0x300) == 0x300) { R32(0x04000000) = 0x00010108; R16(0x04000060) = 0x0018; R32(0x04000580) = 0xBFFF0000; R32(0x04000350) = 0x001F0000; scene(n); }
		while (R16(0x04000006) == 192) {}
	}
}
