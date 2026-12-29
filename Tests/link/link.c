// A tiny original GBA program that talks down the link cable. Used only to test the engine.
typedef unsigned short u16; typedef unsigned int u32; typedef volatile u16 vu16; typedef volatile u32 vu32;
#define R(a) (*(vu16*) (0x04000000 + (a)))
__asm__(".section .start,\"ax\"\n.arm\n.global _start\n_start: b go\n.fill 156,1,0\n.ascii \"LINK TESTROM\"\n.ascii \"LNKT\"\n.ascii \"00\"\n.byte 0x96\n.fill 13,1,0\n.fill 4,1,0\n.ascii \"SRAM_V113\"\n.align 2\n"
	"go: ldr sp,=0x03007F00\n mov r0,#0x12\n msr cpsr_c,r0\n ldr sp,=0x03007FA0\n mov r0,#0x1F\n msr cpsr_c,r0\n ldr sp,=0x03007E00\n ldr r0,=irq\n ldr r1,=0x03007FFC\n str r0,[r1]\n bl main\n.ltorg\n");
#define M ((vu32*) 0x02000000)  // 0 frames, 1 transfers, 2 mistakes, 3 id, 4 last multi words, 5 keys seen from the other side, 6 normal-mode words right, 7 mode
static vu32 *const st = (vu32*) 0x03000100;  // 0 next to send, 1 expected from the other
void irq(void) {
	u16 f = R(0x202) & R(0x200);
	if (f & 0x80) {
		if (M[7] == 0) {
			u32 id = R(0x128) >> 4 & 3, a = R(0x120), b = R(0x122), o = id ? a : b;
			M[3] = id; M[4] = a | b << 16; M[1]++;
			if (R(0x124) != 0xFFFF || (id ? b : a) != (st[0] & 0xFFFF)) M[2]++;
			if (st[1] && (o & 0xFFF) != (st[1] & 0xFFF)) M[2]++;
			st[1] = (o & 0xFFF) + 1;
			if (o >> 12) M[5] = o >> 12;
			st[0] = ((st[0] + 1) & 0xFFF) | (~R(0x130) & 0xF) << 12;
			R(0x12A) = st[0];
		} else {
			u32 v = R(0x120) | R(0x122) << 16;
			if (M[3] && v == 0xCAFE0000 + M[6]) M[6]++;
			if (!M[3] && v == 0xFFFFFFFF) M[6]++;
			u32 n = 0xCAFE0000 + M[6];
			R(0x120) = n; R(0x122) = n >> 16;
			if (M[3]) R(0x128) = 0x5080;
		}
	}
	*(vu16*) 0x03007FF8 |= f;
	R(0x202) = f;
}
void main(void) {
	for (int i = 0; i < 16; ++i) M[i] = 0;
	st[0] = 1; st[1] = 0;
	R(0) = 0x0403;
	R(0x134) = 0; R(0x128) = 0x2000; R(0x128) = 0x6003;
	R(0x12A) = st[0];
	R(0x200) = 0x81; R(4) = 8; R(0x208) = 1;
	for (;;) {
		while (R(6) != 160);
		while (R(6) == 160);
		M[0]++;
		u32 keys = ~R(0x130) & 0x3FF;
		for (int i = 0; i < 240; ++i) ((vu16*) 0x06000000)[i + 240 * (M[0] % 160)] = M[0] * 37 + keys;
		if (keys & 1) for (int i = 0; i < 64; ++i) ((volatile unsigned char*) 0x0E000000)[i] = M[4] >> (i & 7);
		if ((keys & 4) && !M[7]) {  // SELECT: switch to 32-bit normal mode
			R(0x208) = 0; M[7] = 1; M[6] = 0;
			u32 id = M[3];
			R(0x128) = 0x1000; R(0x120) = 0; R(0x122) = 0xCAFE;
			R(0x128) = id ? 0x5080 : 0x5001;
			R(0x208) = 1;
		}
		if (!M[7] && (R(0x128) & 0xC) == 8) {  // first console, and the other one's ready: three goes a frame
			for (int n = 0; n < 3; ++n) { u32 t = M[1]; R(0x128) |= 0x80; for (vu32 w = 0; w < 4000 && M[1] == t; ++w); for (vu32 w = 0; w < 60; ++w); }
		} else if (M[7] && !M[3] && M[0] % 2) R(0x128) = 0x5081;
	}
}
