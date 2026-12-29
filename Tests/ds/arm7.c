// ARM7 side: reads the touchscreen and X/Y, and plays a tone.
#define R16(a) (*(volatile unsigned short*) (a))
#define R32(a) (*(volatile unsigned*) (a))
#define SHARE ((volatile unsigned short*) 0x02300000)
void main7(void);
__attribute__((naked, section(".start"))) void start(void) { __asm__("ldr sp,=0x0380FF00\n b main7\n"); }
static unsigned char spi(unsigned char b, int hold) { R16(0x040001C0) = 0x8201 | (hold ? 0x800 : 0); R16(0x040001C2) = b; while (R16(0x040001C0) & 0x80) {} return R16(0x040001C2); }
static unsigned read(unsigned char c) { spi(c, 1); unsigned h = spi(0, 1), l = spi(0, 0); return (h << 8 | l) >> 3 & 0xFFF; }
static void irq(void) { R32(0x04000214) = 1; }
void main7(void) {
	R32(0x0380FFFC) = (unsigned) irq;      // real games all run a screen interrupt here, and cheats are applied on it
	R16(0x04000004) = 8;
	R32(0x04000210) = 1;
	R32(0x04000208) = 1;
	__asm__("mrs r0,cpsr\n bic r0,r0,#0x80\n msr cpsr_c,r0" ::: "r0");
	R16(0x04000304) = 1;
	R16(0x04000500) = 0x807F;
	R16(0x04000504) = 0x200;
	R16(0x04000488) = 0xED68;
	R32(0x04000480) = 0xE340007F;
	for (;;) {
		while (R16(0x04000006) != 100) {}
		unsigned pen = !(R16(0x04000136) & 0x40);
		SHARE[0] = read(0xD0); SHARE[1] = read(0x90); SHARE[2] = R16(0x04000136); SHARE[3] = pen;
		while (R16(0x04000006) == 100) {}
	}
}
